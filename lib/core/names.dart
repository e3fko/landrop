import 'dart:convert';

import 'errors.dart';

const _maxSegmentBytes = 200;
const _maxDepth = 64;

final _reserved = RegExp(
  r'^(con|prn|aux|nul|conin\$|conout\$|com[0-9¹²³]|lpt[0-9¹²³])$',
  caseSensitive: false,
);

// Characters Windows or Android refuse, control characters, and bidirectional
// overrides that can disguise a file extension.
final _forbidden = RegExp(
  '[<>:"|?*\\\\/\\u0000-\\u001f\\u007f-\\u009f\\u200e\\u200f\\u202a-\\u202e\\u2066-\\u2069\\ufeff]',
);

/// Validates an untrusted relative path and returns a safe one that uses `/`.
///
/// Paths that try to leave the target folder are rejected. Names that are
/// merely invalid on Windows or Android are repaired.
String safeRelativePath(String raw) {
  final path = raw.replaceAll('\\', '/');
  if (path.isEmpty || path.length > 8192) {
    throw const LanDropException(ErrorCode.protocol, 'bad path length');
  }
  if (path.startsWith('/') || RegExp(r'^[A-Za-z]:(/|$)').hasMatch(path)) {
    throw const LanDropException(ErrorCode.protocol, 'absolute path');
  }
  final segments = <String>[];
  for (final segment in path.split('/')) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment.trim() == '..') {
      throw const LanDropException(ErrorCode.protocol, 'path traversal');
    }
    segments.add(safeName(segment));
  }
  if (segments.isEmpty || segments.length > _maxDepth) {
    throw const LanDropException(ErrorCode.protocol, 'bad path depth');
  }
  return segments.join('/');
}

/// Makes one file or folder name valid on both Windows and Android.
String safeName(String raw) {
  // Replaces lone surrogates, which cannot be encoded.
  var name = utf8.decode(utf8.encode(raw), allowMalformed: true);
  name = name.replaceAll(_forbidden, '_');
  name = name.replaceAll(RegExp(r'[. ]+$'), '').trimLeft();
  if (name.isEmpty) name = '_';
  if (_reserved.hasMatch(name.split('.').first.trimRight())) name = '_$name';
  // MediaStore gives these prefixes a special meaning.
  if (name.startsWith('.pending-') || name.startsWith('.trashed-')) {
    name = '_$name';
  }
  return _shorten(name);
}

String _shorten(String name) {
  if (utf8.encode(name).length <= _maxSegmentBytes) return name;
  var (base, ext) = splitExtension(name);
  if (utf8.encode(ext).length > 32) {
    base = name;
    ext = '';
  }
  final room = _maxSegmentBytes - utf8.encode(ext).length;
  final out = StringBuffer();
  var used = 0;
  for (final rune in base.runes) {
    final char = String.fromCharCode(rune);
    final size = utf8.encode(char).length;
    if (used + size > room) break;
    out.write(char);
    used += size;
  }
  final shortened = out.toString().replaceAll(RegExp(r'[. ]+$'), '');
  return '$shortened$ext';
}

/// Splits `photo.jpg` into `photo` and `.jpg`. Dot files have no extension.
(String, String) splitExtension(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return (name, '');
  return (name.substring(0, dot), name.substring(dot));
}

/// `photo.jpg`, 2 -> `photo (2).jpg`. Zero returns the name unchanged.
String numberedName(String name, int number) {
  if (number == 0) return name;
  final (base, ext) = splitExtension(name);
  return '$base ($number)$ext';
}

/// Cleans a device name received from another device.
String safeDeviceName(Object? raw) {
  final text = raw is String ? raw : '';
  final clean = utf8
      .decode(utf8.encode(text), allowMalformed: true)
      .replaceAll(
        RegExp(
          '[\\u0000-\\u001f\\u007f-\\u009f\\u200e\\u200f\\u202a-\\u202e\\u2066-\\u2069]',
        ),
        '',
      )
      .trim();
  if (clean.isEmpty) return '?';
  final runes = clean.runes;
  return runes.length <= 40 ? clean : String.fromCharCodes(runes.take(40));
}

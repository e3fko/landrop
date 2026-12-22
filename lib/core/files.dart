import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'channel.dart';
import 'errors.dart';
import 'identity.dart';
import 'names.dart';

/// One item of a transfer as described to the other device.
class FileEntry {
  const FileEntry({
    required this.path,
    required this.size,
    required this.modified,
    this.isDir = false,
  });

  /// Relative path with `/` separators.
  final String path;
  final int size;

  /// Milliseconds since the epoch, or 0 when unknown.
  final int modified;
  final bool isDir;

  String get name => path.split('/').last;

  Map<String, dynamic> toJson() => {
    'p': path,
    's': size,
    'm': modified,
    if (isDir) 'd': true,
  };

  factory FileEntry.fromJson(Map<String, dynamic> json) {
    final size = json.field<int>('s');
    if (size < 0) throw const LanDropException(ErrorCode.protocol, 'bad size');
    final isDir = json['d'] == true;
    return FileEntry(
      path: safeRelativePath(json.field<String>('p')),
      size: isDir ? 0 : size,
      modified: max(0, json.field<int>('m')),
      isDir: isDir,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is FileEntry &&
      other.path == path &&
      other.size == size &&
      other.modified == modified &&
      other.isDir == isDir;

  @override
  int get hashCode => Object.hash(path, size, modified, isDir);
}

/// A file or folder selected for sending.
class SourceItem {
  const SourceItem(this.entry, this.ref);

  final FileEntry entry;

  /// A file path, or a `content://` URI on Android.
  final String ref;

  Map<String, dynamic> toJson() => {...entry.toJson(), 'r': ref};

  factory SourceItem.fromJson(Map<String, dynamic> json) =>
      SourceItem(FileEntry.fromJson(json), json.field<String>('r'));
}

abstract class SourceReader {
  /// Returns an empty list at the end of the file.
  Future<Uint8List> read(int maxBytes);
  Future<void> close();
}

abstract class SourceOpener {
  Future<SourceReader> open(String ref);
}

class LocalSourceOpener implements SourceOpener {
  const LocalSourceOpener();

  @override
  Future<SourceReader> open(String ref) async =>
      _LocalReader(await File(ref).open());
}

class _LocalReader implements SourceReader {
  _LocalReader(this._file);
  final RandomAccessFile _file;

  @override
  Future<Uint8List> read(int maxBytes) => _file.read(maxBytes);

  @override
  Future<void> close() => _file.close();
}

/// Lists local paths. Folders are walked and keep their structure.
Future<List<SourceItem>> collectLocal(Iterable<String> paths) async {
  final items = <SourceItem>[];
  for (final raw in paths) {
    final path = p.normalize(p.absolute(raw));
    final type = await FileSystemEntity.type(path);
    if (type == FileSystemEntityType.file) {
      items.add(await _localFile(path, p.basename(path)));
    } else if (type == FileSystemEntityType.directory) {
      final base = p.basename(path);
      // A drive root such as D:\ has no usable name.
      final top = base.isEmpty || base == p.rootPrefix(path)
          ? path.replaceAll(RegExp(r'[:\\/]'), '')
          : base;
      items.add(_localDir(path, top));
      await for (final entity in Directory(
        path,
      ).list(recursive: true, followLinks: false)) {
        final relative =
            '$top/${p.split(p.relative(entity.path, from: path)).join('/')}';
        if (entity is File) {
          items.add(await _localFile(entity.path, relative));
        } else if (entity is Directory) {
          items.add(_localDir(entity.path, relative));
        }
      }
    }
  }
  return items;
}

Future<SourceItem> _localFile(String path, String relative) async {
  final stat = await File(path).stat();
  return SourceItem(
    FileEntry(
      path: relative,
      size: stat.size,
      modified: stat.modified.millisecondsSinceEpoch,
    ),
    path,
  );
}

SourceItem _localDir(String path, String relative) => SourceItem(
  FileEntry(path: relative, size: 0, modified: 0, isDir: true),
  path,
);

/// A partially received file.
abstract class PartFile {
  Future<int> length();

  /// Reads from the start; used to hash data received before an interruption.
  Stream<Uint8List> read();

  /// Appends at the end of the file.
  Future<void> append(Uint8List bytes);
  Future<void> close();
}

/// Where received files go. References stay valid after an app restart.
abstract class ReceiveStorage {
  /// Free bytes, or null when the platform cannot tell.
  Future<int?> freeSpace();
  Future<String> createPart(String relativePath);
  Future<PartFile> openPart(String ref);

  /// Moves a complete part to its final name without overwriting anything and
  /// returns the final location.
  Future<String> finish(String ref, String relativePath, int modified);
  Future<void> discard(String ref);
  Future<void> createFolder(String relativePath);

  /// Removes temporary leftovers when a transfer ends.
  Future<void> cleanUp();
}

class LocalStorage implements ReceiveStorage {
  LocalStorage(this.root, {this.freeSpaceOf});

  static const partFolder = '.landrop-partial';

  final Directory root;
  final int? Function(String path)? freeSpaceOf;

  @override
  Future<int?> freeSpace() async {
    await root.create(recursive: true);
    return freeSpaceOf?.call(root.path);
  }

  @override
  Future<String> createPart(String relativePath) async {
    final file = File(
      p.join(root.path, partFolder, '${toHex(randomBytes(12))}.part'),
    );
    await file.create(recursive: true, exclusive: true);
    return file.path;
  }

  @override
  Future<PartFile> openPart(String ref) async {
    final file = File(ref);
    if (!await file.exists()) {
      throw const LanDropException(ErrorCode.storage, 'partial file is gone');
    }
    return _LocalPart(file, await file.open(mode: FileMode.append));
  }

  @override
  Future<String> finish(String ref, String relativePath, int modified) async {
    final part = File(ref);
    if (modified > 0) {
      try {
        await part.setLastModified(
          DateTime.fromMillisecondsSinceEpoch(modified),
        );
      } on FileSystemException {
        // The timestamp is a nicety; some file systems refuse it.
      }
    }
    // The part decides the root, so a changed setting cannot split a transfer.
    final target = Directory(p.dirname(p.dirname(ref)));
    final segments = relativePath.split('/');
    final folder = await _folder(target, segments.take(segments.length - 1));
    for (var i = 0; ; i++) {
      final candidate = File(
        p.join(folder.path, numberedName(segments.last, i)),
      );
      try {
        // Reserves the name atomically; the rename then replaces only our own
        // empty file.
        await candidate.create(exclusive: true);
      } on FileSystemException {
        final type = await FileSystemEntity.type(candidate.path);
        if (type != FileSystemEntityType.notFound) continue;
        rethrow;
      }
      try {
        await part.rename(candidate.path);
      } catch (_) {
        await candidate.delete();
        rethrow;
      }
      return candidate.path;
    }
  }

  @override
  Future<void> discard(String ref) async {
    final file = File(ref);
    if (await file.exists()) await file.delete();
    await _removeIfEmpty(file.parent);
  }

  @override
  Future<void> createFolder(String relativePath) =>
      _folder(root, relativePath.split('/'));

  @override
  Future<void> cleanUp() =>
      _removeIfEmpty(Directory(p.join(root.path, partFolder)));

  /// Creates nested folders. A file that occupies a folder name is kept and
  /// the folder gets a number instead.
  Future<Directory> _folder(Directory base, Iterable<String> segments) async {
    var current = base;
    for (final segment in segments) {
      for (var i = 0; ; i++) {
        final next = Directory(p.join(current.path, numberedName(segment, i)));
        final type = await FileSystemEntity.type(next.path);
        if (type == FileSystemEntityType.file) continue;
        if (type == FileSystemEntityType.notFound) {
          await next.create(recursive: true);
        }
        current = next;
        break;
      }
    }
    return current;
  }

  Future<void> _removeIfEmpty(Directory dir) async {
    try {
      if (await dir.exists() && await dir.list().isEmpty) await dir.delete();
    } on FileSystemException {
      // Another transfer may have just created a file there.
    }
  }
}

class _LocalPart implements PartFile {
  _LocalPart(this._file, this._handle);
  final File _file;
  final RandomAccessFile _handle;

  @override
  Future<int> length() => _handle.length();

  @override
  Stream<Uint8List> read() => _file.openRead().map(
    (chunk) => chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
  );

  @override
  Future<void> append(Uint8List bytes) => _handle.writeFrom(bytes);

  @override
  Future<void> close() => _handle.close();
}

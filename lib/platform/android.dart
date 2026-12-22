import 'package:flutter/services.dart';

import '../core/errors.dart';
import '../core/files.dart';
import '../core/names.dart';

/// Dart side of `PlatformBridge.kt`.
class AndroidBridge {
  AndroidBridge() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'shared':
          onShared?.call();
        case 'networkChanged':
          onNetworkChanged?.call();
        case 'offerAnswered':
          final args = call.arguments as Map;
          onOfferAnswered?.call(args['id'] as String, args['accept'] as bool);
      }
    });
  }

  static const _channel = MethodChannel('landrop/platform');

  void Function()? onShared;
  void Function()? onNetworkChanged;
  void Function(String id, bool accept)? onOfferAnswered;

  Future<String> deviceName() async =>
      await _channel.invokeMethod<String>('deviceName') ?? 'Android';

  Future<List<SourceItem>> pickFiles() => _pick('pickFiles');
  Future<List<SourceItem>> pickFolder() => _pick('pickFolder');

  Future<List<SourceItem>> _pick(String method) async {
    try {
      return _items(await _channel.invokeListMethod<Map>(method));
    } on PlatformException catch (e) {
      throw LanDropException(ErrorCode.sourceUnavailable, e.message);
    }
  }

  /// Files other apps shared since the last call, and whether some failed.
  Future<(List<SourceItem>, bool)> takeShared() async {
    final result = await _channel.invokeMapMethod<String, Object?>(
      'takeShared',
    );
    return (
      _items((result!['items'] as List).cast<Map>()),
      result['failed'] == true,
    );
  }

  static List<SourceItem> _items(List<Map>? raw) => [
    for (final map in raw ?? const <Map>[])
      SourceItem(
        FileEntry(
          path: (map['path'] as List)
              .map((s) => safeName(s as String))
              .join('/'),
          size: map['size'] as int,
          modified: map['modified'] as int,
          isDir: map['dir'] as bool,
        ),
        map['uri'] as String,
      ),
  ];

  Future<String?> pickSaveFolder() =>
      _channel.invokeMethod<String>('pickSaveFolder');

  Future<void> multicast(bool on) => _channel.invokeMethod('multicast', on);

  Future<bool> showService({
    required String title,
    required String text,
    required int progress,
    required bool active,
  }) async =>
      await _channel.invokeMethod<bool>('showService', {
        'title': title,
        'text': text,
        'progress': progress,
        'active': active,
      }) ??
      false;

  Future<void> hideService() => _channel.invokeMethod('hideService');

  Future<void> showOffer({
    required String id,
    required String title,
    required String text,
    String? accept,
    String? decline,
  }) => _channel.invokeMethod('showOffer', {
    'id': id,
    'title': title,
    'text': text,
    'accept': accept,
    'decline': decline,
  });

  Future<void> hideOffer(String id) => _channel.invokeMethod('hideOffer', id);

  Future<bool> requestNotifications() async =>
      await _channel.invokeMethod<bool>('requestNotifications') ?? false;

  Future<bool> openFile(String uri, String name) async =>
      await _channel.invokeMethod<bool>('openFile', {
        'uri': uri,
        'name': name,
      }) ??
      false;

  Future<bool> openFolder(String? tree) async =>
      await _channel.invokeMethod<bool>('openFolder', tree) ?? false;
}

const _files = MethodChannel('landrop/files');

Future<T> _call<T>(String method, Map<String, Object?> args) async {
  try {
    return await _files.invokeMethod<T>(method, args) as T;
  } on PlatformException catch (e) {
    throw LanDropException(
      e.code == 'disk_full' ? ErrorCode.diskFull : ErrorCode.storage,
      e.message,
    );
  }
}

Stream<Uint8List> _readAll(String uri) async* {
  final handle = await _call<int>('openRead', {'uri': uri});
  try {
    while (true) {
      final bytes = await _call<Uint8List>('read', {
        'handle': handle,
        'max': 256 * 1024,
      });
      if (bytes.isEmpty) return;
      yield bytes;
    }
  } finally {
    await _call<void>('close', {'handle': handle});
  }
}

/// Reads `content://` URIs, and plain paths of files the app cached itself.
class AndroidSourceOpener implements SourceOpener {
  const AndroidSourceOpener();

  @override
  Future<SourceReader> open(String ref) async => ref.startsWith('content://')
      ? _AndroidReader(await _call<int>('openRead', {'uri': ref}))
      : await const LocalSourceOpener().open(ref);
}

class _AndroidReader implements SourceReader {
  _AndroidReader(this._handle);
  final int _handle;

  @override
  Future<Uint8List> read(int maxBytes) =>
      _call('read', {'handle': _handle, 'max': maxBytes});

  @override
  Future<void> close() => _call('close', {'handle': _handle});
}

/// Saves to Downloads/LanDrop, or to a folder the user selected.
class AndroidStorage implements ReceiveStorage {
  const AndroidStorage(this.tree);

  /// URI of the selected folder, or null for Downloads/LanDrop.
  final String? tree;

  @override
  Future<int?> freeSpace() => _call('freeSpace', {'tree': tree});

  @override
  Future<String> createPart(String relativePath) =>
      _call('createPart', {'tree': tree, 'path': relativePath});

  @override
  Future<PartFile> openPart(String ref) async =>
      _AndroidPart(ref, await _call<int>('openPart', {'uri': ref}));

  @override
  Future<String> finish(String ref, String relativePath, int modified) =>
      _call('finish', {'uri': ref, 'path': relativePath});

  @override
  Future<void> discard(String ref) => _call('discard', {'uri': ref});

  @override
  Future<void> createFolder(String relativePath) =>
      _call('createFolder', {'tree': tree, 'path': relativePath});

  /// Parts are created in place here, so there is nothing to remove.
  @override
  Future<void> cleanUp() async {}
}

class _AndroidPart implements PartFile {
  _AndroidPart(this._uri, this._handle);
  final String _uri;
  final int _handle;

  @override
  Future<int> length() => _call('length', {'handle': _handle});

  @override
  Stream<Uint8List> read() => _readAll(_uri);

  @override
  Future<void> append(Uint8List bytes) =>
      _call('append', {'handle': _handle, 'bytes': bytes});

  @override
  Future<void> close() => _call('close', {'handle': _handle});
}

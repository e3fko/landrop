import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import '../core/identity.dart';

typedef _DiskFreeNative = Int32 Function(
  Pointer<Utf16>,
  Pointer<Uint64>,
  Pointer<Uint64>,
  Pointer<Uint64>,
);
typedef _DiskFree = int Function(
  Pointer<Utf16>,
  Pointer<Uint64>,
  Pointer<Uint64>,
  Pointer<Uint64>,
);

final _diskFree = DynamicLibrary.open('kernel32.dll')
    .lookupFunction<_DiskFreeNative, _DiskFree>('GetDiskFreeSpaceExW');

/// Free bytes available to this user, or null when Windows cannot tell.
int? windowsFreeSpace(String path) => using((arena) {
  final available = arena<Uint64>();
  final ok = _diskFree(
    path.toNativeUtf16(allocator: arena),
    available,
    nullptr,
    nullptr,
  );
  return ok == 0 ? null : available.value;
});

const _runKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';

Future<void> setAutostart(bool enabled) async {
  final result = await Process.run(
    'reg',
    enabled
        ? [
            'add',
            _runKey,
            '/v',
            'LanDrop',
            '/t',
            'REG_SZ',
            '/d',
            '"${Platform.resolvedExecutable}" --hidden',
            '/f',
          ]
        : ['delete', _runKey, '/v', 'LanDrop', '/f'],
  );
  // Deleting a value that does not exist is fine.
  if (enabled && result.exitCode != 0) {
    throw ProcessException('reg', const [], '${result.stderr}');
  }
}

File get _sendToLink => File(
  p.join(
    Platform.environment['APPDATA']!,
    r'Microsoft\Windows\SendTo\LanDrop.lnk',
  ),
);

/// Adds or removes the Explorer "Send to" entry of the current user.
Future<void> setSendTo(bool enabled) async {
  final link = _sendToLink;
  if (!enabled) {
    if (await link.exists()) await link.delete();
    return;
  }
  // Paths travel in the environment, so no quoting can break the script.
  final result = await Process.run(
    'powershell',
    [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      r'$l=(New-Object -ComObject WScript.Shell).CreateShortcut($env:LANDROP_LINK);'
          r'$l.TargetPath=$env:LANDROP_EXE;$l.Save()',
    ],
    environment: {
      'LANDROP_LINK': link.path,
      'LANDROP_EXE': Platform.resolvedExecutable,
    },
  );
  if (result.exitCode != 0) {
    throw ProcessException('powershell', const [], '${result.stderr}');
  }
}

Future<void> openInWindows(String path) => Process.start('explorer.exe', [
  path,
], mode: ProcessStartMode.detached).then((_) {});

/// Opens the folder with the file selected.
Future<void> revealInWindows(String path) => Process.start('explorer.exe', [
  '/select,',
  p.normalize(path),
], mode: ProcessStartMode.detached).then((_) {});

/// Makes sure only one LanDrop runs. Later starts hand their files over.
class SingleInstance {
  SingleInstance._(this._lock, this._server);

  // Must be read somewhere (see [release]): the release compiler removes unused
  // fields, and a collected file would give up the lock.
  final RandomAccessFile _lock;
  final ServerSocket _server;

  /// Returns null when another instance took over the [paths].
  static Future<SingleInstance?> acquire(
    Directory dir,
    List<String> paths,
    void Function(List<String> paths) onActivated,
  ) async {
    await dir.create(recursive: true);
    final lock = await File(p.join(dir.path, 'instance.lock'))
        .open(mode: FileMode.append);
    final info = File(p.join(dir.path, 'instance.json'));
    try {
      await lock.lock(FileLock.exclusive);
    } on FileSystemException {
      await lock.close();
      await _handOver(info, paths);
      return null;
    }
    final token = toHex(randomBytes(16));
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((socket) => unawaited(_accept(socket, token, onActivated)));
    await info.writeAsString(jsonEncode({'port': server.port, 'token': token}));
    return SingleInstance._(lock, server);
  }

  static Future<void> _accept(
    Socket socket,
    String token,
    void Function(List<String>) onActivated,
  ) async {
    try {
      final text = await utf8.decoder
          .bind(socket)
          .join()
          .timeout(const Duration(seconds: 5));
      final json = jsonDecode(text) as Map;
      if (constantTimeEquals(json['token'] as String, token)) {
        onActivated((json['paths'] as List).cast<String>());
      }
    } catch (_) {
      // Some other program connected; it does not know the token.
    } finally {
      socket.destroy();
    }
  }

  static Future<void> _handOver(File info, List<String> paths) async {
    // Lets the running instance bring its window to the front.
    DynamicLibrary.open('user32.dll')
        .lookupFunction<Int32 Function(Uint32), int Function(int)>(
          'AllowSetForegroundWindow',
        )(0xFFFFFFFF);
    // The other instance may have started only a moment ago.
    for (var attempt = 0; attempt < 20; attempt++) {
      try {
        final json = jsonDecode(await info.readAsString()) as Map;
        final socket = await Socket.connect(
          InternetAddress.loopbackIPv4,
          json['port'] as int,
          timeout: const Duration(seconds: 2),
        );
        socket.write(jsonEncode({'token': json['token'], 'paths': paths}));
        await socket.flush();
        await socket.close();
        await socket.drain<void>().timeout(const Duration(seconds: 5));
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
  }

  Future<void> release() async {
    await _server.close();
    await _lock.close();
  }
}

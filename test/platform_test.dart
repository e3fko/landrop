import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:landrop/core/errors.dart';
import 'package:landrop/platform/windows.dart';
import 'package:landrop/ui/strings.dart';

void main() {
  test('Slovak plurals and sizes', () {
    const s = Strings(true);
    expect(s.files(1), '1 súbor');
    expect(s.files(3), '3 súbory');
    expect(s.files(5), '5 súborov');
    expect(s.files(0), '0 súborov');
    expect(s.size(999), '999 B');
    expect(s.size(1500), '1,5 kB');
    expect(s.size(5368709120), '5,4 GB');
    expect(const Strings(false).size(1500), '1.5 kB');
    expect(s.duration(const Duration(seconds: 75)), '1 min 15 s');
  });

  test('every error has its own message in both languages', () {
    for (final s in const [Strings(true), Strings(false)]) {
      final texts = ErrorCode.values.map(s.error).toSet();
      expect(texts.length, ErrorCode.values.length);
    }
  });

  test('Windows reports free space', () {
    expect(windowsFreeSpace(Directory.systemTemp.path), greaterThan(0));
    expect(windowsFreeSpace(r'Q:\missing\folder'), isNull);
  }, skip: !Platform.isWindows);

  test(
    'a second Windows instance hands its files over',
    () async {
      final dir = await Directory.systemTemp.createTemp('landrop_instance');
      final received = Completer<List<String>>();
      final first = await SingleInstance.acquire(dir, [], received.complete);
      expect(first, isNotNull);
      // File locks belong to a process, so the second start is a real one.
      final script = File('${dir.path}/second.dart')
        ..writeAsStringSync('''
import 'dart:io';
import 'package:landrop/platform/windows.dart';
Future<void> main(List<String> args) async {
  final instance = await SingleInstance.acquire(
    Directory(args[0]), args.sublist(1), (_) {});
  exit(instance == null ? 0 : 7);
}
''');
      // `flutter test` runs in flutter_tester, so dart is taken from the SDK.
      final dart =
          '${Platform.environment['FLUTTER_ROOT']}/bin/cache/dart-sdk/bin/dart.exe';
      final result = await Process.run(dart, [
        '--packages=${Directory.current.path}/.dart_tool/package_config.json',
        script.path,
        dir.path,
        r'C:\súbor a.txt',
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(await received.future, [r'C:\súbor a.txt']);
      await first!.release();
    },
    skip: !Platform.isWindows,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

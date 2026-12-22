import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:landrop/core/transfer.dart';

import 'helpers.dart';

/// Needs 9 GB of disk space and a few minutes, so it runs only on request:
/// `LANDROP_LARGE=1 flutter test test/large_file_test.dart`
void main() {
  test(
    'transfers a file over 4 GB without loading it into memory',
    () async {
      const size = 4 * 1024 * 1024 * 1024 + 12345;
      final a = await TestDevice.start('a');
      final b = await TestDevice.start('b');
      addTearDown(a.close);
      addTearDown(b.close);
      await pair(a, b);
      final file = await a.makeFile('large.bin', [1, 2, 3]);
      final handle = await file.open(mode: FileMode.append);
      final block = noise(1024 * 1024);
      for (var i = 0; i < 4096; i++) {
        block[i] = i % 256;
        await handle.writeFrom(block);
      }
      await handle.truncate(size);
      await handle.close();

      final before = ProcessInfo.currentRss;
      final watch = Stopwatch()..start();
      final t = await a.sendPaths(b, [file.path]);
      var peak = before;
      while (t.status.isRunning) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (ProcessInfo.currentRss > peak) peak = ProcessInfo.currentRss;
      }
      debugPrint(
        '${size ~/ watch.elapsedMilliseconds ~/ 1000} MB/s, '
        'memory +${(peak - before) >> 20} MB',
      );
      expect(t.status, TransferStatus.completed);
      expect(b.received()['large.bin']!.lengthSync(), size);
      expect(peak - before, lessThan(600 * 1024 * 1024));
    },
    skip: Platform.environment['LANDROP_LARGE'] != '1',
    timeout: const Timeout(Duration(minutes: 20)),
  );
}

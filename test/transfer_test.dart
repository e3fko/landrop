import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:landrop/core/errors.dart';
import 'package:landrop/core/files.dart';
import 'package:landrop/core/transfer.dart';

import 'helpers.dart';

/// Reads local files, but can slow down and counts opens.
class ControlledSource implements SourceOpener {
  ControlledSource({this.delay = Duration.zero});

  Duration delay;

  int opened = 0;

  @override
  Future<SourceReader> open(String ref) async {
    opened++;
    return _ControlledReader(this, await const LocalSourceOpener().open(ref));
  }
}

class _ControlledReader implements SourceReader {
  _ControlledReader(this.owner, this.inner);
  final ControlledSource owner;
  final SourceReader inner;

  @override
  Future<Uint8List> read(int maxBytes) async {
    if (owner.delay > Duration.zero) await Future<void>.delayed(owner.delay);
    return inner.read(maxBytes);
  }

  @override
  Future<void> close() => inner.close();
}

/// Damages data on its way to the disk, like a faulty drive would.
class CorruptingStorage extends LocalStorage {
  CorruptingStorage(super.root, this.badWrites);
  int badWrites;

  @override
  Future<PartFile> openPart(String ref) async =>
      _CorruptingPart(this, await super.openPart(ref));
}

class _CorruptingPart implements PartFile {
  _CorruptingPart(this.owner, this.inner);
  final CorruptingStorage owner;
  final PartFile inner;

  @override
  Future<void> append(Uint8List bytes) async {
    if (owner.badWrites > 0) {
      owner.badWrites--;
      bytes[0] ^= 0xff;
    }
    await inner.append(bytes);
  }

  @override
  Future<void> close() => inner.close();
  @override
  Future<int> length() => inner.length();
  @override
  Stream<Uint8List> read() => inner.read();
}

class FullDiskStorage extends LocalStorage {
  FullDiskStorage(super.root, {this.reportFree});
  final int? reportFree;

  @override
  Future<int?> freeSpace() async => reportFree;

  @override
  Future<PartFile> openPart(String ref) async =>
      _FullPart(await super.openPart(ref));
}

class _FullPart extends _CorruptingPart {
  _FullPart(PartFile inner)
    : super(CorruptingStorage(Directory('unused'), 0), inner);

  @override
  Future<void> append(Uint8List bytes) async => throw FileSystemException(
    'write failed',
    '',
    OSError('disk full', Platform.isWindows ? 112 : 28),
  );
}

void main() {
  late TestDevice a;
  late TestDevice b;

  Future<void> setUpPair({
    SourceOpener sources = const LocalSourceOpener(),
    ReceiveStorage Function(Directory)? storage,
    List<Duration> retryDelays = const [],
  }) async {
    a = await TestDevice.start('a', sources: sources, retryDelays: retryDelays);
    b = await TestDevice.start('b', storage: storage);
    addTearDown(a.close);
    addTearDown(b.close);
    await pair(a, b);
  }

  test('transfers files in both directions with matching hashes', () async {
    await setUpPair();
    final big = await a.makeFile('big.bin', noise(3 * 1024 * 1024 + 17));
    final empty = await a.makeFile('empty.txt', []);
    final there = await a.sendPaths(b, [big.path, empty.path]);
    expect(await settled(there), TransferStatus.completed);
    expect(shaOf(b.received()['big.bin']!), shaOf(big));
    expect(b.received()['empty.txt']!.lengthSync(), 0);
    expect(there.progress, 1);

    final reply = await b.makeFile('späť – 日本.txt', noise(5000, 2));
    final back = await b.sendPaths(a, [reply.path]);
    expect(await settled(back), TransferStatus.completed);
    expect(shaOf(a.received()['späť – 日本.txt']!), shaOf(reply));
    await settled(a.node.transfers.first);
    expect(a.node.history.records.length, 2);
    expect(b.received().keys.where((k) => k.contains('partial')), isEmpty);
  });

  test('keeps folder structure including empty folders', () async {
    await setUpPair();
    await a.makeFile('album/one.txt', [1]);
    await a.makeFile('album/deep/er/two.txt', [2, 2]);
    await Directory('${a.outbox.path}/album/nothing').create();
    final t = await a.sendPaths(b, ['${a.outbox.path}/album']);
    expect(await settled(t), TransferStatus.completed);
    expect(b.received().keys.toSet(), {
      'album/one.txt',
      'album/deep/er/two.txt',
    });
    expect(Directory('${b.inbox.path}/album/nothing').existsSync(), isTrue);
  });

  test('sends many small files', () async {
    await setUpPair();
    for (var i = 0; i < 900; i++) {
      await a.makeFile('many/$i.txt', [i % 256, i ~/ 256]);
    }
    final watch = Stopwatch()..start();
    final t = await a.sendPaths(b, ['${a.outbox.path}/many']);
    expect(await settled(t), TransferStatus.completed);
    printOnFailure('${watch.elapsedMilliseconds} ms');
    debugPrint('900 files: ${watch.elapsedMilliseconds} ms');
    expect(b.received().length, 900);
  });

  test('never overwrites and numbers duplicate names', () async {
    await setUpPair();
    final file = await a.makeFile('doc.txt', [1, 2, 3]);
    final other = await a.makeFile('other/doc.txt', [4, 5]);
    await b.inbox.create();
    File('${b.inbox.path}/doc.txt').writeAsStringSync('original');
    final t = await a.sendPaths(b, [file.path, other.path]);
    expect(await settled(t), TransferStatus.completed);
    final files = b.received();
    expect(files['doc.txt']!.readAsStringSync(), 'original');
    expect(files['doc (1).txt']!.readAsBytesSync(), [1, 2, 3]);
    expect(files['doc (2).txt']!.readAsBytesSync(), [4, 5]);
  });

  test('resumes an interrupted transfer without sending it again', () async {
    final source = ControlledSource(delay: const Duration(milliseconds: 15));
    await setUpPair(sources: source);
    final file = await a.makeFile('movie.bin', noise(12 * 1024 * 1024));
    final t = await a.sendPaths(b, [file.path]);
    await until(t, (t) => t.doneBytes > 4 * 1024 * 1024);
    final port = b.node.port;
    await b.node.stop();
    expect(await settled(t), TransferStatus.interrupted);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final part = b.received().values.single;
    final kept = part.lengthSync();
    expect(kept, greaterThan(1024 * 1024));
    expect(b.received().keys.single, contains(LocalStorage.partFolder));

    await b.node.start(preferredPort: port);
    b.acceptOffers = false; // An accepted transfer must not ask again.
    final resumed = a.node.resume(t);
    await until(resumed, (t) => t.status == TransferStatus.active);
    expect(b.node.transfers.first.entries.single.size, file.lengthSync());
    expect(await settled(resumed), TransferStatus.completed);
    expect(shaOf(b.received()['movie.bin']!), shaOf(file));
    expect(b.offers.length, 1);
  });

  test('reconnects automatically after a lost connection', () async {
    final source = ControlledSource(delay: const Duration(milliseconds: 15));
    await setUpPair(
      sources: source,
      retryDelays: const [Duration(milliseconds: 300), Duration(seconds: 1)],
    );
    final file = await a.makeFile('movie.bin', noise(6 * 1024 * 1024));
    final t = await a.sendPaths(b, [file.path]);
    await until(t, (t) => t.doneBytes > 2 * 1024 * 1024);
    final port = b.node.port;
    await b.node.stop();
    await b.node.start(preferredPort: port);
    expect(await settled(t), TransferStatus.completed);
    expect(shaOf(b.received()['movie.bin']!), shaOf(file));
  });

  test('detects a damaged partial file on resume', () async {
    final source = ControlledSource(delay: const Duration(milliseconds: 15));
    await setUpPair(sources: source);
    final file = await a.makeFile('data.bin', noise(6 * 1024 * 1024));
    final t = await a.sendPaths(b, [file.path]);
    await until(t, (t) => t.doneBytes > 3 * 1024 * 1024);
    final port = b.node.port;
    await b.node.stop();
    await settled(t);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final part = b.received().values.single;
    final handle = part.openSync(mode: FileMode.append);
    handle
      ..setPositionSync(10)
      ..writeByteSync(handle.lengthSync() % 7)
      ..setPositionSync(11)
      ..writeByteSync(0xAB)
      ..closeSync();
    await b.node.start(preferredPort: port);
    source.opened = 0;
    expect(await settled(a.node.resume(t)), TransferStatus.completed);
    expect(source.opened, 2, reason: 'the file is sent again from zero');
    expect(shaOf(b.received()['data.bin']!), shaOf(file));
  });

  test('repeats a file whose checksum does not match', () async {
    await setUpPair(storage: (dir) => CorruptingStorage(dir, 1));
    final file = await a.makeFile('x.bin', noise(700000));
    final t = await a.sendPaths(b, [file.path]);
    expect(await settled(t), TransferStatus.completed);
    expect(shaOf(b.received()['x.bin']!), shaOf(file));
  });

  test('fails and keeps nothing when the checksum never matches', () async {
    await setUpPair(storage: (dir) => CorruptingStorage(dir, 1000));
    final file = await a.makeFile('x.bin', noise(1000));
    final t = await a.sendPaths(b, [file.path]);
    expect(await settled(t), TransferStatus.failed);
    expect(t.error, ErrorCode.checksum);
    await settled(b.node.transfers.first);
    expect(b.received(), isEmpty);
  });

  test('declined transfer leaves no files', () async {
    await setUpPair();
    b.acceptOffers = false;
    final file = await a.makeFile('x.bin', [1]);
    final t = await a.sendPaths(b, [file.path]);
    expect(await settled(t), TransferStatus.declined);
    expect(t.error, ErrorCode.declined);
    // Whoever declined must not read that the other device did.
    expect(await settled(b.node.transfers.single), TransferStatus.declined);
    expect(b.node.transfers.single.error, isNull);
    expect(b.received(), isEmpty);
  });

  test('auto-accept skips the question only for that device', () async {
    await setUpPair();
    b.acceptOffers = false;
    final peer = b.peerOf(a)..autoAccept = true;
    await b.node.peers.save(peer);
    final file = await a.makeFile('x.bin', [1]);
    expect(
      await settled(await a.sendPaths(b, [file.path])),
      TransferStatus.completed,
    );
    expect(b.offers, isEmpty);
  });

  test('both sides can cancel and partial files are removed', () async {
    final source = ControlledSource(delay: const Duration(milliseconds: 15));
    await setUpPair(sources: source);
    final file = await a.makeFile('x.bin', noise(8 * 1024 * 1024));
    for (final bySender in [true, false]) {
      final t = await a.sendPaths(b, [file.path]);
      await until(t, (t) => t.doneBytes > 1024 * 1024);
      final incoming = b.node.transfers.first;
      await (bySender ? a.node.cancel(t) : b.node.cancel(incoming));
      expect(await settled(t), TransferStatus.cancelled);
      expect(await settled(incoming), TransferStatus.cancelled);
      expect(b.received(), isEmpty);
    }
  });

  test('sender can cancel while the receiver is still deciding', () async {
    await setUpPair();
    final asked = Completer<IncomingOffer>();
    b.node.onOffer = asked.complete;
    final file = await a.makeFile('x.bin', [1]);
    final t = await a.sendPaths(b, [file.path]);
    final offer = await asked.future;
    await a.node.cancel(t);
    await offer.closed.timeout(const Duration(seconds: 5));
    expect(await settled(t), TransferStatus.cancelled);
    expect(b.received(), isEmpty);
  });

  test('reports a full disk before and during a transfer', () async {
    for (final free in [10, null]) {
      await setUpPair(storage: (d) => FullDiskStorage(d, reportFree: free));
      final file = await a.makeFile('x.bin', noise(500000));
      final t = await a.sendPaths(b, [file.path]);
      expect(await settled(t), TransferStatus.failed);
      expect(t.error, ErrorCode.diskFull);
      await settled(b.node.transfers.first);
      expect(b.received(), isEmpty);
    }
  });

  test('reports a source file that disappeared', () async {
    await setUpPair();
    final file = await a.makeFile('x.bin', [1, 2]);
    final items = await collectLocal([file.path]);
    await file.delete();
    final t = a.node.send(a.peerOf(b), items);
    expect(await settled(t), TransferStatus.failed);
    expect(t.error, ErrorCode.sourceUnavailable);
  });
}

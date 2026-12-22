import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:landrop/core/files.dart';
import 'package:landrop/core/identity.dart';
import 'package:landrop/core/node.dart';
import 'package:landrop/core/stores.dart';
import 'package:landrop/core/transfer.dart';

/// A real LanDrop instance with its own identity, port and folders.
class TestDevice {
  TestDevice._(this.name, this.base, this.node);

  final String name;
  final Directory base;
  final LanDropNode node;
  final offers = <IncomingOffer>[];
  bool acceptOffers = true;
  bool codesMatch = true;
  final codes = <String>[];

  Directory get inbox => Directory('${base.path}/inbox');
  Directory get outbox => Directory('${base.path}/outbox');

  static Future<TestDevice> start(
    String name, {
    SourceOpener sources = const LocalSourceOpener(),
    ReceiveStorage Function(Directory inbox)? storage,
    List<Duration> retryDelays = const [],
  }) async {
    final base = await Directory.systemTemp.createTemp('landrop_$name');
    final inbox = Directory('${base.path}/inbox');
    final target = storage?.call(inbox) ?? LocalStorage(inbox);
    final node = LanDropNode(
      identity: await Identity.loadOrCreate(Directory('${base.path}/data')),
      dataDir: Directory('${base.path}/data'),
      platform: 'windows',
      deviceName: () => name,
      storage: () => target,
      sources: sources,
      retryDelays: retryDelays,
    );
    final device = TestDevice._(name, base, node);
    node
      ..onOffer = (offer) {
        device.offers.add(offer);
        offer.respond(device.acceptOffers);
      }
      ..onPairPrompt = (prompt) {
        device.codes.add(prompt.code);
        prompt.respond(device.codesMatch);
      };
    await node.start(preferredPort: 0);
    await device.outbox.create();
    return device;
  }

  Future<void> close() async {
    await node.stop();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    try {
      await base.delete(recursive: true);
    } on FileSystemException {
      // Windows can hold a handle a little longer; the temp folder is ours.
    }
  }

  Future<File> makeFile(String path, List<int> bytes) async {
    final file = File('${outbox.path}/$path');
    await file.create(recursive: true);
    return file.writeAsBytes(bytes);
  }

  Peer peerOf(TestDevice other) => node.peers[other.node.identity.fingerprint]!;

  Future<Transfer> sendPaths(TestDevice to, List<String> paths) async =>
      node.send(peerOf(to), await collectLocal(paths));

  Map<String, File> received() => {
    for (final f
        in inbox.existsSync()
            ? inbox.listSync(recursive: true).whereType<File>()
            : const <File>[])
      f.path.substring(inbox.path.length + 1).replaceAll('\\', '/'): f,
  };
}

Future<void> pair(TestDevice a, TestDevice b) =>
    a.node.pairWithInvite(b.node.inviteFor(['127.0.0.1']));

/// Waits until [transfer] stops running.
Future<TransferStatus> settled(Transfer transfer) =>
    until(transfer, (t) => !t.status.isRunning).then((_) => transfer.status);

Future<void> until(Transfer transfer, bool Function(Transfer) test) async {
  final done = Completer<void>();
  void check() {
    if (!done.isCompleted && test(transfer)) done.complete();
  }

  transfer.addListener(check);
  check();
  await done.future.timeout(const Duration(seconds: 40));
  transfer.removeListener(check);
}

Uint8List noise(int length, [int seed = 1]) {
  final random = Random(seed);
  return Uint8List.fromList(
    List.generate(length, (_) => random.nextInt(256), growable: false),
  );
}

String sha(List<int> bytes) => sha256.convert(bytes).toString();
String shaOf(File file) => sha(file.readAsBytesSync());

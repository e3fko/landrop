import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:landrop/core/channel.dart';
import 'package:landrop/core/errors.dart';
import 'package:landrop/core/files.dart';
import 'package:landrop/core/identity.dart';
import 'package:landrop/core/network.dart';
import 'package:landrop/core/stores.dart';
import 'package:landrop/core/transfer.dart';

import 'helpers.dart';

Matcher throwsCode(ErrorCode code) =>
    throwsA(isA<LanDropException>().having((e) => e.code, 'code', code));

void main() {
  late TestDevice a;
  late TestDevice b;

  setUp(() async {
    a = await TestDevice.start('a');
    b = await TestDevice.start('b');
  });
  tearDown(() async {
    await a.close();
    await b.close();
  });

  Endpoint at(TestDevice d) => (host: '127.0.0.1', port: d.node.port);

  /// Connects like a hostile client that controls every message.
  Future<PeerChannel> rawConnect(
    Identity identity,
    TestDevice to,
    Map<String, dynamic> intent, {
    String? signedServer,
  }) async {
    final (channel, serverFp, _) = await connectPeer([at(to)]);
    final hello = await channel.nextJson('hello');
    await channel.send({
      't': 'auth',
      'v': 1,
      'cert': base64Encode(identity.certificateDer),
      'sig': identity.sign(
        authMessage(
          hello.json['nonce'] as String,
          signedServer ?? serverFp,
          identity.fingerprint,
        ),
      ),
      'name': 'evil',
      'platform': 'windows',
      'port': 1,
      ...intent,
    });
    return channel;
  }

  Future<ErrorCode> offerPath(String path) async {
    final channel = await rawConnect(a.node.identity, b, {
      'intent': 'transfer',
    });
    try {
      await channel.nextJson('ok');
      await channel.send({'t': 'offer', 'id': 'a' * 32, 'count': 1, 'size': 1});
      await channel.send({
        't': 'files',
        'e': [
          {'p': path, 's': 1, 'm': 0},
        ],
      });
      await channel.send({'t': 'offer_end'});
      await channel.nextJson();
      fail('the offer was accepted: $path');
    } on LanDropException catch (e) {
      return e.code;
    } finally {
      channel.destroy();
    }
  }

  test('an unpaired device cannot send', () async {
    final file = await a.makeFile('x.txt', [1]);
    final stranger = Peer(
      fingerprint: b.node.identity.fingerprint,
      name: 'b',
      platform: 'windows',
      address: '127.0.0.1',
      port: b.node.port,
    );
    await a.node.peers.save(stranger);
    final t = a.node.send(stranger, await collectLocal([file.path]));
    expect(await settled(t), TransferStatus.failed);
    expect(t.error, ErrorCode.notPaired);
    expect(b.offers, isEmpty);
    expect(b.received(), isEmpty);
  });

  test('removing a paired device blocks it again', () async {
    await pair(a, b);
    await b.node.unpair(a.node.identity.fingerprint);
    final file = await a.makeFile('x.txt', [1]);
    final t = await a.sendPaths(b, [file.path]);
    expect(await settled(t), TransferStatus.failed);
    expect(t.error, ErrorCode.notPaired);
  });

  test('path traversal and absolute paths are rejected', () async {
    await pair(a, b);
    for (final path in [
      '../evil.txt',
      'a/../../evil.txt',
      r'..\evil.txt',
      r'a\..\..\evil.txt',
      '/etc/passwd',
      r'\\server\share\x',
      r'C:\Windows\evil.txt',
      'C:/evil.txt',
      'a/.. /evil.txt',
      '',
    ]) {
      expect(await offerPath(path), ErrorCode.protocol, reason: path);
    }
    expect(b.offers, isEmpty);
    expect(b.received(), isEmpty);
  });

  test('a stolen fingerprint is useless without the private key', () async {
    await pair(a, b);
    final forged = Identity.generate();
    final (channel, serverFp, _) = await connectPeer([at(b)]);
    addTearDown(channel.destroy);
    final hello = await channel.nextJson('hello');
    await channel.send({
      't': 'auth',
      'v': 1,
      'cert': base64Encode(a.node.identity.certificateDer),
      'sig': forged.sign(
        authMessage(
          hello.json['nonce'] as String,
          serverFp,
          a.node.identity.fingerprint,
        ),
      ),
      'name': 'a',
      'platform': 'windows',
      'port': 1,
      'intent': 'transfer',
    });
    await expectLater(
      channel.nextJson('ok'),
      throwsCode(ErrorCode.wrongDevice),
    );
  });

  test('a signature made for another server is rejected', () async {
    await pair(a, b);
    final channel = await rawConnect(a.node.identity, b, {
      'intent': 'transfer',
    }, signedServer: 'f' * 64);
    addTearDown(channel.destroy);
    await expectLater(
      channel.nextJson('ok'),
      throwsCode(ErrorCode.wrongDevice),
    );
  });

  test('the client refuses a server with another certificate', () async {
    await pair(a, b);
    final impostor = await TestDevice.start('c');
    addTearDown(impostor.close);
    a.peerOf(b).port = impostor.node.port;
    final file = await a.makeFile('x.txt', [1]);
    final t = await a.sendPaths(b, [file.path]);
    expect(await settled(t), TransferStatus.failed);
    expect(t.error, ErrorCode.wrongDevice);
  });

  test('a QR invite works once and expires when replaced', () async {
    final invite = b.node.inviteFor(['127.0.0.1']);
    final parsed = PairingInvite.tryParse(invite.encode())!;
    expect(parsed.fingerprint, b.node.identity.fingerprint);
    await a.node.pairWithInvite(parsed);
    expect(a.peerOf(b).name, 'b');
    expect(b.peerOf(a).name, 'a');

    final c = await TestDevice.start('c');
    addTearDown(c.close);
    await expectLater(
      c.node.pairWithInvite(parsed),
      throwsCode(ErrorCode.pairingExpired),
    );
    expect(c.node.peers.all, isEmpty);
  });

  test('pairing by code shows the same code on both devices', () async {
    await a.node.pairWithCode([at(b)]);
    expect(a.codes.single, matches(r'^\d{6}$'));
    expect(a.codes, b.codes);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(b.peerOf(a).name, 'a');
  });

  test('nobody is paired when one side rejects the code', () async {
    b.codesMatch = false;
    await expectLater(
      a.node.pairWithCode([at(b)]),
      throwsCode(ErrorCode.pairingRejected),
    );
    expect(a.node.peers.all, isEmpty);
    expect(b.node.peers.all, isEmpty);
  });

  test('a device cannot pair with itself', () async {
    await expectLater(
      a.node.pairWithCode([at(a)]),
      throwsCode(ErrorCode.wrongDevice),
    );
  });

  test('identity and paired devices survive a restart', () async {
    await pair(a, b);
    final dir = Directory('${a.base.path}/data');
    final again = await Identity.loadOrCreate(dir);
    expect(again.fingerprint, a.node.identity.fingerprint);
    expect(PeerStore(dir)[b.node.identity.fingerprint]!.name, 'b');
  });

  test('a closed port is reported', () async {
    final port = b.node.port;
    await b.node.stop();
    await expectLater(
      connectPeer([(host: '127.0.0.1', port: port)]),
      throwsCode(ErrorCode.portBlocked),
    );
  });
}

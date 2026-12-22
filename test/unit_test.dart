import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:landrop/core/discovery.dart';
import 'package:landrop/core/errors.dart';
import 'package:landrop/core/names.dart';
import 'package:landrop/core/network.dart';

void main() {
  test('invalid names are repaired', () {
    expect(safeName('a<b>:c?.txt'), 'a_b__c_.txt');
    expect(safeName('CON'), '_CON');
    expect(safeName('com1.txt'), '_com1.txt');
    expect(safeName('console.txt'), 'console.txt');
    expect(safeName('name. . '), 'name');
    expect(safeName('...'), '_');
    expect(safeName('photo\u202Egpj.exe'), 'photo_gpj.exe');
    expect(safeName('.pending-1-x'), '_.pending-1-x');
    expect(safeName('line\nbreak'), 'line_break');
    expect(safeName('žltý kôň.txt'), 'žltý kôň.txt');
  });

  test('long names keep their extension', () {
    final name = safeName('${'ž' * 300}.jpeg');
    expect(utf8.encode(name).length, lessThanOrEqualTo(200));
    expect(name, endsWith('.jpeg'));
    expect(safeName(name), name);
  });

  test('relative paths are normalised', () {
    expect(safeRelativePath(r'a\b/./c.txt'), 'a/b/c.txt');
    expect(() => safeRelativePath('./'), throwsA(isA<LanDropException>()));
    expect(
      () => safeRelativePath(List.filled(100, 'a').join('/')),
      throwsA(isA<LanDropException>()),
    );
  });

  test('numbers go before the extension', () {
    expect(numberedName('a.txt', 0), 'a.txt');
    expect(numberedName('a.txt', 2), 'a (2).txt');
    expect(numberedName('README', 1), 'README (1)');
    expect(numberedName('.bashrc', 1), '.bashrc (1)');
  });

  test('endpoints are parsed strictly', () {
    expect(parseEndpoint(' 192.168.1.5 '), (
      host: '192.168.1.5',
      port: defaultPort,
    ));
    expect(parseEndpoint('10.0.2.2:5000'), (host: '10.0.2.2', port: 5000));
    expect(parseEndpoint('10,0,2,2')?.host, '10.0.2.2');
    for (final bad in [
      '',
      'host',
      '1.2.3',
      '1.2.3.999',
      '1.2.3.4:0',
      '1.2.3.4:70000',
    ]) {
      expect(parseEndpoint(bad), isNull, reason: bad);
    }
  });

  test('foreign or damaged QR codes are ignored', () {
    for (final bad in [
      'https://example.com',
      'landrop://pair',
      'landrop://pair?v=1&a=x&p=1&f=${'a' * 64}&t=t',
      'landrop://pair?v=1&a=1.2.3.4&p=1&f=zz&t=t',
      'landrop://pair?v=2&a=1.2.3.4&p=1&f=${'a' * 64}&t=t',
      '%%%',
    ]) {
      expect(PairingInvite.tryParse(bad), isNull, reason: bad);
    }
  });

  test('connection failures are explained', () {
    ErrorCode explain(
      String target, {
      List<String> local = const ['192.168.1.2'],
      int? code,
      bool seen = false,
    }) => classifyConnectFailure(
      local: local,
      target: target,
      error: SocketException(
        'x',
        osError: code == null ? null : OSError('', code),
      ),
      recentlySeen: seen,
    );

    expect(explain('192.168.1.9', local: []), ErrorCode.noNetwork);
    expect(explain('192.168.7.9'), ErrorCode.differentNetwork);
    expect(explain('192.168.1.9'), ErrorCode.unreachable);
    expect(explain('192.168.1.9', seen: true), ErrorCode.portBlocked);
    expect(explain('192.168.1.9', code: 111), ErrorCode.portBlocked);
    expect(explain('192.168.1.9', code: 10061), ErrorCode.portBlocked);
  });

  test('two devices discover each other over UDP', () async {
    if ((await localAddresses()).isEmpty) {
      markTestSkipped('this machine has no network');
      return;
    }
    Discovery make(String id, int port) => Discovery(
      fingerprint: id * 64,
      platform: 'windows',
      name: () => 'device $id',
      port: () => port,
      interval: const Duration(milliseconds: 300),
      udpPort: 47999,
    );
    final a = make('a', 1111);
    final b = make('b', 2222);
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    await a.start();
    await b.start();
    for (var i = 0; i < 50 && (a.devices.isEmpty || b.devices.isEmpty); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(a.devices.single.name, 'device b');
    expect(a.devices.single.endpoints.first.port, 2222);
    expect(b.devices.single.name, 'device a');

    b.stop();
    await Future<void>.delayed(const Duration(milliseconds: 1800));
    expect(a.devices, isEmpty, reason: 'silent devices disappear');
  });
}

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';

import 'channel.dart';
import 'discovery.dart';
import 'errors.dart';
import 'files.dart';
import 'hasher.dart';
import 'identity.dart';
import 'names.dart';
import 'network.dart';
import 'stores.dart';
import 'transfer.dart';

const protocolVersion = 1;
const _chunkSize = 256 * 1024;
const _pageSize = 400;
const _maxEntries = 200000;
const _maxConnections = 32;
const _answerTimeout = Duration(minutes: 3);
const _inviteLifetime = Duration(minutes: 5);

/// One LanDrop device: accepts connections and opens its own. There is no
/// separate server or client role.
class LanDropNode extends ChangeNotifier {
  LanDropNode({
    required this.identity,
    required this.dataDir,
    required this.platform,
    required this.deviceName,
    required this.storage,
    this.sources = const LocalSourceOpener(),
    this.onOffer,
    this.onPairPrompt,
    this.onPaired,
    this.retryDelays = const [
      Duration(seconds: 1),
      Duration(seconds: 3),
      Duration(seconds: 6),
      Duration(seconds: 12),
    ],
    int discoveryUdpPort = discoveryPort,
  }) : peers = PeerStore(dataDir),
       history = HistoryStore(dataDir),
       _outgoing = OutgoingStore(dataDir) {
    discovery = Discovery(
      fingerprint: identity.fingerprint,
      platform: platform,
      name: deviceName,
      port: () => port,
      udpPort: discoveryUdpPort,
    );
  }

  final Identity identity;
  final Directory dataDir;
  final String platform;
  final String Function() deviceName;
  final ReceiveStorage Function() storage;
  final SourceOpener sources;
  final List<Duration> retryDelays;

  void Function(IncomingOffer offer)? onOffer;
  void Function(PairPrompt prompt)? onPairPrompt;
  void Function(Peer peer)? onPaired;

  final PeerStore peers;
  final HistoryStore history;
  final OutgoingStore _outgoing;
  late final Discovery discovery;

  final transfers = <Transfer>[];
  final _items = <String, List<SourceItem>>{};
  final _incoming = <String, _IncomingSession>{};
  final _connections = <PeerChannel>{};
  final _rejectedPairing = <String, DateTime>{};
  SecureServerSocket? _server;
  String? _inviteToken;
  DateTime _inviteExpires = DateTime.now();
  bool _pairing = false;

  int get port => _server?.port ?? 0;

  Future<void> start({int preferredPort = defaultPort}) async {
    final context = identity.serverContext();
    try {
      _server = await SecureServerSocket.bind(
        InternetAddress.anyIPv4,
        preferredPort,
        context,
      );
    } on SocketException {
      // The usual port is taken. Discovery and QR codes carry the real one.
      _server = await SecureServerSocket.bind(
        InternetAddress.anyIPv4,
        0,
        context,
      );
    }
    _server!.listen(
      (socket) => unawaited(_serve(socket)),
      onError: (_) {}, // A failed handshake concerns only that connection.
    );
    for (final (id, fp, name, items) in await _outgoing.loadAll()) {
      _items[id] = items;
      transfers.add(
        Transfer(
          id: id,
          outgoing: true,
          peer: fp,
          peerName: name,
          entries: [for (final i in items) i.entry],
          status: TransferStatus.interrupted,
        ),
      );
    }
    unawaited(IncomingJournal.cleanUp(dataDir, storage()).catchError((_) {}));
    notifyListeners();
  }

  Future<void> stop() async {
    discovery.stop();
    await _server?.close();
    _server = null;
    for (final channel in _connections.toList()) {
      channel.destroy();
    }
  }

  // ---------------------------------------------------------------- pairing

  /// Creates a QR invite. Only the latest one is valid, once.
  Future<PairingInvite?> createInvite() async {
    final hosts = (await localAddresses()).map((a) => a.address).toList();
    if (hosts.isEmpty) return null;
    return inviteFor(hosts);
  }

  @visibleForTesting
  PairingInvite inviteFor(List<String> hosts) {
    _inviteToken = toHex(randomBytes(16));
    _inviteExpires = DateTime.now().add(_inviteLifetime);
    return PairingInvite(
      hosts: hosts,
      port: port,
      fingerprint: identity.fingerprint,
      token: _inviteToken!,
      name: deviceName(),
    );
  }

  void cancelInvite() => _inviteToken = null;

  Future<Peer> pairWithInvite(PairingInvite invite) async {
    final (channel, _, endpoint) = await connectPeer([
      for (final host in invite.hosts) (host: host, port: invite.port),
    ], fingerprint: invite.fingerprint);
    return _guard(channel, () async {
      await _authenticate(channel, invite.fingerprint, {
        'intent': 'pair_qr',
        'token': invite.token,
      });
      final reply = await channel.nextJson('paired');
      return _savePeer(
        invite.fingerprint,
        reply.json,
        endpoint.host,
        endpoint.port,
      );
    });
  }

  /// Pairs by comparing a code. [fingerprint] is only a hint from discovery.
  Future<Peer> pairWithCode(
    List<Endpoint> endpoints, {
    String? fingerprint,
  }) async {
    final (channel, serverFp, endpoint) = await connectPeer(
      endpoints,
      fingerprint: fingerprint,
      recentlySeen: discovery.heardFrom,
    );
    if (serverFp == identity.fingerprint) {
      channel.destroy();
      throw const LanDropException(ErrorCode.wrongDevice, 'this device');
    }
    return _guard(channel, () async {
      await _authenticate(channel, serverFp, {'intent': 'pair_code'});
      final nonce = toHex(randomBytes(16));
      await channel.send({'t': 'pair_commit', 'c': _commitment(nonce)});
      final reply = await channel.nextJson('pair_nonce');
      final serverNonce = reply.json.field<String>('n');
      await channel.send({'t': 'pair_reveal', 'n': nonce});
      await _confirmCode(
        channel,
        pairingCode(identity.fingerprint, serverFp, nonce, serverNonce),
        reply.json,
      );
      final peer = await _savePeer(
        serverFp,
        reply.json,
        endpoint.host,
        endpoint.port,
      );
      await channel.closeWith({'t': 'bye'});
      return peer;
    });
  }

  static String _commitment(String nonce) =>
      crypto.sha256.convert(utf8.encode('LanDrop-commit|$nonce')).toString();

  /// The client commits to its nonce before it sees the server's, so nobody in
  /// the middle can search for nonces that give both sides the same code.
  @visibleForTesting
  static String pairingCode(
    String clientFp,
    String serverFp,
    String clientNonce,
    String serverNonce,
  ) {
    final digest = crypto.sha256
        .convert(
          utf8.encode(
            'LanDrop-code|$clientFp|$serverFp|$clientNonce|$serverNonce',
          ),
        )
        .bytes;
    var value = 0;
    for (final byte in digest.take(6)) {
      value = value * 256 + byte;
    }
    return (value % 1000000).toString().padLeft(6, '0');
  }

  Future<void> _confirmCode(
    PeerChannel channel,
    String code,
    Map<String, dynamic> peer,
  ) async {
    final ask = onPairPrompt;
    if (ask == null) throw const LanDropException(ErrorCode.pairingRejected);
    final prompt = PairPrompt(
      code: code,
      name: safeDeviceName(peer['name']),
      platform: peer['platform'] == 'windows' ? 'windows' : 'android',
    );
    try {
      ask(prompt);
      final mine = prompt.answer.then((ok) async {
        await channel.send({'t': 'pair_confirm', 'ok': ok});
        if (!ok) throw const LanDropException(ErrorCode.pairingRejected);
      });
      final theirs = channel.nextJson('pair_confirm').then((frame) {
        if (frame.json['ok'] != true) {
          throw const LanDropException(ErrorCode.pairingRejected);
        }
      });
      await Future.wait([mine, theirs], eagerError: true).timeout(
        _answerTimeout,
        onTimeout: () => throw const LanDropException(ErrorCode.pairingExpired),
      );
    } finally {
      prompt.close();
    }
  }

  Future<Peer> _savePeer(
    String fingerprint,
    Map<String, dynamic> info,
    String host,
    int port,
  ) async {
    final peer = Peer(
      fingerprint: fingerprint,
      name: safeDeviceName(info['name']),
      platform: info['platform'] == 'windows' ? 'windows' : 'android',
      autoAccept: peers[fingerprint]?.autoAccept ?? false,
      address: host,
      port: port,
    );
    await peers.save(peer);
    onPaired?.call(peer);
    return peer;
  }

  Future<void> unpair(String fingerprint) => peers.remove(fingerprint);

  // ------------------------------------------------------------- handshake

  Map<String, dynamic> get _self => {
    'name': deviceName(),
    'platform': platform,
    'port': port,
  };

  Future<void> _authenticate(
    PeerChannel channel,
    String serverFp,
    Map<String, dynamic> intent,
  ) async {
    final hello = await channel.nextJson('hello');
    if (hello.json['v'] != protocolVersion) {
      throw const LanDropException(ErrorCode.versionMismatch);
    }
    final message = authMessage(
      hello.json.field('nonce'),
      serverFp,
      identity.fingerprint,
    );
    await channel.send({
      't': 'auth',
      'v': protocolVersion,
      'cert': base64Encode(identity.certificateDer),
      'sig': identity.sign(message),
      ..._self,
      ...intent,
    });
    await channel.nextJson('ok');
  }

  /// Runs a client exchange and always releases the connection.
  Future<T> _guard<T>(PeerChannel channel, Future<T> Function() body) async {
    _connections.add(channel);
    try {
      return await body();
    } on LanDropException catch (e) {
      if (e.detail != 'remote' && e.code != ErrorCode.connectionLost) {
        await channel.closeWith({'t': 'error', 'code': e.code.name});
      }
      rethrow;
    } finally {
      _connections.remove(channel);
      channel.destroy();
    }
  }

  Future<void> _serve(SecureSocket socket) async {
    if (_connections.length >= _maxConnections) {
      socket.destroy();
      return;
    }
    final PeerChannel channel;
    final String remote;
    try {
      remote = socket.remoteAddress.address;
      channel = PeerChannel(socket);
    } on SocketException {
      socket.destroy();
      return;
    }
    _connections.add(channel);
    try {
      await _handle(channel, remote);
    } on LanDropException catch (e) {
      if (e.code == ErrorCode.cancelled) {
        if (e.detail != 'remote') await channel.closeWith({'t': 'cancel'});
      } else if (e.detail != 'remote' && e.code != ErrorCode.connectionLost) {
        await channel.closeWith({'t': 'error', 'code': e.code.name});
      }
    } catch (e) {
      await channel.closeWith({'t': 'error', 'code': ErrorCode.protocol.name});
    } finally {
      _connections.remove(channel);
      channel.destroy();
    }
  }

  Future<void> _handle(PeerChannel channel, String remote) async {
    final nonce = toHex(randomBytes(32));
    await channel.send({'t': 'hello', 'v': protocolVersion, 'nonce': nonce});
    final auth = await channel
        .nextJson('auth')
        .timeout(
          const Duration(seconds: 10),
          onTimeout: () => throw const LanDropException(ErrorCode.protocol),
        );
    final json = auth.json;
    if (json['v'] != protocolVersion) {
      throw const LanDropException(ErrorCode.versionMismatch);
    }
    final Uint8List certificate;
    try {
      certificate = base64Decode(json.field<String>('cert'));
    } on FormatException {
      throw const LanDropException(ErrorCode.protocol, 'bad certificate');
    }
    final fp = fingerprintOf(certificate);
    final valid = Identity.verify(
      certificate,
      authMessage(nonce, identity.fingerprint, fp),
      json['sig'],
    );
    if (!valid || fp == identity.fingerprint) {
      throw const LanDropException(ErrorCode.wrongDevice);
    }
    final clientPort = json.field<int>('port');

    switch (json['intent']) {
      case 'pair_qr':
        final token = _inviteToken;
        if (token == null ||
            DateTime.now().isAfter(_inviteExpires) ||
            !constantTimeEquals(token, json.field('token'))) {
          throw const LanDropException(ErrorCode.pairingExpired);
        }
        _inviteToken = null;
        await _savePeer(fp, json, remote, clientPort);
        await channel.send({'t': 'ok'});
        await channel.closeWith({'t': 'paired', ..._self});
      case 'pair_code':
        await _servePairCode(channel, fp, json, remote, clientPort);
      case 'transfer':
        final peer = peers[fp];
        if (peer == null) throw const LanDropException(ErrorCode.notPaired);
        await channel.send({'t': 'ok'});
        peer
          ..name = safeDeviceName(json['name'])
          ..address = remote
          ..port = clientPort;
        await peers.save(peer);
        await _receiveTransfer(channel, peer);
      default:
        throw const LanDropException(ErrorCode.protocol, 'unknown intent');
    }
  }

  Future<void> _servePairCode(
    PeerChannel channel,
    String fp,
    Map<String, dynamic> info,
    String remote,
    int clientPort,
  ) async {
    final rejected = _rejectedPairing[fp];
    if (_pairing ||
        (rejected != null &&
            DateTime.now().difference(rejected) <
                const Duration(seconds: 15))) {
      throw const LanDropException(ErrorCode.busy);
    }
    _pairing = true;
    try {
      await channel.send({'t': 'ok'});
      final commit = await channel.nextJson('pair_commit');
      final nonce = toHex(randomBytes(16));
      await channel.send({'t': 'pair_nonce', 'n': nonce, ..._self});
      final reveal = await channel.nextJson('pair_reveal');
      final clientNonce = reveal.json.field<String>('n');
      if (commit.json['c'] != _commitment(clientNonce)) {
        throw const LanDropException(ErrorCode.wrongDevice);
      }
      await _confirmCode(
        channel,
        pairingCode(fp, identity.fingerprint, clientNonce, nonce),
        info,
      );
      await _savePeer(fp, info, remote, clientPort);
      await channel.closeWith({'t': 'bye'});
    } on LanDropException catch (e) {
      if (e.code == ErrorCode.pairingRejected) {
        _rejectedPairing[fp] = DateTime.now();
      }
      rethrow;
    } finally {
      _pairing = false;
    }
  }

  // --------------------------------------------------------------- sending

  /// Starts sending. The returned object reports progress and the result.
  Transfer send(Peer peer, List<SourceItem> items) {
    final id = toHex(randomBytes(16));
    final transfer = Transfer(
      id: id,
      outgoing: true,
      peer: peer.fingerprint,
      peerName: peer.name,
      entries: [for (final i in items) i.entry],
    );
    _items[id] = items;
    transfers.insert(0, transfer);
    notifyListeners();
    unawaited(_outgoing.save(id, peer, items).catchError((_) {}));
    unawaited(_runSend(transfer));
    return transfer;
  }

  /// Continues an interrupted outgoing transfer.
  Transfer resume(Transfer old) {
    final transfer = Transfer(
      id: old.id,
      outgoing: true,
      peer: old.peer,
      peerName: old.peerName,
      entries: old.entries,
    )..doneBytes = old.doneBytes;
    final index = transfers.indexOf(old);
    if (index < 0) {
      transfers.insert(0, transfer);
    } else {
      transfers[index] = transfer;
    }
    notifyListeners();
    unawaited(_runSend(transfer));
    return transfer;
  }

  Future<void> _runSend(Transfer transfer) async {
    var attempt = 0;
    while (true) {
      final progressBefore = transfer.doneBytes;
      var accepted = false;
      LanDropException failure;
      try {
        await _sendOnce(transfer, () => accepted = true);
        await _finish(transfer, TransferStatus.completed);
        return;
      } on LanDropException catch (e) {
        failure = e;
      } catch (e) {
        failure = storageError(e);
      }
      if (transfer.isCancelled || failure.code == ErrorCode.cancelled) {
        await _finish(transfer, TransferStatus.cancelled);
        return;
      }
      if (failure.code == ErrorCode.declined) {
        await _finish(transfer, TransferStatus.declined, ErrorCode.declined);
        return;
      }
      const network = {
        ErrorCode.connectionLost,
        ErrorCode.unreachable,
        ErrorCode.portBlocked,
        ErrorCode.differentNetwork,
        ErrorCode.noNetwork,
      };
      if (!network.contains(failure.code)) {
        await _finish(transfer, TransferStatus.failed, failure.code);
        return;
      }
      if (transfer.doneBytes > progressBefore) attempt = 0;
      // A first connection that never worked is reported right away.
      final worthRetrying = accepted || attempt > 0;
      if (!worthRetrying || attempt >= retryDelays.length) {
        transfer.setStatus(TransferStatus.interrupted, failure.code);
        notifyListeners();
        return;
      }
      transfer.setStatus(TransferStatus.retrying, failure.code);
      await Future.any([
        Future<void>.delayed(retryDelays[attempt++]),
        transfer.cancelled,
      ]);
      if (transfer.isCancelled) {
        await _finish(transfer, TransferStatus.cancelled);
        return;
      }
    }
  }

  List<Endpoint> _endpointsOf(Peer peer) => {
    ...?discovery[peer.fingerprint]?.endpoints,
    if (peer.address != null && peer.port > 0)
      (host: peer.address!, port: peer.port),
  }.toList();

  Future<void> _sendOnce(Transfer transfer, void Function() onAccepted) async {
    final peer = peers[transfer.peer];
    if (peer == null) throw const LanDropException(ErrorCode.notPaired);
    transfer.setStatus(TransferStatus.connecting);
    final (channel, _, endpoint) = await connectPeer(
      _endpointsOf(peer),
      fingerprint: peer.fingerprint,
      recentlySeen: discovery.heardFrom,
    );
    if (peer.address != endpoint.host || peer.port != endpoint.port) {
      peer
        ..address = endpoint.host
        ..port = endpoint.port;
      unawaited(peers.save(peer).catchError((_) {}));
    }
    final running = _guard(
      channel,
      () => _sendOver(channel, transfer, onAccepted),
    );
    // Cancelling must work even while waiting for an answer.
    unawaited(
      Future.any([transfer.cancelled, running.then((_) {}, onError: (_) {})])
          .then((_) async {
            if (transfer.isCancelled) await channel.closeWith({'t': 'cancel'});
          }),
    );
    await running;
  }

  Future<void> _sendOver(
    PeerChannel channel,
    Transfer transfer,
    void Function() onAccepted,
  ) async {
    await _authenticate(channel, transfer.peer, {'intent': 'transfer'});
    final items = _items[transfer.id]!;
    await channel.send({
      't': 'offer',
      'id': transfer.id,
      'count': items.length,
      'size': transfer.totalBytes,
    });
    for (var i = 0; i < items.length; i += _pageSize) {
      await channel.send({
        't': 'files',
        'e': [
          for (final item in items.skip(i).take(_pageSize)) item.entry.toJson(),
        ],
      });
    }
    await channel.send({'t': 'offer_end'});
    transfer.setStatus(TransferStatus.waiting);

    final offsets = <int, int>{};
    while (true) {
      final reply = await channel.nextJson();
      if (reply.type == 'decline') {
        throw const LanDropException(ErrorCode.declined);
      }
      if (reply.type == 'accept') break;
      if (reply.type != 'resume') {
        throw const LanDropException(ErrorCode.protocol);
      }
      for (final pair in reply.json.field<List>('o')) {
        offsets[(pair as List)[0] as int] = pair[1] as int;
      }
    }
    onAccepted();
    transfer.setStatus(TransferStatus.active);

    final queue = Queue<int>();
    final unconfirmed = <int>{};
    final retries = <int, int>{};
    transfer
      ..doneFiles = 0
      ..locations.clear();
    var done = 0;
    for (var i = 0; i < items.length; i++) {
      if (items[i].entry.isDir) continue;
      if (offsets[i] == -1) {
        done += items[i].entry.size;
        transfer.doneFiles++;
        transfer.locations[i] = items[i].ref;
      } else {
        queue.add(i);
      }
    }
    transfer.setProgress(done);

    var wake = Completer<void>();
    var finished = false;
    Object? readError;
    void notify() {
      if (!wake.isCompleted) wake.complete();
    }

    // Confirmations arrive while later files are already being sent.
    final reader = () async {
      try {
        while (!finished) {
          final reply = await channel.nextJson();
          final type = reply.type;
          if (type == 'done') {
            finished = true;
          } else {
            final index = reply.json.field<int>('i');
            if (!unconfirmed.remove(index)) {
              throw const LanDropException(ErrorCode.protocol);
            }
            if (type == 'file_ok') {
              transfer.doneFiles++;
              transfer.locations[index] = items[index].ref;
            } else if (type == 'file_bad') {
              retries[index] = (retries[index] ?? 0) + 1;
              if (retries[index]! > 2) {
                throw const LanDropException(ErrorCode.checksum);
              }
              offsets.remove(index);
              done -= items[index].entry.size;
              queue.add(index);
            } else {
              throw const LanDropException(ErrorCode.protocol);
            }
          }
          notify();
        }
      } catch (e) {
        readError = e;
        notify();
      }
    }();

    final hasher = await Hasher.start();
    try {
      while (queue.isNotEmpty || unconfirmed.isNotEmpty) {
        if (readError != null) throw readError!;
        if (queue.isEmpty) {
          wake = Completer<void>();
          if (unconfirmed.isNotEmpty && queue.isEmpty && readError == null) {
            await wake.future;
          }
          continue;
        }
        final index = queue.removeFirst();
        unconfirmed.add(index);
        await _sendFile(
          channel,
          transfer,
          items[index],
          index,
          offsets[index] ?? 0,
          () => done,
          (value) => done = value,
          hasher,
          () => readError,
        );
      }
      await channel.send({'t': 'end'});
      await reader;
      if (readError != null) throw readError!;
      transfer.setProgress(transfer.totalBytes);
    } catch (e) {
      // The receiver's own message explains more than a broken write.
      if (e is LanDropException && e.code == ErrorCode.connectionLost) {
        await Future.any([
          reader,
          Future<void>.delayed(const Duration(seconds: 1)),
        ]);
        if (readError != null) throw readError!;
      }
      rethrow;
    } finally {
      hasher.stop();
    }
  }

  Future<void> _sendFile(
    PeerChannel channel,
    Transfer transfer,
    SourceItem item,
    int index,
    int offset,
    int Function() getDone,
    void Function(int) setDone,
    Hasher hasher,
    Object? Function() readError,
  ) async {
    transfer.currentFile = item.entry.path;
    final SourceReader source;
    try {
      source = await sources.open(item.ref);
    } catch (e) {
      throw LanDropException(ErrorCode.sourceUnavailable, '$e');
    }
    try {
      await channel.send({'t': 'file', 'i': index, 'o': offset});
      var position = 0;
      while (true) {
        final Uint8List chunk;
        try {
          chunk = await source.read(_chunkSize);
        } catch (e) {
          throw LanDropException(ErrorCode.sourceUnavailable, '$e');
        }
        if (chunk.isEmpty) break;
        final error = readError();
        if (error != null) throw error;
        if (position + chunk.length > item.entry.size) {
          throw const LanDropException(
            ErrorCode.sourceUnavailable,
            'file changed',
          );
        }
        await hasher.add(chunk);
        // Data before the offset is only hashed; the receiver has it already.
        final skip = max(0, min(chunk.length, offset - position));
        if (skip < chunk.length) {
          await channel.sendData(Uint8List.sublistView(chunk, skip));
        }
        position += chunk.length;
        setDone(getDone() + chunk.length);
        transfer.setProgress(getDone());
      }
      if (position != item.entry.size) {
        throw const LanDropException(
          ErrorCode.sourceUnavailable,
          'file changed',
        );
      }
      await channel.send({'t': 'file_end', 'h': await hasher.finish()});
    } finally {
      await source.close();
    }
  }

  // ------------------------------------------------------------- receiving

  Future<void> _receiveTransfer(PeerChannel channel, Peer peer) async {
    final offer = await channel.nextJson('offer');
    final id = offer.json.field<String>('id');
    final count = offer.json.field<int>('count');
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(id) ||
        count < 1 ||
        count > _maxEntries) {
      throw const LanDropException(ErrorCode.protocol, 'bad offer');
    }
    final entries = <FileEntry>[];
    while (true) {
      final frame = await channel.nextJson();
      if (frame.type == 'offer_end') break;
      if (frame.type != 'files') {
        throw const LanDropException(ErrorCode.protocol);
      }
      for (final e in frame.json.field<List>('e')) {
        if (e is! Map<String, dynamic> || entries.length >= count) {
          throw const LanDropException(ErrorCode.protocol, 'bad file list');
        }
        entries.add(FileEntry.fromJson(e));
      }
    }
    if (entries.length != count) {
      throw const LanDropException(ErrorCode.protocol, 'bad file count');
    }

    // The previous connection of this transfer may still look alive here.
    final previous = _incoming[id];
    if (previous != null) {
      if (previous.peer != peer.fingerprint) {
        throw const LanDropException(ErrorCode.protocol, 'foreign transfer');
      }
      previous.channel.destroy();
      await previous.finished.future;
    }
    final session = _IncomingSession(channel, peer.fingerprint);
    _incoming[id] = session;
    final transfer = Transfer(
      id: id,
      outgoing: false,
      peer: peer.fingerprint,
      peerName: peer.name,
      entries: entries,
      status: TransferStatus.waiting,
    );
    final old = transfers.indexWhere((t) => t.id == id && !t.outgoing);
    if (old >= 0) {
      transfers[old] = transfer;
    } else {
      transfers.insert(0, transfer);
    }
    notifyListeners();

    IncomingJournal? journal;
    try {
      journal = await IncomingJournal.load(dataDir, id);
      if (journal != null && journal.peer != peer.fingerprint) {
        journal = null;
        throw const LanDropException(ErrorCode.protocol, 'foreign transfer');
      }
      if (journal != null && !listEquals(journal.entries, entries)) {
        await _discard(journal);
        journal = null;
      }
      final running = _receiveOver(channel, peer, transfer, journal);
      final outcome = await Future.any<Object?>([
        running.then((_) => null),
        transfer.cancelled.then((_) => ErrorCode.cancelled),
      ]);
      if (outcome == ErrorCode.cancelled) {
        // Tell the sender first, then wait until the loop lets go of files.
        await channel.closeWith({'t': 'cancel'});
        await running.catchError((_) {});
        throw const LanDropException(ErrorCode.cancelled);
      }
      await _finish(transfer, TransferStatus.completed);
    } catch (e) {
      final error = e is LanDropException ? e : storageError(e);
      journal ??= await IncomingJournal.load(dataDir, id);
      if (journal?.peer != peer.fingerprint) journal = null;
      if (error.code == ErrorCode.connectionLost && journal != null) {
        transfer.setStatus(TransferStatus.interrupted, error.code);
        notifyListeners();
      } else {
        if (journal != null) {
          // Reloads because parts were added while receiving.
          final latest = await IncomingJournal.load(dataDir, id);
          await _discard(latest ?? journal);
        }
        await _finish(
          transfer,
          switch (error.code) {
            ErrorCode.cancelled ||
            ErrorCode.connectionLost => TransferStatus.cancelled,
            ErrorCode.declined => TransferStatus.declined,
            _ => TransferStatus.failed,
          },
          switch (error.code) {
            // The status says it all when the user of this device decided.
            ErrorCode.cancelled || ErrorCode.declined => null,
            final code => code,
          },
        );
      }
      throw error;
    } finally {
      if (_incoming[id] == session) _incoming.remove(id);
      session.finished.complete();
    }
  }

  Future<void> _receiveOver(
    PeerChannel channel,
    Peer peer,
    Transfer transfer,
    IncomingJournal? journal,
  ) async {
    final entries = transfer.entries;
    final target = storage();
    // One pending read serves both the question and the data that follows.
    Future<Frame>? pending;

    if (journal == null) {
      if (!peer.autoAccept) {
        final ask = onOffer;
        if (ask == null) {
          await channel.send({'t': 'decline'});
          throw const LanDropException(ErrorCode.declined, 'remote');
        }
        final offer = IncomingOffer(transfer);
        pending = channel.next();
        try {
          ask(offer);
          // Notices when the sender gives up before the user answers.
          final gone = pending.then<bool>((frame) {
            if (frame is JsonFrame) PeerChannel.throwIfFailure(frame);
            throw const LanDropException(ErrorCode.protocol);
          });
          unawaited(gone.then((_) {}, onError: (_) {}));
          final accepted = await Future.any([offer.answer, gone])
              .timeout(_answerTimeout, onTimeout: () => false);
          if (!accepted) {
            await channel.closeWith({'t': 'decline'});
            throw const LanDropException(ErrorCode.declined, 'remote');
          }
        } finally {
          offer.close();
        }
      }
      final free = await target.freeSpace();
      if (free != null && free < transfer.totalBytes) {
        throw const LanDropException(ErrorCode.diskFull);
      }
      journal = await IncomingJournal.create(
        dataDir,
        transfer.id,
        peer.fingerprint,
        peer.name,
        entries,
      );
      for (final entry in entries.where((e) => e.isDir)) {
        await target.createFolder(entry.path);
      }
    }

    final hasher = await Hasher.start();
    try {
      // Report what is already here.
      final offsets = <int, int>{for (final i in journal.done.keys) i: -1};
      for (final MapEntry(key: index, value: ref)
          in journal.parts.entries.toList()) {
        try {
          final part = await target.openPart(ref);
          try {
            final length = await part.length();
            if (length > entries[index].size) {
              throw const LanDropException(ErrorCode.storage);
            }
            offsets[index] = length;
          } finally {
            await part.close();
          }
        } catch (_) {
          // The partial file was deleted or damaged; receive it again.
          await journal.clearPart(index);
        }
      }
      final pairs = [
        for (final MapEntry(:key, :value) in offsets.entries) [key, value],
      ];
      for (var i = 0; i < pairs.length; i += 5000) {
        await channel.send({
          't': 'resume',
          'o': pairs.skip(i).take(5000).toList(),
        });
      }
      var done = 0;
      for (final MapEntry(key: index, value: location)
          in journal.done.entries) {
        done += entries[index].size;
        transfer.locations[index] = location;
        transfer.doneFiles++;
      }
      await channel.send({'t': 'accept'});
      transfer
        ..setStatus(TransferStatus.active)
        ..setProgress(done);

      Future<Frame> next() {
        final waiting = pending;
        pending = null;
        return waiting ?? channel.next();
      }

      while (true) {
        final frame = await next();
        if (frame is! JsonFrame) {
          throw const LanDropException(ErrorCode.protocol, 'unexpected data');
        }
        PeerChannel.throwIfFailure(frame);
        if (frame.type == 'end') break;
        if (frame.type != 'file') {
          throw const LanDropException(ErrorCode.protocol);
        }
        final index = frame.json.field<int>('i');
        final offset = frame.json.field<int>('o');
        if (index < 0 ||
            index >= entries.length ||
            entries[index].isDir ||
            journal.done.containsKey(index)) {
          throw const LanDropException(ErrorCode.protocol, 'bad file index');
        }
        done = await _receiveFile(
          next,
          channel,
          transfer,
          journal,
          target,
          hasher,
          index,
          offset,
          done,
        );
      }
      if (transfer.doneFiles != transfer.fileCount) {
        throw const LanDropException(ErrorCode.protocol, 'files are missing');
      }
      transfer.setProgress(transfer.totalBytes);
      await journal.delete();
      await target.cleanUp();
    } finally {
      hasher.stop();
      await journal.close();
    }
    await channel.closeWith({'t': 'done'});
  }

  Future<int> _receiveFile(
    Future<Frame> Function() next,
    PeerChannel channel,
    Transfer transfer,
    IncomingJournal journal,
    ReceiveStorage target,
    Hasher hasher,
    int index,
    int offset,
    int doneBefore,
  ) async {
    final entry = transfer.entries[index];
    transfer.currentFile = entry.path;
    var ref = journal.parts[index];
    if (offset == 0 && ref != null) {
      await target.discard(ref);
      await journal.clearPart(index);
      ref = null;
    }
    if (ref == null) {
      if (offset != 0) throw const LanDropException(ErrorCode.protocol);
      ref = await target.createPart(entry.path);
      await journal.setPart(index, ref);
    }
    var received = 0;
    String? expected;
    final part = await target.openPart(ref);
    try {
      if (await part.length() != offset) {
        throw const LanDropException(ErrorCode.protocol, 'bad offset');
      }
      if (offset > 0) {
        await for (final chunk in part.read()) {
          await hasher.add(chunk);
          received += chunk.length;
          transfer.setProgress(doneBefore + received);
        }
      }
      while (expected == null) {
        switch (await next()) {
          case DataFrame(:final bytes):
            if (received + bytes.length > entry.size) {
              throw const LanDropException(ErrorCode.protocol, 'too much data');
            }
            await part.append(bytes);
            await hasher.add(bytes);
            received += bytes.length;
            transfer.setProgress(doneBefore + received);
          case final JsonFrame frame:
            PeerChannel.throwIfFailure(frame);
            if (frame.type != 'file_end') {
              throw const LanDropException(ErrorCode.protocol);
            }
            expected = frame.json.field<String>('h');
        }
      }
    } finally {
      await part.close();
    }
    final actual = await hasher.finish();
    if (received != entry.size || actual != expected) {
      await target.discard(ref);
      await journal.clearPart(index);
      await channel.send({'t': 'file_bad', 'i': index});
      transfer.setProgress(doneBefore);
      return doneBefore;
    }
    final location = await target.finish(ref, entry.path, entry.modified);
    await journal.setDone(index, location);
    transfer.locations[index] = location;
    transfer.doneFiles++;
    await channel.send({'t': 'file_ok', 'i': index});
    return doneBefore + entry.size;
  }

  Future<void> _discard(IncomingJournal journal) async {
    for (final ref in journal.parts.values) {
      try {
        await storage().discard(ref);
      } catch (_) {
        // The file may already be gone.
      }
    }
    await journal.delete();
  }

  // ---------------------------------------------------------------- common

  /// Cancels a running transfer or drops an interrupted one.
  Future<void> cancel(Transfer transfer) async {
    if (transfer.status.isFinal) return;
    final wasInterrupted = transfer.status == TransferStatus.interrupted;
    transfer.cancel();
    if (!wasInterrupted) return;
    if (!transfer.outgoing) {
      final journal = await IncomingJournal.load(dataDir, transfer.id);
      if (journal != null) await _discard(journal);
    }
    await _finish(transfer, TransferStatus.cancelled);
  }

  /// Removes finished transfers from the list; history keeps them.
  void clearFinished() {
    transfers.removeWhere((t) => t.status.isFinal);
    notifyListeners();
  }

  Future<void> _finish(
    Transfer transfer,
    TransferStatus status, [
    ErrorCode? error,
  ]) async {
    final files = <HistoryFile>[];
    for (final MapEntry(:key, :value) in transfer.locations.entries) {
      if (files.length >= HistoryStore.maxFiles) break;
      final entry = transfer.entries[key];
      files.add(HistoryFile(entry.path, entry.size, value));
    }
    unawaited(
      history
          .add(
            HistoryRecord(
              outgoing: transfer.outgoing,
              peerName: transfer.peerName,
              time: DateTime.now(),
              status: status.name,
              count: transfer.fileCount,
              bytes: transfer.totalBytes,
              files: files,
            ),
          )
          .catchError((_) {}),
    );
    transfer.setStatus(status, error);
    notifyListeners();
    if (transfer.outgoing) {
      _items.remove(transfer.id);
      await _outgoing.delete(transfer.id);
    }
  }

  @override
  void dispose() {
    unawaited(stop());
    discovery.dispose();
    super.dispose();
  }
}

class _IncomingSession {
  _IncomingSession(this.channel, this.peer);
  final PeerChannel channel;
  final String peer;
  final finished = Completer<void>();
}

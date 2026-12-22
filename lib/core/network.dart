import 'dart:io';

import 'channel.dart';
import 'errors.dart';
import 'identity.dart';
import 'names.dart';

const defaultPort = 47820;

typedef Endpoint = ({String host, int port});

/// Usable IPv4 addresses of this device.
Future<List<InternetAddress>> localAddresses() async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  );
  return [
    for (final i in interfaces)
      for (final a in i.addresses)
        if (!a.isLoopback && !a.isLinkLocal) a,
  ];
}

/// Parses `192.168.1.5` or `192.168.1.5:47820`.
Endpoint? parseEndpoint(String text) {
  final match = RegExp(r'^(\d{1,3}(?:\.\d{1,3}){3})(?::(\d{1,5}))?$')
      .firstMatch(text.trim().replaceAll(',', '.'));
  if (match == null) return null;
  final host = InternetAddress.tryParse(match[1]!);
  final port = int.parse(match[2] ?? '$defaultPort');
  if (host == null || port < 1 || port > 65535) return null;
  return (host: host.address, port: port);
}

bool _sameSubnet(String a, String b) =>
    a.substring(0, a.lastIndexOf('.')) == b.substring(0, b.lastIndexOf('.'));

/// Explains a failed connection attempt.
///
/// Dart does not expose the netmask, so /24 is assumed. It is the usual size
/// of home networks and hotspots and is only used to word the message.
ErrorCode classifyConnectFailure({
  required Iterable<String> local,
  required String target,
  required Object error,
  required bool recentlySeen,
}) {
  if (error is LanDropException) return error.code;
  if (target.startsWith('127.')) return ErrorCode.portBlocked;
  if (local.isEmpty) return ErrorCode.noNetwork;
  final code = error is SocketException ? error.osError?.errorCode : null;
  // ECONNREFUSED on Linux and Windows: the device is there, the port is not.
  if (code == 111 || code == 10061 || code == 1225) {
    return ErrorCode.portBlocked;
  }
  // Discovery packets arrive but TCP does not: typical for a firewall.
  if (recentlySeen) return ErrorCode.portBlocked;
  if (!local.any((a) => _sameSubnet(a, target))) {
    return ErrorCode.differentNetwork;
  }
  return ErrorCode.unreachable;
}

/// The content of a pairing QR code.
class PairingInvite {
  const PairingInvite({
    required this.hosts,
    required this.port,
    required this.fingerprint,
    required this.token,
    required this.name,
  });

  final List<String> hosts;
  final int port;
  final String fingerprint;
  final String token;
  final String name;

  String encode() => Uri(
    scheme: 'landrop',
    host: 'pair',
    queryParameters: {
      'v': '1',
      'a': hosts.join(','),
      'p': '$port',
      'f': fingerprint,
      't': token,
      'n': name,
    },
  ).toString();

  static PairingInvite? tryParse(String text) {
    final uri = Uri.tryParse(text);
    if (uri == null || uri.scheme != 'landrop' || uri.host != 'pair') {
      return null;
    }
    final Map<String, String> q;
    try {
      q = uri.queryParameters;
    } on FormatException {
      return null;
    }
    final hosts = [
      for (final h in (q['a'] ?? '').split(',').take(8))
        if (InternetAddress.tryParse(h)?.type == InternetAddressType.IPv4) h,
    ];
    final port = int.tryParse(q['p'] ?? '') ?? 0;
    final token = q['t'] ?? '';
    if (q['v'] != '1' ||
        hosts.isEmpty ||
        port < 1 ||
        port > 65535 ||
        !isFingerprint(q['f']) ||
        token.isEmpty) {
      return null;
    }
    return PairingInvite(
      hosts: hosts,
      port: port,
      fingerprint: q['f']!,
      token: token,
      name: safeDeviceName(q['n']),
    );
  }
}

/// Opens a TLS connection to the first endpoint that answers.
///
/// Certificates are self-signed, so trust comes only from [fingerprint]. When
/// it is null (pairing by code) the caller must verify the peer another way.
Future<(PeerChannel, String, Endpoint)> connectPeer(
  List<Endpoint> endpoints, {
  String? fingerprint,
  bool Function(String host)? recentlySeen,
  Duration timeout = const Duration(seconds: 5),
}) async {
  if (endpoints.isEmpty) {
    final local = await localAddresses();
    throw LanDropException(
      local.isEmpty ? ErrorCode.noNetwork : ErrorCode.unreachable,
    );
  }
  SecureSocket? winner;
  Endpoint? winnerEndpoint;
  final failures = <(Endpoint, Object)>[];

  Future<void> attempt(Endpoint endpoint) async {
    try {
      final socket = await SecureSocket.connect(
        endpoint.host,
        endpoint.port,
        timeout: timeout,
        context: SecurityContext(withTrustedRoots: false)
          ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_3,
        onBadCertificate: (_) => true,
      ).timeout(timeout * 2);
      final der = socket.peerCertificate?.der;
      if (der == null ||
          (fingerprint != null && fingerprintOf(der) != fingerprint)) {
        socket.destroy();
        throw const LanDropException(ErrorCode.wrongDevice);
      }
      if (winner != null) {
        socket.destroy();
        return;
      }
      winner = socket;
      winnerEndpoint = endpoint;
    } catch (e) {
      failures.add((endpoint, e));
      rethrow;
    }
  }

  try {
    await _firstSuccess(endpoints.map(attempt).toList());
  } catch (_) {
    final local = (await localAddresses()).map((a) => a.address).toList();
    final codes = [
      for (final (endpoint, error) in failures)
        classifyConnectFailure(
          local: local,
          target: endpoint.host,
          error: error,
          recentlySeen: recentlySeen?.call(endpoint.host) ?? false,
        ),
    ];
    // Reports the most specific finding among all addresses.
    const priority = [
      ErrorCode.wrongDevice,
      ErrorCode.noNetwork,
      ErrorCode.portBlocked,
      ErrorCode.unreachable,
      ErrorCode.differentNetwork,
    ];
    throw LanDropException(
      priority.firstWhere(codes.contains, orElse: () => ErrorCode.unreachable),
      '${failures.map((f) => '${f.$1.host}:${f.$1.port} ${f.$2}')}',
    );
  }
  final socket = winner!;
  return (
    PeerChannel(socket),
    fingerprintOf(socket.peerCertificate!.der),
    winnerEndpoint!,
  );
}

Future<void> _firstSuccess(List<Future<void>> futures) async {
  Object? lastError;
  final pending = {...futures};
  while (pending.isNotEmpty) {
    final (future, error) = await Future.any(
      pending.map(
        (f) => f.then<(Future<void>, Object?)>(
          (_) => (f, null),
          onError: (Object e) => (f, e),
        ),
      ),
    );
    if (error == null) return;
    lastError = error;
    pending.remove(future);
  }
  throw lastError ?? StateError('no endpoints');
}

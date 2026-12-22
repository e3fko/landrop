import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart' as crypto;

final _random = Random.secure();

Uint8List randomBytes(int length) => Uint8List.fromList(
  List.generate(length, (_) => _random.nextInt(256), growable: false),
);

String toHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

String fingerprintOf(List<int> certificateDer) =>
    crypto.sha256.convert(certificateDer).toString();

bool isFingerprint(Object? value) =>
    value is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(value);

/// Compares secrets without leaking the position of the first difference.
bool constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

/// The certificate and private key that identify this device.
class Identity {
  Identity._(this.certificatePem, this.privateKeyPem)
    : certificateDer = CryptoUtils.getBytesFromPEMString(certificatePem),
      _privateKey = CryptoUtils.ecPrivateKeyFromPem(privateKeyPem);

  final String certificatePem;
  final String privateKeyPem;
  final Uint8List certificateDer;
  final ECPrivateKey _privateKey;

  late final String fingerprint = fingerprintOf(certificateDer);

  factory Identity.generate() {
    final pair = CryptoUtils.generateEcKeyPair(curve: 'prime256v1');
    final privateKey = pair.privateKey as ECPrivateKey;
    final publicKey = pair.publicKey as ECPublicKey;
    final csr = X509Utils.generateEccCsrPem(
      {'CN': 'LanDrop'},
      privateKey,
      publicKey,
    );
    final certificate = X509Utils.generateSelfSignedCertificate(
      privateKey,
      csr,
      36500,
      serialNumber: BigInt.parse(toHex(randomBytes(8)), radix: 16).toString(),
      // Tolerates devices whose clocks are behind.
      notBefore: DateTime.now().subtract(const Duration(days: 2)),
    );
    return Identity._(
      certificate,
      CryptoUtils.encodeEcPrivateKeyToPem(privateKey),
    );
  }

  static Future<Identity> loadOrCreate(Directory dir) async {
    final file = File('${dir.path}/identity.json');
    if (await file.exists()) {
      final json = jsonDecode(await file.readAsString()) as Map;
      return Identity._(json['certificate'] as String, json['key'] as String);
    }
    final identity = Identity.generate();
    await dir.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        'certificate': identity.certificatePem,
        'key': identity.privateKeyPem,
      }),
      flush: true,
    );
    await temp.rename(file.path);
    return identity;
  }

  SecurityContext serverContext() => SecurityContext(withTrustedRoots: false)
    ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_3
    ..useCertificateChainBytes(utf8.encode(certificatePem))
    ..usePrivateKeyBytes(utf8.encode(privateKeyPem));

  Map<String, String> sign(Uint8List message) {
    final signature = CryptoUtils.ecSign(
      _privateKey,
      message,
      algorithmName: 'SHA-256/ECDSA',
    );
    return {'r': signature.r.toString(), 's': signature.s.toString()};
  }

  /// Checks a signature made by the owner of [certificateDer].
  static bool verify(
    Uint8List certificateDer,
    Uint8List message,
    Object? signature,
  ) {
    try {
      final map = signature as Map;
      final certificate = X509Utils.x509CertificateFromPem(
        '-----BEGIN CERTIFICATE-----\n'
        '${base64Encode(certificateDer)}\n'
        '-----END CERTIFICATE-----',
      );
      final keyHex =
          certificate.tbsCertificate!.subjectPublicKeyInfo.bytes as String;
      final key = CryptoUtils.ecPublicKeyFromDerBytes(_fromHex(keyHex));
      return CryptoUtils.ecVerify(
        key,
        message,
        ECSignature(
          BigInt.parse(map['r'] as String),
          BigInt.parse(map['s'] as String),
        ),
        algorithm: 'SHA-256/ECDSA',
      );
    } catch (_) {
      // Any malformed certificate or signature is simply not valid.
      return false;
    }
  }

  static Uint8List _fromHex(String hex) => Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

/// The message a client signs. It binds the server's nonce to both identities,
/// so a signature cannot be replayed or relayed to another server.
Uint8List authMessage(String nonce, String serverFp, String clientFp) =>
    utf8.encode('LanDrop-auth-v1|$nonce|$serverFp|$clientFp');

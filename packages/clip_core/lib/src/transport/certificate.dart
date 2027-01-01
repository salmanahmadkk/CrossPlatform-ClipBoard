import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/asn1.dart';

/// The certificate another device identifies itself with.
final class DeviceCertificate {
  const DeviceCertificate._(this.deviceId, this.pem);

  /// Checks a certificate that came over the network. Throws a
  /// [FormatException] unless it is exactly one certificate with the kind of
  /// key our devices use, in a form the TLS library can read.
  factory DeviceCertificate.fromDer(Uint8List der) {
    try {
      final parser = ASN1Parser(der);
      final certificate = parser.nextObject() as ASN1Sequence;
      if (parser.hasNext()) throw const FormatException('More than one object');
      final key = publicKeyInfo(certificate);
      if (key.length != _p256Prefix.length + 64 ||
          !_startsWith(key, _p256Prefix)) {
        throw const FormatException('Not a P-256 key');
      }
      final pem = pemFromDer(der);
      // Throws if BoringSSL can't read it. Better here than in the server.
      SecurityContext(
        withTrustedRoots: false,
      ).setTrustedCertificatesBytes(utf8.encode(pem));
      return DeviceCertificate._(sha256.convert(key).toString(), pem);
    } on FormatException {
      rethrow;
    } on Object catch (error) {
      throw FormatException('Not a device certificate (${error.runtimeType})');
    }
  }

  /// SHA-256 of the public key, lowercase hex.
  final String deviceId;

  final String pem;
}

/// The SubjectPublicKeyInfo (DER) of a parsed X.509 certificate.
Uint8List publicKeyInfo(ASN1Sequence certificate) {
  final fields = (certificate.elements!.first as ASN1Sequence).elements!;
  // TBSCertificate: [0] version (optional), serialNumber, signature, issuer,
  // validity, subject, subjectPublicKeyInfo, ...
  final hasVersion = fields.first.tag == 0xA0;
  return fields[hasVersion ? 6 : 5].encodedBytes!;
}

Uint8List derFromPem(String pem) => base64Decode(
  pem
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty && !line.startsWith('-----'))
      .join(),
);

String pemFromDer(Uint8List der) {
  final text = base64Encode(der);
  return [
    '-----BEGIN CERTIFICATE-----',
    for (var i = 0; i < text.length; i += 64)
      text.substring(i, i + 64 > text.length ? text.length : i + 64),
    '-----END CERTIFICATE-----',
    '',
  ].join('\n');
}

/// How the SubjectPublicKeyInfo of every uncompressed P-256 key begins: the
/// algorithm, then 0x04. The 64 bytes of the point follow.
final _p256Prefix = Uint8List.fromList([
  0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, //
  0x01, 0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03,
  0x42, 0x00, 0x04,
]);

bool _startsWith(Uint8List bytes, Uint8List prefix) {
  for (var i = 0; i < prefix.length; i++) {
    if (bytes[i] != prefix[i]) return false;
  }
  return true;
}

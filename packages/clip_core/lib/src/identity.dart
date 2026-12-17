import 'dart:math';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';
import 'package:pointycastle/asn1.dart';

/// Settings for a device certificate.
///
/// Spike C compares these profiles across operating systems, because the TLS
/// stacks differ in what they accept for self-signed peer certificates.
class CertificateProfile {
  const CertificateProfile({
    required this.name,
    required this.validityDays,
    this.withKeyUsages = false,
  });

  /// Short name used in test output.
  final String name;

  /// How long the certificate is valid. Apple platforms reject TLS
  /// certificates valid for more than 825 days in some code paths.
  final int validityDays;

  /// Adds keyUsage (digitalSignature, keyCertSign) and extendedKeyUsage
  /// (serverAuth, clientAuth) extensions. Spike C found that basic_utils
  /// encodes these in a way BoringSSL can't parse, so don't use it for real
  /// devices.
  final bool withKeyUsages;

  /// The profile new devices use.
  static const standard = CertificateProfile(
    name: 'standard-825d',
    validityDays: 825,
  );

  /// Long-lived certificate without usage extensions.
  static const longLived = CertificateProfile(
    name: 'long-3650d',
    validityDays: 3650,
  );

  /// 825 days, with key usage and extended key usage extensions.
  static const withUsages = CertificateProfile(
    name: 'usages-825d',
    validityDays: 825,
    withKeyUsages: true,
  );
}

/// A device's long-term identity: an ECDSA P-256 key pair and a self-signed
/// X.509 certificate that carries the public key.
///
/// [deviceId] is the SHA-256 of the certificate's SubjectPublicKeyInfo, as
/// lowercase hex. It identifies the *key*, so a device can renew its
/// certificate without changing its ID.
class DeviceIdentity {
  DeviceIdentity({
    required this.name,
    required this.certificatePem,
    required this.privateKeyPem,
  }) : deviceId = deviceIdFromCertificatePem(certificatePem);

  /// Creates a new identity with a fresh key pair.
  factory DeviceIdentity.generate({
    required String name,
    CertificateProfile profile = CertificateProfile.standard,
  }) {
    final pair = CryptoUtils.generateEcKeyPair(curve: 'prime256v1');
    final privateKey = pair.privateKey as ECPrivateKey;
    final publicKey = pair.publicKey as ECPublicKey;
    final csr = X509Utils.generateEccCsrPem(
      const {'CN': 'CrossPlatform ClipBoard device'},
      privateKey,
      publicKey,
    );
    final certificate = X509Utils.generateSelfSignedCertificate(
      privateKey,
      csr,
      profile.validityDays,
      serialNumber: _randomSerialNumber(),
      // Start a day early so small clock differences between devices
      // don't make a brand-new certificate "not yet valid".
      notBefore: DateTime.now().toUtc().subtract(const Duration(days: 1)),
      keyUsage: profile.withKeyUsages
          ? const [KeyUsage.DIGITAL_SIGNATURE, KeyUsage.KEY_CERT_SIGN]
          : null,
      extKeyUsage: profile.withKeyUsages
          ? const [ExtendedKeyUsage.SERVER_AUTH, ExtendedKeyUsage.CLIENT_AUTH]
          : null,
    );
    return DeviceIdentity(
      name: name,
      certificatePem: certificate,
      privateKeyPem: CryptoUtils.encodeEcPrivateKeyToPem(privateKey),
    );
  }

  /// Restores an identity saved with [toJson].
  factory DeviceIdentity.fromJson(Map<String, Object?> json) => DeviceIdentity(
    name: json['name']! as String,
    certificatePem: json['certificatePem']! as String,
    privateKeyPem: json['privateKeyPem']! as String,
  );

  /// User-visible device name, e.g. "Salman's MacBook".
  final String name;

  /// The self-signed certificate (PEM).
  final String certificatePem;

  /// The private key (PEM, SEC1 "EC PRIVATE KEY"). Keep it in secure storage.
  final String privateKeyPem;

  /// SHA-256 of the public key (SubjectPublicKeyInfo), lowercase hex.
  final String deviceId;

  /// First 8 hex characters of [deviceId], for display.
  String get shortId => deviceId.substring(0, 8);

  /// Serializes the identity, including the private key.
  Map<String, Object?> toJson() => {
    'name': name,
    'deviceId': deviceId,
    'certificatePem': certificatePem,
    'privateKeyPem': privateKeyPem,
  };
}

/// Device ID (SHA-256 of the SubjectPublicKeyInfo, lowercase hex) of a
/// DER-encoded X.509 certificate.
String deviceIdFromCertificateDer(Uint8List der) {
  final certificate = ASN1Parser(der).nextObject() as ASN1Sequence;
  final tbsCertificate = certificate.elements!.first as ASN1Sequence;
  final fields = tbsCertificate.elements!;
  // TBSCertificate: [0] version (optional), serialNumber, signature, issuer,
  // validity, subject, subjectPublicKeyInfo, ...
  final hasVersion = fields.first.tag == 0xA0;
  final subjectPublicKeyInfo = fields[hasVersion ? 6 : 5];
  return sha256.convert(subjectPublicKeyInfo.encodedBytes!).toString();
}

/// Device ID of a PEM-encoded X.509 certificate.
String deviceIdFromCertificatePem(String pem) =>
    deviceIdFromCertificateDer(CryptoUtils.getBytesFromPEMString(pem));

String _randomSerialNumber() {
  final random = Random.secure();
  var value = BigInt.zero;
  for (var i = 0; i < 16; i++) {
    value = (value << 8) | BigInt.from(random.nextInt(256));
  }
  // Positive, non-zero and below 2^127, so DER never needs a sign byte.
  return ((value >> 1) | BigInt.one).toString();
}

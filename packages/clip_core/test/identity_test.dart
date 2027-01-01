import 'dart:convert';

import 'package:basic_utils/basic_utils.dart';
import 'package:clip_core/clip_core.dart';
import 'package:test/test.dart';

/// Test vector made with OpenSSL, independent of our code:
///   openssl ecparam -name prime256v1 -genkey -noout -out key.pem
///   openssl req -new -x509 -key key.pem -subj "/CN=clip-core test vector" -days 3650
/// Expected ID:
///   openssl x509 -pubkey -noout | openssl pkey -pubin -outform DER | shasum -a 256
const _vectorCertificate = '''
-----BEGIN CERTIFICATE-----
MIIBczCCARqgAwIBAgIUGPNYgJuEyCqFj7q9hjRoPJ+zebYwCgYIKoZIzj0EAwIw
IDEeMBwGA1UEAwwVY2xpcC1jb3JlIHRlc3QgdmVjdG9yMB4XDTI2MTIxNzIyMzQx
OVoXDTM2MTIxNDIyMzQxOVowIDEeMBwGA1UEAwwVY2xpcC1jb3JlIHRlc3QgdmVj
dG9yMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEp3HI/o2qCkOxbEAm/u0EMXWV
T6FX+VJ8Zak5Usb0C6HaIVBTqy0COFqjU9En7a1wQMy7AO89sSMoK/NLg1xRiaMy
MDAwHQYDVR0OBBYEFKBMcyBN0EZ5ofL5dIcfOLRUTikMMA8GA1UdEwEB/wQFMAMB
Af8wCgYIKoZIzj0EAwIDRwAwRAIgQjFiP/cE85uVjtwGcNbgrFVwRTRiPDSUZKQc
Fc9SrHcCIGF/6VyDrMQJrt/1H13SA2KIUNHLMEeOV4Ucux5ih7uD
-----END CERTIFICATE-----''';
const _vectorDeviceId =
    'e147ad27b7652812002aace3eddbd025c2365b39d6abefed0d4d72043cc7c6b8';

void main() {
  test('device ID matches an OpenSSL-computed SPKI hash', () {
    expect(deviceIdFromCertificatePem(_vectorCertificate), _vectorDeviceId);
  });

  test('generated identity has a stable 64-hex-character ID', () {
    final identity = DeviceIdentity.generate(name: 'Test Mac');
    expect(identity.deviceId, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(identity.shortId, identity.deviceId.substring(0, 8));
    expect(
      deviceIdFromCertificatePem(identity.certificatePem),
      identity.deviceId,
    );
  });

  test('two identities never share an ID', () {
    final a = DeviceIdentity.generate(name: 'A');
    final b = DeviceIdentity.generate(name: 'B');
    expect(a.deviceId, isNot(b.deviceId));
  });

  test('every certificate has its own subject', () {
    // BoringSSL looks up trusted certificates by subject. Of several with the
    // same one, it lets in only the first.
    final subjects = {
      for (var i = 0; i < 3; i++)
        X509Utils.x509CertificateFromPem(
          DeviceIdentity.generate(name: 'Same name').certificatePem,
        ).tbsCertificate!.subject['2.5.4.3'],
    };
    expect(subjects, hasLength(3));
    for (final subject in subjects) {
      expect(subject, startsWith('CrossPlatform ClipBoard '));
      expect(subject!.length, lessThanOrEqualTo(64), reason: 'X.509 limit');
    }
  });

  test('identity survives a JSON round trip', () {
    final original = DeviceIdentity.generate(name: 'Windows PC');
    final restored = DeviceIdentity.fromJson(
      jsonDecode(jsonEncode(original.toJson())) as Map<String, Object?>,
    );
    expect(restored.name, original.name);
    expect(restored.deviceId, original.deviceId);
    expect(restored.privateKeyPem, original.privateKeyPem);
  });

  for (final profile in [
    CertificateProfile.standard,
    CertificateProfile.longLived,
    CertificateProfile.withUsages,
  ]) {
    test('profile ${profile.name} produces a parseable certificate', () {
      final identity = DeviceIdentity.generate(name: 'p', profile: profile);
      expect(
        identity.certificatePem,
        startsWith('-----BEGIN CERTIFICATE-----'),
      );
      expect(identity.privateKeyPem, contains('PRIVATE KEY'));
    });
  }
}

import 'dart:convert';
import 'dart:io';

import '../identity.dart';

/// The oldest TLS version any device accepts.
const minimumTlsVersion = TlsProtocolVersion.tls1_3;

/// TLS settings for a device's HTTPS server.
///
/// The server presents [identity]'s certificate. Each certificate in
/// [trustedPeerCertificates] (PEM) is trusted as a client certificate, which
/// is how paired devices authenticate (mutual TLS). No public CAs are trusted.
SecurityContext serverSecurityContext(
  DeviceIdentity identity, {
  Iterable<String> trustedPeerCertificates = const [],
}) {
  final context = SecurityContext(withTrustedRoots: false)
    ..minimumTlsProtocolVersion = minimumTlsVersion
    ..useCertificateChainBytes(utf8.encode(identity.certificatePem))
    ..usePrivateKeyBytes(utf8.encode(identity.privateKeyPem));
  for (final pem in trustedPeerCertificates) {
    context.setTrustedCertificatesBytes(utf8.encode(pem));
  }
  return context;
}

/// TLS settings for a device acting as a client: it presents [identity]'s
/// certificate and trusts nobody by default. So every server certificate is
/// checked by `connectToFirst`, before any request is sent.
SecurityContext clientSecurityContext(DeviceIdentity identity) =>
    SecurityContext(withTrustedRoots: false)
      ..minimumTlsProtocolVersion = minimumTlsVersion
      ..useCertificateChainBytes(utf8.encode(identity.certificatePem))
      ..usePrivateKeyBytes(utf8.encode(identity.privateKeyPem));

/// TLS settings for a client that doesn't say who it is. For finding out who
/// answers at an address, and for pairing.
SecurityContext anonymousSecurityContext() =>
    SecurityContext(withTrustedRoots: false)
      ..minimumTlsProtocolVersion = minimumTlsVersion;

/// Device ID of the client that sent [request], or `null` if the client sent
/// no certificate. The caller must still check that the ID is a paired device.
String? clientDeviceId(HttpRequest request) {
  final certificate = request.certificate;
  return certificate == null
      ? null
      : deviceIdFromCertificateDer(certificate.der);
}

import 'dart:async';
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
/// certificate and trusts nobody by default, so every server certificate goes
/// through the pinning callback (see [pinnedHttpClient]).
SecurityContext clientSecurityContext(DeviceIdentity identity) =>
    SecurityContext(withTrustedRoots: false)
      ..minimumTlsProtocolVersion = minimumTlsVersion
      ..useCertificateChainBytes(utf8.encode(identity.certificatePem))
      ..usePrivateKeyBytes(utf8.encode(identity.privateKeyPem));

/// An [HttpClient] for talking to one peer.
///
/// It presents [identity]'s certificate and accepts the server only if the
/// server's key matches [serverDeviceId]. Because the client trusts no CA,
/// every new connection is checked here before any request data is sent.
HttpClient pinnedHttpClient(
  DeviceIdentity identity, {
  required String serverDeviceId,
}) => HttpClient(context: clientSecurityContext(identity))
  ..connectionTimeout = const Duration(seconds: 5)
  ..idleTimeout = const Duration(seconds: 30)
  ..badCertificateCallback = (certificate, host, port) =>
      deviceIdFromCertificateDer(certificate.der) == serverDeviceId;

/// Device ID of the client that sent [request], or `null` if the client sent
/// no certificate. The caller must still check that the ID is a paired device.
String? clientDeviceId(HttpRequest request) {
  final certificate = request.certificate;
  return certificate == null
      ? null
      : deviceIdFromCertificateDer(certificate.der);
}

/// Connects to `host:port`, reads the server's device ID from its certificate
/// and disconnects without sending anything.
///
/// For "who is at this address?" checks before pairing. Never send data to a
/// server whose ID you only learned this way. Throws an [IOException], usually
/// a [SocketException], if nothing answers.
Future<String> peekServerDeviceId(String host, int port) async {
  String? seen;
  try {
    final socket = await SecureSocket.connect(
      host,
      port,
      context: SecurityContext(withTrustedRoots: false),
      timeout: const Duration(seconds: 5),
      onBadCertificate: (certificate) {
        seen = deviceIdFromCertificateDer(certificate.der);
        return false; // Abort the handshake: we only wanted the certificate.
      },
    );
    // Only reached if the certificate was trusted without our callback,
    // which can't happen with an empty trust store.
    socket.destroy();
  } on IOException {
    // Aborting the handshake above ends up here, and that's expected. Without
    // a certificate it's a real failure: nobody listening, a firewall, a
    // timeout.
    if (seen == null) rethrow;
  }
  final id = seen;
  if (id == null) {
    throw StateError('No TLS certificate received from $host:$port');
  }
  return id;
}

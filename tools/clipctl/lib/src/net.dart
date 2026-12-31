import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clip_core/clip_core.dart';

import 'store.dart';

/// Largest request body the server accepts (Phase 0: text only).
const maxBodyBytes = 1024 * 1024;

/// A clip that arrived from a trusted device.
class ReceivedClip {
  ReceivedClip({required this.fromDeviceId, required this.text});

  final String fromDeviceId;
  final String text;
  final DateTime receivedAt = DateTime.now();
}

/// The HTTPS server side of a clipctl device (Phase 0 subset of API v1).
///
/// * `GET /v1/info`: anyone. Protocol version and device ID.
/// * `POST /v1/clips`: trusted devices only. Body `{"text": "..."}`.
class ClipServer {
  ClipServer._(this._http, this._clips);

  static Future<ClipServer> start({
    required DeviceIdentity identity,
    required Map<String, String> trusted,
    int port = AppIds.defaultPort,
    InternetAddress? address,
  }) async {
    final http = await HttpServer.bindSecure(
      address ?? InternetAddress.anyIPv4,
      port,
      serverSecurityContext(identity, trustedPeerCertificates: trusted.values),
      requestClientCertificate: true,
    );
    final clips = StreamController<ReceivedClip>.broadcast();
    final trustedIds = trusted.keys.toSet();
    http.listen((request) => _handle(request, identity, trustedIds, clips));
    return ClipServer._(http, clips);
  }

  final HttpServer _http;
  final StreamController<ReceivedClip> _clips;

  /// Clips received from trusted devices.
  Stream<ReceivedClip> get clips => _clips.stream;

  int get port => _http.port;

  Future<void> close() async {
    await _http.close(force: true);
    await _clips.close();
  }
}

Future<void> _handle(
  HttpRequest request,
  DeviceIdentity me,
  Set<String> trustedIds,
  StreamController<ReceivedClip> clips,
) async {
  final response = request.response;
  try {
    final peer = clientDeviceId(request);
    final trusted = peer != null && trustedIds.contains(peer);
    switch ((request.method, request.uri.path)) {
      case ('GET', '/v1/info'):
        _json(response, HttpStatus.ok, {
          'protocol': AppIds.protocolVersion,
          'deviceId': me.deviceId,
          // Names are only shared with paired devices.
          if (trusted) 'name': me.name,
        });
      case ('POST', '/v1/clips'):
        if (!trusted) {
          _json(response, HttpStatus.forbidden, {'error': 'not_paired'});
          break;
        }
        final body = await _readBody(request);
        if (body == null) {
          _json(response, HttpStatus.requestEntityTooLarge, {
            'error': 'too_large',
          });
          break;
        }
        final text = (jsonDecode(body) as Map<String, Object?>)['text'];
        if (text is! String) {
          _json(response, HttpStatus.badRequest, {'error': 'text_missing'});
          break;
        }
        clips.add(ReceivedClip(fromDeviceId: peer, text: text));
        _json(response, HttpStatus.ok, {'received': true});
      default:
        _json(response, HttpStatus.notFound, {'error': 'not_found'});
    }
  } on FormatException {
    _json(response, HttpStatus.badRequest, {'error': 'bad_json'});
  }
  await response.close();
}

/// Reads the request body as UTF-8, or returns null if it's too large.
Future<String?> _readBody(HttpRequest request) async {
  final bytes = <int>[];
  await for (final chunk in request) {
    bytes.addAll(chunk);
    if (bytes.length > maxBodyBytes) return null;
  }
  return utf8.decode(bytes);
}

void _json(HttpResponse response, int status, Map<String, Object?> body) {
  response
    ..statusCode = status
    ..headers.contentType = ContentType.json
    ..write(jsonEncode(body));
}

/// Device ID of whatever answers at `host:port`, with a readable error if
/// nothing does. Reads the certificate only and sends no data.
Future<String> findDevice(String host, int port) async {
  try {
    return await peekServerDeviceId(host, port);
  } on SocketException catch (e) {
    throw ClipctlException(
      'No answer from $host:$port (${e.osError?.message ?? e.message}). '
      'Check that "clipctl serve" is running there, and that its firewall '
      'allows clipctl on private networks.',
    );
  }
}

/// Sends [text] to the trusted device at `host:port`.
///
/// Reads the server's device ID first and refuses unless it's trusted. The
/// real connection then pins that ID, so a different device can't slip in
/// between the two steps.
Future<String> sendText({
  required DeviceIdentity identity,
  required Map<String, String> trusted,
  required String host,
  int port = AppIds.defaultPort,
  required String text,
}) async {
  final serverId = await findDevice(host, port);
  if (!trusted.containsKey(serverId)) {
    throw ClipctlException(
      'The device at $host:$port (${serverId.substring(0, 8)}) is not '
      'trusted. Copy its certificate.pem here and run '
      '"clipctl trust <file>" first.',
    );
  }
  final client = pinnedHttpClient(identity, serverDeviceId: serverId);
  try {
    final request = await client.postUrl(
      Uri(scheme: 'https', host: host, port: port, path: '/v1/clips'),
    );
    request.headers.contentType = ContentType.json;
    request.write(
      jsonEncode({
        'text': text,
        'sentAt': DateTime.now().toUtc().toIso8601String(),
      }),
    );
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    if (response.statusCode != HttpStatus.ok) {
      throw ClipctlException(
        'The device answered ${response.statusCode}: $body',
      );
    }
    return serverId;
  } finally {
    client.close();
  }
}

/// Parses `host`, `host:port`, `[ipv6]` or `[ipv6]:port`.
(String host, int port) parseHostPort(
  String value, {
  int defaultPort = AppIds.defaultPort,
}) {
  final bracketed = RegExp(r'^\[([^\]]+)\](?::(\d+))?$').firstMatch(value);
  if (bracketed != null) {
    return (bracketed[1]!, int.parse(bracketed[2] ?? '$defaultPort'));
  }
  final parts = value.split(':');
  if (parts.length == 2) {
    final port = int.tryParse(parts[1]);
    if (port == null || port < 1 || port > 65535) {
      throw ClipctlException('Bad port in "$value".');
    }
    return (parts[0], port);
  }
  // A bare host, or an unbracketed IPv6 address without a port.
  return (value, defaultPort);
}

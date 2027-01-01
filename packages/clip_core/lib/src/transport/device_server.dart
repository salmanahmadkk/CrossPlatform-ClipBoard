import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../identity.dart';
import '../node/messages.dart';
import 'device_client.dart';
import 'tls.dart';

/// One request from another device.
final class Call {
  const Call({required this.deviceId, required this.from, required this.body});

  /// The device that is calling, known from its certificate. Null if it
  /// didn't show one.
  final String? deviceId;

  final InternetAddress from;

  /// Empty for `GET`.
  final Fields body;
}

/// The answer to a [Call].
final class Reply {
  const Reply(this.body) : status = HttpStatus.ok;

  Reply.error(this.status, String code) : body = {'error': code};

  final int status;
  final Map<String, Object?> body;
}

/// What the server does with one kind of request.
final class Route {
  const Route(this.handler, {this.forEveryone = false, this.maxBody = 16384});

  final FutureOr<Reply> Function(Call call) handler;

  /// False: only paired devices get through.
  final bool forEveryone;

  /// The largest request body, in bytes.
  final int maxBody;
}

/// The HTTPS server of a device (docs/PROTOCOL.md).
class DeviceServer {
  DeviceServer._(
    this._http,
    this._context,
    this._routes,
    this._isPaired,
    this._log,
  );

  /// Starts listening on [port], or on any free port if that one is taken.
  ///
  /// [routes] are named like `POST /v1/clips`.
  static Future<DeviceServer> start({
    required DeviceIdentity identity,
    required Iterable<String> trustedCertificates,
    required bool Function(String deviceId) isPaired,
    required Map<String, Route> routes,
    required int port,
    InternetAddress? address,
    void Function(String message)? log,
  }) async {
    final context = serverSecurityContext(
      identity,
      trustedPeerCertificates: trustedCertificates,
    );
    Future<HttpServer> bind(int port) => HttpServer.bindSecure(
      address ?? InternetAddress.anyIPv4,
      port,
      context,
      requestClientCertificate: true,
    );
    HttpServer http;
    try {
      http = await bind(port);
    } on SocketException catch (error) {
      log?.call('Port $port is taken, using another one ($error)');
      http = await bind(0);
    }
    http
      ..idleTimeout = const Duration(seconds: 30)
      ..serverHeader = null;
    final server = DeviceServer._(http, context, routes, isPaired, log);
    http.listen(
      (request) => unawaited(server._answer(request)),
      // For example a port scanner that hangs up halfway.
      onError: (Object error) => log?.call('Connection failed: $error'),
    );
    return server;
  }

  final HttpServer _http;
  final SecurityContext _context;
  final Map<String, Route> _routes;
  final bool Function(String deviceId) _isPaired;
  final void Function(String message)? _log;

  int get port => _http.port;

  /// Lets a newly paired device connect, without a restart.
  void trust(String certificatePem) =>
      _context.setTrustedCertificatesBytes(utf8.encode(certificatePem));

  Future<void> close() => _http.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    try {
      final reply = await _handle(request);
      final bytes = utf8.encode(jsonEncode(reply.body));
      request.response
        ..statusCode = reply.status
        ..headers.contentType = ContentType.json
        ..contentLength = bytes.length
        ..add(bytes);
      await request.response.close();
    } on IOException catch (error) {
      _log?.call('The caller went away: $error');
    } on OSError catch (error) {
      _log?.call('The caller went away: $error');
    }
  }

  Future<Reply> _handle(HttpRequest request) async {
    final route = _routes['${request.method} ${request.uri.path}'];
    if (route == null) return Reply.error(HttpStatus.notFound, 'not_found');

    final deviceId = clientDeviceId(request);
    bool mayCall() =>
        route.forEveryone || (deviceId != null && _isPaired(deviceId));
    // Before the body is read.
    if (!mayCall()) return _notPaired();

    try {
      final bytes = request.contentLength > route.maxBody
          ? null
          : await readAtMost(
              request.timeout(const Duration(seconds: 10)),
              route.maxBody,
            );
      if (bytes == null) {
        return Reply.error(HttpStatus.requestEntityTooLarge, 'too_large');
      }
      // The user may have removed the device while it was sending.
      if (!mayCall()) return _notPaired();
      return await route.handler(
        Call(
          deviceId: deviceId,
          from: request.connectionInfo!.remoteAddress,
          body: request.method == 'GET'
              ? Fields(const {})
              : Fields.parse(bytes),
        ),
      );
    } on BadMessage catch (error) {
      _log?.call('${request.uri.path}: $error');
      return Reply.error(HttpStatus.badRequest, 'bad_request');
    } on TimeoutException {
      return Reply.error(HttpStatus.requestTimeout, 'too_slow');
    } on IOException {
      rethrow;
    } on OSError {
      rethrow;
    } on Object catch (error) {
      _log?.call('${request.uri.path} failed: $error');
      return Reply.error(HttpStatus.internalServerError, 'failed');
    }
  }

  static Reply _notPaired() => Reply.error(HttpStatus.forbidden, 'not_paired');
}

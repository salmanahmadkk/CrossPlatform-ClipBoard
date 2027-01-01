import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../endpoint.dart';
import '../node/messages.dart';
import 'connect.dart';

/// The device answered, but with an error. Trying again won't help.
class DeviceRefused implements Exception {
  const DeviceRefused(this.status, this.code);

  /// HTTP status.
  final int status;

  /// What the device calls the error, for example `not_paired`.
  final String code;

  @override
  String toString() => 'DeviceRefused: $status $code';
}

/// Sends requests to one device over HTTPS.
///
/// Connections are kept open for a moment, so copies in quick succession
/// don't each need a new one.
class DeviceClient {
  DeviceClient({
    required this.context,
    required this.endpoints,
    required this.accept,
    this.onConnected,
  });

  /// Our certificate, if the device should know who is calling.
  final SecurityContext context;

  /// Where the device may be, the best address first. Asked anew for every
  /// connection.
  final Iterable<Endpoint> Function() endpoints;

  /// Whether a device ID is the device we want to talk to.
  final bool Function(String deviceId) accept;

  /// Called with each new connection.
  final void Function(DeviceConnection connection)? onConnected;

  HttpClient? _http;
  bool _closed = false;

  Future<Fields> get(String path) =>
      _send(_Request('GET', path, null, const Duration(seconds: 3)));

  /// [body] is called when the connection is up, right before sending. The
  /// device then has [patience] to answer, plus time for a large body.
  Future<Fields> post(
    String path,
    Map<String, Object?> Function() body, {
    Duration patience = const Duration(seconds: 3),
  }) => _send(_Request('POST', path, body, patience));

  Future<Fields> _send(_Request request) async {
    try {
      return await _sendOnce(request);
    } on DeviceUnreachable catch (error) {
      // A connection that was still open from last time may have died since,
      // for example while the computer was asleep. Try once with a new one.
      if (!error.connected || _closed) rethrow;
      return await _sendOnce(request);
    }
  }

  Future<Fields> _sendOnce(_Request request) async {
    if (_closed) throw const DeviceUnreachable('closed');
    final http = _http ??= _newHttpClient();
    try {
      return await _exchange(http, request);
    } on Exception catch (error) {
      if (!_isNetworkError(error)) rethrow;
      _drop(http);
      throw DeviceUnreachable('$error', connected: true);
    }
  }

  Future<Fields> _exchange(HttpClient http, _Request call) async {
    final request = await http.openUrl(
      call.method,
      // The host is only a label: the connection goes to one of [endpoints].
      Uri(scheme: 'https', host: 'device', path: call.path),
    );
    final bytes = switch (call.body) {
      null => const <int>[],
      final body => utf8.encode(jsonEncode(body())),
    };
    request
      ..followRedirects = false
      ..headers.contentType = ContentType.json
      ..contentLength = bytes.length
      ..add(bytes);
    // At least 200 KB per second, even on bad Wi-Fi.
    final sending = Duration(milliseconds: bytes.length ~/ 200);
    return _readAnswer(request).timeout(call.patience + sending);
  }

  Future<Fields> _readAnswer(HttpClientRequest request) async {
    final response = await request.close();
    final bytes = await readAtMost(response, 64 * 1024);
    if (bytes == null) throw const BadMessage('answer too long');
    final answer = Fields.parse(bytes);
    if (response.statusCode != HttpStatus.ok) {
      throw DeviceRefused(
        response.statusCode,
        answer.string('error', maxLength: 100),
      );
    }
    return answer;
  }

  HttpClient _newHttpClient() => HttpClient()
    ..idleTimeout = const Duration(seconds: 15)
    ..userAgent = null
    // Never through a proxy that is set up for the internet.
    ..findProxy = ((_) => 'DIRECT')
    ..connectionFactory = (_, _, _) async {
      final socket = _connect();
      // It can fail before the HttpClient listens. That is not "unhandled".
      socket.ignore();
      return ConnectionTask.fromSocket(socket, () {});
    };

  Future<Socket> _connect() async {
    final connection = await connectToFirst(
      endpoints(),
      context: context,
      accept: accept,
    );
    onConnected?.call(connection);
    return connection.socket;
  }

  static bool _isNetworkError(Exception error) =>
      error is IOException || error is OSError || error is TimeoutException;

  void _drop(HttpClient http) {
    http.close(force: true);
    if (identical(_http, http)) _http = null;
  }

  /// Forgets open connections. The next request makes a new one.
  void reset() {
    if (_http case final http?) _drop(http);
  }

  void close() {
    _closed = true;
    reset();
  }
}

final class _Request {
  const _Request(this.method, this.path, this.body, this.patience);

  final String method;
  final String path;
  final Map<String, Object?> Function()? body;
  final Duration patience;
}

/// Collects [stream], or returns null if it holds more than [limit] bytes.
Future<List<int>?> readAtMost(Stream<List<int>> stream, int limit) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    bytes.add(chunk);
    if (bytes.length > limit) return null;
  }
  return bytes.takeBytes();
}

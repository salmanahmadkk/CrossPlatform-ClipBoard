import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../endpoint.dart';
import '../identity.dart';

/// No device answered, or the connection broke before the answer came.
/// Trying again later can help.
class DeviceUnreachable implements Exception {
  const DeviceUnreachable(
    this.reason, {
    this.connected = false,
    this.noRoute = false,
  });

  /// For logs.
  final String reason;

  /// True if the right device answered, but the request then failed.
  final bool connected;

  /// True if the system says at once that there is no way to the device. If
  /// the device is surely there, this computer may not use the local network:
  /// macOS asks the user for that permission.
  final bool noRoute;

  @override
  String toString() => 'DeviceUnreachable: $reason';
}

/// An open TLS connection to a device.
final class DeviceConnection {
  const DeviceConnection({
    required this.socket,
    required this.endpoint,
    required this.certificate,
    required this.deviceId,
  });

  final SecureSocket socket;
  final Endpoint endpoint;

  /// The certificate (DER) of the key that the device has used.
  final Uint8List certificate;

  final String deviceId;
}

/// Connects to the first of [endpoints] that answers with a key [accept]
/// agrees to. Throws [DeviceUnreachable] if none does.
///
/// A device can have several addresses, for example Ethernet and Wi-Fi, and
/// some of them may not work from here. So this tries them in order, but
/// doesn't wait longer than [headStart] for one before it starts the next.
Future<DeviceConnection> connectToFirst(
  Iterable<Endpoint> endpoints, {
  required SecurityContext context,
  required bool Function(String deviceId) accept,
  Duration timeout = const Duration(seconds: 3),
  Duration headStart = const Duration(milliseconds: 250),
}) => _Race(endpoints.toList(), context, accept, timeout, headStart).run();

class _Race {
  _Race(
    this._waiting,
    this._context,
    this._accept,
    this._timeout,
    this._headStart,
  );

  final List<Endpoint> _waiting;
  final SecurityContext _context;
  final bool Function(String deviceId) _accept;
  final Duration _timeout;
  final Duration _headStart;

  final _winner = Completer<DeviceConnection>();
  final _failures = <String>[];
  bool _noRoute = false;
  int _running = 0;
  Timer? _nextStart;

  Future<DeviceConnection> run() {
    // The timeout of `SecureSocket.connect` covers only the TCP part.
    final deadline = Timer(_timeout, () {
      _failures.add('no answer in time');
      _giveUp();
    });
    _startNext();
    return _winner.future.whenComplete(() {
      deadline.cancel();
      _nextStart?.cancel();
    });
  }

  void _startNext() {
    _nextStart?.cancel();
    if (_winner.isCompleted) return;
    if (_waiting.isEmpty) {
      if (_running == 0) _giveUp();
      return;
    }
    unawaited(_attempt(_waiting.removeAt(0)));
    if (_waiting.isNotEmpty) _nextStart = Timer(_headStart, _startNext);
  }

  void _giveUp() {
    if (_winner.isCompleted) return;
    _winner.completeError(
      DeviceUnreachable(
        _failures.isEmpty ? 'no address known' : _failures.join('; '),
        noRoute: _noRoute,
      ),
    );
  }

  Future<void> _attempt(Endpoint endpoint) async {
    _running++;
    try {
      final socket = await SecureSocket.connect(
        endpoint.host,
        endpoint.port,
        context: _context,
        timeout: _timeout,
        // We trust no CA, so Dart asks about every server. Saying no here
        // keeps our own certificate from most strangers. But a yes proves
        // nothing: this is the last certificate that the server has sent, and
        // it can send the one of another device after its own.
        onBadCertificate: (last) => _isAccepted(_deviceIdOf(last.der)),
      );
      // This is the one whose key the server has used in the handshake.
      final certificate = socket.peerCertificate?.der;
      final deviceId = certificate == null ? null : _deviceIdOf(certificate);
      if (certificate == null || deviceId == null || !_isAccepted(deviceId)) {
        socket.destroy();
        _failures.add('$endpoint: passes itself off as another device');
      } else if (_winner.isCompleted) {
        socket.destroy(); // Another address was faster, or the time is up.
      } else {
        _winner.complete(
          DeviceConnection(
            socket: socket,
            endpoint: endpoint,
            certificate: certificate,
            deviceId: deviceId,
          ),
        );
      }
    } on Exception catch (error) {
      // Mostly an IOException, but a connection that is reset during the TLS
      // handshake throws a bare OSError, which is something else.
      _failures.add('$endpoint: $error');
      if (_isNoRoute(error)) _noRoute = true;
    }
    _running--;
    _startNext();
  }

  bool _isAccepted(String? deviceId) => deviceId != null && _accept(deviceId);

  /// "No route to host", on macOS, Linux and Windows.
  static bool _isNoRoute(Exception error) {
    final code = switch (error) {
      SocketException(:final osError) => osError?.errorCode,
      OSError(:final errorCode) => errorCode,
      _ => null,
    };
    return const {65, 113, 10065}.contains(code);
  }

  static String? _deviceIdOf(Uint8List certificate) {
    try {
      return deviceIdFromCertificateDer(certificate);
    } on Object {
      return null; // Not one of ours: some other HTTPS server.
    }
  }
}

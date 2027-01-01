import 'dart:async';
import 'dart:io';

import 'package:clip_core/clip_core.dart';

/// A network cable to a device, for tests: it passes everything on, until it
/// is pulled out.
class Cable {
  Cable._(this.target, this._server) {
    _server.listen(_connect);
  }

  static Future<Cable> to(Endpoint target) async =>
      Cable._(target, await ServerSocket.bind(InternetAddress.loopbackIPv4, 0));

  final Endpoint target;
  final ServerSocket _server;
  final _open = <_Wire>{};
  bool _pluggedIn = true;
  Duration _hold = Duration.zero;

  /// Connect here to reach [target] through the cable.
  Endpoint get endpoint => Endpoint('127.0.0.1', _server.port);

  Future<void> _connect(Socket near) async {
    if (!_pluggedIn) return near.destroy();
    final hold = _hold;
    _hold = Duration.zero;
    await Future<void>.delayed(hold);
    final Socket far;
    try {
      far = await Socket.connect(target.host, target.port);
    } on Exception {
      // Mostly a SocketException. But if the connection is reset at once, dart:io
      // throws a bare OSError.
      return near.destroy();
    }
    final wire = _Wire(near, far);
    _open.add(wire);
    unawaited(wire.done.whenComplete(() => _open.remove(wire)));
  }

  /// The next connection has to wait this long before anything gets through.
  void holdNext(Duration time) => _hold = time;

  /// Breaks all connections. New ones don't work either.
  void unplug() {
    _pluggedIn = false;
    for (final wire in _open.toList()) {
      wire.cut();
    }
  }

  void plugIn() => _pluggedIn = true;

  /// The connections that are open now stay open, but nothing gets through
  /// any more. New ones work.
  void freezeOpenConnections() {
    for (final wire in _open) {
      wire.frozen = true;
    }
  }

  Future<void> dispose() async {
    unplug();
    await _server.close();
  }
}

class _Wire {
  _Wire(this._near, this._far) {
    _pass(_near, _far);
    _pass(_far, _near);
  }

  final Socket _near;
  final Socket _far;
  final _done = Completer<void>();
  bool frozen = false;

  Future<void> get done => _done.future;

  void _pass(Socket from, Socket to) {
    from.done.ignore();
    from.listen(
      (data) {
        if (!frozen) to.add(data);
      },
      onError: (_) => _end(),
      onDone: _end,
    );
  }

  void _end() {
    if (!frozen) cut();
  }

  void cut() {
    _near.destroy();
    _far.destroy();
    if (!_done.isCompleted) _done.complete();
  }
}

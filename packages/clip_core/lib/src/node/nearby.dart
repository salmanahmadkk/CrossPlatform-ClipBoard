import 'dart:async';

import '../endpoint.dart';
import '../transport/connect.dart';
import '../transport/device_client.dart';
import '../transport/tls.dart';
import 'messages.dart';
import 'retry_loop.dart';

/// A device advertising CrossPlatform ClipBoard on the local network.
///
/// The advertisement only holds a random name and the protocol version. Who
/// it is, is learned later, over TLS.
final class NearbyDevice {
  const NearbyDevice({
    required this.instanceName,
    required this.addresses,
    required this.port,
    this.hostname,
    this.protocolVersion,
  });

  /// Random name from the advertisement (not the user's name for the device).
  final String instanceName;
  final List<String> addresses;
  final String? hostname;
  final int port;
  final int? protocolVersion;

  List<Endpoint> get endpoints => [
    for (final address in addresses)
      // Our servers listen on IPv4.
      if (!address.contains(':')) Endpoint(address, port),
  ];

  bool sameAs(NearbyDevice other) =>
      instanceName == other.instanceName &&
      port == other.port &&
      addresses.join(' ') == other.addresses.join(' ');
}

/// A nearby device that is ready to pair right now.
final class PairingCandidate {
  const PairingCandidate({
    required this.deviceId,
    required this.name,
    required this.endpoints,
  });

  final String deviceId;

  /// What the device calls itself. Not proven until pairing is done.
  final String name;
  final List<Endpoint> endpoints;
}

/// Keeps track of the devices on the network and finds out who they are.
class Nearby {
  Nearby({
    required this._ownDeviceId,
    required this._retryPauses,
    required this._onIdentified,
    required this._onLost,
    required this._onCandidatesChanged,
  });

  final String _ownDeviceId;
  final List<Duration> _retryPauses;

  /// A device was found, or found at another address.
  final void Function(String deviceId, Endpoint endpoint) _onIdentified;
  final void Function(String deviceId) _onLost;
  final void Function() _onCandidatesChanged;

  final _seen = <String, _Seen>{};
  List<PairingCandidate> _candidates = const [];
  Timer? _asking;

  /// Devices on which the user has pairing open. Only kept up to date while
  /// [askForNames] is on.
  List<PairingCandidate> get candidates => _candidates;

  /// Takes the current list from discovery.
  void update(List<NearbyDevice> devices) {
    final names = {for (final device in devices) device.instanceName};
    for (final gone in _seen.keys.toSet().difference(names)) {
      final seen = _seen.remove(gone)!..identifying.stop();
      final deviceId = seen.deviceId;
      // After a restart, a device is seen under its new name before its old
      // one disappears.
      if (deviceId != null &&
          !_seen.values.any((s) => s.deviceId == deviceId)) {
        _onLost(deviceId);
      }
    }
    for (final device in devices) {
      final before = _seen[device.instanceName];
      if (before != null && before.device.sameAs(device)) continue;
      before?.identifying.stop();
      final seen = _seen[device.instanceName] = _Seen(device);
      seen.identifying = RetryLoop(
        job: () => _identify(seen),
        pauses: _retryPauses,
      )..start();
    }
  }

  /// Finds out again who the devices are, for example on another network.
  void lookAgain() {
    final devices = [for (final seen in _seen.values) seen.device];
    _forgetAll();
    update(devices);
  }

  void _forgetAll() {
    for (final seen in _seen.values) {
      seen.identifying.stop();
    }
    _seen.clear();
  }

  Future<bool> _identify(_Seen seen) async {
    try {
      final connection = await connectToFirst(
        seen.device.endpoints,
        context: anonymousSecurityContext(),
        accept: (_) => true,
      );
      connection.socket.destroy();
      if (!identical(_seen[seen.device.instanceName], seen)) return true;
      seen.deviceId = connection.deviceId;
      if (connection.deviceId != _ownDeviceId) {
        _onIdentified(connection.deviceId, connection.endpoint);
      }
      return true;
    } on DeviceUnreachable {
      return false;
    }
  }

  /// While pairing is open here, asks the devices nearby every [interval] if
  /// it is open there too. Only then do they tell their names.
  void askForNames(bool on, {Duration interval = const Duration(seconds: 2)}) {
    if (on == (_asking != null)) return;
    if (on) {
      _asking = Timer.periodic(interval, (_) => unawaited(_askAll()));
      unawaited(_askAll());
    } else {
      _asking?.cancel();
      _asking = null;
      _setCandidates(const []);
    }
  }

  Future<void> _askAll() async {
    final round = _asking;
    final answers = await Future.wait(_seen.values.toList().map(_ask));
    if (round == null || !identical(round, _asking)) return;
    final byId = {
      for (final candidate in answers.nonNulls) candidate.deviceId: candidate,
    };
    _setCandidates(List.unmodifiable(byId.values));
  }

  void _setCandidates(List<PairingCandidate> candidates) {
    String key(List<PairingCandidate> list) =>
        list.map((c) => [c.deviceId, c.name, ...c.endpoints].join(' ')).join();
    final changed = key(candidates) != key(_candidates);
    _candidates = candidates;
    if (changed) _onCandidatesChanged();
  }

  Future<PairingCandidate?> _ask(_Seen seen) async {
    if (seen.deviceId == _ownDeviceId) return null;
    String? deviceId;
    final client = DeviceClient(
      context: anonymousSecurityContext(),
      endpoints: () => seen.device.endpoints,
      accept: (id) => id != _ownDeviceId,
      onConnected: (connection) => deviceId = connection.deviceId,
    );
    try {
      final info = DeviceInfo.fromJson(await client.get('/v1/info'));
      final name = info.name;
      if (!info.pairing || name == null) return null;
      return PairingCandidate(
        deviceId: deviceId!, // From its certificate, not what it says.
        name: name,
        endpoints: seen.device.endpoints,
      );
    } on Exception {
      return null;
    } finally {
      client.close();
    }
  }

  void close() {
    _asking?.cancel();
    _asking = null;
    _forgetAll();
  }
}

class _Seen {
  _Seen(this.device);

  final NearbyDevice device;
  late final RetryLoop identifying;

  /// Known once it has answered.
  String? deviceId;
}

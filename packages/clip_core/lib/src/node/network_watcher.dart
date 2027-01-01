import 'dart:async';
import 'dart:io';

/// Notices when this computer wakes up, or joins another network.
///
/// Neither Dart nor Flutter reports this on every platform, so this looks
/// every few seconds: a long gap since the last look means that the computer
/// was asleep.
class NetworkWatcher {
  NetworkWatcher({
    required this._onChange,
    this.interval = const Duration(seconds: 5),
    Future<Set<String>> Function()? addresses,
    DateTime Function()? now,
  }) : _readAddresses = addresses ?? localAddresses,
       _now = now ?? DateTime.now;

  final void Function() _onChange;
  final Duration interval;
  final Future<Set<String>> Function() _readAddresses;
  final DateTime Function() _now;

  Timer? _timer;
  DateTime? _lastLook;
  Set<String>? _addresses;

  void start() {
    _timer ??= Timer.periodic(interval, (_) => unawaited(look()));
    unawaited(look());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Runs by itself every [interval]. Public for tests.
  Future<void> look() async {
    final lastLook = _lastLook;
    final time = _lastLook = _now();
    final wokeUp = lastLook != null && time.difference(lastLook) > interval * 4;

    final Set<String> addresses;
    try {
      addresses = await _readAddresses();
    } on OSError {
      return;
    } on IOException {
      return;
    }
    final before = _addresses;
    _addresses = addresses;
    final moved =
        before != null &&
        (before.length != addresses.length || !before.containsAll(addresses));
    if (_timer != null && (wokeUp || moved)) _onChange();
  }
}

/// The IPv4 addresses of this device in its local networks.
Future<Set<String>> localAddresses() async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  );
  return {
    for (final interface in interfaces)
      for (final address in interface.addresses) address.address,
  };
}

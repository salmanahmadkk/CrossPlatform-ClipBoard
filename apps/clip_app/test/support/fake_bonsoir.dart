import 'dart:async';

import 'package:bonsoir/bonsoir.dart';

/// Stands in for the native Bonjour/mDNS service.
class FakeBonsoir extends BonsoirPlatformInterface {
  /// The latest search.
  FakeDiscovery discovery = FakeDiscovery();

  /// How many searches there were so far.
  int searches = 0;

  /// Every advertisement so far, the latest last.
  final advertised = <BonsoirService>[];

  /// Like macOS while it waits for the user's permission: nothing starts
  /// until this completes.
  Completer<void>? permission;

  /// The latest advertisement.
  late FakeAction<BonsoirBroadcastEvent> broadcast;

  @override
  BonsoirAction<BonsoirBroadcastEvent> createBroadcastAction(
    BonsoirService service, {
    bool printLogs = false,
  }) {
    advertised.add(service);
    return broadcast = FakeAction(permission: permission);
  }

  @override
  BonsoirAction<BonsoirDiscoveryEvent> createDiscoveryAction(
    String type, {
    bool printLogs = false,
  }) {
    searches++;
    return discovery = FakeDiscovery();
  }
}

class FakeAction<T extends BonsoirEvent> extends BonsoirAction<T> {
  FakeAction({this.permission});

  final Completer<void>? permission;
  final events = StreamController<T>.broadcast();

  @override
  Stream<T> get eventStream => events.stream;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> start() async => permission?.future;

  @override
  Future<void> stop() => events.close();

  @override
  bool get isReady => true;

  @override
  bool get isStopped => events.isClosed;
}

class FakeDiscovery extends FakeAction<BonsoirDiscoveryEvent>
    with ServiceResolver {
  /// Names of the services the app asked to resolve.
  final resolveRequests = <String>[];

  @override
  void resolveService(BonsoirService service) =>
      resolveRequests.add(service.name);

  @override
  bool supportsMdnsHostname() => true;
}

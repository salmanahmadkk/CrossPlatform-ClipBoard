import 'dart:async';
import 'dart:io';

import '../app_ids.dart';
import '../identity.dart';
import '../paired_device.dart';
import '../pairing/pairing.dart';
import '../sync/clip.dart';
import '../sync/sync_engine.dart';
import '../transport/device_server.dart';
import 'device_clipboard.dart';
import 'device_store.dart';
import 'messages.dart';
import 'nearby.dart';
import 'peer_link.dart';

/// Something the user may want to see.
sealed class NodeEvent {
  const NodeEvent();
}

/// A copy made here has arrived at [device].
final class ClipSent extends NodeEvent {
  const ClipSent(this.device, this.clip, this.result);

  final PairedDevice device;
  final Clip clip;
  final ClipResult result;
}

/// A copy made here never arrived at [device], and we stopped trying.
final class ClipNotSent extends NodeEvent {
  const ClipNotSent(this.device, this.clip);

  final PairedDevice device;
  final Clip clip;
}

/// A copy made on [device] arrived here.
final class ClipReceived extends NodeEvent {
  const ClipReceived(this.device, this.clip, this.result);

  final PairedDevice device;
  final Clip clip;
  final ClipResult result;
}

/// A copy made here is on its way to all paired devices.
final class CopyShared extends NodeEvent {
  const CopyShared(this.clip);

  final Clip clip;
}

/// A copy made here stays here.
final class CopyKept extends NodeEvent {
  const CopyKept(this.reason);

  final KeepReason reason;
}

/// The list of paired devices changed, or how one of them is doing.
final class PeersChanged extends NodeEvent {
  const PeersChanged();
}

/// Pairing moved on, or another device nearby is ready to pair.
final class PairingChanged extends NodeEvent {
  const PairingChanged();
}

/// What became of a copy that the user has sent with a button.
final class SendReport {
  const SendReport.kept(KeepReason this.kept) : results = const [];

  const SendReport.sent(this.results) : kept = null;

  /// Why it stayed on this device. Null if it was sent.
  final KeepReason? kept;

  /// What each paired device did with it.
  final List<SendResult> results;
}

/// What became of a copy on one paired device.
typedef SendResult = ({
  String deviceName,

  /// Null if the device hasn't got the copy, at least not yet.
  ClipResult? result,
  PeerStatus status,
});

/// This device: its server, its clipboard, and the devices it is paired with.
///
/// It doesn't search the network by itself: feed [updateNearby] with what
/// discovery finds, and call [reconnect] when the computer wakes up.
class ClipNode implements PeerLinkOwner {
  ClipNode({
    required this.identity,
    required this._store,
    required this._clipboard,
    this.rules = const SyncRules(),
    this.retryPauses = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 15),
      Duration(seconds: 30),
    ],
    DateTime Function()? now,
    this._log,
  }) : _now = now ?? DateTime.now;

  @override
  final DeviceIdentity identity;
  final DeviceStore _store;
  final DeviceClipboard _clipboard;
  final SyncRules rules;
  @override
  final List<Duration> retryPauses;
  final DateTime Function() _now;

  /// For troubleshooting. Never gets any clipboard text.
  final void Function(String message)? _log;

  late final _engine = SyncEngine(
    deviceId: identity.deviceId,
    write: _clipboard.write,
    rules: rules,
    now: _now,
  );
  late final pairing = Pairing(
    identity: identity,
    ownPort: () => port,
    onPaired: _addDevice,
  );
  late final _nearby = Nearby(
    ownDeviceId: identity.deviceId,
    retryPauses: retryPauses,
    onIdentified: (id, endpoint) => _links[id]?.foundAt(endpoint),
    onLost: (id) => _links[id]?.lost(),
    onCandidatesChanged: () => _tell(const PairingChanged()),
  );

  final _links = <String, PeerLink>{};
  final _events = StreamController<NodeEvent>.broadcast();
  final _subscriptions = <StreamSubscription<void>>[];
  DeviceServer? _server;
  Timer? _saving;

  Stream<NodeEvent> get events => _events.stream;

  @override
  int get port => _server!.port;

  /// The paired devices.
  List<PeerLink> get peers => List.unmodifiable(_links.values);

  /// Devices nearby on which the user has pairing open, while it is open here.
  List<PairingCandidate> get candidates => _nearby.candidates;

  /// While true, nothing is sent and nothing received reaches the clipboard.
  /// Stays that way after a restart.
  bool get paused => _engine.paused;
  set paused(bool value) {
    _engine.paused = value;
    try {
      _store.savePaused(value);
    } on FileSystemException catch (error) {
      _log?.call('The pause could not be saved: $error');
    }
    if (!value) return;
    for (final link in _links.values) {
      link.dropClip();
    }
  }

  /// Starts listening for other devices, and for copies on this one.
  Future<void> start({
    int port = AppIds.defaultPort,
    InternetAddress? address,
  }) async {
    _engine.paused = _store.loadPaused();
    for (final device in _store.loadDevices()) {
      _links[device.id] = PeerLink(this, device);
    }
    _server = await DeviceServer.start(
      identity: identity,
      trustedCertificates: [
        for (final link in _links.values) link.device.certificatePem,
      ],
      isPaired: _links.containsKey,
      port: port,
      address: address,
      log: _log,
      routes: {
        'GET /v1/info': Route(_onInfo, forEveryone: true),
        'POST /v1/pair/start': Route(pairing.onStart, forEveryone: true),
        'POST /v1/pair/reveal': Route(pairing.onReveal, forEveryone: true),
        'POST /v1/pair/answer': Route(pairing.onAnswer, forEveryone: true),
        'POST /v1/hello': Route(_onHello),
        // Room for the longest text, even if JSON has to escape all of it.
        'POST /v1/clips': Route(
          _onClip,
          maxBody: 6 * rules.maxCharacters + 1024,
        ),
      },
    );
    _subscriptions
      ..add(
        _clipboard.copies.listen(
          _onCopy,
          onError: (Object error) => _log?.call('Clipboard: $error'),
        ),
      )
      ..add(
        pairing.changes.listen((state) {
          _nearby.askForNames(state is PairingOpen);
          _tell(const PairingChanged());
        }),
      );
    checkPeers();
  }

  /// The devices that discovery finds right now.
  void updateNearby(List<NearbyDevice> devices) => _nearby.update(devices);

  /// The computer was asleep, or is on another network now.
  void reconnect() {
    _nearby.lookAgain();
    for (final link in _links.values) {
      link.reconnect();
    }
  }

  /// Asks the paired devices if they are there. For when the user looks.
  void checkPeers() {
    for (final link in _links.values) {
      link.sayHello();
    }
  }

  /// Sends [copy] to all paired devices because the user asks for it, and says
  /// who has got it.
  ///
  /// Doesn't wait longer than [patience], and once one device has answered, no
  /// longer than [grace] for the others. They may be switched off.
  Future<SendReport> sendNow(
    LocalCopy copy, {
    Duration patience = const Duration(seconds: 4),
    Duration grace = const Duration(seconds: 1),
  }) async {
    final OutgoingClip outgoing;
    switch (_engine.sendNow(copy)) {
      case KeepCopy(:final reason):
        return SendReport.kept(reason);
      case SendCopy(outgoing: final toSend):
        outgoing = toSend;
    }
    _tell(CopyShared(outgoing.clip));
    final links = [..._links.values];
    final results = <PeerLink, ClipResult>{};
    final answered = Completer<void>();
    final tries = [
      for (final link in links)
        link.send(outgoing).then((result) {
          if (result == null) return;
          results[link] = result;
          if (!answered.isCompleted) answered.complete();
        }),
    ];
    await Future.any([
      Future.wait(tries),
      answered.future.then((_) => Future<void>.delayed(grace)),
      Future<void>.delayed(patience),
    ]);
    return SendReport.sent([
      for (final link in links)
        (
          deviceName: link.device.name,
          result: results[link],
          status: link.status,
        ),
    ]);
  }

  /// Ends the pairing with a device. It can't send or get clips any more.
  void forget(String deviceId) {
    final link = _links.remove(deviceId);
    if (link == null) return;
    link.close();
    // The TLS layer trusts its certificate until the next start, but every
    // request is checked against [_links] too.
    _save();
    _tell(const PeersChanged());
  }

  Future<void> stop() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await pairing.dispose();
    _nearby.close();
    for (final link in _links.values) {
      link.close();
    }
    if (_saving != null) _save();
    _saving?.cancel();
    await _server?.close();
    await _events.close();
  }

  void _onCopy(LocalCopy copy) {
    switch (_engine.copied(copy)) {
      case SendCopy(:final outgoing):
        _tell(CopyShared(outgoing.clip));
        for (final link in _links.values) {
          unawaited(link.send(outgoing));
        }
      case KeepCopy(reason: .fromSync || .repeated):
        break;
      case KeepCopy(:final reason):
        _tell(CopyKept(reason));
    }
  }

  void _addDevice(PairedDevice device) {
    _links.remove(device.id)?.close();
    _server!.trust(device.certificatePem);
    _links[device.id] = PeerLink(this, device)..sayHello();
    _save();
    _tell(const PeersChanged());
  }

  void _save() {
    _saving?.cancel();
    _saving = null;
    try {
      _store.saveDevices(_links.values.map((link) => link.device));
    } on FileSystemException catch (error) {
      // On Windows, a virus scanner may have the file open for a moment.
      _log?.call('The paired devices could not be saved: $error');
      _saving = Timer(const Duration(seconds: 5), _save);
    }
  }

  void _tell(NodeEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  // Requests from other devices.

  Reply _onInfo(Call call) => Reply(
    DeviceInfo(
      deviceId: identity.deviceId,
      pairing: pairing.isOpen,
      name: pairing.isOpen || _links.containsKey(call.deviceId)
          ? identity.name
          : null,
    ).toJson(),
  );

  Future<Reply> _onHello(Call call) async {
    final hello = Hello.fromJson(call.body);
    clock.observe(hello.clock);
    final reachable = await _links[call.deviceId]!.helloFrom(call.from, hello);
    return Reply(
      HelloReply(
        name: identity.name,
        clock: clock.last,
        reachable: reachable,
      ).toJson(),
    );
  }

  Future<Reply> _onClip(Call call) async {
    final sender = _links[call.deviceId]!.device;
    final message = ClipMessage.fromJson(call.body);
    // A device only sends what was copied on it.
    if (message.origin != sender.id) {
      throw const BadMessage('the clip is from another device');
    }
    final text = message.text;
    if (text == null) {
      return Reply(const ClipReply(.unsupported).toJson());
    }
    if (text.length > rules.maxCharacters) {
      return Reply.error(HttpStatus.requestEntityTooLarge, 'too_large');
    }
    final clip = Clip(
      id: message.id,
      origin: message.origin,
      clock: message.clock,
      text: text,
    );
    final result = await _engine.received(clip, message.age);
    _links[sender.id]?.heardFrom();
    _tell(ClipReceived(sender, clip, result));
    return Reply(ClipReply(result).toJson());
  }

  // What the links need.

  @override
  HybridClock get clock => _engine.clock;

  @override
  Duration get maxClipAge => rules.maxAge;

  @override
  DateTime now() => _now();

  @override
  void peerChanged(PeerLink link, {bool save = false}) {
    // A link that is just closing may still report something.
    if (!identical(_links[link.device.id], link)) return;
    if (save) _saving ??= Timer(const Duration(seconds: 1), _save);
    _tell(const PeersChanged());
  }

  @override
  void clipDelivered(PeerLink link, Clip clip, ClipResult result) =>
      _tell(ClipSent(link.device, clip, result));

  @override
  void clipNotDelivered(PeerLink link, Clip clip) =>
      _tell(ClipNotSent(link.device, clip));

  @override
  void log(String message) => _log?.call(message);
}

import 'dart:async';
import 'dart:io';

import '../endpoint.dart';
import '../identity.dart';
import '../paired_device.dart';
import '../sync/clip.dart';
import '../sync/sync_engine.dart';
import '../transport/connect.dart';
import '../transport/device_client.dart';
import '../transport/tls.dart';
import 'messages.dart';
import 'retry_loop.dart';

/// How a paired device is doing, as far as we know.
enum PeerStatus {
  /// Not known yet.
  connecting,

  /// It answered the last time.
  connected,

  /// It doesn't answer. Maybe it's off, asleep or on another network.
  offline,

  /// It gets through to us, but we can't reach it: its firewall is probably
  /// in the way.
  blockedThere,

  /// It answers, but doesn't know this device any more.
  notPairedThere,
}

/// What a [PeerLink] needs from the device it belongs to.
abstract interface class PeerLinkOwner {
  DeviceIdentity get identity;

  /// The port this device listens on.
  int get port;

  HybridClock get clock;
  List<Duration> get retryPauses;
  Duration get maxClipAge;
  DateTime now();

  /// The status of the device has changed, or ([save]) something worth
  /// remembering: its name or addresses.
  void peerChanged(PeerLink link, {bool save = false});

  void clipDelivered(PeerLink link, Clip clip, ClipResult result);
  void clipNotDelivered(PeerLink link, Clip clip);

  /// For troubleshooting. Never gets any clipboard text.
  void log(String message);
}

/// The connection to one paired device: where it is, how it's doing, and the
/// clip it still has to get.
class PeerLink {
  PeerLink(this._owner, this._device);

  final PeerLinkOwner _owner;
  PairedDevice _device;
  PeerStatus _status = .connecting;
  bool _blockedHere = false;
  OutgoingClip? _outgoing;

  /// Completes after the first try to send [_outgoing].
  Completer<ClipResult?>? _firstTry;

  /// Most devices have one or two addresses. More are leftovers from other
  /// networks.
  static const _maxEndpoints = 6;

  /// Runs on evenly, even if the user changes the clock.
  final _time = Stopwatch()..start();
  static const _never = Duration(days: -1);

  /// When we last got through to the device, unless a later try has failed.
  Duration _reachedAt = _never;

  /// When the device last got through to us.
  Duration _heardAt = _never;

  /// When we last failed to connect back to it after its hello, unless we got
  /// through since.
  Duration _missedAt = _never;

  late final _client = DeviceClient(
    context: clientSecurityContext(_owner.identity),
    endpoints: () => _device.endpoints,
    accept: (id) => id == _device.id,
    onConnected: (connection) => _putFirst(connection.endpoint),
  );
  late final _sending = RetryLoop(
    job: _sendClip,
    pauses: _owner.retryPauses,
    keepGoing: true, // Until the clip is too old, see [_sendClip].
  );
  late final _greeting = RetryLoop(job: _sayHello, pauses: _owner.retryPauses);

  PairedDevice get device => _device;
  PeerStatus get status => _status;

  /// The device answers us, but can't connect to us. Then our own firewall is
  /// probably in the way, and we never receive anything.
  bool get blockedHere => _blockedHere;

  /// Sends [clip] now. If the device is away, tries again until the clip
  /// arrives, gets too old, or is replaced by a newer one.
  ///
  /// The answer comes after the first try: what the device did with the clip,
  /// or null if it hasn't got it. If a newer clip comes before that, then it is
  /// the answer to the newer one.
  Future<ClipResult?> send(OutgoingClip clip) {
    _outgoing = clip;
    _sending.start();
    return (_firstTry ??= Completer()).future;
  }

  void _endFirstTry(ClipResult? result) {
    _firstTry?.complete(result);
    _firstTry = null;
  }

  /// Tells the device that we are here, and finds out if it is.
  void sayHello() => _greeting.start();

  /// The device was seen at [endpoint].
  void foundAt(Endpoint endpoint) {
    _putFirst(endpoint);
    sayHello();
    if (_outgoing != null) _sending.start();
  }

  /// The device no longer shows up on the network. It may still be there, so
  /// ask.
  void lost() => sayHello();

  /// The device has just sent us something.
  void heardFrom() {
    _heard();
    if (_status != .connected) sayHello();
  }

  /// Forgets the clip that the device hasn't got yet.
  void dropClip() {
    _outgoing = null;
    _endFirstTry(null);
  }

  /// The computer was asleep, or the network changed. Old connections are
  /// probably dead.
  void reconnect() {
    _client.reset();
    _reachedAt = _missedAt = _never;
    sayHello();
    if (_outgoing != null) _sending.start();
  }

  /// The device said hello from [address]. Returns whether we can connect to
  /// it, or null if this computer can't tell.
  Future<bool?> helloFrom(InternetAddress address, Hello hello) async {
    final endpoint = Endpoint(address.address, hello.port);
    final calledAt = _time.elapsed;
    _heard();
    _rename(hello.name);
    try {
      final connection = await connectToFirst(
        [endpoint],
        context: anonymousSecurityContext(),
        accept: (id) => id == _device.id,
        timeout: const Duration(seconds: 2),
      );
      connection.socket.destroy();
    } on DeviceUnreachable catch (error) {
      _owner.log('Could not connect back to ${_device.name}: ${error.reason}');
      // We got through a moment ago, perhaps to another of its addresses. And
      // saying hello each time could go on forever, if the device can't
      // connect back to us either.
      if (_time.elapsed - _reachedAt < const Duration(seconds: 10)) return true;
      _putLast(endpoint);
      // Maybe it was only slow. If this gets through, both devices know better.
      sayHello();
      // It has just called, so it is there. Then "no route" is about us, and
      // not about its firewall.
      if (error.noRoute) return null;
      // Or it fell asleep right after its hello. Something is in the way only if
      // it is still there, and then it calls again, see [_sayHello].
      final sinceMiss = calledAt - _missedAt;
      if (!sinceMiss.isNegative && sinceMiss < const Duration(minutes: 1)) {
        _setStatus(.blockedThere);
      }
      _missedAt = _time.elapsed;
      return false;
    }
    _putFirst(endpoint);
    _reached();
    if (_outgoing != null) _sending.start();
    return true;
  }

  void close() {
    dropClip();
    _sending.stop();
    _greeting.stop();
    _client.close();
  }

  Future<bool> _sendClip() async {
    final outgoing = _outgoing;
    if (outgoing == null) return true;
    if (outgoing.age(_owner.now()) > _owner.maxClipAge) {
      dropClip();
      _owner.clipNotDelivered(this, outgoing.clip);
      return true;
    }
    final start = _time.elapsed;
    ClipResult? result;
    var done = true;
    try {
      final reply = ClipReply.fromJson(
        await _client.post(
          '/v1/clips',
          () => ClipMessage.of(
            outgoing.clip,
            outgoing.age(_owner.now()),
          ).toJson(),
        ),
      );
      _reached();
      result = reply.result;
      _owner.clipDelivered(this, outgoing.clip, reply.result);
    } on DeviceUnreachable catch (error) {
      await _didNotAnswer(error, start);
      done = false;
    } on Exception catch (error) {
      _answeredWith(error);
      if (error is DeviceRefused && error.status >= 500) {
        // For example another app kept the clipboard there busy.
        done = false;
      } else {
        // Anything else would only happen again with the same clip.
        _owner.clipNotDelivered(this, outgoing.clip);
      }
    }
    // Unless a newer one has to go now.
    if (identical(_outgoing, outgoing)) {
      if (done) _outgoing = null;
      _endFirstTry(result);
    }
    return done;
  }

  Future<bool> _sayHello() async {
    final start = _time.elapsed;
    try {
      final reply = HelloReply.fromJson(
        await _client.post(
          '/v1/hello',
          () => Hello(
            name: _owner.identity.name,
            port: _owner.port,
            clock: _owner.clock.last,
          ).toJson(),
          // It tries to connect back before it answers, see [helloFrom].
          patience: const Duration(seconds: 5),
        ),
      );
      _owner.clock.observe(reply.clock);
      // Unless it has got through to us while it was answering.
      _blockedHere = reply.reachable == false && _heardAt < start;
      _rename(reply.name);
      _reached();
      // If it can't connect to us, call again: then it knows that we are still
      // here. And maybe the user is changing the firewall right now.
      return !_blockedHere;
    } on DeviceUnreachable catch (error) {
      await _didNotAnswer(error, start);
      return false;
    } on Exception catch (error) {
      _answeredWith(error);
    }
    return true;
  }

  /// A try that began at [start] has failed.
  Future<void> _didNotAnswer(DeviceUnreachable error, Duration start) async {
    _owner.log('${_device.name} does not answer: ${error.reason}');
    final refusesUs = error.connected && await _hangsUpOnUsOnly();
    // Old news: meanwhile we got through in another way.
    if (_reachedAt > start) return;
    _reachedAt = _never;
    if (refusesUs) {
      _setStatus(.notPairedThere);
    } else if (_status != .blockedThere) {
      _setStatus(.offline);
    }
  }

  /// A device that has removed us refuses our certificate in the TLS
  /// handshake. All we see is that it hangs up. But it still tells anyone
  /// without a certificate who it is.
  Future<bool> _hangsUpOnUsOnly() async {
    final client = DeviceClient(
      context: anonymousSecurityContext(),
      endpoints: () => _device.endpoints,
      accept: (id) => id == _device.id,
    );
    try {
      await client.get('/v1/info');
      return true;
    } on Exception {
      return false;
    } finally {
      client.close();
    }
  }

  void _answeredWith(Exception error) {
    _owner.log('${_device.name} answered with $error');
    _reached(
      error is DeviceRefused && error.code == 'not_paired'
          ? .notPairedThere
          : .connected,
    );
  }

  /// We got through to the device.
  void _reached([PeerStatus status = .connected]) {
    _reachedAt = _time.elapsed;
    _missedAt = _never;
    _setStatus(status);
  }

  /// The device got through to us, so our firewall lets it in.
  void _heard() {
    _heardAt = _time.elapsed;
    if (!_blockedHere) return;
    _blockedHere = false;
    _owner.peerChanged(this);
  }

  void _putFirst(Endpoint endpoint) {
    if (_device.endpoints.firstOrNull == endpoint) return;
    _setEndpoints([
      endpoint,
      ..._device.endpoints
          .where((other) => other != endpoint)
          .take(_maxEndpoints - 1),
    ]);
  }

  /// For an address that hasn't worked yet.
  void _putLast(Endpoint endpoint) {
    if (_device.endpoints.contains(endpoint)) return;
    _setEndpoints([..._device.endpoints.take(_maxEndpoints - 1), endpoint]);
  }

  void _setEndpoints(List<Endpoint> endpoints) {
    _device = _device.copyWith(endpoints: endpoints);
    _owner.peerChanged(this, save: true);
  }

  void _rename(String name) {
    if (name == _device.name) return;
    _device = _device.copyWith(name: name);
    _owner.peerChanged(this, save: true);
  }

  void _setStatus(PeerStatus status) {
    _status = status;
    _owner.peerChanged(this);
  }
}

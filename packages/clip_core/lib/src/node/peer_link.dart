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

  /// It reached us just now, but we can't reach it: its firewall is probably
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

  /// Most devices have one or two addresses. More are leftovers from other
  /// networks.
  static const _maxEndpoints = 6;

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
  void send(OutgoingClip clip) {
    _outgoing = clip;
    _sending.start();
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
    if (_blockedHere) {
      _blockedHere = false;
      _owner.peerChanged(this);
    }
    if (_status != .connected) sayHello();
  }

  /// Forgets the clip that the device hasn't got yet.
  void dropClip() => _outgoing = null;

  /// The computer was asleep, or the network changed. Old connections are
  /// probably dead.
  void reconnect() {
    _client.reset();
    sayHello();
    if (_outgoing != null) _sending.start();
  }

  /// The device said hello from [address]. Returns whether we can connect to
  /// it there, or null if this computer can't tell.
  Future<bool?> helloFrom(InternetAddress address, Hello hello) async {
    final endpoint = Endpoint(address.address, hello.port);
    _blockedHere = false;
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
      // It has just called, so it is there. Then "no route" is about us, and
      // not about its firewall.
      _setStatus(error.noRoute ? .offline : .blockedThere);
      return error.noRoute ? null : false;
    }
    _putFirst(endpoint);
    _setStatus(.connected);
    if (_outgoing != null) _sending.start();
    return true;
  }

  void close() {
    _sending.stop();
    _greeting.stop();
    _client.close();
  }

  Future<bool> _sendClip() async {
    final outgoing = _outgoing;
    if (outgoing == null) return true;
    if (outgoing.age(_owner.now()) > _owner.maxClipAge) {
      _outgoing = null;
      _owner.clipNotDelivered(this, outgoing.clip);
      return true;
    }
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
      _setStatus(.connected);
      _owner.clipDelivered(this, outgoing.clip, reply.result);
    } on DeviceUnreachable catch (error) {
      await _didNotAnswer(error);
      return false;
    } on Exception catch (error) {
      _answeredWith(error);
      // For example another app kept the clipboard there busy.
      if (error is DeviceRefused && error.status >= 500) return false;
      // Anything else would only happen again with the same clip.
      _owner.clipNotDelivered(this, outgoing.clip);
    }
    if (identical(_outgoing, outgoing)) _outgoing = null;
    return true;
  }

  Future<bool> _sayHello() async {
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
      _blockedHere = reply.reachable == false;
      _rename(reply.name);
      _setStatus(.connected);
    } on DeviceUnreachable catch (error) {
      await _didNotAnswer(error);
      return false;
    } on Exception catch (error) {
      _answeredWith(error);
    }
    return true;
  }

  Future<void> _didNotAnswer(DeviceUnreachable error) async {
    if (error.connected && await _hangsUpOnUsOnly()) {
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

  void _answeredWith(Exception error) => _setStatus(
    error is DeviceRefused && error.code == 'not_paired'
        ? .notPairedThere
        : .connected,
  );

  void _putFirst(Endpoint endpoint) {
    if (_device.endpoints.firstOrNull == endpoint) return;
    _device = _device.copyWith(
      endpoints: [
        endpoint,
        ..._device.endpoints.where((other) => other != endpoint),
      ].take(_maxEndpoints).toList(),
    );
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

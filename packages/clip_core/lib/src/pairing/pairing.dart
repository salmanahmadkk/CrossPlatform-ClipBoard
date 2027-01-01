import 'dart:async';
import 'dart:io';

import '../endpoint.dart';
import '../identity.dart';
import '../node/messages.dart';
import '../paired_device.dart';
import '../transport/certificate.dart';
import '../transport/connect.dart';
import '../transport/device_client.dart';
import '../transport/device_server.dart';
import '../transport/tls.dart';
import 'pairing_code.dart';

/// Where pairing stands on this device.
sealed class PairingState {
  const PairingState();
}

/// Not pairing. Other devices can't start it either.
final class PairingClosed extends PairingState {
  const PairingClosed();
}

/// The user opened pairing. Now either device can connect to the other.
final class PairingOpen extends PairingState {
  const PairingOpen({this.connecting = false, this.problem});

  /// The user picked a device, and we are contacting it.
  final bool connecting;

  /// Why the last try didn't work. The user can just try again.
  final PairingProblem? problem;
}

/// Both devices show a code, and the user has to say if it is the same one.
final class PairingCompare extends PairingState {
  const PairingCompare({
    required this.deviceName,
    required this.code,
    this.confirmedHere = false,
  });

  final String deviceName;

  /// 6 digits.
  final String code;

  /// The user said "same" here. The other device still has to follow.
  final bool confirmedHere;
}

final class PairingDone extends PairingState {
  const PairingDone(this.device);

  final PairedDevice device;
}

final class PairingFailed extends PairingState {
  const PairingFailed(this.problem);

  final PairingProblem problem;
}

enum PairingProblem {
  /// The user said here that the codes differ, or closed pairing.
  cancelledHere,

  /// The same, on the other device.
  cancelledThere,

  timedOut,

  /// Too many devices asked to pair. It could be someone playing tricks.
  tooManyRequests,

  /// Nothing answers at that address, or the connection broke.
  unreachable,

  /// Pairing isn't open on the other device.
  notOpenThere,

  /// The other device is already pairing with someone.
  busyThere,

  /// The address belongs to this device.
  thisDevice,

  /// The other device didn't follow the protocol. Maybe another version.
  incompatible,
}

/// Pairs this device with another one: both show a 6-digit code, and the user
/// confirms on both that it is the same (docs/SECURITY.md, section 4).
///
/// Only the code makes it safe. Until the user has confirmed it, nothing the
/// other device says can be trusted, its name included.
class Pairing {
  Pairing({
    required this.identity,
    required this._ownPort,
    required this._onPaired,
    this.openFor = const Duration(minutes: 10),
    this.compareFor = const Duration(minutes: 2),
    this.askEvery = const Duration(milliseconds: 300),
    this.patience = const Duration(seconds: 10),
  });

  final DeviceIdentity identity;
  final int Function() _ownPort;
  final void Function(PairedDevice device) _onPaired;

  /// How long the user has to pick a device. The other one may be in another
  /// room, and pairing has to be opened there too.
  final Duration openFor;

  /// How long the user then has to compare the code.
  final Duration compareFor;

  /// How often the initiator asks if the user has answered on the other side.
  final Duration askEvery;

  /// How long the other device may stay silent before we give up.
  final Duration patience;

  /// So that a stranger on the network can't keep popping up codes.
  static const maxRequests = 10;

  PairingState _state = const PairingClosed();
  final _changes = StreamController<PairingState>.broadcast();

  /// A request from another device that hasn't shown its nonce yet.
  _Request? _request;
  int _requests = 0;

  /// Our own try to reach another device.
  _Attempt? _attempt;

  /// The code on the screen right now.
  _Session? _session;

  /// The last one that ended. The other device may still ask how it went.
  _Session? _ended;

  Timer? _deadline;
  Timer? _silence;

  PairingState get state => _state;
  Stream<PairingState> get changes => _changes.stream;

  bool get isOpen => _state is PairingOpen;

  /// The user wants to pair. Ends by itself after [openFor].
  void open() {
    if (_session != null) _end(const PairingFailed(.cancelledHere));
    _requests = 0;
    _request = null;
    _dropAttempt();
    _startDeadline(openFor);
    _set(const PairingOpen());
  }

  /// The user is done, or changed their mind.
  void close() => _end(const PairingClosed());

  /// The user compared the codes.
  void answer({required bool same}) {
    final session = _session;
    if (session == null) return;
    session.say(same ? .same : .different);
    if (same) _set(session.toState());
    // The initiator has to tell the other device first: see [_askForAnswer].
    if (!same || !session.isInitiator) _settle(session);
  }

  // The initiator: the user picked the other device here.

  /// Asks the device at one of [endpoints] to pair.
  Future<void> connect(Iterable<Endpoint> endpoints) async {
    if (!isOpen || _attempt != null) return;
    final attempt = _attempt = _Attempt(endpoints);
    _set(const PairingOpen(connecting: true));

    PairingProblem? problem;
    try {
      final session = await _agreeOnCode(attempt);
      if (!identical(_attempt, attempt)) return;
      _attempt = null;
      _show(session);
      await _askForAnswer(attempt.client, session);
    } on DeviceUnreachable {
      problem = .unreachable;
    } on DeviceRefused catch (refusal) {
      problem = switch (refusal.code) {
        'pairing_closed' => .notOpenThere,
        'busy' => .busyThere,
        _ => .incompatible,
      };
    } on _ThisDevice {
      problem = .thisDevice;
    } on BadMessage {
      problem = .incompatible;
    } on FormatException {
      problem = .incompatible;
    } finally {
      attempt.client.close();
    }
    if (problem != null && identical(_attempt, attempt)) {
      _attempt = null;
      _set(PairingOpen(problem: problem));
    }
  }

  Future<_Session> _agreeOnCode(_Attempt attempt) async {
    final nonce = newPairingNonce();
    final started = PairStarted.fromJson(
      await attempt.client.post('/v1/pair/start', () {
        final responderId = attempt.device!.deviceId;
        if (responderId == identity.deviceId) throw const _ThisDevice();
        return PairStart(
          certificate: derFromPem(identity.certificatePem),
          name: identity.name,
          port: _ownPort(),
          commitment: pairingCommitment(
            initiatorId: identity.deviceId,
            responderId: responderId,
            initiatorNonce: nonce,
          ),
        ).toJson();
      }),
    );
    await attempt.client.post(
      '/v1/pair/reveal',
      () => PairReveal(session: started.session, nonce: nonce).toJson(),
    );
    final device = attempt.device!;
    final certificate = DeviceCertificate.fromDer(device.certificate);
    return _Session(
      id: started.session,
      isInitiator: true,
      device: PairedDevice(
        name: started.name,
        certificatePem: certificate.pem,
        endpoints: [device.endpoint],
      ),
      code: pairingCode(
        initiatorId: identity.deviceId,
        responderId: certificate.deviceId,
        initiatorNonce: nonce,
        responderNonce: started.nonce,
      ),
    );
  }

  /// Tells the other device what the user said here, and asks what the user
  /// said there, until both are known.
  Future<void> _askForAnswer(DeviceClient client, _Session session) async {
    final silence = Stopwatch()..start();
    while (true) {
      final mine = session.mine;
      try {
        final reply = PairAnswer.fromJson(
          await client.post(
            '/v1/pair/answer',
            () => PairAnswer(session: session.id, answer: mine).toJson(),
          ),
          isReply: true,
        );
        silence.reset();
        session.theirs = reply.answer;
        // Our answer counts only once the other device has heard it.
        if (mine == session.mine) _settle(session);
      } on DeviceUnreachable {
        // Could be a short hiccup.
        if (silence.elapsed > patience) _fail(session, .unreachable);
      } on Exception {
        _fail(session, .cancelledThere); // It doesn't know this pairing now.
        return;
      }
      if (mine != session.mine) continue; // Changed meanwhile: tell them.
      if (!identical(_session, session)) return;
      await session.nextAnswer.timeout(askEvery, onTimeout: () {});
    }
  }

  // The responder: the user picked this device on the other one.

  /// `POST /v1/pair/start`
  Reply onStart(Call call) {
    if (_session != null) return Reply.error(HttpStatus.conflict, 'busy');
    if (!isOpen) return _closedReply();
    final start = PairStart.fromJson(call.body);
    final DeviceCertificate certificate;
    try {
      certificate = DeviceCertificate.fromDer(start.certificate);
    } on FormatException catch (error) {
      throw BadMessage(error.message);
    }
    final theirId = certificate.deviceId;
    if (theirId == identity.deviceId) throw const BadMessage('our own ID');
    // Both users picked the other device at the same moment. Each device
    // knows both IDs, so both keep the same one of the two tries.
    if (_attempt?.device?.deviceId == theirId &&
        identity.deviceId.compareTo(theirId) < 0) {
      return Reply.error(HttpStatus.conflict, 'busy');
    }
    if (++_requests > maxRequests) {
      _end(const PairingFailed(.tooManyRequests));
      return _closedReply();
    }
    _dropAttempt();
    final request = _request = _Request(
      session: newPairingSession(),
      nonce: newPairingNonce(),
      commitment: start.commitment,
      device: PairedDevice(
        name: start.name,
        certificatePem: certificate.pem,
        endpoints: [Endpoint(call.from.address, start.port)],
      ),
    );
    return Reply(
      PairStarted(
        session: request.session,
        name: identity.name,
        nonce: request.nonce,
      ).toJson(),
    );
  }

  /// `POST /v1/pair/reveal`
  Reply onReveal(Call call) {
    final reveal = PairReveal.fromJson(call.body);
    final request = _request;
    if (!isOpen || request == null || request.session != reveal.session) {
      return _closedReply();
    }
    _request = null;
    final commitment = pairingCommitment(
      initiatorId: request.device.id,
      responderId: identity.deviceId,
      initiatorNonce: reveal.nonce,
    );
    if (commitment != request.commitment) {
      throw const BadMessage('the nonce is not the one it committed to');
    }
    // Nothing may replace the code while the user looks at it.
    _dropAttempt();
    _show(
      _Session(
        id: request.session,
        isInitiator: false,
        device: request.device,
        code: pairingCode(
          initiatorId: request.device.id,
          responderId: identity.deviceId,
          initiatorNonce: reveal.nonce,
          responderNonce: request.nonce,
        ),
      ),
    );
    return const Reply({});
  }

  /// `POST /v1/pair/answer`
  Reply onAnswer(Call call) {
    final message = PairAnswer.fromJson(call.body);
    final session = _session;
    if (session != null &&
        !session.isInitiator &&
        session.id == message.session) {
      _startSilenceTimer(session);
      session.theirs = message.answer;
      _settle(session);
      return Reply(PairAnswer(answer: session.mine).toJson());
    }
    final ended = _ended;
    if (ended != null && ended.id == message.session) {
      return Reply(PairAnswer(answer: ended.mine).toJson());
    }
    return _closedReply();
  }

  Reply _closedReply() => Reply.error(HttpStatus.forbidden, 'pairing_closed');

  // Both.

  void _show(_Session session) {
    _session = session;
    _startDeadline(compareFor);
    if (!session.isInitiator) _startSilenceTimer(session);
    _set(session.toState());
  }

  /// Ends [session] if both answers are known, or one of them is "different".
  void _settle(_Session session) {
    if (session.mine == .different) {
      _fail(session, .cancelledHere);
    } else if (session.theirs == .different) {
      _fail(session, .cancelledThere);
    } else if (session.mine == .same && session.theirs == .same) {
      if (!identical(_session, session)) return;
      _onPaired(session.device);
      _end(PairingDone(session.device));
    }
  }

  void _fail(_Session session, PairingProblem problem) {
    if (identical(_session, session)) _end(PairingFailed(problem));
  }

  void _end(PairingState state) {
    _deadline?.cancel();
    _silence?.cancel();
    _request = null;
    _dropAttempt();
    if (_session case final session?) {
      // Whatever ends it early counts as "no" on the other device.
      if (state is! PairingDone) session.say(.different);
      _ended = session;
      _session = null;
    }
    _set(state);
  }

  void _dropAttempt() {
    _attempt?.client.close();
    _attempt = null;
  }

  void _startDeadline(Duration time) {
    _deadline?.cancel();
    _deadline = Timer(time, () => _end(const PairingFailed(.timedOut)));
  }

  void _startSilenceTimer(_Session session) {
    _silence?.cancel();
    _silence = Timer(patience, () => _fail(session, .unreachable));
  }

  void _set(PairingState state) {
    _state = state;
    if (!_changes.isClosed) _changes.add(state);
  }

  Future<void> dispose() async {
    close();
    await _changes.close();
  }
}

/// What the responder remembers between `start` and `reveal`.
final class _Request {
  const _Request({
    required this.session,
    required this.nonce,
    required this.commitment,
    required this.device,
  });

  final String session;
  final String nonce;
  final String commitment;
  final PairedDevice device;
}

/// The initiator is contacting another device.
class _Attempt {
  _Attempt(this._endpoints);

  final Iterable<Endpoint> _endpoints;

  /// The device that answered. The first answer decides which device this is
  /// about, and the code on the screen then proves that it is the right one.
  DeviceConnection? device;

  late final client = DeviceClient(
    context: anonymousSecurityContext(),
    endpoints: () => device == null ? _endpoints : [device!.endpoint],
    accept: (id) => device == null || device!.deviceId == id,
    onConnected: (connection) => device ??= connection,
  );
}

/// Both devices know the code now.
class _Session {
  _Session({
    required this.id,
    required this.isInitiator,
    required this.device,
    required this.code,
  });

  final String id;
  final bool isInitiator;
  final PairedDevice device;
  final String code;

  CodeAnswer mine = .waiting;
  CodeAnswer theirs = .waiting;
  var _answered = Completer<void>();

  /// Completes when the user answers here.
  Future<void> get nextAnswer => _answered.future;

  void say(CodeAnswer answer) {
    mine = answer;
    _answered.complete();
    _answered = Completer<void>();
  }

  PairingState toState() => PairingCompare(
    deviceName: device.name,
    code: code,
    confirmedHere: mine == .same,
  );
}

class _ThisDevice implements Exception {
  const _ThisDevice();
}

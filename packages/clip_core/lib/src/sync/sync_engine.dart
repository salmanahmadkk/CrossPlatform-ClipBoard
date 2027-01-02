import 'clip.dart';

/// Something new on this device's clipboard.
final class LocalCopy {
  const LocalCopy({
    this.text,
    this.clipId,
    this.concealed = false,
    this.copiedAt,
  });

  /// The copied text. Empty if the clipboard was cleared, null if there is
  /// something else on it, like an image.
  final String? text;

  /// The clip ID from our clipboard marker, if there is one. This app puts it
  /// next to every clip it writes.
  final String? clipId;

  /// The app it was copied from marked it as sensitive, like a password.
  final bool concealed;

  /// When it was copied. Null means just now.
  final DateTime? copiedAt;
}

/// A clip on its way from this device to others.
final class OutgoingClip {
  const OutgoingClip(this.clip, this.copiedAt);

  final Clip clip;

  /// When the user copied it, by this device's clock.
  final DateTime copiedAt;

  Duration age(DateTime now) {
    final age = now.difference(copiedAt);
    return age.isNegative ? Duration.zero : age; // The clock was set back.
  }
}

/// What to do with a new copy on this device.
sealed class CopyDecision {
  const CopyDecision();
}

final class SendCopy extends CopyDecision {
  const SendCopy(this.outgoing);

  final OutgoingClip outgoing;
}

final class KeepCopy extends CopyDecision {
  const KeepCopy(this.reason);

  final KeepReason reason;
}

/// Why a copy stays on this device.
enum KeepReason {
  /// It came from another device: this app put it on the clipboard itself.
  fromSync,

  /// The same text again, right after the last time. Clipboard managers do
  /// that, and some apps write one copy in several steps.
  repeated,

  /// Marked as sensitive by the app it was copied from, like a password.
  concealed,

  /// The clipboard was cleared. Password managers do that after a while.
  empty,

  /// Something else than text, like an image or a file.
  noText,

  tooLong,

  paused,
}

/// What a device did with a clip it received. The names are sent over the
/// network (docs/PROTOCOL.md), so don't rename them.
enum ClipResult {
  /// It is on the clipboard now.
  applied,

  /// The same text was already there.
  duplicate,

  /// The device has a newer copy.
  stale,

  /// It was copied too long ago to replace the clipboard without asking.
  expired,

  /// Sync is paused on that device.
  paused,

  /// It holds nothing that device can use.
  unsupported,
}

/// Limits and time windows of the [SyncEngine].
final class SyncRules {
  const SyncRules({
    this.maxAge = const Duration(minutes: 2),
    this.maxCharacters = 1000000,
    this.sameMoment = const Duration(seconds: 2),
    this.repeatWindow = const Duration(seconds: 2),
    this.echoWindow = const Duration(seconds: 10),
    this.seesEveryCopy = true,
  });

  /// Older clips never replace the clipboard by themselves.
  final Duration maxAge;

  /// The longest text that is sent, in UTF-16 code units.
  final int maxCharacters;

  /// Copies closer together than this are ordered by their [ClipClock]s.
  final Duration sameMoment;

  /// See [KeepReason.repeated].
  final Duration repeatWindow;

  /// How long it may take until the clipboard reports what we wrote.
  final Duration echoWindow;

  /// Whether this device notices everything that is copied on it. Phones only
  /// let an app look at the clipboard while it is on the screen.
  final bool seesEveryCopy;
}

/// Decides which copies are sent and which received clips reach the clipboard.
///
/// It knows the newest copy, wherever it was made, and the newest copy wins.
/// The network and the real clipboard are outside: [received] calls `write`.
class SyncEngine {
  SyncEngine({
    required this.deviceId,
    required this._write,
    this.rules = const SyncRules(),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
       clock = HybridClock(now: now);

  final String deviceId;
  final SyncRules rules;
  final HybridClock clock;
  final Future<void> Function(Clip clip) _write;
  final DateTime Function() _now;

  /// While true, nothing is sent and nothing received reaches the clipboard.
  bool paused = false;

  _Latest? _latest;

  /// What was written to the clipboard here in the last seconds: clip ID, and
  /// when.
  final _written = <String, DateTime>{};

  /// Ends when the last clip that was received so far has been handled.
  Future<void> _lastTurn = Future.value();

  /// The clipboard of this device changed.
  CopyDecision copied(LocalCopy copy) {
    final now = _now();
    if (copy.clipId case final id? when _hasJustWritten(id, now)) {
      return const KeepCopy(KeepReason.fromSync);
    }
    final text = copy.concealed ? null : copy.text?.withUnixLineEnds;
    final latest = _latest;
    if (latest != null &&
        text != null &&
        text == latest.clip?.text &&
        now.difference(latest.since) < rules.repeatWindow) {
      return const KeepCopy(KeepReason.repeated);
    }

    final copiedAt = switch (copy.copiedAt) {
      final time? when time.isBefore(now) => time,
      _ => now, // Or the clock was set back after the copy.
    };
    final reason = _whyKeep(copy, text);
    if (reason == null) return _send(text!, copiedAt: copiedAt);
    // A copy that stays here still counts: an older clip that arrives late
    // must not replace it.
    _latest = _Latest(
      clip: null,
      clock: clock.tick(),
      origin: deviceId,
      copiedAt: copiedAt,
      since: now,
    );
    return KeepCopy(reason);
  }

  /// The user asks to send [copy] now, with a button for example. So it counts
  /// as new, even if this device has sent it before, or got it from another.
  CopyDecision sendNow(LocalCopy copy) {
    final text = copy.concealed ? null : copy.text?.withUnixLineEnds;
    final reason = _whyKeep(copy, text);
    return reason == null ? _send(text!, copiedAt: _now()) : KeepCopy(reason);
  }

  KeepReason? _whyKeep(LocalCopy copy, String? text) => switch (text) {
    _ when copy.concealed => .concealed,
    null => .noText,
    '' => .empty,
    _ when text.length > rules.maxCharacters => .tooLong,
    _ when paused => .paused,
    _ => null,
  };

  SendCopy _send(String text, {required DateTime copiedAt}) {
    final clip = Clip(
      id: Clip.newId(),
      origin: deviceId,
      clock: clock.tick(),
      text: text,
    );
    _latest = _Latest(
      clip: clip,
      clock: clip.clock,
      origin: deviceId,
      copiedAt: copiedAt,
      since: _now(),
    );
    return SendCopy(OutgoingClip(clip, copiedAt));
  }

  /// Whether a clipboard change with the marker [clipId] is only the echo of
  /// our own write. Otherwise the user picked an older clip from a clipboard
  /// history that kept the marker, and that is a new copy.
  bool _hasJustWritten(String clipId, DateTime now) {
    _written.removeWhere((_, time) => now.difference(time) > rules.echoWindow);
    return _latest?.clip?.id == clipId || _written.containsKey(clipId);
  }

  /// Another device sent [clip], which the user copied [age] ago.
  ///
  /// The age comes from the sender's own clock, so it doesn't matter if the
  /// clocks of the two devices differ. Throws what `write` throws.
  Future<ClipResult> received(Clip clip, Duration age) {
    clock.observe(clip.clock);
    final copiedAt = _now().subtract(age);
    // One after the other: writing takes a moment, and an older clip must not
    // end up on top of a newer one.
    final result = _lastTurn.then((_) => _apply(clip, copiedAt));
    _lastTurn = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<ClipResult> _apply(Clip clip, DateTime copiedAt) async {
    final before = _latest;
    if (before?.clip?.id == clip.id) return ClipResult.duplicate;
    final now = _now();
    if (now.difference(copiedAt) > rules.maxAge) return ClipResult.expired;

    final incoming = _Latest(
      clip: clip,
      clock: clip.clock,
      origin: clip.origin,
      copiedAt: copiedAt,
      since: now,
    );
    if (before != null && !_isNewer(incoming, before)) return ClipResult.stale;
    if (paused) return ClipResult.paused;

    _latest = incoming;
    if (rules.seesEveryCopy && before?.clip?.text == clip.text) {
      return ClipResult.duplicate;
    }
    _written[clip.id] = now;
    try {
      await _write(clip);
    } on Object {
      // The sender tries again, and then it must not look like a duplicate.
      if (identical(_latest, incoming)) _latest = before;
      rethrow;
    }
    return ClipResult.applied;
  }

  /// Whether [a] was copied after [b].
  ///
  /// The time since the copy decides. Within [SyncRules.sameMoment] it isn't
  /// precise enough (the network takes time too), and two devices could each
  /// take the other one's clip. There, the clocks decide: every device comes
  /// to the same answer.
  bool _isNewer(_Latest a, _Latest b) {
    final gap = a.copiedAt.difference(b.copiedAt);
    if (gap.abs() > rules.sameMoment) return !gap.isNegative;
    final order = a.clock.compareTo(b.clock);
    return order != 0 ? order > 0 : a.origin.compareTo(b.origin) > 0;
  }
}

/// The newest copy this device knows about.
final class _Latest {
  const _Latest({
    required this.clip,
    required this.clock,
    required this.origin,
    required this.copiedAt,
    required this.since,
  });

  /// Null if it must stay on this device, or has no text.
  final Clip? clip;
  final ClipClock clock;
  final String origin;

  /// When the user copied it, by this device's clock.
  final DateTime copiedAt;

  /// When this device got to know it.
  final DateTime since;
}

extension on String {
  /// Windows apps use `\r\n`. Clips carry `\n`, and Windows gets its own line
  /// ends back when a clip is written there.
  String get withUnixLineEnds => replaceAll('\r\n', '\n');
}

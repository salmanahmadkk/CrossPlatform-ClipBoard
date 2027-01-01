import 'dart:math';

/// When a clip was copied, as a hybrid logical clock: the wall clock of the
/// device where the user copied, plus a counter.
///
/// A device never hands out a clock older than one it has seen (see
/// [HybridClock]). So a copy made after receiving a clip is always newer than
/// that clip, even if the clocks of the two devices don't agree.
final class ClipClock implements Comparable<ClipClock> {
  const ClipClock(this.wall, [this.counter = 0]);

  /// The largest [counter] that can be sent.
  static const maxCounter = 0x7fffffff;

  /// Milliseconds since 1970 (UTC).
  final int wall;

  /// Orders copies that would otherwise have the same [wall] time.
  final int counter;

  /// The next clock for the same [wall] time.
  ClipClock get _next =>
      counter < maxCounter ? ClipClock(wall, counter + 1) : ClipClock(wall + 1);

  @override
  int compareTo(ClipClock other) => wall != other.wall
      ? wall.compareTo(other.wall)
      : counter.compareTo(other.counter);

  @override
  bool operator ==(Object other) =>
      other is ClipClock && other.wall == wall && other.counter == counter;

  @override
  int get hashCode => Object.hash(wall, counter);

  @override
  String toString() => '$wall+$counter';
}

/// Hands out [ClipClock]s that only move forward.
class HybridClock {
  HybridClock({DateTime Function()? now}) : _now = now ?? DateTime.now;

  /// How far the clock of another device may be ahead of ours. If it's more,
  /// it is wrong, and it must not spread to all devices.
  static const maxAhead = Duration(days: 1);

  final DateTime Function() _now;
  ClipClock _last = const ClipClock(0);

  /// The newest clock handed out or seen.
  ClipClock get last => _last;

  /// The clock for a copy made right now.
  ClipClock tick() {
    final wall = _now().millisecondsSinceEpoch;
    return _last = wall > _last.wall ? ClipClock(wall) : _last._next;
  }

  /// Takes over [other]'s clock if it is ahead of this one.
  void observe(ClipClock other) {
    final limit = _now().add(maxAhead).millisecondsSinceEpoch;
    if (other.wall <= limit && other.compareTo(_last) > 0) _last = other;
  }
}

/// One copy of some text, made by the user on one device.
final class Clip {
  const Clip({
    required this.id,
    required this.origin,
    required this.clock,
    required this.text,
  });

  /// 32 random hex characters.
  static String newId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  final String id;

  /// Device ID of the device where the user copied.
  final String origin;

  final ClipClock clock;

  /// The text, with `\n` line ends on every platform.
  final String text;

  /// Never prints the text: clips can end up in logs.
  @override
  String toString() => 'Clip($id, ${text.length} characters, $clock)';
}

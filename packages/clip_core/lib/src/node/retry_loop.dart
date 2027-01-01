import 'dart:async';

/// Repeats a job that fails while another device is away: at once, and then
/// after longer and longer pauses.
class RetryLoop {
  RetryLoop({required this._job, required this._pauses, this.keepGoing = false})
    : assert(_pauses.isNotEmpty);

  /// Returns true if it worked, or if there is nothing left to do.
  final Future<bool> Function() _job;
  final List<Duration> _pauses;

  /// What to do after the last pause: repeat it forever, or stop until the
  /// next [start].
  final bool keepGoing;

  bool _running = false;
  bool _startOver = false;
  bool _stopped = false;
  Completer<void>? _pause;

  /// Runs the job now. Ends a pause early, and starts again with short ones.
  void start() {
    if (_stopped) return;
    _startOver = true;
    _pause?.complete();
    _pause = null;
    if (!_running) unawaited(_run());
  }

  /// Never runs the job again.
  void stop() {
    _stopped = true;
    _pause?.complete();
    _pause = null;
  }

  /// A mistake in the job must not end the loop, or a device would be lost
  /// until the next start of the app.
  Future<bool> _tryJob() async {
    try {
      return await _job();
    } on Object catch (error, stackTrace) {
      Zone.current.handleUncaughtError(error, stackTrace);
      return false;
    }
  }

  Future<void> _run() async {
    _running = true;
    while (_startOver && !_stopped) {
      _startOver = false;
      var failures = 0;
      while (!await _tryJob() && !_stopped && !_startOver) {
        if (failures >= _pauses.length && !keepGoing) break;
        final index = failures < _pauses.length ? failures : _pauses.length - 1;
        failures++;
        final pause = _pause = Completer<void>();
        final timer = Timer(_pauses[index], () {
          if (!pause.isCompleted) pause.complete();
          _pause = null;
        });
        await pause.future;
        timer.cancel();
        if (_stopped || _startOver) break;
      }
    }
    _running = false;
  }
}

import 'dart:async';

import 'package:clip_core/src/node/retry_loop.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

void main() {
  const pauses = [Duration(seconds: 1), Duration(seconds: 5)];

  /// Runs [body] with a clock that only moves when it is told to, and a list
  /// of the seconds at which the job ran.
  void withLoop(
    void Function(FakeAsync time, RetryLoop loop, List<int> runs) body, {
    bool keepGoing = false,
    Future<bool> Function()? job,
  }) => fakeAsync((time) {
    final runs = <int>[];
    final loop = RetryLoop(
      job: () {
        runs.add(time.elapsed.inSeconds);
        return job?.call() ?? Future.value(false);
      },
      pauses: pauses,
      keepGoing: keepGoing,
    );
    body(time, loop, runs);
    loop.stop();
    time.flushMicrotasks();
    expect(time.pendingTimers, isEmpty);
  });

  test('gives up after the last pause', () {
    withLoop((time, loop, runs) {
      loop.start();
      time.elapse(const Duration(minutes: 1));
      expect(runs, [0, 1, 6]);

      loop.start();
      time.elapse(const Duration(seconds: 1));
      expect(runs, [0, 1, 6, 60, 61]);
    });
  });

  test('can keep going with the last pause', () {
    withLoop(keepGoing: true, (time, loop, runs) {
      loop.start();
      time.elapse(const Duration(seconds: 17));
      expect(runs, [0, 1, 6, 11, 16]);
    });
  });

  test('stops when the job is done', () {
    var left = 2;
    withLoop(job: () async => --left == 0, (time, loop, runs) {
      loop.start();
      time.elapse(const Duration(minutes: 1));
      expect(runs, [0, 1]);
    });
  });

  test('start ends a pause, and begins with short pauses again', () {
    withLoop((time, loop, runs) {
      loop.start();
      time.elapse(const Duration(seconds: 3));
      loop.start();
      time.elapse(const Duration(seconds: 2));
      expect(runs, [0, 1, 3, 4]);
    });
  });

  test('start while the job is running makes it run once more', () {
    withLoop(
      job: () => Future.delayed(const Duration(seconds: 2), () => true),
      (time, loop, runs) {
        loop.start();
        time.elapse(const Duration(seconds: 1));
        loop
          ..start()
          ..start();
        time.elapse(const Duration(minutes: 1));
        expect(runs, [0, 2]);
      },
    );
  });

  test('a mistake in the job is reported, but does not end the loop', () {
    final errors = <Object>[];
    runZonedGuarded(
      () => withLoop(job: () => throw StateError('oops'), (time, loop, runs) {
        loop.start();
        time.elapse(const Duration(seconds: 1));
        expect(runs, [0, 1]);
      }),
      (error, _) => errors.add(error),
    );
    expect(errors, [isStateError, isStateError]);
  });
}

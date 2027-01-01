import 'package:clip_core/clip_core.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

void main() {
  /// Runs [body] with a watcher that looks every 5 seconds.
  void watch(
    void Function(
      FakeAsync time,
      void Function(Set<String>) setAddresses,
      void Function(Duration) sleep,
      int Function() changes,
    )
    body,
  ) => fakeAsync((time) {
    var addresses = {'192.0.2.10'};
    var asleep = Duration.zero;
    var changes = 0;
    final watcher = NetworkWatcher(
      onChange: () => changes++,
      addresses: () async => addresses,
      now: () => DateTime(2027).add(time.elapsed + asleep),
    )..start();
    time.elapse(const Duration(seconds: 12));
    expect(changes, 0);
    body(
      time,
      (value) => addresses = value,
      (duration) => asleep += duration,
      () => changes,
    );
    watcher.stop();
    time.elapse(const Duration(seconds: 12));
  });

  test('notices a new network', () {
    watch((time, setAddresses, sleep, changes) {
      setAddresses({'198.51.100.7'});
      time.elapse(const Duration(seconds: 5));
      expect(changes(), 1);
      time.elapse(const Duration(seconds: 30));
      expect(changes(), 1);

      // Ethernet is plugged in, and pulled out again.
      setAddresses({'198.51.100.7', '198.51.100.8'});
      time.elapse(const Duration(seconds: 5));
      expect(changes(), 2);
      setAddresses({'198.51.100.7'});
      time.elapse(const Duration(seconds: 5));
      expect(changes(), 3);
    });
  });

  test('notices that the computer was asleep', () {
    watch((time, setAddresses, sleep, changes) {
      sleep(const Duration(minutes: 10));
      time.elapse(const Duration(seconds: 5));
      expect(changes(), 1);
      time.elapse(const Duration(seconds: 30));
      expect(changes(), 1);
    });
  });

  test('a busy computer does not look like a sleeping one', () {
    watch((time, setAddresses, sleep, changes) {
      sleep(const Duration(seconds: 10));
      time.elapse(const Duration(seconds: 5));
      expect(changes(), 0);
    });
  });
}

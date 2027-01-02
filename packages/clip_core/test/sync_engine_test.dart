import 'dart:async';

import 'package:clip_core/clip_core.dart';
import 'package:test/test.dart';

const _me = 'me';
const _other = 'other';

void main() {
  late DateTime now;
  late List<String> written;
  late SyncEngine engine;

  setUp(() {
    now = DateTime.utc(2027, 1, 1, 12);
    written = [];
    engine = SyncEngine(
      deviceId: _me,
      write: (clip) async => written.add(clip.text),
      now: () => now,
    );
  });

  void wait(Duration time) => now = now.add(time);

  Clip fromOther(
    String text, {
    Duration clockAhead = Duration.zero,
    String origin = _other,
  }) => Clip(
    id: Clip.newId(),
    origin: origin,
    clock: ClipClock(now.add(clockAhead).millisecondsSinceEpoch),
    text: text,
  );

  Clip copyHere(String text) =>
      (engine.copied(LocalCopy(text: text)) as SendCopy).outgoing.clip;

  KeepReason kept(LocalCopy copy) => (engine.copied(copy) as KeepCopy).reason;

  group('a copy on this device', () {
    test('is sent', () {
      final clip = copyHere('hello');
      expect(clip.text, 'hello');
      expect(clip.origin, _me);
      expect(clip.id, matches(RegExp(r'^[0-9a-f]{32}$')));
    });

    test('stays here if it is sensitive, empty, no text or too long', () {
      expect(kept(const LocalCopy(concealed: true)), KeepReason.concealed);
      expect(
        kept(const LocalCopy(text: 'hunter2', concealed: true)),
        KeepReason.concealed,
      );
      expect(kept(const LocalCopy()), KeepReason.noText);
      expect(kept(const LocalCopy(text: '')), KeepReason.empty);
      expect(kept(LocalCopy(text: 'x' * 1000001)), KeepReason.tooLong);
      expect(copyHere('x' * 1000000), isA<Clip>());
    });

    test('stays here while sync is paused, also after resuming', () {
      engine.paused = true;
      expect(kept(const LocalCopy(text: 'private')), KeepReason.paused);
      engine.paused = false;
      expect(copyHere('next').text, 'next');
    });

    test('is not sent if this app wrote it', () async {
      final first = fromOther('first');
      final second = fromOther('second');
      await engine.received(first, Duration.zero);
      wait(const Duration(seconds: 3));
      await engine.received(second, Duration.zero);

      // The clipboard may report both with a delay, or one of them twice.
      for (final clip in [first, second, second]) {
        wait(const Duration(seconds: 1));
        expect(
          kept(LocalCopy(text: clip.text, clipId: clip.id)),
          KeepReason.fromSync,
        );
      }
      // Or only after the computer has slept.
      wait(const Duration(hours: 8));
      expect(
        kept(LocalCopy(text: second.text, clipId: second.id)),
        KeepReason.fromSync,
      );
    });

    test('is sent if it was picked from a clipboard history', () async {
      final old = fromOther('from the history');
      await engine.received(old, Duration.zero);
      wait(const Duration(minutes: 5));
      copyHere('something else');
      wait(const Duration(minutes: 5));

      // The history kept our marker, and the user wants that text again.
      final decision = engine.copied(LocalCopy(text: old.text, clipId: old.id));
      final clip = (decision as SendCopy).outgoing.clip;
      expect(clip.text, 'from the history');
      expect(clip.id, isNot(old.id));
      expect(clip.origin, _me);
    });

    test('gets Unix line ends', () {
      expect(copyHere('a\r\nb\nc').text, 'a\nb\nc');
    });

    test('that is noticed late keeps its age', () async {
      // A phone app can only look at the clipboard while it is open.
      final copy = LocalCopy(
        text: 'from the phone',
        copiedAt: now.subtract(const Duration(seconds: 40)),
      );
      final onTheMac = fromOther('from the Mac');
      final sent = (engine.copied(copy) as SendCopy).outgoing;
      expect(sent.age(now), const Duration(seconds: 40));

      // The Mac has copied something 30 seconds ago. That is newer.
      final result = await engine.received(
        onTheMac,
        const Duration(seconds: 30),
      );
      expect(result, ClipResult.applied);
    });

    test('is never newer than now, even if the clock was set back', () async {
      engine.copied(
        LocalCopy(text: 'x', copiedAt: now.add(const Duration(hours: 1))),
      );
      wait(const Duration(seconds: 5));
      final clip = fromOther('from the Mac');
      expect(await engine.received(clip, Duration.zero), ClipResult.applied);
    });

    test('of the same text is sent again, but not right away', () {
      // Some apps write one copy in several steps, and clipboard managers
      // write it a second time.
      copyHere('again');
      wait(const Duration(milliseconds: 300));
      expect(kept(const LocalCopy(text: 'again')), KeepReason.repeated);
      wait(const Duration(seconds: 3));
      expect(copyHere('again').text, 'again');
    });
  });

  group('a copy that the user sends with a button', () {
    SendCopy send(String text, {String? clipId}) =>
        engine.sendNow(LocalCopy(text: text, clipId: clipId)) as SendCopy;

    test('is sent, even if it has been sent before', () {
      final first = copyHere('hello');
      final second = send('hello').outgoing;
      final third = send('hello').outgoing;
      expect({first.id, second.clip.id, third.clip.id}, hasLength(3));
      expect(third.clip.clock.compareTo(first.clock), greaterThan(0));
      expect(third.age(now), Duration.zero);
    });

    test('is sent, even if it came from another device', () async {
      final clip = fromOther('hi');
      await engine.received(clip, Duration.zero);
      final sent = send('hi', clipId: clip.id).outgoing.clip;
      expect(sent.id, isNot(clip.id));
      expect(sent.origin, _me);
    });

    test('still stays here if it is sensitive, empty, no text, too long or '
        'sync is paused', () {
      KeepReason kept(LocalCopy copy) =>
          (engine.sendNow(copy) as KeepCopy).reason;
      expect(
        kept(const LocalCopy(text: 'hunter2', concealed: true)),
        KeepReason.concealed,
      );
      expect(kept(const LocalCopy()), KeepReason.noText);
      expect(kept(const LocalCopy(text: '')), KeepReason.empty);
      expect(kept(LocalCopy(text: 'x' * 1000001)), KeepReason.tooLong);
      engine.paused = true;
      expect(kept(const LocalCopy(text: 'hi')), KeepReason.paused);
    });

    test('is newer than everything before it', () async {
      final late = fromOther('older');
      wait(const Duration(seconds: 10));
      send('newer');
      final result = await engine.received(late, const Duration(seconds: 10));
      expect(result, ClipResult.stale);
    });
  });

  group('a clip from another device', () {
    test('reaches the clipboard', () async {
      final clip = fromOther('hi');
      expect(await engine.received(clip, Duration.zero), ClipResult.applied);
      expect(written, ['hi']);
    });

    test('does not come back when a clipboard manager repeats it', () async {
      await engine.received(fromOther('hi'), Duration.zero);
      wait(const Duration(milliseconds: 500));
      expect(kept(const LocalCopy(text: 'hi')), KeepReason.repeated);
    });

    test('is applied once, even if it is sent twice', () async {
      final clip = fromOther('hi');
      await engine.received(clip, Duration.zero);
      expect(await engine.received(clip, Duration.zero), ClipResult.duplicate);
      expect(written, ['hi']);
    });

    test('with the text that is already there writes nothing', () async {
      copyHere('same');
      wait(const Duration(seconds: 5));
      final result = await engine.received(fromOther('same'), Duration.zero);
      expect(result, ClipResult.duplicate);
      expect(written, isEmpty);
    });

    test('is written again if something else was copied in between', () async {
      await engine.received(fromOther('address'), Duration.zero);
      wait(const Duration(seconds: 5));
      engine.copied(const LocalCopy(concealed: true));
      wait(const Duration(seconds: 5));
      await engine.received(fromOther('address'), Duration.zero);
      expect(written, ['address', 'address']);
    });

    test('with the same text is written again on a phone', () async {
      final phone = SyncEngine(
        deviceId: _me,
        write: (clip) async => written.add(clip.text),
        rules: const SyncRules(seesEveryCopy: false),
        now: () => now,
      );
      final first = fromOther('address');
      await phone.received(first, Duration.zero);
      // The user may have copied something else on the phone, in another app.
      wait(const Duration(seconds: 30));
      final again = fromOther('address');
      expect(await phone.received(again, Duration.zero), ClipResult.applied);
      expect(written, ['address', 'address']);
      // But not if the same clip is only sent twice.
      expect(await phone.received(again, Duration.zero), ClipResult.duplicate);
      expect(written, hasLength(2));
    });

    test('is not applied after 2 minutes', () async {
      final clip = fromOther('old');
      expect(
        await engine.received(clip, const Duration(minutes: 2, seconds: 1)),
        ClipResult.expired,
      );
      expect(
        await engine.received(clip, const Duration(minutes: 2)),
        ClipResult.applied,
      );
    });

    test('never replaces a newer copy', () async {
      final late = fromOther('older');
      wait(const Duration(seconds: 10));
      copyHere('newer');
      wait(const Duration(seconds: 10));
      final result = await engine.received(late, const Duration(seconds: 20));
      expect(result, ClipResult.stale);
      expect(written, isEmpty);
    });

    test('never replaces a newer password or image', () async {
      for (final copy in const [
        LocalCopy(concealed: true),
        LocalCopy(),
        LocalCopy(text: ''),
      ]) {
        final late = fromOther('older');
        wait(const Duration(seconds: 10));
        engine.copied(copy);
        final result = await engine.received(late, const Duration(seconds: 10));
        expect(result, ClipResult.stale);
      }
      expect(written, isEmpty);
    });

    test('is not applied while sync is paused', () async {
      engine.paused = true;
      final clip = fromOther('hi');
      expect(await engine.received(clip, Duration.zero), ClipResult.paused);
      expect(written, isEmpty);
    });

    test('can not end up on top of a newer one', () async {
      final busy = Completer<void>();
      final engine = SyncEngine(
        deviceId: _me,
        write: (clip) async {
          if (clip.text == 'older') await busy.future;
          written.add(clip.text);
        },
        now: () => now,
      );
      final older = engine.received(fromOther('older'), Duration.zero);
      wait(const Duration(milliseconds: 100));
      final newer = engine.received(fromOther('newer'), Duration.zero);
      await pumpEventQueue();
      busy.complete();
      expect(await older, ClipResult.applied);
      expect(await newer, ClipResult.applied);
      expect(written, ['older', 'newer']);
    });

    test('can be sent again if writing it failed', () async {
      var busy = true;
      final engine = SyncEngine(
        deviceId: _me,
        write: (clip) async =>
            busy ? throw StateError('busy') : written.add(clip.text),
        now: () => now,
      );
      final clip = fromOther('hi');
      await expectLater(
        engine.received(clip, Duration.zero),
        throwsA(isA<StateError>()),
      );
      busy = false;
      expect(await engine.received(clip, Duration.zero), ClipResult.applied);
      expect(written, ['hi']);
    });
  });

  group('wrong clocks', () {
    for (final (name, offset) in [
      ('an hour behind', const Duration(hours: -1)),
      ('an hour ahead', const Duration(hours: 1)),
    ]) {
      test('a device whose clock is $name can send and receive', () async {
        copyHere('first');
        wait(const Duration(seconds: 10));
        final second = fromOther('second', clockAhead: offset);
        expect(
          await engine.received(second, Duration.zero),
          ClipResult.applied,
        );
        wait(const Duration(seconds: 10));
        final third = copyHere('third');
        // The other device compares it with its own copy.
        expect(
          third.clock.compareTo(second.clock),
          greaterThan(0),
          reason: 'a copy made later must have a later clock',
        );
      });
    }

    test('a reply within the same moment still counts as newer', () async {
      // An hour ahead: only the clock the other device handed out can say
      // that the reply came later.
      final question = fromOther(
        'question',
        clockAhead: const Duration(hours: 1),
      );
      await engine.received(question, Duration.zero);
      wait(const Duration(milliseconds: 50));
      final answer = copyHere('answer');

      final there = SyncEngine(
        deviceId: _other,
        write: (clip) async => written.add(clip.text),
        now: () => now.add(const Duration(hours: 1)),
      );
      await there.received(question, const Duration(milliseconds: 50));
      expect(await there.received(answer, Duration.zero), ClipResult.applied);
    });
  });

  test('copies at the same moment end up the same on both devices', () async {
    for (var i = 0; i < 20; i++) {
      final results = <String, String>{};
      SyncEngine device(String id) => SyncEngine(
        deviceId: id,
        write: (clip) async => results[id] = clip.text,
        now: () => now,
      );
      final a = device('a');
      final b = device('b');
      OutgoingClip copy(SyncEngine on, String text) =>
          (on.copied(LocalCopy(text: text)) as SendCopy).outgoing;

      results['a'] = 'from a';
      final fromA = copy(a, 'from a');
      wait(Duration(milliseconds: i % 3));
      results['b'] = 'from b';
      final fromB = copy(b, 'from b');
      wait(const Duration(milliseconds: 20));
      await b.received(fromA.clip, fromA.age(now));
      await a.received(fromB.clip, fromB.age(now));

      expect(results['a'], results['b']);
      wait(const Duration(minutes: 1));
    }
  });

  test('a clock only moves forward', () {
    final clock = HybridClock(now: () => now);
    final first = clock.tick();
    final second = clock.tick();
    expect(second.compareTo(first), greaterThan(0));
    clock.observe(const ClipClock(1));
    expect(clock.last, second);
    now = now.subtract(const Duration(days: 1)); // The user sets it back.
    expect(clock.tick().compareTo(second), greaterThan(0));
  });

  test('a clock that is far ahead does not spread', () {
    final clock = HybridClock(now: () => now);
    ClipClock at(Duration ahead, [int counter = 0]) =>
        ClipClock(now.add(ahead).millisecondsSinceEpoch, counter);

    // A wrong time zone is normal.
    clock.observe(at(const Duration(hours: 14)));
    expect(clock.last, at(const Duration(hours: 14)));
    // Another century isn't.
    clock.observe(at(const Duration(days: 36500)));
    expect(clock.last, at(const Duration(hours: 14)));
  });

  test('a clock never gets too large to send', () {
    final clock = HybridClock(now: () => now);
    final last = ClipClock(
      now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
      ClipClock.maxCounter,
    );
    clock.observe(last);
    final next = clock.tick();
    expect(next.compareTo(last), greaterThan(0));
    expect(next.counter, lessThanOrEqualTo(ClipClock.maxCounter));
  });

  test('the age of a clip is never negative', () {
    final outgoing =
        (engine.copied(const LocalCopy(text: 'x')) as SendCopy).outgoing;
    expect(outgoing.age(now.subtract(const Duration(hours: 1))), Duration.zero);
    expect(outgoing.age(now.add(const Duration(seconds: 3))).inSeconds, 3);
  });

  test('printing a clip does not show its text', () {
    expect('${copyHere('hunter2')}', isNot(contains('hunter2')));
  });
}

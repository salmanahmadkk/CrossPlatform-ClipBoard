import 'dart:convert';

import 'package:clip_core/clip_core.dart';
import 'package:clip_core/src/node/messages.dart';
import 'package:test/test.dart';

void main() {
  Fields sent(Map<String, Object?> json) =>
      Fields.parse(utf8.encode(jsonEncode(json)));

  test('a clip survives the trip', () {
    final clip = Clip(
      id: Clip.newId(),
      origin: 'a' * 64,
      clock: const ClipClock(1767225600000, 3),
      text: 'ünïcödé 😀\n"quoted"\u0000',
    );
    final message = ClipMessage.fromJson(
      sent(ClipMessage.of(clip, const Duration(milliseconds: 1234)).toJson()),
    );
    expect(message.id, clip.id);
    expect(message.origin, clip.origin);
    expect(message.clock, clip.clock);
    expect(message.age, const Duration(milliseconds: 1234));
    expect(message.text, clip.text);
  });

  test('half an emoji does not break anything', () {
    // Some apps cut text in the middle of a surrogate pair.
    final message = ClipMessage(
      id: '0' * 32,
      origin: 'a' * 64,
      clock: const ClipClock(1),
      age: Duration.zero,
      text: 'cut \ud83d',
    );
    final received = ClipMessage.fromJson(sent(message.toJson()));
    expect(received.text, startsWith('cut '));
  });

  test('a device says if it could connect back, or that it can not tell', () {
    for (final reachable in [true, false, null]) {
      final reply = HelloReply.fromJson(
        sent(
          HelloReply(
            name: 'Test PC',
            clock: const ClipClock(1),
            reachable: reachable,
          ).toJson(),
        ),
      );
      expect(reply.reachable, reachable);
    }
  });

  test('answers from a newer version are understood', () {
    expect(
      ClipReply.fromJson(sent({'result': 'queued'})).result,
      ClipResult.unsupported,
    );
    final info = DeviceInfo.fromJson(
      sent({'protocol': 2, 'deviceId': 'a' * 64, 'battery': 80}),
    );
    expect((info.protocol, info.pairing, info.name), (2, false, null));
  });

  group('device names are safe to show', () {
    for (final (what, name, shown) in [
      ('a normal one', 'Büro-PC 😀', 'Büro-PC 😀'),
      ('line breaks', 'My\r\nMac\t2', 'My Mac 2'),
      ('invisible characters', 'P\u200bC\u202e\u0007', 'PC'),
      ('nothing', ' \u200b ', 'Unnamed device'),
      ('a long one', 'x' * 500, 'x' * 40),
      ('a long one with emoji', '😀' * 50, '😀' * 40),
    ]) {
      test(what, () => expect(cleanDeviceName(name), shown));
    }
  });
}

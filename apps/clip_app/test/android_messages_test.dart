import 'package:clip_app/src/android/messages.dart';
import 'package:clip_core/clip_core.dart';
import 'package:flutter_test/flutter_test.dart';

SendResult _mac(ClipResult? result, [PeerStatus status = .connected]) =>
    (deviceName: 'Test Mac', result: result, status: status);

SendResult _pc(ClipResult? result, [PeerStatus status = .connected]) =>
    (deviceName: 'Test PC', result: result, status: status);

void main() {
  test('says where the text went', () {
    for (final (results, message) in [
      ([_mac(.applied)], 'Sent to Test Mac'),
      ([_mac(.duplicate)], 'Sent to Test Mac'),
      ([_mac(.applied), _pc(.applied)], 'Sent to Test Mac and Test PC'),
      (
        [_mac(.applied), _pc(.applied), _mac(.applied)],
        'Sent to Test Mac, Test PC and Test Mac',
      ),
      (
        [_mac(.applied), _pc(null, .offline)],
        'Sent to Test Mac. Not yet: Test PC does not answer',
      ),
      ([_mac(null, .offline)], 'Not sent yet: Test Mac does not answer'),
      (
        [_mac(null, .offline), _pc(null, .connecting)],
        'Not sent yet: Test Mac and Test PC do not answer',
      ),
      (
        [_mac(null, .notPairedThere)],
        'Not sent: Test Mac has to be paired again',
      ),
      ([_mac(.paused)], 'Not sent: sharing is paused on Test Mac'),
      (
        [_mac(.paused), _pc(null, .offline)],
        'Not sent yet: Test PC does not answer, sharing is paused on Test Mac',
      ),
      ([_mac(.stale)], 'Not sent: Test Mac has a newer copy'),
      (<SendResult>[], 'Not sent: pair a device first'),
    ]) {
      expect(describeSending(.sent(results)), message);
    }
  });

  test('says why it was not sent', () {
    for (final (reason, message) in <(KeepReason, String)>[
      (.empty, 'the clipboard is empty'),
      (.concealed, 'it is marked as private, like a password'),
      (.noText, 'only text can be shared for now'),
      (.tooLong, 'the text is too long'),
      (.paused, 'sharing is paused'),
    ]) {
      expect(describeSending(.kept(reason)), 'Not sent: $message');
    }
  });
}

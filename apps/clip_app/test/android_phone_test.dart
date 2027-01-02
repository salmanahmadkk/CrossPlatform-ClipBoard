// The app on a phone, without a screen, paired with a second device over real
// TLS connections. Only Android itself and the discovery service are fakes.
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:clip_app/src/android/android_phone.dart';
import 'package:clip_app/src/android/android_system.dart';
import 'package:clip_core/clip_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_android.dart';
import 'support/fake_bonsoir.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late BonsoirPlatformInterface realBonsoir;
  late FakeBonsoir bonsoir;
  late HttpOverrides? noHttp;
  late Directory folder;
  late FakeAndroid android;
  late AndroidPhone phone;
  late ClipNode mac;
  late MemoryClipboard macClipboard;

  setUp(() async {
    // Widget tests answer every HTTP request by themselves, normally.
    noHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    realBonsoir = BonsoirPlatformInterface.instance;
    BonsoirPlatformInterface.instance = bonsoir = FakeBonsoir();
    folder = Directory.systemTemp.createTempSync('clip_phone_');
    android = FakeAndroid('${folder.path}/phone');
    phone = AndroidPhone();
    final store = DeviceStore(Directory('${folder.path}/mac'));
    mac = ClipNode(
      identity: store.loadOrCreateIdentity('Test Mac'),
      store: store,
      clipboard: macClipboard = MemoryClipboard(),
    );
    await mac.start(port: 0, address: InternetAddress.loopbackIPv4);
  });

  tearDown(() async {
    await phone.model?.stop();
    await mac.stop();
    android.dispose();
    folder.deleteSync(recursive: true);
    BonsoirPlatformInterface.instance = realBonsoir;
    HttpOverrides.global = noHttp;
  });

  Future<void> start() =>
      phone.start(port: 0, address: InternetAddress.loopbackIPv4);

  Future<void> startPaired() async {
    await start();
    await pairWith(mac, phone.model!.node);
    await waitUntil(
      () => phone.model!.node.peers.single.status == .connected,
      'the Mac is connected',
    );
  }

  test('has the name of the phone, and runs in the background only when '
      'something is paired', () async {
    await start();
    expect(phone.model!.node.identity.name, 'Test phone');
    expect(android.isReady, isTrue);
    expect(android.service, containsPair('isPaired', false));

    await pairWith(mac, phone.model!.node);
    await waitUntil(() => android.service!['isPaired'] == true, 'the service');
    expect(android.service, containsPair('title', 'Sharing is on'));
    expect(
      android.service,
      containsPair('text', 'Copied something? Tap here to send it.'),
    );

    phone.model!.forget(mac.identity.deviceId);
    await waitUntil(() => android.service!['isPaired'] == false, 'its end');
  });

  test('a copy from the Mac arrives by itself', () async {
    await startPaired();
    macClipboard.copy('from the Mac');
    await waitUntil(() => android.clip != null, 'the text is on the phone');
    expect(android.clip!['text'], 'from the Mac');
    await waitUntil(
      () => android.service!['title'] == 'Text from Test Mac, ready to paste',
      'the notification',
    );
    // The lock screen must not show it.
    expect('${android.service}', isNot(contains('from the Mac')));
  });

  test('the tile sends the clipboard, and says where it went', () async {
    await startPaired();
    android.clip = FakeAndroid.textClip('from the phone');
    expect(await android.tapTile(), 'Sent to Test Mac');
    expect(macClipboard.text, 'from the phone');
    // Once more, although it is there already.
    expect(await android.tapTile(), 'Sent to Test Mac');

    android.clip = null;
    expect(await android.tapTile(), 'Not sent: the clipboard is empty');
    android.clip = {
      'concealed': true,
      'formats': <String>['text/plain'],
    };
    expect(
      await android.tapTile(),
      'Not sent: it is marked as private, like a password',
    );
    android.clip = {'error': 'no_focus'};
    expect(await android.tapTile(), contains('Try again'));
  });

  test('a text that the other device copied can be sent back', () async {
    await startPaired();
    macClipboard.copy('from the Mac');
    await waitUntil(() => android.clip != null, 'the text is on the phone');
    macClipboard.copy('something else', concealed: true);
    // Nobody can copy on two devices in the same millisecond.
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(await android.tapTile(), 'Sent to Test Mac');
    expect(macClipboard.text, 'from the Mac');
  });

  test('a text that is too long for Android stays on the Mac', () async {
    await startPaired();
    macClipboard.copy('x' * 250001);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(android.clip, isNull);
    macClipboard.copy('x' * 250000);
    await waitUntil(() => android.clip != null, 'the text is on the phone');
  });

  test('opening the app sends what was just copied', () async {
    await startPaired();
    android.copyAndOpen('copied in another app');
    await waitUntil(
      () => macClipboard.text == 'copied in another app',
      'the Mac has it',
    );
  });

  test('can be paused from the notification', () async {
    await startPaired();
    await android.pause(true);
    expect(android.service, containsPair('isPaused', true));
    expect(android.service, containsPair('title', 'Sharing is paused'));
    android.clip = FakeAndroid.textClip('private');
    expect(await android.tapTile(), 'Not sent: sharing is paused');
    await android.pause(false);
    expect(await android.tapTile(), 'Sent to Test Mac');
  });

  test('says so when nothing is paired, or nobody answers', () async {
    await start();
    android.clip = FakeAndroid.textClip('from the phone');
    expect(await android.tapTile(), 'Not sent: pair a device first');

    await pairWith(mac, phone.model!.node);
    await mac.stop();
    expect(await android.tapTile(), 'Not sent yet: Test Mac does not answer');
    await android.change(addresses: []);
    expect(
      await android.tapTile(),
      'Not sent yet: this device is not on Wi-Fi',
    );
  });

  test('looks for devices only while the screen is on', () async {
    android.isScreenOn = false;
    await start();
    await pumpEventQueue();
    expect(bonsoir.searches, 0);
    await android.change(isScreenOn: true);
    await pumpEventQueue();
    expect(bonsoir.searches, 1);
    await android.change(isScreenOn: false);
    await pumpEventQueue();
    expect(bonsoir.discovery.isStopped, isTrue);
    await android.change(addresses: ['192.0.2.10']);
    await pumpEventQueue();
    expect(bonsoir.searches, 1);
  });

  test('tells the others as soon as its screen goes on', () async {
    await startPaired();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final heard = <NodeEvent>[];
    mac.events.listen(heard.add);
    await android.change(isScreenOn: false);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(heard, isEmpty);
    await android.change(isScreenOn: true);
    await waitUntil(() => heard.isNotEmpty, 'the Mac has heard something');
  });

  test('guides through the setup once something is paired', () async {
    await start();
    expect(phone.nextStep, isNull);
    await pairWith(mac, phone.model!.node);
    expect(phone.nextStep, SetupStep.notifications);

    await phone.ask(phone.nextStep!);
    expect(android.calls, ['allowNotifications']);
    android.done.add('notifications');
    await phone.refresh();
    expect(phone.nextStep, SetupStep.background);

    phone.skip(.background);
    expect(phone.nextStep, SetupStep.tile);
    await phone.ask(.tile);
    expect(android.calls.last, 'addTile');
    expect(phone.nextStep, isNull);
  });

  test('says so when it can not start', () async {
    File('${folder.path}/phone').writeAsStringSync('not a folder');
    await start();
    expect(phone.model, isNull);
    expect(phone.error, isA<FileSystemException>());
    expect(await android.tapTile(), contains('can’t start'));
  });
}

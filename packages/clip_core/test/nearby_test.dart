// Which devices can be picked for pairing, over real TLS connections on this
// computer.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:clip_core/clip_core.dart';
import 'package:clip_core/src/node/nearby.dart';
import 'package:clip_core/src/transport/device_server.dart';
import 'package:test/test.dart';

import 'support/test_device.dart';

void main() {
  late Nearby nearby;
  final changes = <List<String>>[];

  setUp(() {
    changes.clear();
    nearby = Nearby(
      ownDeviceId: 'own device',
      retryPauses: const [Duration(seconds: 1)],
      onIdentified: (_, _) {},
      onLost: (_) {},
      onCandidatesChanged: () => changes.add([
        for (final candidate in nearby.candidates) candidate.name,
      ]),
    );
    addTearDown(nearby.close);
  });

  test('a device that answers late does not hold back the others', () async {
    final slow = await _Device.start('Slow phone');
    final quick = await _Device.start('Quick PC');
    slow.hold();
    nearby
      ..update([slow.advert, quick.advert])
      ..askForNames(true, interval: const Duration(milliseconds: 20));
    await until(
      () => changes.isNotEmpty,
      'a device shows up',
      limit: const Duration(seconds: 2),
    );
    expect(changes, [
      ['Quick PC'],
    ]);

    await until(() => quick.asked > 5, 'the quick one is asked many times');
    expect(slow.asked, 1, reason: 'it is still busy with the first time');

    slow.letGo();
    await until(() => changes.length > 1, 'the slow one shows up too');
    await until(() => slow.asked > 3, 'it is asked again');
    // The slow one was found first. But the list must not move under the
    // mouse of the user.
    expect(changes, [
      ['Quick PC'],
      ['Quick PC', 'Slow phone'],
    ]);
  });

  test('a device stays in the list until it says no, stops answering or '
      'leaves', () async {
    final devices = [
      for (final name in ['A', 'B', 'C']) await _Device.start(name),
    ];
    final [a, b, c] = devices;
    nearby
      ..update([for (final device in devices) device.advert])
      ..askForNames(true, interval: const Duration(milliseconds: 20));
    List<String> shown() => changes.lastOrNull ?? const [];
    await until(() => shown().length == 3, 'all show up');
    changes.clear();
    final askedBefore = a.asked;
    await until(() => a.asked > askedBefore + 5, 'they are asked many times');
    expect(changes, isEmpty);

    a.pairing = false;
    await until(() => !shown().contains('A') && changes.isNotEmpty, 'A left');
    await b.stop();
    await until(() => !shown().contains('B'), 'B left');
    expect(shown(), ['C']);

    // Discovery finds another address for it, and then loses it.
    nearby.update([
      c.advertAt(const ['127.0.0.1', '::1']),
    ]);
    final asked = c.asked;
    await until(() => c.asked > asked + 2, 'it is asked at its new address');
    expect(shown(), ['C']);
    nearby.update(const []);
    expect(shown(), isEmpty);
  });

  test(
    'a device that is found while pairing is open is asked at once',
    () async {
      final pc = await _Device.start('PC');
      nearby
        ..askForNames(true, interval: const Duration(minutes: 1))
        ..update([pc.advert]);
      await until(() => changes.isNotEmpty, 'the PC shows up');
      expect(changes, [
        ['PC'],
      ]);

      nearby.askForNames(false);
      expect(nearby.candidates, isEmpty);
    },
  );
}

/// A device with pairing open, that can take its time to say so.
class _Device {
  _Device._(this._identity);

  static Future<_Device> start(String name) async {
    final device = _Device._(DeviceIdentity.generate(name: name));
    device._server = await DeviceServer.start(
      identity: device._identity,
      trustedCertificates: const [],
      isPaired: (_) => false,
      port: 0,
      address: InternetAddress.loopbackIPv4,
      routes: {
        'GET /v1/info': Route((_) => device._answer(), forEveryone: true),
      },
    );
    addTearDown(device.stop);
    return device;
  }

  final DeviceIdentity _identity;
  late final DeviceServer _server;
  Completer<void> _hold = Completer<void>()..complete();

  /// How often it was asked for its name.
  int asked = 0;
  bool pairing = true;

  void hold() => _hold = Completer<void>();
  void letGo() => _hold.complete();

  Future<Reply> _answer() async {
    asked++;
    await _hold.future;
    return Reply(
      DeviceInfo(
        deviceId: _identity.deviceId,
        pairing: pairing,
        name: pairing ? _identity.name : null,
      ).toJson(),
    );
  }

  NearbyDevice get advert => advertAt(const ['127.0.0.1']);

  NearbyDevice advertAt(List<String> addresses) => NearbyDevice(
    instanceName: 'cpclip-${_identity.shortId}',
    addresses: addresses,
    port: _server.port,
  );

  Future<void> stop() => _server.close();
}

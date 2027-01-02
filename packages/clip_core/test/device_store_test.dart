@TestOn('vm')
library;

import 'dart:io';

import 'package:clip_core/clip_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory parent;
  late DeviceStore store;

  setUp(() {
    parent = Directory.systemTemp.createTempSync('clip_store_');
    store = DeviceStore(
      Directory('${parent.path}${Platform.pathSeparator}new folder'),
    );
  });
  tearDown(() => parent.deleteSync(recursive: true));

  test('a device keeps its identity', () {
    expect(store.loadIdentity(), isNull);
    final created = store.loadOrCreateIdentity('Test Mac');
    final loaded = store.loadOrCreateIdentity('Another name');
    expect(loaded.deviceId, created.deviceId);
    expect(loaded.privateKeyPem, created.privateKeyPem);
    expect(loaded.name, 'Test Mac');
  });

  test('a device remembers its paired devices', () {
    store.loadOrCreateIdentity('Test Mac');
    expect(store.loadDevices(), isEmpty);

    final other = DeviceIdentity.generate(name: 'Test PC');
    for (final endpoints in [
      const <Endpoint>[],
      const [Endpoint('192.0.2.5', 5000), Endpoint('pc.local', 47873)],
    ]) {
      store.saveDevices([
        PairedDevice(
          name: 'Test PC',
          certificatePem: other.certificatePem,
          endpoints: endpoints,
        ),
      ]);
      final loaded = store.loadDevices().single;
      expect(loaded.id, other.deviceId);
      expect(loaded.name, 'Test PC');
      expect(loaded.endpoints, endpoints);
    }
  });

  test('a device remembers that sharing is paused', () {
    store.loadOrCreateIdentity('Test Mac');
    expect(store.loadPaused(), isFalse);
    store.savePaused(true);
    expect(store.loadPaused(), isTrue);
    store.savePaused(false);
    expect(store.loadPaused(), isFalse);
  });

  test('other users of the computer can not read the key', () {
    store.loadOrCreateIdentity('Test Mac');
    expect(store.directory.statSync().modeString(), 'rwx------');
  }, testOn: '!windows');
}

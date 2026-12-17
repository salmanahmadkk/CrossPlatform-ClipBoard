import 'package:clip_app/src/discovery.dart';
import 'package:clip_app/src/phase0_screen.dart';
import 'package:clip_core/clip_core.dart';
import 'package:clip_platform/clip_platform.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows this device, nearby devices and clipboard events', (
    tester,
  ) async {
    final identity = DeviceIdentity.generate(name: 'Test Mac');
    await tester.pumpWidget(
      MaterialApp(
        home: Phase0Screen(
          identity: identity,
          instanceName: 'cpclip-me',
          devices: Stream.value(const [
            NearbyDevice(
              instanceName: 'cpclip-me',
              addresses: ['192.168.1.2'],
              port: 47873,
              protocolVersion: 1,
            ),
            NearbyDevice(
              instanceName: 'cpclip-pc',
              addresses: ['192.168.1.3'],
              port: 47873,
              protocolVersion: 1,
            ),
          ]),
          clipboardEvents: Stream.value(const [
            ClipboardEvent(
              changeCount: 1,
              formats: ['public.utf8-plain-text'],
              fromSync: false,
              concealed: false,
              text: 'copied text',
            ),
            ClipboardEvent(
              changeCount: 2,
              formats: ['org.nspasteboard.ConcealedType'],
              fromSync: false,
              concealed: true,
            ),
          ]),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Test Mac'), findsOneWidget);
    expect(find.textContaining(identity.shortId), findsOneWidget);
    expect(find.text('cpclip-me (this device)'), findsOneWidget);
    expect(find.text('cpclip-pc'), findsOneWidget);
    expect(find.text('copied text'), findsOneWidget);
    expect(find.text('(concealed: not read)'), findsOneWidget);
  });

  test('random instance names never contain the device name', () {
    final name = DeviceDiscovery.randomInstanceName();
    expect(name, matches(RegExp(r'^cpclip-[0-9a-f]{8}$')));
  });
}

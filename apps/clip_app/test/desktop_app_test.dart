// The whole window with a real device behind it, paired over real TLS
// connections with a second device. Only the clipboards and the discovery
// service are fakes.
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:clip_app/src/app_model.dart';
import 'package:clip_app/src/desktop/desktop_app.dart';
import 'package:clip_core/clip_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_bonsoir.dart';

void main() {
  testWidgets('pairs, shares copies, and removes the device again', (
    tester,
  ) async {
    // Widget tests answer every HTTP request by themselves, normally.
    final noHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = noHttp);
    final realBonsoir = BonsoirPlatformInterface.instance;
    final bonsoir = BonsoirPlatformInterface.instance = FakeBonsoir();
    final folder = Directory.systemTemp.createTempSync('clip_window_');
    ClipNode newNode(String name, MemoryClipboard clipboard) {
      final store = DeviceStore(Directory('${folder.path}/$name'));
      return ClipNode(
        identity: store.loadOrCreateIdentity(name),
        store: store,
        clipboard: clipboard,
      );
    }

    final clipboard = MemoryClipboard();
    final pcClipboard = MemoryClipboard();
    final model = AppModel(newNode('Test Mac', clipboard));
    final pc = newNode('Test PC', pcClipboard);

    Future<void> waitFor(String text) async {
      final watch = Stopwatch()..start();
      while (find.textContaining(text).evaluate().isEmpty) {
        if (watch.elapsed > const Duration(seconds: 10)) {
          final texts = tester.widgetList<Text>(find.byType(Text));
          fail('No "$text" in: ${texts.map((t) => t.data).join(' | ')}');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
    }

    await tester.runAsync(() async {
      await pc.start(port: 0, address: InternetAddress.loopbackIPv4);
      await tester.pumpWidget(
        DesktopApp(
          open: () async {
            await model.start(port: 0, address: InternetAddress.loopbackIPv4);
            return model;
          },
        ),
      );
      await waitFor('No other device yet');

      // The PC is found, but only offered once its user opens pairing too.
      while (!bonsoir.discovery.events.hasListener) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      bonsoir.discovery.events.add(
        BonsoirDiscoveryServiceResolvedEvent(
          service: BonsoirService(
            name: 'cpclip-pc',
            type: AppIds.serviceType,
            port: pc.port,
            hostAddresses: const ['127.0.0.1'],
            attributes: const {'v': '1'},
          ),
        ),
      );
      await tester.tap(find.text('Pair a device'));
      await waitFor('Looking for devices');
      pc.pairing.open();
      await waitFor('Test PC');

      await tester.tap(find.text('Pair'));
      await waitFor('Yes, same code');
      final code = (pc.pairing.state as PairingCompare).code;
      expect(
        find.text('${code.substring(0, 3)} ${code.substring(3)}'),
        findsOneWidget,
      );
      await tester.tap(find.text('Yes, same code'));
      await waitFor('on “Test PC” too');
      pc.pairing.answer(same: true);
      await waitFor('Paired with Test PC');
      await tester.tap(find.text('Done'));
      await waitFor('Connected');

      clipboard.copy('hello PC');
      await waitFor('Got 8 characters from here');
      expect(pcClipboard.text, 'hello PC');
      pcClipboard.copy('hi Mac');
      await waitFor('6 characters, copied on Test PC');
      expect(clipboard.text, 'hi Mac');

      await tester.tap(find.byTooltip('More about Test PC'));
      await waitFor('Remove device');
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Remove device'));
      await waitFor('Remove Test PC?');
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.widgetWithText(FilledButton, 'Remove device'));
      await waitFor('No other device yet');
      pcClipboard.copy('anyone there?');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(clipboard.text, 'hi Mac');

      await model.stop();
      await pc.stop();
    });
    folder.deleteSync(recursive: true);
    BonsoirPlatformInterface.instance = realBonsoir;
  });

  testWidgets('says so when it can not start', (tester) async {
    await tester.pumpWidget(
      DesktopApp(
        open: () async => throw const FileSystemException('No space left'),
      ),
    );
    await tester.pump();
    expect(find.text('The app can’t start'), findsOneWidget);
    expect(find.textContaining('No space left'), findsOneWidget);
  });
}

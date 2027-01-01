import 'dart:async';
import 'dart:io';

import 'package:clip_core/clip_core.dart';
import 'package:clip_platform/clip_platform.dart';
import 'package:flutter/material.dart';

import 'src/discovery.dart';
import 'src/phase0_screen.dart';
import 'src/phone_checks.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Phase 0: a fresh identity per launch. Phase 1 stores it in the Keychain /
  // Credential Manager / Android Keystore.
  final identity = DeviceIdentity.generate(name: Platform.localHostname);

  final discovery = DeviceDiscovery();
  unawaited(
    discovery.start().catchError((Object error) {
      debugPrint('Discovery failed to start: $error');
    }),
  );

  Stream<List<ClipboardEvent>>? clipboardEvents;
  if (Platform.isMacOS || Platform.isWindows) {
    final recent = <ClipboardEvent>[];
    clipboardEvents = ClipPlatform()
        .watch(markerFormat: AppIds.clipboardMarkerFormat)
        .map<List<ClipboardEvent>>((event) {
          recent.insert(0, event);
          if (recent.length > 20) recent.removeLast();
          return List.unmodifiable(recent);
        })
        .asBroadcastStream();
  }

  runApp(
    MaterialApp(
      title: AppIds.displayName,
      theme: ThemeData(colorSchemeSeed: Colors.indigo),
      home: Phase0Screen(
        identity: identity,
        instanceName: discovery.instanceName,
        devices: discovery.devices,
        clipboardEvents: clipboardEvents,
        phoneChecks: Platform.isAndroid || Platform.isIOS
            ? const PhoneChecks()
            : null,
      ),
    ),
  );
}

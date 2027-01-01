import 'dart:async';
import 'dart:io';

import 'package:clip_core/clip_core.dart';
import 'package:flutter/material.dart';

import 'src/app_model.dart';
import 'src/desktop/desktop_app.dart';
import 'src/discovery.dart';
import 'src/phase0_screen.dart';
import 'src/phone_checks.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isMacOS || Platform.isWindows) {
    runApp(const DesktopApp(open: AppModel.open));
  } else {
    runApp(_phoneApp());
  }
}

/// Phones still run the checks of Phase 0. Phases 3 (Android) and 4 (iPhone)
/// bring the real app.
Widget _phoneApp() {
  final discovery = DeviceDiscovery();
  unawaited(
    discovery.start().catchError((Object error) {
      debugPrint('Discovery failed to start: $error');
    }),
  );
  return MaterialApp(
    title: AppIds.displayName,
    theme: ThemeData(colorSchemeSeed: Colors.indigo),
    home: Phase0Screen(
      // A new identity on every launch: phones don't pair yet.
      identity: DeviceIdentity.generate(name: Platform.localHostname),
      instanceName: discovery.instanceName,
      devices: discovery.devices,
      phoneChecks: const PhoneChecks(),
    ),
  );
}

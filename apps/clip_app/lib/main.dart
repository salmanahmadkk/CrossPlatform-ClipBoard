import 'dart:async';
import 'dart:io';

import 'package:clip_core/clip_core.dart';
import 'package:flutter/material.dart';

import 'src/android/android_app.dart';
import 'src/android/android_phone.dart';
import 'src/app_model.dart';
import 'src/desktop/desktop_app.dart';
import 'src/discovery.dart';
import 'src/phase0_screen.dart';
import 'src/phone_checks.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isMacOS || Platform.isWindows) {
    runApp(const DesktopApp(open: AppModel.open));
  } else if (Platform.isAndroid) {
    final phone = AndroidPhone();
    runApp(AndroidApp(phone));
    // Not in the widget: it also runs in the background, without a screen.
    unawaited(phone.start());
  } else {
    runApp(_iPhoneApp());
  }
}

/// The iPhone still runs the checks of Phase 0. Phase 4 brings the real app.
Widget _iPhoneApp() {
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
      // A new identity on every launch: it doesn't pair yet.
      identity: DeviceIdentity.generate(name: Platform.localHostname),
      instanceName: discovery.instanceName,
      devices: discovery.devices,
      phoneChecks: const PhoneChecks(),
    ),
  );
}

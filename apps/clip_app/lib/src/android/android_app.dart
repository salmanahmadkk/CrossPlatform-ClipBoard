import 'package:clip_core/clip_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../views/app_screen.dart';
import '../views/sheets.dart';
import 'android_phone.dart';
import 'phone_home_view.dart';

/// The screen of the app on an Android phone.
class AndroidApp extends StatefulWidget {
  const AndroidApp(this.phone, {super.key});

  final AndroidPhone phone;

  @override
  State<AndroidApp> createState() => _AndroidAppState();
}

class _AndroidAppState extends State<AndroidApp> {
  late final _lifecycle = AppLifecycleListener(
    // Maybe back from a question or the settings of Android.
    onResume: widget.phone.refresh,
  );

  @override
  void initState() {
    super.initState();
    _lifecycle;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      // After a start in the background, there is no screen yet. Then
      // MaterialApp must wait: it sets the colors of the system bars only once.
      MediaQuery.sizeOf(context).isEmpty ? const SizedBox.shrink() : _app();

  Widget _app() => MaterialApp(
    title: AppIds.displayName,
    theme: sheetTheme(.light),
    darkTheme: sheetTheme(.dark),
    debugShowCheckedModeBanner: false,
    home: Builder(
      builder: (context) => AnnotatedRegion(
        value: _systemBars(Theme.of(context).brightness),
        child: Scaffold(
          body: SafeArea(
            child: ListenableBuilder(
              listenable: widget.phone,
              builder: (context, _) => _content(widget.phone),
            ),
          ),
        ),
      ),
    ),
  );

  /// See-through, with icons that stand out from our background.
  static SystemUiOverlayStyle _systemBars(Brightness brightness) {
    final icons = brightness == .light ? Brightness.dark : Brightness.light;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: icons,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: icons,
      systemNavigationBarContrastEnforced: false,
    );
  }

  Widget _content(AndroidPhone phone) => switch ((phone.model, phone.error)) {
    (final model?, _) => AppScreen(
      model: model,
      home: (context, devices, openPairing) => PhoneHomeView(
        deviceName: model.node.identity.name,
        paused: model.paused,
        lastCopy: model.lastCopy,
        problem: model.problem,
        devices: devices,
        onPause: (paused) => model.paused = paused,
        onPair: openPairing,
        onRemove: model.forget,
        onSend: phone.sendClipboard,
        nextStep: phone.nextStep,
        canAddTile: phone.canAddTile,
        onAsk: phone.ask,
        onSkip: phone.skip,
      ),
    ),
    (_, final error?) => StartError(error),
    _ => const SizedBox.shrink(),
  };
}

import 'dart:async';
import 'dart:ui';

import 'package:clip_core/clip_core.dart';
import 'package:flutter/material.dart';

import '../app_model.dart';
import '../views/app_screen.dart';
import '../views/sheets.dart';
import 'home_view.dart';

/// The app on a Mac or a Windows PC.
class DesktopApp extends StatefulWidget {
  const DesktopApp({super.key, required this.open});

  /// Starts this computer as a device.
  final Future<AppModel> Function() open;

  @override
  State<DesktopApp> createState() => _DesktopAppState();
}

class _DesktopAppState extends State<DesktopApp> {
  late final _lifecycle = AppLifecycleListener(
    // The user is looking: show how things are now.
    onResume: () => _model?.node.checkPeers(),
    onExitRequested: _stop,
  );
  AppModel? _model;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _lifecycle;
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      final model = await widget.open();
      if (mounted) setState(() => _model = model);
    } on Object catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  /// Says goodbye to the network, but doesn't keep the user waiting.
  Future<AppExitResponse> _stop() async {
    await _model?.stop().timeout(const Duration(seconds: 2), onTimeout: () {});
    return .exit;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: AppIds.displayName,
    theme: sheetTheme(.light),
    darkTheme: sheetTheme(.dark),
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      body: switch ((_model, _error)) {
        (final model?, _) => AppScreen(
          model: model,
          home: (context, devices, openPairing) => HomeView(
            deviceName: model.node.identity.name,
            paused: model.paused,
            lastCopy: model.lastCopy,
            problem: model.problem,
            devices: devices,
            onPause: (paused) => model.paused = paused,
            onPair: openPairing,
            onRemove: model.forget,
          ),
        ),
        (_, final error?) => StartError(error),
        _ => const SizedBox.shrink(),
      },
    ),
  );
}

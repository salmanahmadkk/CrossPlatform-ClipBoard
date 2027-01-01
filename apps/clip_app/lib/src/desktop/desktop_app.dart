import 'dart:async';
import 'dart:ui';

import 'package:clip_core/clip_core.dart';
import 'package:flutter/material.dart';

import '../app_model.dart';
import 'home_view.dart';
import 'pairing_view.dart';
import 'sheets.dart';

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
        (final model?, _) => ListenableBuilder(
          listenable: model,
          builder: (context, _) => _Screen(model),
        ),
        (_, final error?) => _StartError(error),
        _ => const SizedBox.shrink(),
      },
    ),
  );
}

class _Screen extends StatefulWidget {
  const _Screen(this.model);

  final AppModel model;

  @override
  State<_Screen> createState() => _ScreenState();
}

class _ScreenState extends State<_Screen> {
  AppModel get _model => widget.model;
  Pairing get _pairing => _model.node.pairing;
  var _ownAddresses = const <Endpoint>[];

  Future<void> _openPairing() async {
    _pairing.open();
    final addresses = await localAddresses();
    if (!mounted) return;
    setState(
      () => _ownAddresses = [
        for (final address in addresses) Endpoint(address, _model.node.port),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final node = _model.node;
    if (_pairing.state is! PairingClosed) {
      return PairingView(
        computerName: node.identity.name,
        state: _pairing.state,
        candidates: node.candidates,
        ownAddresses: _ownAddresses,
        onConnect: (endpoints) => unawaited(_pairing.connect(endpoints)),
        onAnswer: (same) => _pairing.answer(same: same),
        onOpen: _openPairing,
        onClose: _pairing.close,
      );
    }
    return HomeView(
      computerName: node.identity.name,
      paused: _model.paused,
      lastCopy: _model.lastCopy,
      problem: _model.problem,
      devices: [
        for (final peer in node.peers)
          DeviceRow(
            id: peer.device.id,
            name: peer.device.name,
            status: peer.status,
            lastExchange: _model.lastExchangeWith(peer.device.id),
          ),
      ],
      onPause: (paused) => _model.paused = paused,
      onPair: _openPairing,
      onRemove: _model.forget,
    );
  }
}

class _StartError extends StatelessWidget {
  const _StartError(this.error);

  final Object error;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ListView(
      padding: const .all(20),
      children: [
        Text('The app can’t start', style: text.headlineSmall),
        const SizedBox(height: 4),
        SelectableText('$error', style: text.bodyMedium),
      ],
    );
  }
}

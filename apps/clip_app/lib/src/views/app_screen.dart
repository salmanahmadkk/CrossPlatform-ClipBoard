import 'dart:async';

import 'package:clip_core/clip_core.dart';
import 'package:flutter/material.dart';

import '../app_model.dart';
import 'device_sheets.dart';
import 'pairing_view.dart';

/// Shows how to pair while pairing is open, and the home view otherwise.
class AppScreen extends StatefulWidget {
  const AppScreen({super.key, required this.model, required this.home});

  final AppModel model;

  /// Builds the home view. `openPairing` is for its button.
  final Widget Function(
    BuildContext context,
    List<DeviceRow> devices,
    VoidCallback openPairing,
  )
  home;

  @override
  State<AppScreen> createState() => _AppScreenState();
}

class _AppScreenState extends State<AppScreen> {
  Pairing get _pairing => widget.model.node.pairing;
  var _ownAddresses = const <Endpoint>[];

  Future<void> _openPairing() async {
    _pairing.open();
    final addresses = await localAddresses();
    if (!mounted) return;
    setState(
      () => _ownAddresses = [
        for (final address in addresses)
          Endpoint(address, widget.model.node.port),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.model,
    builder: (context, _) {
      final model = widget.model;
      final node = model.node;
      if (_pairing.state is! PairingClosed) {
        // The back button of a phone ends pairing, and not the app.
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (_, _) => _pairing.close(),
          child: PairingView(
            deviceName: node.identity.name,
            state: _pairing.state,
            candidates: node.candidates,
            ownAddresses: _ownAddresses,
            onConnect: (endpoints) => unawaited(_pairing.connect(endpoints)),
            onAnswer: (same) => _pairing.answer(same: same),
            onOpen: _openPairing,
            onClose: _pairing.close,
          ),
        );
      }
      return widget.home(context, [
        for (final peer in node.peers)
          DeviceRow(
            id: peer.device.id,
            name: peer.device.name,
            status: peer.status,
            lastExchange: model.lastExchangeWith(peer.device.id),
          ),
      ], _openPairing);
    },
  );
}

/// The app could not start.
class StartError extends StatelessWidget {
  const StartError(this.error, {super.key});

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

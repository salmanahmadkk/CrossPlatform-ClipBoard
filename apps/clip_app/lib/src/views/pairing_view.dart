import 'package:clip_core/clip_core.dart';
import 'package:flutter/material.dart';

import 'sheets.dart';

/// Pairs this device with another one, step by step.
class PairingView extends StatelessWidget {
  const PairingView({
    super.key,
    required this.deviceName,
    required this.state,
    required this.candidates,
    required this.ownAddresses,
    required this.onConnect,
    required this.onAnswer,
    required this.onOpen,
    required this.onClose,
  });

  final String deviceName;
  final PairingState state;
  final List<PairingCandidate> candidates;

  /// Where the other device can reach this one.
  final List<Endpoint> ownAddresses;
  final ValueChanged<List<Endpoint>> onConnect;
  final ValueChanged<bool> onAnswer;

  /// Starts again.
  final VoidCallback onOpen;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const .fromLTRB(20, 20, 20, 24),
    children: switch (state) {
      PairingCompare() && final state => _compare(context, state),
      PairingDone(:final device) => _done(context, device),
      PairingFailed(:final problem) => _failed(context, problem),
      PairingOpen(:final connecting, :final problem) => _search(
        context,
        connecting: connecting,
        problem: problem,
      ),
      PairingClosed() => const [],
    },
  );

  List<Widget> _search(
    BuildContext context, {
    required bool connecting,
    required PairingProblem? problem,
  }) {
    final text = Theme.of(context).textTheme;
    final colors = SheetColors.of(context);
    return [
      Text('Pair a device', style: text.headlineSmall),
      const SizedBox(height: 4),
      Text(
        'Open ${AppIds.displayName} on the other device, and choose “Pair a '
        'device” there too. Then pick it here.',
        style: text.bodyMedium,
      ),
      const SizedBox(height: 20),
      if (problem != null) ...[
        Sheet(
          color: colors.note,
          child: Padding(
            padding: const .all(16),
            child: Text(_explain(context, problem), style: text.bodyMedium),
          ),
        ),
        const SizedBox(height: 20),
      ],
      SheetStack(
        top: Padding(
          padding: const .all(16),
          child: Text(
            'This device shows up there as “$deviceName”.',
            style: text.bodyMedium,
          ),
        ),
        copies: [
          if (connecting || candidates.isEmpty)
            Padding(
              padding: const .all(16),
              child: Row(
                children: [
                  const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      connecting ? 'Connecting' : 'Looking for devices',
                      style: text.bodyMedium,
                    ),
                  ),
                ],
              ),
            )
          else
            for (final candidate in candidates)
              Padding(
                padding: const .fromLTRB(16, 10, 10, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        candidate.name,
                        style: text.titleMedium,
                        maxLines: 1,
                        overflow: .ellipsis,
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton(
                      onPressed: () => onConnect(candidate.endpoints),
                      child: const Text('Pair'),
                    ),
                  ],
                ),
              ),
        ],
      ),
      const SizedBox(height: 12),
      _ByAddress(
        ownAddresses: ownAddresses,
        onConnect: connecting ? null : onConnect,
      ),
      const SizedBox(height: 12),
      Align(
        alignment: .centerLeft,
        child: OutlinedButton(onPressed: onClose, child: const Text('Cancel')),
      ),
    ];
  }

  List<Widget> _compare(BuildContext context, PairingCompare state) {
    final text = Theme.of(context).textTheme;
    final code = '${state.code.substring(0, 3)} ${state.code.substring(3)}';
    return [
      Text(
        'Does “${state.deviceName}” show the same code?',
        style: text.headlineSmall,
      ),
      const SizedBox(height: 20),
      SheetStack(
        top: Padding(
          padding: const .symmetric(vertical: 28),
          child: Center(
            child: Text(
              code,
              semanticsLabel: state.code.split('').join(' '),
              style: text.displayMedium,
            ),
          ),
        ),
        copies: const [SizedBox(height: 10)],
      ),
      const SizedBox(height: 20),
      if (state.confirmedHere) ...[
        Text(
          'Now choose “Yes, same code” on “${state.deviceName}” too.',
          style: text.bodyMedium,
        ),
        const SizedBox(height: 16),
        Align(
          alignment: .centerLeft,
          child: OutlinedButton(
            onPressed: () => onAnswer(false),
            child: const Text('Cancel'),
          ),
        ),
      ] else ...[
        Text(
          'Look at both screens. If the codes differ, someone else in this '
          'network may be trying to get in between.',
          style: text.bodyMedium,
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            FilledButton(
              onPressed: () => onAnswer(true),
              child: const Text('Yes, same code'),
            ),
            OutlinedButton(
              onPressed: () => onAnswer(false),
              child: const Text('No, cancel'),
            ),
          ],
        ),
      ],
    ];
  }

  List<Widget> _done(BuildContext context, PairedDevice device) {
    final text = Theme.of(context).textTheme;
    return [
      Text('Paired with ${device.name}', style: text.headlineSmall),
      const SizedBox(height: 4),
      Text(
        isPhone(context)
            ? 'Try it: copy some text on ${device.name}. Then long-press in a '
                  'text field on this device, and tap Paste.'
            : 'Try it: copy some text here, then paste it on ${device.name}.',
        style: text.bodyMedium,
      ),
      const SizedBox(height: 20),
      SheetStack(
        top: Padding(
          padding: const .all(16),
          child: Text(deviceName, style: text.titleMedium),
        ),
        copies: [
          Padding(
            padding: const .all(16),
            child: Text(device.name, style: text.titleMedium),
          ),
        ],
      ),
      const SizedBox(height: 20),
      Align(
        alignment: .centerLeft,
        child: FilledButton(
          autofocus: !isPhone(context),
          onPressed: onClose,
          child: const Text('Done'),
        ),
      ),
    ];
  }

  List<Widget> _failed(BuildContext context, PairingProblem problem) {
    final text = Theme.of(context).textTheme;
    return [
      Text('Not paired', style: text.headlineSmall),
      const SizedBox(height: 4),
      Text(_explain(context, problem), style: text.bodyMedium),
      const SizedBox(height: 20),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          FilledButton(onPressed: onOpen, child: const Text('Try again')),
          OutlinedButton(onPressed: onClose, child: const Text('Close')),
        ],
      ),
    ];
  }
}

String _explain(
  BuildContext context,
  PairingProblem problem,
) => switch (problem) {
  .cancelledHere =>
    'You said that the codes are not the same. If that was a mistake, '
        'try again.',
  .cancelledThere => 'Pairing was cancelled on the other device.',
  .timedOut => 'It took too long. Try again on both devices.',
  .tooManyRequests => 'Too many devices asked to pair. Is this network safe?',
  .unreachable =>
    'The other device does not answer. Are both in the same network? If '
        'it is a Windows PC, its firewall may block the app: then start '
        'from the PC.'
        '${Theme.of(context).platform == .macOS ? ' On this Mac, check System Settings, Privacy & Security, Local Network.' : ''}',
  .notOpenThere => 'Choose “Pair a device” on the other device first.',
  .busyThere => 'The other device is just pairing with another one.',
  .thisDevice => 'That is the address of this device.',
  .incompatible =>
    'The other device answered something unexpected. Is the app up to '
        'date on both?',
};

/// For networks in which devices can't find each other.
class _ByAddress extends StatefulWidget {
  const _ByAddress({required this.ownAddresses, required this.onConnect});

  final List<Endpoint> ownAddresses;
  final ValueChanged<List<Endpoint>>? onConnect;

  @override
  State<_ByAddress> createState() => _ByAddressState();
}

class _ByAddressState extends State<_ByAddress> {
  final _address = TextEditingController();
  bool _isOpen = false;
  String? _error;

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  void _connect() {
    try {
      final endpoint = Endpoint.parse(_address.text);
      setState(() => _error = null);
      widget.onConnect?.call([endpoint]);
    } on FormatException {
      setState(() => _error = 'An address looks like 192.168.1.20');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_isOpen) {
      return Align(
        alignment: .centerLeft,
        child: Transform.translate(
          offset: const Offset(-10, 0), // In line with the other texts.
          child: TextButton(
            onPressed: () => setState(() => _isOpen = true),
            child: const Text('It doesn’t show up'),
          ),
        ),
      );
    }
    final text = Theme.of(context).textTheme;
    final own = widget.ownAddresses
        .map(
          (endpoint) =>
              endpoint.port == AppIds.defaultPort ? endpoint.host : '$endpoint',
        )
        .join(' or ');
    return Column(
      crossAxisAlignment: .start,
      children: [
        Text(
          'Type the address of the other device here'
          '${own.isEmpty ? '.' : ', or type $own there.'}',
          style: text.bodyMedium,
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: .start,
          children: [
            Expanded(
              child: TextField(
                controller: _address,
                autofocus: true,
                keyboardType: .url,
                autocorrect: false,
                onSubmitted: (_) => _connect(),
                decoration: InputDecoration(
                  labelText: 'Address',
                  errorText: _error,
                ),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(
              onPressed: widget.onConnect == null ? null : _connect,
              child: const Text('Pair'),
            ),
          ],
        ),
      ],
    );
  }
}

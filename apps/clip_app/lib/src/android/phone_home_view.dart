import 'dart:async';

import 'package:flutter/material.dart';

import '../app_model.dart';
import '../views/device_sheets.dart';
import '../views/sharing_notes.dart';
import 'android_system.dart';

/// What the user sees most of the time: is it on, which devices share the
/// clipboard, and how to send from here?
class PhoneHomeView extends StatelessWidget {
  const PhoneHomeView({
    super.key,
    required this.deviceName,
    required this.paused,
    required this.devices,
    required this.onPause,
    required this.onPair,
    required this.onRemove,
    required this.onSend,
    required this.onAsk,
    required this.onSkip,
    this.lastCopy,
    this.problem,
    this.nextStep,
    this.canAddTile = true,
  });

  final String deviceName;
  final bool paused;
  final List<DeviceRow> devices;
  final ClipEvent? lastCopy;
  final SetupProblem? problem;
  final ValueChanged<bool> onPause;
  final VoidCallback onPair;
  final ValueChanged<String> onRemove;

  /// Sends the clipboard, and returns what to tell the user.
  final Future<String> Function() onSend;

  final SetupStep? nextStep;
  final bool canAddTile;
  final ValueChanged<SetupStep> onAsk;
  final ValueChanged<SetupStep> onSkip;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const .fromLTRB(20, 20, 20, 24),
    children: [
      SharingHeader(paused: paused, onPause: onPause),
      const SizedBox(height: 20),
      if (problem case final problem?) ...[
        ProblemNote(problem),
        const SizedBox(height: 20),
      ],
      if (nextStep case final step?) ...[
        _StepNote(
          step,
          canAddTile: canAddTile,
          onAsk: () => onAsk(step),
          onSkip: () => onSkip(step),
        ),
        const SizedBox(height: 20),
      ],
      DeviceSheets(
        deviceName: deviceName,
        lastCopy: lastCopy,
        devices: devices,
        onRemove: onRemove,
        action: devices.isEmpty || paused ? null : _SendButton(onSend),
      ),
      const SizedBox(height: 20),
      PairButton(isFirst: devices.isEmpty, onPressed: onPair),
      if (devices.isNotEmpty) ...[
        const SizedBox(height: 28),
        const _HowTo(
          title: 'To send from here',
          text:
              'Android hides what you copy from apps in the background, so '
              'sending takes one tap. Copy something, then do one of these:',
          ways: [
            'Swipe down, and tap the notification of this app.',
            'Tap the “Send clipboard” tile. It is the last one in the Quick '
                'Settings, where you also turn Wi-Fi on and off. To move it '
                'up, tap the pencil there.',
            'Open this app. It sends what you have just copied.',
          ],
        ),
        const SizedBox(height: 16),
        const _HowTo(
          text:
              'Or don’t copy at all: select some text, tap Share, and pick '
              '“Send to my devices”. Most phones also show it in the menu that '
              'has Copy in it. On a Samsung phone, turn that on there: tap ⋮, '
              'then “Manage apps”.',
        ),
        const SizedBox(height: 28),
        const _HowTo(
          title: 'To paste here',
          text:
              'Copies from your other devices arrive by themselves, even '
              'while this app is closed. Long-press in a text field, then tap '
              'Paste.',
        ),
      ],
    ],
  );
}

/// Sends the clipboard, and says next to it what became of it.
class _SendButton extends StatefulWidget {
  const _SendButton(this.onSend);

  final Future<String> Function() onSend;

  @override
  State<_SendButton> createState() => _SendButtonState();
}

class _SendButtonState extends State<_SendButton> {
  bool _isSending = false;
  String? _message;
  Timer? _messageEnd;

  Future<void> _send() async {
    _messageEnd?.cancel();
    setState(() {
      _isSending = true;
      _message = null;
    });
    final message = await widget.onSend();
    if (!mounted) return;
    setState(() {
      _isSending = false;
      _message = message;
    });
    _messageEnd = Timer(
      const Duration(seconds: 8),
      () => setState(() => _message = null),
    );
  }

  @override
  void dispose() {
    _messageEnd?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Wrap(
    crossAxisAlignment: .center,
    spacing: 14,
    runSpacing: 8,
    children: [
      FilledButton(
        onPressed: _isSending ? null : _send,
        child: const Text('Send clipboard'),
      ),
      if (_message case final message?)
        Semantics(
          liveRegion: true,
          child: Text(message, style: Theme.of(context).textTheme.bodyMedium),
        ),
    ],
  );
}

class _StepNote extends StatelessWidget {
  const _StepNote(
    this.step, {
    required this.canAddTile,
    required this.onAsk,
    required this.onSkip,
  });

  final SetupStep step;
  final bool canAddTile;
  final VoidCallback onAsk;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final (title, text, button) = switch (step) {
      .notifications => (
        'Allow notifications',
        'Then you can send with one tap on the notification of this app, and '
            'it can tell you where your copy went.',
        'Allow notifications',
      ),
      .background => (
        'Let it run in the background',
        'Otherwise the phone stops the app after a while, and copies from '
            'your other devices don’t arrive any more.',
        'Allow it',
      ),
      .tile when canAddTile => (
        'Add the “Send clipboard” tile',
        'Then you can also send from the Quick Settings, where you turn Wi-Fi '
            'on and off.',
        'Add the tile',
      ),
      .tile => (
        'Add the “Send clipboard” tile',
        'Open the Quick Settings, where you turn Wi-Fi on and off. Tap the '
            'pencil there, and drag “Send clipboard” to the other tiles. Then '
            'you can also send from there.',
        null,
      ),
    };
    return Note(
      title: title,
      text: text,
      actions: [
        if (button != null) FilledButton(onPressed: onAsk, child: Text(button)),
        OutlinedButton(
          onPressed: onSkip,
          child: Text(button == null ? 'Done' : 'Not now'),
        ),
      ],
    );
  }
}

class _HowTo extends StatelessWidget {
  const _HowTo({this.title, required this.text, this.ways = const []});

  final String? title;
  final String text;
  final List<String> ways;

  @override
  Widget build(BuildContext context) {
    final styles = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: .start,
      children: [
        if (title case final title?) ...[
          Text(title, style: styles.titleMedium),
          const SizedBox(height: 4),
        ],
        Text(text, style: styles.bodyMedium),
        for (final way in ways)
          Padding(
            padding: const .only(top: 8),
            child: Row(
              crossAxisAlignment: .start,
              children: [
                Text('•', style: styles.bodyMedium),
                const SizedBox(width: 10),
                Expanded(child: Text(way, style: styles.bodyMedium)),
              ],
            ),
          ),
      ],
    );
  }
}

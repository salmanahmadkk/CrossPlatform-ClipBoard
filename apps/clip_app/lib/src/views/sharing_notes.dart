import 'package:clip_core/clip_core.dart';
import 'package:flutter/material.dart';

import '../app_model.dart';
import 'sheets.dart';

/// Says if sharing is on, with the button to change that.
class SharingHeader extends StatelessWidget {
  const SharingHeader({super.key, required this.paused, required this.onPause});

  final bool paused;
  final ValueChanged<bool> onPause;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: .start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                paused ? 'Sharing is paused' : 'Sharing is on',
                style: text.headlineSmall,
              ),
            ),
            if (paused)
              FilledButton(
                onPressed: () => onPause(false),
                child: const Text('Resume'),
              )
            else
              OutlinedButton(
                onPressed: () => onPause(true),
                child: const Text('Pause'),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          paused
              ? 'Nothing goes out, and nothing comes in.'
              : 'Copy on one device, then paste on another.',
          style: text.bodyMedium,
        ),
      ],
    );
  }
}

class PairButton extends StatelessWidget {
  const PairButton({super.key, required this.isFirst, required this.onPressed});

  /// Nothing is paired yet, so this is the thing to do.
  final bool isFirst;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Align(
    alignment: .centerLeft,
    child: isFirst
        ? FilledButton(onPressed: onPressed, child: const Text('Pair a device'))
        : OutlinedButton(
            onPressed: onPressed,
            child: const Text('Pair a device'),
          ),
  );
}

/// Something the user has to take care of.
class Note extends StatelessWidget {
  const Note({
    super.key,
    required this.title,
    required this.text,
    this.actions = const [],
  });

  final String title;
  final String text;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final styles = Theme.of(context).textTheme;
    return Sheet(
      color: SheetColors.of(context).note,
      child: Padding(
        padding: const .all(16),
        child: Column(
          crossAxisAlignment: .start,
          children: [
            Text(title, style: styles.titleMedium),
            const SizedBox(height: 4),
            Text(text, style: styles.bodyMedium),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(spacing: 12, runSpacing: 12, children: actions),
            ],
          ],
        ),
      ),
    );
  }
}

/// Explains what the user has to change in the system settings.
class ProblemNote extends StatelessWidget {
  const ProblemNote(this.problem, {super.key});

  final SetupProblem problem;

  @override
  Widget build(BuildContext context) {
    final platform = Theme.of(context).platform;
    final (title, text) = switch ((problem, platform)) {
      (.noNetwork, _) => (
        'This device is not on Wi-Fi',
        'Connect it to the same Wi-Fi as your other devices.',
      ),
      (.firewall, .macOS) => (
        'The firewall of this Mac blocks the app',
        'Your other devices can’t send anything here. Open System Settings, '
            'then Network, then Firewall, then Options, and allow '
            '${AppIds.displayName}.',
      ),
      (.firewall, .windows) => (
        'Windows Firewall blocks the app',
        'Your other devices can’t send anything here. Open Windows Security, '
            'then Firewall & network protection, then Allow an app through '
            'firewall. Tick ${AppIds.displayName} and Private.',
      ),
      (.firewall, _) => (
        'Your other devices can’t reach this one',
        'They get your copies, but they can’t send anything here. If a VPN '
            'is on, turn it off, or allow it to reach local devices.',
      ),
      (.discovery, .macOS) => (
        'The app can’t look for your devices',
        'Open System Settings, then Privacy & Security, then Local Network, '
            'and turn on ${AppIds.displayName}.',
      ),
      (.discovery, .windows) => (
        'The app can’t look for your devices',
        'Open Settings, then Network & internet, and make sure that this '
            'network is set to Private.',
      ),
      (.discovery, _) => (
        'The app can’t look for your devices',
        'Use the same Wi-Fi on all of them. A guest Wi-Fi often doesn’t let '
            'devices find each other.',
      ),
    };
    return Note(title: title, text: text);
  }
}

import 'package:clip_core/clip_core.dart';
import 'package:flutter/material.dart';

import '../app_model.dart';
import 'sheets.dart';

/// A paired device, as the screen shows it.
@immutable
class DeviceRow {
  const DeviceRow({
    required this.id,
    required this.name,
    required this.status,
    this.lastExchange,
  });

  final String id;
  final String name;
  final PeerStatus status;
  final ClipEvent? lastExchange;
}

/// What the user sees most of the time: is it on, and which devices share the
/// clipboard?
class HomeView extends StatelessWidget {
  const HomeView({
    super.key,
    required this.computerName,
    required this.paused,
    required this.devices,
    required this.onPause,
    required this.onPair,
    required this.onRemove,
    this.lastCopy,
    this.problem,
  });

  final String computerName;
  final bool paused;
  final List<DeviceRow> devices;
  final ClipEvent? lastCopy;
  final SetupProblem? problem;
  final ValueChanged<bool> onPause;
  final VoidCallback onPair;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ListView(
      padding: const .fromLTRB(20, 20, 20, 24),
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
        const SizedBox(height: 20),
        if (problem case final problem?) ...[
          _ProblemNote(problem),
          const SizedBox(height: 20),
        ],
        SheetStack(
          top: _SheetText(
            title: computerName,
            trailing: Text('This computer', style: text.bodySmall),
            line: _describeCopy(context, lastCopy),
            lineTime: lastCopy?.time,
          ),
          copies: [
            if (devices.isEmpty)
              _SheetText(
                title: 'No other device yet',
                line:
                    'Open ${AppIds.displayName} on your other computer too, '
                    'then pair the two.',
              ),
            for (final device in devices)
              _SheetText(
                key: ValueKey(device.id),
                title: device.name,
                trailing: _Status(device.status),
                line: _describeDevice(context, device),
                lineTime: device.lastExchange?.time,
                menu: _DeviceMenu(device: device, onRemove: onRemove),
              ),
          ],
        ),
        const SizedBox(height: 20),
        Align(
          alignment: .centerLeft,
          child: devices.isEmpty
              ? FilledButton(
                  onPressed: onPair,
                  child: const Text('Pair a device'),
                )
              : OutlinedButton(
                  onPressed: onPair,
                  child: const Text('Pair a device'),
                ),
        ),
        const SizedBox(height: 20),
        Text(
          'Keep this window open. You can minimize it.',
          style: text.bodySmall,
        ),
      ],
    );
  }
}

String _time(BuildContext context, DateTime time) =>
    TimeOfDay.fromDateTime(time).format(context);

String _length(BuildContext context, Clip clip) {
  final length = clip.text.characters.length;
  return length == 1
      ? '1 character'
      : '${MaterialLocalizations.of(context).formatDecimal(length)} characters';
}

/// What is on the clipboard of this computer. Never the text itself: someone
/// else may look at the screen.
String _describeCopy(BuildContext context, ClipEvent? copy) {
  final paste = Theme.of(context).platform == .macOS ? '⌘V' : 'Ctrl+V';
  if (copy == null) return 'Nothing copied since the app was opened.';
  final time = _time(context, copy.time);
  return switch (copy.event) {
    CopyShared(:final clip) =>
      '${_length(context, clip)}, copied here at $time.',
    ClipReceived(:final clip, :final device) =>
      '${_length(context, clip)}, copied on ${device.name} at $time. '
          'Paste with $paste.',
    CopyKept(reason: .concealed) =>
      'Your last copy stays here: the app you copied from marked it as '
          'private.',
    CopyKept(reason: .noText) =>
      'Your last copy stays here: only text can be shared for now.',
    CopyKept(reason: .tooLong) =>
      'Your last copy stays here: it is too long to share.',
    CopyKept(reason: .paused) => 'Your last copy stays here.',
    _ => 'The clipboard is empty.',
  };
}

String _describeDevice(BuildContext context, DeviceRow device) {
  switch (device.status) {
    case .offline:
      return 'Is it on, and in the same network? If it comes back within '
          '2 minutes, it still gets your last copy.';
    case .blockedThere:
      return 'It can send to this computer, but not get anything from it. '
          'Its firewall is probably in the way.';
    case .notPairedThere:
      return 'This computer was removed there. Pair the two again.';
    case .connecting || .connected:
      break;
  }
  final exchange = device.lastExchange;
  if (exchange == null) return 'Nothing shared yet.';
  final time = _time(context, exchange.time);
  return switch (exchange.event) {
    ClipSent(result: .applied || .duplicate, :final clip) =>
      'Got ${_length(context, clip)} from here at $time.',
    ClipSent(result: .paused) =>
      'Did not take your copy at $time: sharing is paused there.',
    ClipSent(result: .stale) =>
      'Did not take your copy at $time: it has a newer one.',
    ClipSent() => 'Did not take your copy at $time.',
    ClipNotSent() => 'Your copy from before $time did not get there.',
    ClipReceived(result: .applied || .duplicate, :final clip) =>
      'Sent ${_length(context, clip)} here at $time.',
    ClipReceived(result: .paused) =>
      'Its copy at $time was not used: sharing is paused here.',
    ClipReceived(result: .stale || .expired) =>
      'Its copy at $time came too late and was not used.',
    _ => 'Its copy at $time could not be used here.',
  };
}

/// What is written on one sheet.
class _SheetText extends StatelessWidget {
  const _SheetText({
    super.key,
    required this.title,
    required this.line,
    this.lineTime,
    this.trailing,
    this.menu,
  });

  final String title;
  final String line;

  /// When [line] came true. A new time makes the ink look fresh for a moment.
  final DateTime? lineTime;
  final Widget? trailing;
  final Widget? menu;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: .fromLTRB(16, 12, menu == null ? 16 : 6, 14),
      child: Column(
        crossAxisAlignment: .start,
        children: [
          Row(
            crossAxisAlignment: .start,
            children: [
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(minHeight: 32),
                  alignment: .centerLeft,
                  // With a long name or large letters, the status gets its
                  // own line.
                  child: SizedBox(
                    width: .infinity,
                    child: Wrap(
                      alignment: .spaceBetween,
                      crossAxisAlignment: .center,
                      spacing: 12,
                      children: [
                        Text(
                          title,
                          style: text.titleMedium,
                          maxLines: 1,
                          overflow: .ellipsis,
                        ),
                        ?trailing,
                      ],
                    ),
                  ),
                ),
              ),
              if (menu case final menu?)
                SizedBox.square(dimension: 32, child: menu),
            ],
          ),
          Padding(
            padding: .only(right: menu == null ? 0 : 10),
            child: _FreshInk(
              key: ValueKey(lineTime),
              isFresh: lineTime != null,
              child: Text(line, style: text.bodyMedium),
            ),
          ),
        ],
      ),
    );
  }
}

/// Lets a new line stand out for a moment, so that the eye finds what changed.
class _FreshInk extends StatelessWidget {
  const _FreshInk({super.key, required this.isFresh, required this.child});

  final bool isFresh;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!isFresh || MediaQuery.disableAnimationsOf(context)) return child;
    final ink = SheetColors.of(context).ink;
    return TweenAnimationBuilder(
      tween: Tween(begin: 0.3, end: 0.0),
      duration: const Duration(milliseconds: 1200),
      curve: Curves.easeOut,
      builder: (context, strength, child) => DecoratedBox(
        decoration: BoxDecoration(color: ink.withValues(alpha: strength)),
        child: child,
      ),
      child: child,
    );
  }
}

class _Status extends StatelessWidget {
  const _Status(this.status);

  final PeerStatus status;

  @override
  Widget build(BuildContext context) {
    final color = SheetColors.of(context).ink;
    final (icon, label) = switch (status) {
      .connecting => (Icons.more_horiz, 'Connecting'),
      .connected => (Icons.circle, 'Connected'),
      .offline => (Icons.circle_outlined, 'Not reachable'),
      .blockedThere => (Icons.block, 'Blocked'),
      .notPairedThere => (Icons.link_off, 'Not paired there'),
    };
    return Row(
      mainAxisSize: .min,
      children: [
        Icon(icon, size: 10, color: color),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodySmall,
            maxLines: 1,
            overflow: .ellipsis,
          ),
        ),
      ],
    );
  }
}

class _DeviceMenu extends StatelessWidget {
  const _DeviceMenu({required this.device, required this.onRemove});

  final DeviceRow device;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) => PopupMenuButton<VoidCallback>(
    tooltip: 'More about ${device.name}',
    icon: const Icon(Icons.more_vert, size: 18),
    padding: .zero,
    onSelected: (action) => action(),
    itemBuilder: (context) => [
      PopupMenuItem(
        value: () => _askAndRemove(context),
        child: const Text('Remove device'),
      ),
    ],
  );

  Future<void> _askAndRemove(BuildContext context) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${device.name}?'),
        content: const Text(
          'The two no longer share their clipboards. To share again, you '
          'have to pair them again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove device'),
          ),
        ],
      ),
    );
    if (remove ?? false) onRemove(device.id);
  }
}

/// Explains what the user has to change in the system settings.
class _ProblemNote extends StatelessWidget {
  const _ProblemNote(this.problem);

  final SetupProblem problem;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final isMac = Theme.of(context).platform == .macOS;
    final (title, explanation) = switch (problem) {
      .firewall when isMac => (
        'The firewall of this Mac blocks the app',
        'Your other devices can’t send anything here. Open System Settings, '
            'then Network, then Firewall, then Options, and allow '
            '${AppIds.displayName}.',
      ),
      .firewall => (
        'Windows Firewall blocks the app',
        'Your other devices can’t send anything here. Open Windows Security, '
            'then Firewall & network protection, then Allow an app through '
            'firewall. Tick ${AppIds.displayName} and Private.',
      ),
      .discovery when isMac => (
        'The app can’t look for your devices',
        'Open System Settings, then Privacy & Security, then Local Network, '
            'and turn on ${AppIds.displayName}.',
      ),
      .discovery => (
        'The app can’t look for your devices',
        'Open Settings, then Network & internet, and make sure that this '
            'network is set to Private.',
      ),
    };
    return Sheet(
      color: SheetColors.of(context).note,
      child: Padding(
        padding: const .all(16),
        child: Column(
          crossAxisAlignment: .start,
          children: [
            Text(title, style: text.titleMedium),
            const SizedBox(height: 4),
            Text(explanation, style: text.bodyMedium),
          ],
        ),
      ),
    );
  }
}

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

/// This device on the white top sheet, and every paired device on a coloured
/// one below it.
class DeviceSheets extends StatelessWidget {
  const DeviceSheets({
    super.key,
    required this.deviceName,
    required this.lastCopy,
    required this.devices,
    required this.onRemove,
    this.action,
  });

  final String deviceName;
  final ClipEvent? lastCopy;
  final List<DeviceRow> devices;
  final ValueChanged<String> onRemove;

  /// A button on the sheet of this device.
  final Widget? action;

  @override
  Widget build(BuildContext context) => SheetStack(
    top: _SheetText(
      title: deviceName,
      trailing: Text(
        'This device',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      line: _describeCopy(context, lastCopy),
      lineTime: lastCopy?.time,
      action: action,
    ),
    copies: [
      if (devices.isEmpty)
        _SheetText(
          title: 'No other device yet',
          line:
              'Open ${AppIds.displayName} on your other device too, then pair '
              'the two.',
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
  );
}

String _time(BuildContext context, DateTime time) =>
    TimeOfDay.fromDateTime(time).format(context);

String _length(BuildContext context, Clip clip) {
  final length = clip.text.characters.length;
  return length == 1
      ? '1 character'
      : '${MaterialLocalizations.of(context).formatDecimal(length)} characters';
}

/// What is on the clipboard of this device. Never the text itself: someone
/// else may look at the screen.
String _describeCopy(BuildContext context, ClipEvent? copy) {
  if (copy == null) {
    return isPhone(context)
        ? 'Nothing shared since the app was started.'
        : 'Nothing copied since the app was opened.';
  }
  final time = _time(context, copy.time);
  return switch (copy.event) {
    CopyShared(:final clip) =>
      '${_length(context, clip)}, copied here at $time.',
    ClipReceived(:final clip, :final device) =>
      '${_length(context, clip)}, copied on ${device.name} at $time. '
          '${_howToPaste(context)}',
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

String _howToPaste(BuildContext context) =>
    switch (Theme.of(context).platform) {
      .android || .iOS => 'Long-press in a text field, then tap Paste.',
      .macOS => 'Paste with ⌘V.',
      _ => 'Paste with Ctrl+V.',
    };

String _describeDevice(BuildContext context, DeviceRow device) {
  switch (device.status) {
    case .offline:
      return 'Is it on, and in the same network? If it comes back within '
          '2 minutes, it still gets your last copy.';
    case .blockedThere:
      return 'It can send here, but it gets nothing from here. Its firewall '
          'is probably in the way.';
    case .notPairedThere:
      return 'This device was removed there. Pair the two again.';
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
    this.action,
  });

  final String title;
  final String line;

  /// When [line] came true. A new time makes the ink look fresh for a moment.
  final DateTime? lineTime;
  final Widget? trailing;
  final Widget? menu;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // Fingers need more room than a mouse pointer.
    final (menuSize, menuRight) = isPhone(context) ? (48.0, 0.0) : (32.0, 6.0);
    return Stack(
      children: [
        Padding(
          padding: const .fromLTRB(16, 12, 16, 14),
          child: Column(
            crossAxisAlignment: .start,
            children: [
              Container(
                constraints: const BoxConstraints(minHeight: 32),
                alignment: .centerLeft,
                padding: .only(right: menu == null ? 0 : menuSize - 10),
                // With a long name or large letters, the status gets its own
                // line.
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
              _FreshInk(
                key: ValueKey(lineTime),
                isFresh: lineTime != null,
                child: Text(line, style: text.bodyMedium),
              ),
              if (action case final action?)
                Padding(padding: const .only(top: 12), child: action),
            ],
          ),
        ),
        if (menu case final menu?)
          Positioned(
            top: 28 - menuSize / 2,
            right: menuRight,
            width: menuSize,
            height: menuSize,
            child: menu,
          ),
      ],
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

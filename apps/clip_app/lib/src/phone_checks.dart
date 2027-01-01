import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// What one tap gave the app.
class PhoneCheckResult {
  const PhoneCheckResult({
    required this.trigger,
    required this.outcome,
    required this.details,
    this.text,
  });

  PhoneCheckResult.fromMap(Map<Object?, Object?> map)
    : trigger = map['trigger']! as String,
      outcome = map['outcome']! as String,
      details = map['details']! as String,
      text = map['text'] as String?;

  /// What started it: "tile", "notification", "Send Clipboard"…
  final String trigger;
  final String outcome;
  final String details;

  /// The text it got. Native code keeps it in memory only, and never logs it.
  final String? text;
}

/// The Dart side of Spike E. The native sides are `MainActivity.kt` and
/// `ClipIntents.swift`.
class PhoneChecks {
  const PhoneChecks();

  static const channel = MethodChannel('io.crossp.clipboard/phone_checks');

  /// Newest first.
  Future<List<PhoneCheckResult>> results() async {
    final maps = await channel.invokeListMethod<Map<Object?, Object?>>(
      'results',
    );
    return [for (final map in maps ?? const []) PhoneCheckResult.fromMap(map)];
  }

  /// Android 13+: asks the user to add the Quick Settings tile. True if the
  /// tile is there afterwards.
  Future<bool> addTile() async =>
      await channel.invokeMethod<bool>('addTile') ?? false;

  /// Android: shows a notification with a "Send clipboard" button.
  Future<void> showNotification() =>
      channel.invokeMethod<void>('showNotification');
}

/// Shows the results, and the buttons to set the checks up.
class PhoneChecksSection extends StatefulWidget {
  const PhoneChecksSection({
    super.key,
    required this.checks,
    required this.isAndroid,
  });

  final PhoneChecks checks;
  final bool isAndroid;

  @override
  State<PhoneChecksSection> createState() => _PhoneChecksSectionState();
}

class _PhoneChecksSectionState extends State<PhoneChecksSection> {
  late final AppLifecycleListener _lifecycle;
  var _results = const <PhoneCheckResult>[];

  @override
  void initState() {
    super.initState();
    // The tile, the notification, Control Center and Shortcuts all run outside
    // this screen, so there may be something new whenever the app comes back.
    _lifecycle = AppLifecycleListener(onResume: _reload);
    // On iPhone the action opens this screen, and its result comes after that.
    PhoneChecks.channel.setMethodCallHandler((_) => _reload());
    _reload();
  }

  @override
  void dispose() {
    PhoneChecks.channel.setMethodCallHandler(null);
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final results = await widget.checks.results();
    if (mounted) setState(() => _results = results);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (_results.isEmpty)
        ListTile(
          title: const Text('Nothing yet'),
          subtitle: Text(
            widget.isAndroid
                ? 'Copy something in another app, then tap "Send clipboard" '
                      'in Quick Settings or in the notification.'
                : 'Copy something in another app, then tap "Send Clipboard" '
                      'in Control Center or in the Shortcuts app.',
          ),
        ),
      for (final result in _results)
        ListTile(
          dense: true,
          leading: Icon(
            result.text == null ? Icons.info_outline : Icons.content_paste_go,
          ),
          title: Text(
            result.text ?? result.outcome,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text('${result.trigger} · ${result.details}'),
        ),
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Text(
          'This test version only checks that one tap can read what you '
          'copied. It does not send anything to your other devices yet.',
        ),
      ),
      if (widget.isAndroid)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            children: [
              FilledButton.tonal(
                onPressed: widget.checks.addTile,
                child: const Text('Add the tile'),
              ),
              FilledButton.tonal(
                onPressed: widget.checks.showNotification,
                child: const Text('Show the notification'),
              ),
            ],
          ),
        )
      else
        // Apple's button that opens our page in the Shortcuts app
        // (ShortcutsButton.swift).
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: SizedBox(
            height: 60,
            child: UiKitView(viewType: 'io.crossp.clipboard/shortcuts_button'),
          ),
        ),
    ],
  );
}

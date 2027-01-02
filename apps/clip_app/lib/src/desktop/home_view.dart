import 'package:flutter/material.dart';

import '../app_model.dart';
import '../views/device_sheets.dart';
import '../views/sharing_notes.dart';

/// What the user sees most of the time: is it on, and which devices share the
/// clipboard?
class HomeView extends StatelessWidget {
  const HomeView({
    super.key,
    required this.deviceName,
    required this.paused,
    required this.devices,
    required this.onPause,
    required this.onPair,
    required this.onRemove,
    this.lastCopy,
    this.problem,
  });

  final String deviceName;
  final bool paused;
  final List<DeviceRow> devices;
  final ClipEvent? lastCopy;
  final SetupProblem? problem;
  final ValueChanged<bool> onPause;
  final VoidCallback onPair;
  final ValueChanged<String> onRemove;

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
      DeviceSheets(
        deviceName: deviceName,
        lastCopy: lastCopy,
        devices: devices,
        onRemove: onRemove,
      ),
      const SizedBox(height: 20),
      PairButton(isFirst: devices.isEmpty, onPressed: onPair),
      const SizedBox(height: 20),
      Text(
        'Keep this window open. You can minimize it.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );
}

import 'package:clip_core/clip_core.dart';
import 'package:clip_platform/clip_platform.dart';
import 'package:flutter/material.dart';

import 'discovery.dart';
import 'phone_checks.dart';

/// Phase 0 diagnostics: this device, devices found nearby, clipboard events.
///
/// Run it on each of your devices to check discovery (Spike D), the clipboard
/// watcher on Mac and Windows (Spikes A and B), and one-tap sending on phones
/// (Spike E).
class Phase0Screen extends StatelessWidget {
  const Phase0Screen({
    super.key,
    required this.identity,
    required this.instanceName,
    required this.devices,
    this.clipboardEvents,
    this.phoneChecks,
  });

  final DeviceIdentity identity;
  final String instanceName;
  final Stream<List<NearbyDevice>> devices;

  /// Null on platforms without the clipboard plugin yet (iOS, Android).
  final Stream<List<ClipboardEvent>>? clipboardEvents;

  /// Null on computers, where sending is automatic.
  final PhoneChecks? phoneChecks;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('${AppIds.displayName} · Phase 0')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (phoneChecks case final checks?)
            _Section(
              title: 'Send clipboard',
              child: PhoneChecksSection(
                checks: checks,
                isAndroid: Theme.of(context).platform == TargetPlatform.android,
              ),
            ),
          _Section(
            title: 'This device',
            child: ListTile(
              leading: const Icon(Icons.computer),
              title: Text(identity.name),
              subtitle: Text(
                'Device ID ${identity.shortId}… · advertising as "$instanceName"',
              ),
            ),
          ),
          _Section(
            title: 'Nearby devices (Bonjour / mDNS)',
            child: StreamBuilder<List<NearbyDevice>>(
              stream: devices,
              builder: (context, snapshot) {
                final found = snapshot.data ?? const [];
                if (found.isEmpty) {
                  return const ListTile(
                    title: Text('Searching…'),
                    subtitle: Text(
                      'If nothing shows up on a Mac or iPhone, allow Local '
                      'Network access for this app in Privacy & Security.',
                    ),
                  );
                }
                return Column(
                  children: [
                    for (final device in found)
                      ListTile(
                        leading: Icon(
                          device.instanceName == instanceName
                              ? Icons.person_pin_circle
                              : Icons.devices,
                        ),
                        title: Text(
                          device.instanceName == instanceName
                              ? '${device.instanceName} (this device)'
                              : device.instanceName,
                        ),
                        subtitle: Text(
                          '${device.addresses.isEmpty ? device.hostname ?? '?' : device.addresses.join(', ')}'
                          ' · port ${device.port} · protocol v${device.protocolVersion ?? '?'}',
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          _Section(
            title: 'Clipboard events',
            child: clipboardEvents == null
                ? const ListTile(
                    title: Text(
                      'Clipboard watching is Mac/Windows-only for now.',
                    ),
                  )
                : StreamBuilder<List<ClipboardEvent>>(
                    stream: clipboardEvents,
                    builder: (context, snapshot) {
                      final events = snapshot.data ?? const [];
                      if (events.isEmpty) {
                        return const ListTile(
                          title: Text('Copy something in any app…'),
                        );
                      }
                      return Column(
                        children: [
                          for (final event in events)
                            ListTile(
                              dense: true,
                              leading: Icon(
                                event.concealed
                                    ? Icons.lock
                                    : event.fromSync
                                    ? Icons.sync
                                    : Icons.content_copy,
                              ),
                              title: Text(
                                event.concealed
                                    ? '(concealed: not read)'
                                    : event.text ?? '(no text)',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${event.sourceApp ?? 'unknown app'} · '
                                '${event.formats.length} formats',
                              ),
                            ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 16),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
          child,
        ],
      ),
    ),
  );
}

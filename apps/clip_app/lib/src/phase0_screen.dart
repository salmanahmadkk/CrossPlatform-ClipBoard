import 'package:clip_core/clip_core.dart';
import 'package:flutter/material.dart';

import 'phone_checks.dart';

/// What phones show until they get the real app: the checks of Phase 0. This
/// device, the devices found nearby (Spike D), and one-tap sending (Spike E).
class Phase0Screen extends StatelessWidget {
  const Phase0Screen({
    super.key,
    required this.identity,
    required this.instanceName,
    required this.devices,
    required this.phoneChecks,
  });

  final DeviceIdentity identity;
  final String instanceName;
  final Stream<List<NearbyDevice>> devices;

  final PhoneChecks phoneChecks;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('${AppIds.displayName} · Phase 0')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _Section(
            title: 'Send clipboard',
            child: PhoneChecksSection(
              checks: phoneChecks,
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

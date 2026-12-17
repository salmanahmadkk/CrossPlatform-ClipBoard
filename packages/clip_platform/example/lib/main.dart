import 'dart:async';

import 'package:clip_platform/clip_platform.dart';
import 'package:flutter/material.dart';

const _marker = 'io.crossp.clipboard.clip-id';

void main() => runApp(const ExampleApp());

/// Shows every clipboard change as the plugin sees it. Copy something in any
/// app and it appears here; "Write marked text" writes a clip the watcher
/// should report as `fromSync: true`.
class ExampleApp extends StatefulWidget {
  const ExampleApp({super.key});

  @override
  State<ExampleApp> createState() => _ExampleAppState();
}

class _ExampleAppState extends State<ExampleApp> {
  final _clipboard = ClipPlatform();
  final _events = <ClipboardEvent>[];
  StreamSubscription<ClipboardEvent>? _subscription;

  @override
  void initState() {
    super.initState();
    _subscription = _clipboard.watch(markerFormat: _marker).listen((event) {
      setState(() => _events.insert(0, event));
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  Future<void> _writeMarked() => _clipboard.writeText(
    'Written by clip_platform at ${DateTime.now()}',
    markerFormat: _marker,
    clipId: 'example-${DateTime.now().millisecondsSinceEpoch}',
  );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: const Text('clip_platform: clipboard events')),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _writeMarked,
          label: const Text('Write marked text'),
        ),
        body: _events.isEmpty
            ? const Center(child: Text('Copy something in any app…'))
            : ListView.separated(
                itemCount: _events.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final event = _events[index];
                  return ListTile(
                    leading: Icon(
                      event.concealed
                          ? Icons.lock
                          : event.fromSync
                          ? Icons.sync
                          : Icons.content_copy,
                    ),
                    title: Text(
                      event.concealed
                          ? '(concealed)'
                          : event.text ?? '(no text)',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '#${event.changeCount} · ${event.sourceApp ?? 'unknown app'}'
                      '${event.fromSync ? ' · from sync (${event.clipId})' : ''}'
                      ' · ${event.formats.length} formats',
                    ),
                  );
                },
              ),
      ),
    );
  }
}

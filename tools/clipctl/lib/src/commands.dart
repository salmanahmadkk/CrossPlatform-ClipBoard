import 'dart:async';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:clip_core/clip_core.dart';

import 'net.dart';
import 'store.dart';

/// Builds the `clipctl` command runner. [out] receives all output.
CommandRunner<void> buildRunner(StringSink out) {
  final runner =
      CommandRunner<void>(
          'clipctl',
          'Command-line device for ${AppIds.displayName}.\n\n'
              'Phase 0 check between two machines (A and B):\n'
              '  1. On each: clipctl init\n'
              '  2. Copy each certificate.pem to the other machine.\n'
              '  3. On each: clipctl trust <the other machine\'s certificate.pem>\n'
              '  4. On B:    clipctl serve\n'
              '  5. On A:    clipctl send --to <B\'s IP address> "hello"',
        )
        ..argParser.addOption(
          'home',
          help:
              'Folder for the identity and trusted devices. Default: ~/.clipctl',
        );
  for (final command in [
    _InitCommand(out),
    _IdCommand(out),
    _TrustCommand(out),
    _ServeCommand(out),
    _SendCommand(out),
    _PeekCommand(out),
  ]) {
    runner.addCommand(command);
  }
  return runner;
}

/// Runs clipctl with [arguments]; returns the process exit code.
Future<int> runClipctl(List<String> arguments, {StringSink? out}) async {
  final sink = out ?? stdout;
  try {
    await buildRunner(sink).run(arguments);
    return 0;
  } on UsageException catch (e) {
    sink.writeln(e);
    return 64;
  } on ClipctlException catch (e) {
    sink.writeln('Error: ${e.message}');
    return 1;
  } on SocketException catch (e) {
    sink.writeln('Network error: ${e.message} (${e.osError?.message ?? ''})');
    return 1;
  } on TlsException catch (e) {
    sink.writeln('Secure connection failed: ${e.message}');
    return 1;
  }
}

abstract class _Command extends Command<void> {
  _Command(this.out);

  final StringSink out;

  DeviceStore get store {
    final home = globalResults?['home'] as String?;
    return home == null
        ? DeviceStore.defaultLocation()
        : DeviceStore(Directory(home));
  }

  String get onlyArgument {
    final rest = argResults!.rest;
    if (rest.length != 1) usageException('Expected exactly one argument.');
    return rest.single;
  }
}

class _InitCommand extends _Command {
  _InitCommand(super.out) {
    argParser
      ..addOption('name', help: 'Device name shown to paired devices.')
      ..addFlag(
        'force',
        negatable: false,
        help: 'Replace an existing identity.',
      );
  }

  @override
  String get name => 'init';

  @override
  String get description =>
      "Create this machine's device identity (key + certificate).";

  @override
  void run() {
    final store = this.store;
    if (store.hasIdentity && !(argResults!['force'] as bool)) {
      throw ClipctlException(
        'An identity already exists in ${store.directory.path}. '
        'Use --force to replace it (paired devices will have to trust you again).',
      );
    }
    final identity = store.createIdentity(
      argResults!['name'] as String? ?? Platform.localHostname,
    );
    out
      ..writeln('Created device "${identity.name}" (${identity.shortId}).')
      ..writeln('Device ID:   ${identity.deviceId}')
      ..writeln('Certificate: ${store.certificateFile.path}')
      ..writeln(
        'Copy that certificate to your other machine and run "clipctl trust" there.',
      );
  }
}

class _IdCommand extends _Command {
  _IdCommand(super.out);

  @override
  String get name => 'id';

  @override
  String get description => 'Show this device and the devices it trusts.';

  @override
  void run() {
    final store = this.store;
    final identity = store.loadIdentity();
    out
      ..writeln('Device:      ${identity.name} (${identity.shortId})')
      ..writeln('Device ID:   ${identity.deviceId}')
      ..writeln('Certificate: ${store.certificateFile.path}');
    final trusted = store.trustedCertificates();
    out.writeln('Trusted devices: ${trusted.isEmpty ? 'none' : ''}');
    for (final id in trusted.keys) {
      out.writeln('  - ${id.substring(0, 8)}  $id');
    }
  }
}

class _TrustCommand extends _Command {
  _TrustCommand(super.out);

  @override
  String get name => 'trust';

  @override
  String get description =>
      "Trust (pair with) another device using its certificate.pem.";

  @override
  String get invocation => 'clipctl trust <certificate.pem>';

  @override
  void run() {
    final file = File(onlyArgument);
    if (!file.existsSync()) {
      throw ClipctlException('File not found: ${file.path}');
    }
    final id = store.trust(file.readAsStringSync());
    out.writeln('Now trusting device ${id.substring(0, 8)} ($id).');
  }
}

class _ServeCommand extends _Command {
  _ServeCommand(super.out) {
    argParser.addOption(
      'port',
      defaultsTo: '${AppIds.defaultPort}',
      help: 'TCP port to listen on.',
    );
  }

  @override
  String get name => 'serve';

  @override
  String get description =>
      'Receive clips from trusted devices and print them (Ctrl+C to stop).';

  @override
  Future<void> run() async {
    final store = this.store;
    final identity = store.loadIdentity();
    final trusted = store.trustedCertificates();
    if (trusted.isEmpty) {
      throw ClipctlException(
        'No trusted devices yet. Run "clipctl trust <certificate.pem>" first.',
      );
    }
    final port =
        int.tryParse(argResults!['port'] as String) ??
        (throw ClipctlException('--port must be a number.'));
    final server = await ClipServer.start(
      identity: identity,
      trusted: trusted,
      port: port,
    );
    out.writeln(
      'Device "${identity.name}" (${identity.shortId}) listening on port ${server.port}.',
    );
    for (final address in await _localAddresses()) {
      out.writeln(
        '  Send from another machine with: clipctl send --to $address:${server.port} "hello"',
      );
    }
    out.writeln('Trusting ${trusted.length} device(s). Press Ctrl+C to stop.');
    final subscription = server.clips.listen((clip) {
      out.writeln(
        '[${clip.receivedAt.toIso8601String().substring(11, 19)}] '
        'from ${clip.fromDeviceId.substring(0, 8)}: ${clip.text}',
      );
    });
    await ProcessSignal.sigint.watch().first;
    await subscription.cancel();
    await server.close();
    out.writeln('Stopped.');
  }

  Future<List<String>> _localAddresses() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    return [
      for (final interface in interfaces)
        for (final address in interface.addresses)
          if (!address.isLoopback) address.address,
    ];
  }
}

class _SendCommand extends _Command {
  _SendCommand(super.out) {
    argParser.addOption(
      'to',
      help: 'HOST or HOST:PORT of the receiving device.',
      mandatory: true,
    );
  }

  @override
  String get name => 'send';

  @override
  String get description => 'Send text to a trusted device.';

  @override
  String get invocation => 'clipctl send --to HOST[:PORT] "text"';

  @override
  Future<void> run() async {
    final store = this.store;
    final (host, port) = parseHostPort(argResults!['to'] as String);
    final text = argResults!.rest.join(' ');
    if (text.isEmpty) usageException('Nothing to send.');
    final serverId = await sendText(
      identity: store.loadIdentity(),
      trusted: store.trustedCertificates(),
      host: host,
      port: port,
      text: text,
    );
    out.writeln(
      'Sent to ${serverId.substring(0, 8)} at $host:$port over TLS 1.3 (both devices verified).',
    );
  }
}

class _PeekCommand extends _Command {
  _PeekCommand(super.out);

  @override
  String get name => 'peek';

  @override
  String get description =>
      'Show the device ID of whatever answers at HOST[:PORT], without sending anything.';

  @override
  String get invocation => 'clipctl peek HOST[:PORT]';

  @override
  Future<void> run() async {
    final (host, port) = parseHostPort(onlyArgument);
    final id = await peekServerDeviceId(host, port);
    final trusted = store.trustedCertificates().containsKey(id);
    out.writeln(
      '$host:$port is device ${id.substring(0, 8)} ($id): ${trusted ? 'trusted' : 'NOT trusted'}.',
    );
  }
}

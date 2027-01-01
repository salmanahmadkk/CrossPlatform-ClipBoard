import 'dart:async';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:clip_core/clip_core.dart';

import 'console.dart';

/// Thrown for problems the user can fix; printed without a stack trace.
class ClipctlException implements Exception {
  ClipctlException(this.message);

  final String message;
}

/// Runs clipctl with [arguments]; returns the process exit code.
///
/// [out] gets all output, and [typed] is what the person types, line by line.
/// By default that's the terminal.
Future<int> runClipctl(
  List<String> arguments, {
  StringSink? out,
  Stream<String>? typed,
}) async {
  final console = Console(out: out ?? stdout, typed: typed);
  final runner =
      CommandRunner<void>(
          'clipctl',
          'A device for ${AppIds.displayName} without a screen, to test the '
              'real app with.\n\n'
              'Its clipboard exists only inside clipctl. It never touches the '
              'real one.',
        )
        ..argParser.addOption(
          'home',
          help:
              'Folder for the identity and paired devices. Default: ~/.clipctl',
        );
  for (final command in [
    _InitCommand(console),
    _IdCommand(console),
    _PairCommand(console),
    _RunCommand(console),
    _SendCommand(console),
    _PeekCommand(console),
  ]) {
    runner.addCommand(command);
  }
  try {
    await runner.run(arguments);
    return 0;
  } on UsageException catch (e) {
    console.say('$e');
    return 64;
  } on ClipctlException catch (e) {
    console.say('Error: ${e.message}');
    return 1;
  }
}

abstract class _Command extends Command<void> {
  _Command(this.console);

  final Console console;

  DeviceStore get store {
    final home =
        globalResults!['home'] as String? ??
        [
          Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'] ??
              Directory.current.path,
          '.clipctl',
        ].join(Platform.pathSeparator);
    return DeviceStore(Directory(home));
  }

  DeviceIdentity get identity =>
      store.loadIdentity() ??
      (throw ClipctlException(
        'This device has no identity yet. Run "clipctl init" first.',
      ));

  Endpoint parseAddress(String value) {
    try {
      return Endpoint.parse(value);
    } on FormatException catch (e) {
      usageException('${e.message}: "$value"');
    }
  }
}

/// A command for which this device goes online.
abstract class _OnlineCommand extends _Command {
  _OnlineCommand(super.console);

  void addPortOption() => argParser.addOption(
    'port',
    defaultsTo: '${AppIds.defaultPort}',
    help: 'TCP port to listen on. If it is taken, any free one is used.',
  );

  int get port =>
      int.tryParse(argResults!['port'] as String) ??
      usageException('--port must be a number.');

  /// Starts this device, lets [body] use it, and stops it again.
  Future<void> online(
    int port,
    Future<void> Function(ClipNode node, MemoryClipboard clipboard) body,
  ) async {
    final clipboard = MemoryClipboard();
    final node = ClipNode(
      identity: identity,
      store: store,
      clipboard: clipboard,
    );
    await node.start(port: port);
    try {
      await body(node, clipboard);
    } finally {
      await node.stop();
    }
  }

  Future<void> sayAddresses(ClipNode node) async {
    final addresses = await localAddresses();
    for (final address in addresses.isEmpty ? {'127.0.0.1'} : addresses) {
      console.say('  $address:${node.port}');
    }
  }
}

class _InitCommand extends _Command {
  _InitCommand(super.console) {
    argParser
      ..addOption('name', help: 'Device name shown to other devices.')
      ..addFlag(
        'force',
        negatable: false,
        help: 'Replace an existing identity.',
      );
  }

  @override
  String get name => 'init';

  @override
  String get description => 'Create an identity (key and certificate).';

  @override
  void run() {
    final store = this.store;
    if (store.loadIdentity() != null && !(argResults!['force'] as bool)) {
      throw ClipctlException(
        'There is an identity in ${store.directory.path} already. Use --force '
        'to replace it. Then you have to pair again.',
      );
    }
    final identity = DeviceIdentity.generate(
      name: argResults!['name'] as String? ?? Platform.localHostname,
    );
    store
      ..saveIdentity(identity)
      ..saveDevices(const []);
    console.say('Created "${identity.name}", device ID ${identity.deviceId}.');
  }
}

class _IdCommand extends _Command {
  _IdCommand(super.console);

  @override
  String get name => 'id';

  @override
  String get description =>
      'Show this device and the devices it is paired with.';

  @override
  void run() {
    console.say('This device: "${identity.name}", ${identity.deviceId}');
    final devices = store.loadDevices();
    if (devices.isEmpty) console.say('Not paired with any device.');
    for (final device in devices) {
      console.say('Paired with: "${device.name}", ${device.id}');
      console.say('  last seen at ${device.endpoints.join(', ')}');
    }
  }
}

class _PairCommand extends _OnlineCommand {
  _PairCommand(super.console) {
    addPortOption();
  }

  @override
  String get name => 'pair';

  @override
  String get description =>
      'Pair with the device at an address, or wait until one asks to pair.';

  @override
  String get invocation => 'clipctl pair [HOST[:PORT]]';

  @override
  Future<void> run() async {
    final address = switch (argResults!.rest) {
      [] => null,
      [final address] => parseAddress(address),
      _ => usageException('One address is enough.'),
    };
    await online(port, (node, _) async {
      final pairing = node.pairing..open();
      final done = _follow(pairing);
      if (address != null) {
        unawaited(pairing.connect([address]));
      } else {
        console.say(
          'Waiting ${pairing.openFor.inMinutes} minutes. Open "Pair a device" '
          'on the other device, and enter one of these addresses there:',
        );
        await sayAddresses(node);
      }
      final device = await done;
      console.say('Paired with "${device.name}".');

      // The other device still has to hear that we are done.
      await node.events
          .firstWhere((_) => node.peers.any((p) => p.status == .connected))
          .timeout(
            const Duration(seconds: 5),
            onTimeout: () => const PeersChanged(),
          );
    });
  }

  Future<PairedDevice> _follow(Pairing pairing) async {
    await for (final state in pairing.changes) {
      switch (state) {
        case PairingOpen(problem: final problem?) ||
            PairingFailed(:final problem):
          throw ClipctlException(_explain(problem));
        case PairingCompare(
          confirmedHere: false,
          :final deviceName,
          :final code,
        ):
          unawaited(_compare(pairing, deviceName, code));
        case PairingCompare():
          console.say('Now confirm it on "${state.deviceName}" too.');
        case PairingDone(:final device):
          return device;
        case PairingOpen() || PairingClosed():
          break;
      }
    }
    throw ClipctlException('Pairing was closed.');
  }

  Future<void> _compare(Pairing pairing, String deviceName, String code) async {
    final same = await console.askYesNo(
      'Does "$deviceName" show the code '
      '${code.substring(0, 3)} ${code.substring(3)}?',
    );
    pairing.answer(same: same);
  }

  static String _explain(PairingProblem problem) => switch (problem) {
    .cancelledHere => 'Not paired: the codes must be the same.',
    .cancelledThere => 'The other device said no.',
    .timedOut => 'Nobody answered in time.',
    .tooManyRequests => 'Too many devices asked to pair.',
    .unreachable =>
      'No answer. Check the address, that the app is open there, and that '
          'its firewall allows it.',
    .notOpenThere => 'Open "Pair a device" on the other device first.',
    .busyThere => 'The other device is already pairing with another one.',
    .thisDevice => 'That is the address of this device.',
    .incompatible => 'The other device answered something unexpected.',
  };
}

class _RunCommand extends _OnlineCommand {
  _RunCommand(super.console) {
    addPortOption();
    argParser.addFlag(
      'show-text',
      negatable: false,
      help: 'Print received texts. Without it, only their length.',
    );
  }

  @override
  String get name => 'run';

  @override
  String get description =>
      'Be a device: every line you type is a copy made on it.';

  @override
  Future<void> run() => online(port, (node, clipboard) async {
    console.say('"${node.identity.name}" listens at');
    await sayAddresses(node);
    final statuses = <String, PeerStatus>{};
    final events = node.events.listen((event) {
      if (event is PeersChanged) {
        for (final peer in node.peers) {
          if (statuses[peer.device.id] == peer.status) continue;
          statuses[peer.device.id] = peer.status;
          console.say('"${peer.device.name}" is ${peer.status.name}.');
        }
      }
      if (_describe(event) case final line?) console.say(line);
    });
    final stop = ProcessSignal.sigint.watch().first;
    while (true) {
      final line = await Future.any([console.nextLine(), stop]);
      if (line is! String) break;
      clipboard.copy(line);
    }
    await events.cancel();
  });

  String? _describe(NodeEvent event) => switch (event) {
    ClipReceived(:final device, :final clip, result: .applied) =>
      'From "${device.name}": '
          '${argResults!['show-text'] as bool ? clip.text : '${clip.text.length} characters'}',
    ClipReceived(:final device, :final result) =>
      'From "${device.name}", not used: ${result.name}',
    ClipSent(:final device, :final result) =>
      'To "${device.name}": ${result.name}',
    ClipNotSent(:final device) => 'Not sent to "${device.name}".',
    CopyKept(:final reason) => 'Not sent: ${reason.name}',
    CopyShared() || PeersChanged() || PairingChanged() => null,
  };
}

class _SendCommand extends _OnlineCommand {
  _SendCommand(super.console);

  @override
  String get name => 'send';

  @override
  String get description => 'Send one text to all paired devices.';

  @override
  String get invocation => 'clipctl send "text"';

  @override
  Future<void> run() async {
    final text = argResults!.rest.join(' ');
    if (text.isEmpty) usageException('Nothing to send.');
    await online(0, (node, clipboard) async {
      final waiting = {
        for (final peer in node.peers) peer.device.id: peer.device.name,
      };
      if (waiting.isEmpty) {
        throw ClipctlException('Not paired with any device yet.');
      }
      final allAnswered = Completer<void>();
      final events = node.events.listen((event) {
        if (event case ClipSent(:final device, :final result)) {
          waiting.remove(device.id);
          console.say('"${device.name}": ${result.name}');
          if (waiting.isEmpty) allAnswered.complete();
        }
      });
      clipboard.copy(text);
      await allAnswered.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () {},
      );
      await events.cancel();
      if (waiting.isNotEmpty) {
        throw ClipctlException(
          'No answer from ${waiting.values.map((name) => '"$name"').join(', ')}.',
        );
      }
    });
  }
}

class _PeekCommand extends _Command {
  _PeekCommand(super.console);

  @override
  String get name => 'peek';

  @override
  String get description => 'Show which device answers at an address.';

  @override
  String get invocation => 'clipctl peek HOST[:PORT]';

  @override
  Future<void> run() async {
    final address = switch (argResults!.rest) {
      [final address] => parseAddress(address),
      _ => usageException('Expected one address.'),
    };
    final client = DeviceClient(
      context: anonymousSecurityContext(),
      endpoints: () => [address],
      accept: (_) => true,
    );
    final DeviceInfo info;
    try {
      info = DeviceInfo.fromJson(await client.get('/v1/info'));
    } on Exception {
      throw ClipctlException(
        'No device answers at $address. Check that the app is open there, and '
        'that its firewall allows it.',
      );
    } finally {
      client.close();
    }
    final paired = store.loadDevices().where((d) => d.id == info.deviceId);
    console
      ..say('Device ID: ${info.deviceId}')
      ..say('Protocol:  ${info.protocol}')
      ..say('Pairing:   ${info.pairing ? 'open, as "${info.name}"' : 'closed'}')
      ..say(
        paired.isEmpty
            ? 'Not paired here.'
            : 'Paired as "${paired.first.name}".',
      );
  }
}

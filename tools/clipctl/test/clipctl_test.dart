@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:clip_core/clip_core.dart';
import 'package:clipctl/clipctl.dart';
import 'package:test/test.dart';

/// One clipctl command that is running, and the person in front of it.
class Terminal implements StringSink {
  Terminal(List<String> arguments) {
    exitCode = runClipctl(arguments, out: this, typed: _keyboard.stream);
  }

  late final Future<int> exitCode;
  final _keyboard = StreamController<String>();
  final _output = StringBuffer();

  String get output => '$_output';

  void type(String line) => _keyboard.add(line);

  /// Ctrl+D.
  void endInput() => unawaited(_keyboard.close());

  /// Waits until the output matches [pattern] and returns the match.
  Future<Match> expectOutput(Pattern pattern) async {
    final watch = Stopwatch()..start();
    while (watch.elapsed < const Duration(seconds: 10)) {
      if (pattern.allMatches(output).firstOrNull case final match?) {
        return match;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('Waited in vain for "$pattern". The output is:\n$output');
  }

  @override
  void write(Object? object) => _output.write(object);

  @override
  void writeln([Object? object = '']) => _output.writeln(object);

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      _output.writeAll(objects, separator);

  @override
  void writeCharCode(int charCode) => _output.writeCharCode(charCode);
}

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('clipctl_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  String home(String device) => '${tmp.path}${Platform.pathSeparator}$device';

  Terminal clipctl(String device, List<String> arguments) =>
      Terminal(['--home', home(device), ...arguments]);

  Future<void> init(String device) async {
    final terminal = clipctl(device, ['init', '--name', 'Test $device']);
    expect(await terminal.exitCode, 0, reason: terminal.output);
  }

  Future<int> waitForPort(Terminal terminal) async =>
      int.parse((await terminal.expectOutput(RegExp(r':(\d+)\n')))[1]!);

  Future<void> pair(String a, String b) async {
    await init(a);
    await init(b);
    final waiting = clipctl(a, ['pair', '--port', '0']);
    final port = await waitForPort(waiting);
    final asking = clipctl(b, ['pair', '--port', '0', '127.0.0.1:$port']);
    final code = RegExp(r'show the code (\d{3} \d{3})\?');
    expect(
      (await waiting.expectOutput(code))[1],
      (await asking.expectOutput(code))[1],
    );
    waiting.type('y');
    asking.type('yes');
    expect(await waiting.exitCode, 0, reason: waiting.output);
    expect(await asking.exitCode, 0, reason: asking.output);
    expect(waiting.output, contains('Paired with "Test $b"'));
    expect(asking.output, contains('Paired with "Test $a"'));
  }

  test('init does not replace an identity without --force', () async {
    await init('mac');
    final again = clipctl('mac', ['init']);
    expect(await again.exitCode, 1);
    expect(again.output, contains('already'));
    expect(await clipctl('mac', ['init', '--force']).exitCode, 0);
  });

  test('two devices pair, and then copies go both ways', () async {
    await pair('mac', 'pc');
    final id = clipctl('mac', ['id']);
    expect(await id.exitCode, 0);
    expect(id.output, contains('Paired with: "Test pc"'));

    final mac = clipctl('mac', ['run', '--port', '0', '--show-text']);
    final macPort = await waitForPort(mac);

    // It had another port while pairing, and clipctl has no discovery.
    final store = DeviceStore(Directory(home('pc')));
    store.saveDevices([
      for (final device in store.loadDevices())
        device.copyWith(endpoints: [Endpoint('127.0.0.1', macPort)]),
    ]);

    final pc = clipctl('pc', ['run', '--port', '0']);
    await pc.expectOutput('"Test mac" is connected.');
    pc.type('hello from the PC');
    await mac.expectOutput('From "Test pc": hello from the PC');
    await pc.expectOutput('To "Test mac": applied');

    mac.type('secret');
    await pc.expectOutput('From "Test mac": 6 characters');
    expect(pc.output, isNot(contains('secret')));

    pc.endInput();
    expect(await pc.exitCode, 0);

    final send = clipctl('pc', ['send', 'one', 'more']);
    expect(await send.exitCode, 0, reason: send.output);
    expect(send.output, contains('"Test mac": applied'));
    await mac.expectOutput('From "Test pc": one more');

    mac.endInput();
    expect(await mac.exitCode, 0);
  });

  test('"n" means no', () async {
    await init('mac');
    await init('pc');
    final waiting = clipctl('mac', ['pair', '--port', '0']);
    final port = await waitForPort(waiting);
    final asking = clipctl('pc', ['pair', '--port', '0', '127.0.0.1:$port']);
    await waiting.expectOutput('show the code');
    await asking.expectOutput('show the code');
    asking.type('n');
    expect(await asking.exitCode, 1);
    expect(await waiting.exitCode, 1);
    expect(waiting.output, contains('The other device said no'));
    for (final device in ['mac', 'pc']) {
      expect(DeviceStore(Directory(home(device))).loadDevices(), isEmpty);
    }
  });

  test('peek shows who is there', () async {
    await init('mac');
    final mac = clipctl('mac', ['run', '--port', '0']);
    final port = await waitForPort(mac);
    final peek = clipctl('pc', ['peek', '127.0.0.1:$port']);
    expect(await peek.exitCode, 0, reason: peek.output);
    expect(
      peek.output,
      contains(DeviceStore(Directory(home('mac'))).loadIdentity()!.deviceId),
    );
    expect(peek.output, contains('Pairing:   closed'));
    expect(peek.output, isNot(contains('Test mac')));
    mac.endInput();
    await mac.exitCode;
  });

  test('problems are explained', () async {
    final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final nobody = '127.0.0.1:${closed.port}';
    await closed.close();

    await init('mac');
    for (final (arguments, code, explanation) in [
      (['peek', nobody], 1, 'No device answers at $nobody'),
      (['pair', '--port', '0', nobody], 1, 'firewall'),
      (['send', 'hello'], 1, 'Not paired with any device'),
      (['send'], 64, 'Nothing to send'),
      (['peek', 'not an address'], 64, 'Not an address'),
      (['run', '--port', 'x'], 64, '--port must be a number'),
    ]) {
      final terminal = clipctl('mac', arguments);
      expect(await terminal.exitCode, code, reason: '$arguments');
      expect(terminal.output, contains(explanation));
    }
    final noIdentity = clipctl('new', ['run']);
    expect(await noIdentity.exitCode, 1);
    expect(noIdentity.output, contains('clipctl init'));
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// What clipctl prints, and what the person types.
class Console {
  Console({required this._out, Stream<String>? typed})
    : _typed = StreamIterator(typed ?? _keyboard());

  final StringSink _out;
  final StreamIterator<String> _typed;

  void say(String line) => _out.writeln(line);

  /// The next line, or null if there are no more.
  Future<String?> nextLine() async =>
      await _typed.moveNext() ? _typed.current : null;

  /// False for everything that isn't clearly a yes.
  Future<bool> askYesNo(String question) async {
    say('$question [y/n]');
    final answer = await nextLine();
    return const ['y', 'yes'].contains(answer?.trim().toLowerCase());
  }

  static Stream<String> _keyboard() =>
      stdin.transform(systemEncoding.decoder).transform(const LineSplitter());
}

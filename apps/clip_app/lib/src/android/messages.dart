import 'package:clip_core/clip_core.dart';

/// What to tell the user who has just sent something with one tap. Android
/// shows two lines at most.
String describeSending(SendReport report) {
  final reason = switch (report.kept) {
    .concealed => 'it is marked as private, like a password',
    .noText => 'only text can be shared for now',
    .empty => 'the clipboard is empty',
    .tooLong => 'the text is too long',
    .paused => 'sharing is paused',
    .fromSync || .repeated || null => null,
  };
  if (reason != null) return 'Not sent: $reason';
  if (report.results.isEmpty) return 'Not sent: pair a device first';

  final sent = <String>[];
  final silent = <String>[];
  final problems = <String>[];
  for (final (:deviceName, :result, :status) in report.results) {
    switch (result) {
      case .applied || .duplicate:
        sent.add(deviceName);
      case .paused:
        problems.add('sharing is paused on $deviceName');
      case .stale:
        problems.add('$deviceName has a newer copy');
      case .expired || .unsupported:
        problems.add('$deviceName could not use it');
      case null when status == .notPairedThere:
        problems.add('$deviceName has to be paired again');
      case null:
        silent.add(deviceName);
    }
  }
  if (silent.isNotEmpty) {
    problems.insert(
      0,
      '${_list(silent)} ${silent.length == 1 ? 'does' : 'do'} not answer',
    );
  }
  return [
    if (sent.isNotEmpty) 'Sent to ${_list(sent)}',
    if (problems.isNotEmpty)
      [
        if (sent.isNotEmpty)
          'Not yet'
        // The app goes on trying for 2 minutes.
        else if (silent.isNotEmpty)
          'Not sent yet'
        else
          'Not sent',
        problems.join(', '),
      ].join(': '),
  ].join('. ');
}

String _list(List<String> names) => names.length < 2
    ? names.join()
    : '${names.take(names.length - 1).join(', ')} and ${names.last}';

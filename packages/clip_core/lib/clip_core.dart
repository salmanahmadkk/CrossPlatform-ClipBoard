/// Core engine for CrossPlatform ClipBoard: device identity, secure transport
/// and (later) the sync engine. Pure Dart, no Flutter, so it also runs in the
/// `clipctl` command-line tool and in tests on every OS.
library;

export 'src/app_ids.dart';
export 'src/identity.dart';
export 'src/transport/tls.dart';

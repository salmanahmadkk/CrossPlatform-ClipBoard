/// Command-line "fake device" for CrossPlatform ClipBoard.
library;

export 'src/commands.dart' show buildRunner, runClipctl;
export 'src/net.dart' show ClipServer, ReceivedClip, parseHostPort, sendText;
export 'src/store.dart' show ClipctlException, DeviceStore;

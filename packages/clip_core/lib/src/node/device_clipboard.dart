import 'dart:async';

import '../sync/clip.dart';
import '../sync/sync_engine.dart';

/// The clipboard of this device.
abstract interface class DeviceClipboard {
  /// Every change of the clipboard, including the ones [write] makes. Those
  /// must have [LocalCopy.clipId] set, or clips would bounce back and forth.
  Stream<LocalCopy> get copies;

  /// Puts [clip] on the clipboard, marked with its ID.
  Future<void> write(Clip clip);
}

/// A clipboard that exists only in this program. For tests and `clipctl`.
class MemoryClipboard implements DeviceClipboard {
  final _copies = StreamController<LocalCopy>.broadcast();

  /// What a paste would give now.
  String? text;

  @override
  Stream<LocalCopy> get copies => _copies.stream;

  /// The user copies [text].
  void copy(String text, {bool concealed = false}) {
    this.text = text;
    // The real clipboard plugin doesn't read sensitive text at all.
    _copies.add(
      concealed ? const LocalCopy(concealed: true) : LocalCopy(text: text),
    );
  }

  @override
  Future<void> write(Clip clip) async {
    text = clip.text;
    _copies.add(LocalCopy(text: clip.text, clipId: clip.id));
  }
}

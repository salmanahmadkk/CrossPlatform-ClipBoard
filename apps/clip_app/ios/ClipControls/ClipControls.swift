import AppIntents
import SwiftUI
import WidgetKit

/// Buttons for Control Center, the Lock Screen and the Action Button (iOS 18+). They are like the
/// Quick Settings tile on Android, but on iPhone the app has to open for it.
@main
struct ClipControls: WidgetBundle {
  var body: some Widget {
    SendClipboardControl()
    ReceiveClipboardControl()
  }
}

struct SendClipboardControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "io.crossp.clipboard.send") {
      ControlWidgetButton(action: SendClipboardIntent()) {
        Label("Send Clipboard", systemImage: "arrow.up.doc.on.clipboard")
      }
    }
    .displayName("Send Clipboard")
    .description("Sends what you copied to your other devices.")
  }
}

struct ReceiveClipboardControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "io.crossp.clipboard.receive") {
      ControlWidgetButton(action: ReceiveClipboardIntent()) {
        Label("Receive Clipboard", systemImage: "arrow.down.doc")
      }
    }
    .displayName("Receive Clipboard")
    .description("Puts the newest clip from your other devices on the clipboard.")
  }
}

/// iOS runs the actions in the app, never here (see ClipboardIntents.swift).
enum ClipboardActions {
  static func send() async {}
  static func receive() async {}
}

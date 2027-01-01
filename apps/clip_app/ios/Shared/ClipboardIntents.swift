import AppIntents

// "Send Clipboard" and "Receive Clipboard", for Control Center, Shortcuts and the Action Button.
//
// A real iPhone lets only the app on the screen use the clipboard. In the background, reading finds no
// text and writing does nothing, without an error or a question to the user. (The simulator does allow
// it, see `Clipboard` in ClipIntents.swift.) So both actions open the app first.
//
// This file is part of two targets: the Control Center buttons in ClipControls need these types, and
// the app runs them. `ClipboardActions` does the work in the app, and is an empty stand-in in
// ClipControls.

/// iOS asks "Allow Paste?" each time, until the user sets Settings › Apps › CrossPlatform ClipBoard
/// › Paste from Other Apps to Allow.
@available(iOS 16.0, *)
struct SendClipboardIntent: AppIntent {
  static let title: LocalizedStringResource = "Send Clipboard"
  static let description = IntentDescription(
    "Opens the app, and sends what you copied to your other devices.")
  static let openAppWhenRun = true

  func perform() async throws -> some IntentResult {
    await ClipboardActions.send()
    return .result()
  }
}

@available(iOS 16.0, *)
struct ReceiveClipboardIntent: AppIntent {
  static let title: LocalizedStringResource = "Receive Clipboard"
  static let description = IntentDescription(
    "Opens the app, and puts the newest clip from your other devices on the clipboard.")
  static let openAppWhenRun = true

  func perform() async throws -> some IntentResult {
    await ClipboardActions.receive()
    return .result()
  }
}

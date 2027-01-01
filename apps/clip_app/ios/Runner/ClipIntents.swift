import AppIntents
import Network
import UIKit

// Spike E on iPhone: sending and receiving with one tap.
//
// An iPhone app can't watch the clipboard in the background. There are two ways to do it with a tap,
// and the spike compares them:
//   1. Our own code uses the clipboard: "Send Clipboard" and "Receive Clipboard" (ClipboardIntents.swift).
//      They are in Control Center (ClipControls) and in the Shortcuts app, with nothing to put together.
//      But the app has to come to the screen for it.
//   2. Apple's Shortcuts actions use the clipboard, and the user puts the shortcut together:
//        Get Clipboard → Send to My Devices, Get Latest Clip → Copy to Clipboard
//      Here our app can stay in the background.

/// What each run gave the app, newest first. Clipboard text is kept in memory only. The log file has
/// everything else, so that a Mac can read how a test on a real iPhone went:
///   xcrun devicectl device copy from --device <iPhone> --domain-type appDataContainer \
///     --domain-identifier io.crossp.clipboard --source Library/Caches/phone-checks.log --destination .
final class PhoneCheckResults: @unchecked Sendable {
  static let shared = PhoneCheckResults()

  private let lock = NSLock()
  private var results: [[String: String]] = []

  /// Tells the screen that there is a new result.
  @MainActor var onChange: (() -> Void)?

  /// The list, in the form `PhoneCheckResult.fromMap` in `phone_checks.dart` reads.
  var all: [[String: String]] { lock.withLock { results } }

  func add(trigger: String, outcome: String, details: String, text: String? = nil) {
    var result = ["trigger": trigger, "outcome": outcome, "details": details]
    result["text"] = text
    lock.withLock {
      results = Array(([result] + results).prefix(10))
      log("\(trigger) | \(outcome) | \(details)")
    }
    Task { @MainActor in onChange?() }
  }

  private func log(_ line: String) {
    guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
    else { return }
    let file = caches.appendingPathComponent("phone-checks.log")
    let entry = Data("\(ISO8601DateFormatter().string(from: Date())) | \(line)\n".utf8)
    if let handle = try? FileHandle(forWritingTo: file) {
      handle.seekToEndOfFile()
      handle.write(entry)
      handle.closeFile()
    } else {
      try? entry.write(to: file)
    }
  }
}

// MARK: - 1. Our own code uses the clipboard

/// The iPhone's clipboard.
///
/// A real iPhone lets only the app on the screen use it, but the simulator also lets an app in the
/// background. So that a test in the simulator means something, this is as strict there.
@MainActor
enum Clipboard {
  private static var allowed: Bool {
    #if targetEnvironment(simulator)
      return UIApplication.shared.applicationState != .background
    #else
      return true
    #endif
  }

  /// Nil if there is no text, and also if iOS or the user doesn't allow it.
  static var text: String? { allowed ? UIPasteboard.general.string : nil }

  /// False if iOS ignored it.
  static func write(_ text: String) -> Bool {
    guard allowed else { return false }
    let before = UIPasteboard.general.changeCount
    UIPasteboard.general.string = text
    return UIPasteboard.general.changeCount != before
  }
}

@available(iOS 16.0, *)
@MainActor
enum ClipboardActions {
  static func send() async {
    await waitForScreen()
    if let text = Clipboard.text {
      PhoneCheckResults.shared.add(
        trigger: "Send Clipboard", outcome: "\(text.count) characters", details: "app \(appState())",
        text: text)
    } else {
      // `hasStrings` never asks the user, so it can tell a refused paste from, say, a copied photo.
      let reason = UIPasteboard.general.hasStrings ? "pasting wasn't allowed" : "no text was copied"
      PhoneCheckResults.shared.add(
        trigger: "Send Clipboard", outcome: "no text", details: "app \(appState()), \(reason)")
    }
  }

  static func receive() async {
    await waitForScreen()
    let clip = latestClip(), copied = Clipboard.write(clip)
    PhoneCheckResults.shared.add(
      trigger: "Receive Clipboard", outcome: copied ? "copied" : "iOS ignored it",
      details: "app \(appState())", text: copied ? clip : nil)
  }

  /// An action that opens the app can start a moment before iOS shows it.
  private static func waitForScreen() async {
    for _ in 1...100 where UIApplication.shared.applicationState != .active {
      try? await Task.sleep(nanoseconds: 50_000_000)
    }
  }
}

/// Puts both in the Shortcuts app, Spotlight and the Action Button's list, ready to use.
@available(iOS 16.0, *)
struct ClipShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: SendClipboardIntent(), phrases: ["Send clipboard with \(.applicationName)"],
      shortTitle: "Send Clipboard", systemImageName: "arrow.up.doc.on.clipboard")
    AppShortcut(
      intent: ReceiveClipboardIntent(), phrases: ["Receive clipboard with \(.applicationName)"],
      shortTitle: "Receive Clipboard", systemImageName: "arrow.down.doc")
  }
}

// MARK: - 2. Apple's Shortcuts actions use the clipboard

@available(iOS 16.0, *)
struct SendToMyDevicesIntent: AppIntent {
  static let title: LocalizedStringResource = "Send to My Devices"
  static let description = IntentDescription("Sends text to your other devices.")

  // In Shortcuts, this fills itself in with the result of the action before it ("Get Clipboard").
  @Parameter(title: "Text", inputConnectionBehavior: .connectToPreviousIntentResult)
  var text: String

  static var parameterSummary: some ParameterSummary {
    Summary("Send \(\.$text) to my devices")
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    .result(dialog: "\(await sendToDevices(text, trigger: "Send to My Devices"))")
  }
}

@available(iOS 16.0, *)
struct GetLatestClipIntent: AppIntent {
  static let title: LocalizedStringResource = "Get Latest Clip"
  static let description = IntentDescription("Gives the newest text from your other devices.")

  func perform() async throws -> some IntentResult & ReturnsValue<String> {
    let clip = latestClip()
    PhoneCheckResults.shared.add(
      trigger: "Get Latest Clip", outcome: "gave a clip", details: "app \(await appState())",
      text: clip)
    return .result(value: clip)
  }
}

// MARK: - Stand-ins for Phase 4

/// Phase 4 sends the text here. For now it checks if the other devices could be reached, and says
/// what happened.
private func sendToDevices(_ text: String, trigger: String) async -> String {
  let state = await appState()
  let network = await LocalNetworkProbe.run()
  let size = "\(text.count) characters"
  PhoneCheckResults.shared.add(
    trigger: trigger, outcome: size, details: "app \(state), \(network)", text: text)
  return "Got \(size). App \(state), \(network)."
}

/// Phase 4 asks the other devices. For now it's a test text, and the time shows that it's new.
@available(iOS 16.0, *)
private func latestClip() -> String {
  "Test text from CrossPlatform ClipBoard, \(Date().formatted(date: .omitted, time: .standard))"
}

@MainActor
private func appState() -> String {
  switch UIApplication.shared.applicationState {
  case .active: return "on screen"
  case .inactive: return "inactive"
  case .background: return "in the background"
  @unknown default: return "in an unknown state"
  }
}

/// Can the app reach other devices on the local network while it runs in the background?
enum LocalNetworkProbe {
  private static let queue = DispatchQueue(label: "io.crossp.clipboard.network-probe")

  /// Looks for our Bonjour service for 2 seconds, then connects to all devices it found at once.
  static func run() async -> String {
    let (found, problem) = await browse(seconds: 2)
    if let problem { return "network blocked: \(problem)" }

    var names: [String] = []
    await withTaskGroup(of: String?.self) { group in
      for endpoint in found {
        group.addTask {
          guard case .service(let name, _, _, _) = endpoint, await connects(to: endpoint)
          else { return nil }
          return name
        }
      }
      for await case let name? in group { names.append(name) }
    }
    return "reached \(names.count) of \(found.count) devices nearby"
      + (names.isEmpty ? "" : " (\(names.joined(separator: ", ")))")
  }

  /// Runs the probe without a tap, when a Mac starts the app in the background like this:
  ///   xcrun devicectl device process launch --no-activate --device <iPhone> io.crossp.clipboard --check-network
  /// The answer is in the log file of `PhoneCheckResults`.
  @MainActor
  static func runIfAskedByMac() {
    guard CommandLine.arguments.contains("--check-network") else { return }
    let background = UIApplication.shared.beginBackgroundTask()
    Task {
      let state = appState(), network = await run()
      PhoneCheckResults.shared.add(
        trigger: "Mac", outcome: "checked the network", details: "app \(state), \(network)")
      UIApplication.shared.endBackgroundTask(background)
    }
  }

  private static func browse(seconds: Double) async -> (found: [NWEndpoint], problem: String?) {
    await withCheckedContinuation { continuation in
      var problem: String?
      let browser = NWBrowser(for: .bonjour(type: "_cpclipboard._tcp", domain: nil), using: .tcp)
      browser.stateUpdateHandler = { state in
        switch state {
        // Without the Local Network permission it waits with "PolicyDenied".
        case .waiting(let error), .failed(let error): problem = "\(error)"
        case .ready: problem = nil
        default: break
        }
      }
      browser.start(queue: queue)
      queue.asyncAfter(deadline: .now() + seconds) {
        let found = browser.browseResults.map(\.endpoint)
        browser.cancel()
        continuation.resume(returning: (found, problem))
      }
    }
  }

  private static func connects(to endpoint: NWEndpoint) async -> Bool {
    await withCheckedContinuation { continuation in
      let connection = NWConnection(to: endpoint, using: .tcp)
      var finished = false
      func finish(_ connected: Bool) {
        guard !finished else { return }
        finished = true
        connection.cancel()
        continuation.resume(returning: connected)
      }
      connection.stateUpdateHandler = { state in
        switch state {
        case .ready: finish(true)
        case .failed: finish(false)
        default: break
        }
      }
      connection.start(queue: queue)
      queue.asyncAfter(deadline: .now() + 1) { finish(false) }
    }
  }
}

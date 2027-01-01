import AppIntents
import Flutter
import UIKit

/// Apple's own button that opens this app's page in the Shortcuts app. Without it, people have to know
/// where the Shortcuts app keeps the shortcuts that apps bring along.
final class ShortcutsButtonFactory: NSObject, FlutterPlatformViewFactory {
  static let viewType = "io.crossp.clipboard/shortcuts_button"

  func create(
    withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?
  ) -> FlutterPlatformView { ShortcutsButton() }
}

private final class ShortcutsButton: NSObject, FlutterPlatformView {
  private let content: UIView = {
    if #available(iOS 16.0, *) { return ShortcutsUIButton(style: .automaticOutline) }
    return UIView()
  }()

  func view() -> UIView { content }
}

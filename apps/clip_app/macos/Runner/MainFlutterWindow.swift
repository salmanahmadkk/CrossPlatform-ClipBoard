import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame  // Its size is set in MainMenu.xib.
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.contentMinSize = NSSize(width: 360, height: 420)
    self.center()
    // From the second time on, where the user left it. macOS would also bring
    // back windows of the last session, with the size of an older version.
    self.setFrameAutosaveName("main")
    self.isRestorable = false

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}

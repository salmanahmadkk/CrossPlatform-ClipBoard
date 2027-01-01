import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    LocalNetworkProbe.runIfAskedByMac()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // Spike E. The Dart side is lib/src/phone_checks.dart.
    let channel = FlutterMethodChannel(
      name: "io.crossp.clipboard/phone_checks",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { call, result in
      result(call.method == "results" ? PhoneCheckResults.shared.all : FlutterMethodNotImplemented)
    }
    PhoneCheckResults.shared.onChange = { channel.invokeMethod("changed", arguments: nil) }
    engineBridge.applicationRegistrar.register(
      ShortcutsButtonFactory(), withId: ShortcutsButtonFactory.viewType)
  }
}

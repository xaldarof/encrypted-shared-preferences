import Flutter
import UIKit
import encrypt_shared_preferences

@main
@objc class AppDelegate: FlutterAppDelegate {
  // Test harness for example/integration_test: starts a second engine and
  // writes through the native API, as an app's own Swift code would.
  private var engineGroup: FlutterEngineGroup?
  private var secondary: FlutterEngine?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let controller = window?.rootViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(
        name: "esp_test_harness", binaryMessenger: controller.binaryMessenger)
      channel.setMethodCallHandler { [weak self] call, result in
        self?.handle(call, result)
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "startSecondaryEngine":
      if secondary == nil {
        let group = FlutterEngineGroup(name: "esp-test", project: nil)
        let engine = group.makeEngine(
          withEntrypoint: "secondaryEngineMain",
          libraryURI: "package:native_add_example/secondary_engine.dart")
        GeneratedPluginRegistrant.register(with: engine)
        engineGroup = group
        secondary = engine
      }
      result(nil)
    case "nativeWrite":
      guard #available(iOS 13.0, *),
        let args = call.arguments as? [String: String], let key = args["key"],
        let value = args["value"]
      else {
        result(FlutterError(code: "bad-args", message: nil, details: nil))
        return
      }
      do {
        try EspStore.shared().set(.string(value), forKey: key)
        result(nil)
      } catch {
        result(FlutterError(code: "write-failed", message: "\(error)", details: nil))
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

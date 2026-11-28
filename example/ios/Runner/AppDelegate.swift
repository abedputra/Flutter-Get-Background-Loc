import Flutter
import UIKit
import flutter_get_background_loc

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Resume tracking + the background Dart isolate when iOS relaunches the
    // app in the background (significant change / geofence exit).
    // Optional: BGAppRefreshTask that retries the upload queue (identifier must be in Info.plist).
    FlutterGetBackgroundLocPlugin.registerBackgroundRefresh(identifier: "com.abedputra.flutterGetBackgroundLocExample.refresh")
    FlutterGetBackgroundLocPlugin.restoreOnLaunch()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}

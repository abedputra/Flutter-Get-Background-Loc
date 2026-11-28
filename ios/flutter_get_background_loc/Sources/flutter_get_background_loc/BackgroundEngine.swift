import Flutter
import Foundation

/// Headless FlutterEngine running `flutterGetBackgroundLocBackgroundMain`
/// (BackgroundRuntime): the single owner of filtering and uploading. Started
/// with tracking – including after a background relaunch caused by a
/// significant location change or geofence exit.
enum BackgroundEngine {
  private static let library = "package:flutter_get_background_loc/flutter_get_background_loc.dart"
  private static let entrypoint = "flutterGetBackgroundLocBackgroundMain"
  private(set) static var engine: FlutterEngine?

  /// Optional: register more plugins in the background engine
  /// (e.g. `GeneratedPluginRegistrant.register(with:)`). If set it must also
  /// register this plugin.
  static var registrantCallback: ((FlutterPluginRegistry) -> Void)?

  static var isRunning: Bool { engine != nil }

  /// [library]/[function]: custom Dart entry point (`LocationConfig.backgroundEntrypoint`).
  static func start(library customLibrary: String? = nil, function customFunction: String? = nil) {
    guard engine == nil else { return }
    let custom = (customLibrary?.isEmpty == false && customFunction?.isEmpty == false)
    let e = FlutterEngine(name: "flutter_get_background_loc", project: nil, allowHeadlessExecution: true)
    guard e.run(withEntrypoint: custom ? customFunction : entrypoint, libraryURI: custom ? customLibrary : library) else {
      EventBus.shared.error("backgroundIsolateFailed", "FlutterEngine.run returned false")
      return
    }
    if let cb = registrantCallback {
      cb(e)
    } else if let registrar = e.registrar(forPlugin: "FlutterGetBackgroundLocPlugin") {
      FlutterGetBackgroundLocPlugin.register(with: registrar)
    }
    engine = e
  }

  static func stop() {
    engine?.destroyContext()
    engine = nil
    EventBus.shared.clearPending()
  }
}

import CoreLocation
import Flutter
import UIKit

/// Flutter bridge: MethodChannel (control) + EventChannel (data). One instance
/// per engine (UI engine and headless background engine).
public class FlutterGetBackgroundLocPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
  private let endpoint = Endpoint()

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = FlutterGetBackgroundLocPlugin()
    let methods = FlutterMethodChannel(name: "flutter_get_background_loc/methods",
                                       binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(instance, channel: methods)
    let events = FlutterEventChannel(name: "flutter_get_background_loc/events",
                                     binaryMessenger: registrar.messenger())
    events.setStreamHandler(instance)
    EventBus.shared.register(instance.endpoint)
    LocationTracker.shared.restoreIfNeeded()
  }

  /// Call from `application(_:didFinishLaunchingWithOptions:)` so tracking and
  /// the background isolate resume when iOS relaunches the app in the
  /// background (significant change / geofence exit after a force-quit).
  @objc public static func restoreOnLaunch() {
    LocationTracker.shared.restoreIfNeeded()
  }

  /// Optional `BGAppRefreshTask` that retries the upload queue. Call from
  /// `application(_:didFinishLaunchingWithOptions:)` before it returns, with an
  /// identifier listed in `BGTaskSchedulerPermittedIdentifiers`.
  @objc public static func registerBackgroundRefresh(identifier: String) {
    BackgroundRefresh.register(identifier: identifier)
  }

  /// Optional: register additional plugins in the background engine.
  public static func setPluginRegistrantCallback(_ callback: @escaping (FlutterPluginRegistry) -> Void) {
    BackgroundEngine.registrantCallback = callback
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    endpoint.sink = nil
    EventBus.shared.unregister(endpoint)
  }

  public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    endpoint.sink = events
    if endpoint.isBackground { EventBus.shared.flushPending() }
    return nil
  }

  public func onCancel(withArguments arguments: Any?) -> FlutterError? {
    endpoint.sink = nil
    return nil
  }

  private func openSettings() -> Bool {
    guard let url = URL(string: UIApplication.openSettingsURLString) else { return false }
    UIApplication.shared.open(url)
    return true
  }

  /// UI -> background isolate command relay. Native never uploads itself.
  private func relay(_ command: String, _ args: Any?) -> [String: Any] {
    guard EventBus.shared.backgroundAttached else {
      return ["accepted": false, "error": "Background isolate not running (start the service first)"]
    }
    var m = (args as? [String: Any]) ?? [:]
    m["type"] = "command"
    m["command"] = command
    EventBus.shared.toBackground(m)
    return ["accepted": true]
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let tracker = LocationTracker.shared
    switch call.method {
    case "startService":
      tracker.start(config: call.arguments as? [String: Any] ?? [:])
      result(true)
    case "updateConfig":
      let cfg = call.arguments as? [String: Any] ?? [:]
      if tracker.isRunning { tracker.start(config: cfg) } else { ConfigStore.save(cfg) }
      result(true)
    case "warmUpGnss":
      let net = NetworkMonitor.shared.current
      GnssWarmUp.run(
        args: call.arguments as? [String: Any] ?? [:],
        trackingRunning: tracker.isRunning,
        network: net == "unknown" ? nil : net != "none"
      ) { result($0) }
    case "updateNotification":
      // iOS has no persistent notification; keep the stored config consistent only.
      var cfg = ConfigStore.load() ?? [:]
      cfg["notification"] = call.arguments as? [String: Any] ?? [:]
      ConfigStore.save(cfg)
      result(true)
    case "setNotificationText":
      result(true) // no notification on iOS
    case "usageDescriptions":
      let info = Bundle.main.infoDictionary ?? [:]
      let required = ["NSLocationWhenInUseUsageDescription", "NSLocationAlwaysAndWhenInUseUsageDescription"]
      let optional = ["NSLocationAlwaysUsageDescription", "NSMotionUsageDescription"]
      let present = (required + optional).filter { (info[$0] as? String)?.isEmpty == false }
      let modes = info["UIBackgroundModes"] as? [String] ?? []
      result([
        "isIos": true,
        "present": present,
        "missing": required.filter { !present.contains($0) },
        "hasLocationBackgroundMode": modes.contains("location"),
      ])
    case "stopService":
      tracker.stop()
      result(true)
    case "getConfig":
      result(ConfigStore.load())
    case "isRunning":
      result(tracker.isRunning)
    case "healthCheck":
      result(health())
    case "getLastFix":
      result(tracker.lastFix?.toMap())
    case "checkPermission":
      result(tracker.permissionStatus())
    case "requestPermission":
      tracker.requestWhenInUse { result($0) }
    case "requestBackgroundPermission":
      tracker.requestAlways { result($0) }
    case "checkActivityRecognitionPermission":
      result(MotionMonitor.permissionGranted)
    case "requestActivityRecognitionPermission":
      MotionMonitor.requestPermission { ok in
        if ok && tracker.isRunning { MotionMonitor.shared.startActivity() }
        result(ok)
      }
    case "setLocationPriority":
      let args = call.arguments as? [String: Any] ?? [:]
      result(tracker.setPriority(balanced: (args["priority"] as? String) == "balanced",
                                 minDistance: (args["minDistanceMeters"] as? NSNumber)?.doubleValue ?? 0,
                                 accuracy: args["iosAccuracy"] as? String))
    case "setActivityType":
      let args = call.arguments as? [String: Any] ?? [:]
      result(tracker.setActivityType(args["activityType"] as? String ?? "otherNavigation"))
    case "flushLocations":
      result(true) // iOS delivers fixes immediately (no OS-side batching)
    case "flushQueue":
      result(relay("flushQueue", nil))
    case "networkType":
      result(NetworkMonitor.shared.current)
    case "beginBackgroundTask":
      BackgroundTasks_.begin { result($0) }
    case "endBackgroundTask":
      if let id = (call.arguments as? [String: Any])?["id"] as? NSNumber { BackgroundTasks_.end(id.intValue) }
      result(nil)
    case "requestTemporaryFullAccuracy":
      let key = (call.arguments as? [String: Any])?["purposeKey"] as? String ?? ""
      tracker.requestTemporaryFullAccuracy(purposeKey: key) { result($0) }
    case "canScheduleExactAlarms":
      result(true)
    case "openExactAlarmSettings":
      result(false)
    case "calibrateFloor":
      let args = call.arguments as? [String: Any] ?? [:]
      result((relay("calibrateFloor", ["floor": args["floor"] as Any])["accepted"] as? Bool) ?? false)
    case "requestNotificationPermission", "isIgnoringBatteryOptimizations", "requestIgnoreBatteryOptimizations",
         "isBatteryOptimizationIgnored", "requestDisableBatteryOptimization":
      result(true) // not applicable on iOS
    // OEM battery killers are Android-only: no-ops on iOS.
    case "getManufacturer":
      result("apple")
    case "needsOemAutostart", "isOemGuideConfirmed":
      result(false)
    case "setOemGuideConfirmed":
      result(true)
    case "openOemAutostartSettings":
      result(["result": "none", "manufacturer": "apple", "family": "other"])
    case "openAppSettings", "openLocationSettings":
      result(openSettings())
    case "sendNow":
      result(relay("sendNow", call.arguments))
    case "clearQueue":
      result(relay("clearQueue", nil)["accepted"] as? Bool ?? false)
    case "backgroundReady":
      endpoint.isBackground = true
      EventBus.shared.flushPending()
      let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      var r: [String: Any] = ["storageDir": dir.path]
      if let c = ConfigStore.load() { r["config"] = c }
      result(r)
    case "publish":
      if let e = call.arguments as? [String: Any] {
        if e["type"] as? String == "sendResult" { UploadStats.update(e) }
        if e["type"] as? String == "queueFlushed" { BackgroundRefresh.complete(true) }
        EventBus.shared.toUi(e)
      }
      result(nil)
    case "requestIntegrityToken":
      result(FlutterError(code: "unsupported",
                          message: "Play Integrity is Android-only (use App Attest / DeviceCheck on iOS)",
                          details: nil))
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func health() -> [String: Any] {
    let t = LocationTracker.shared
    var h: [String: Any] = [
      "platform": "ios",
      "isRunning": t.isRunning,
      "startedAt": t.startedAt,
      "lastFixAt": t.lastFixAt,
      "lastGnssFixAt": GnssFixClock.last() as Any,
      "fixCount": t.fixCount,
      "provider": "ios",
      "backgroundIsolateRunning": BackgroundEngine.isRunning && EventBus.shared.backgroundAttached,
      "imuActive": t.imuActive,
      "balancedPriority": t.isBalanced,
      "backgroundRefreshRegistered": BackgroundRefresh.isRegistered,
      "networkType": NetworkMonitor.shared.current,
      "reducedAccuracy": !t.preciseLocation,
      "barometerActive": MotionMonitor.shared.barometerActive,
      "activityRecognitionPermission": MotionMonitor.permissionGranted,
      "activityRecognitionRegistered": MotionMonitor.shared.activityActive,
      "geofenceActive": t.geofenceActive,
      "geofenceExits": t.geofenceExits,
      "locationEnabled": CLLocationManager.locationServicesEnabled(),
      "permission": t.permissionStatus(),
      "preciseLocation": t.preciseLocation,
      "notificationPermission": true,
      "ignoringBatteryOptimizations": true,
      "powerSaveMode": ProcessInfo.processInfo.isLowPowerModeEnabled,
      "backgroundRefresh": UIApplication.shared.backgroundRefreshStatus == .available,
      "queueSize": UploadStats.queueSize,
      "lastSendAt": UploadStats.lastSendAt,
      "manufacturer": "Apple",
      "model": UIDevice.current.model,
      "systemVersion": UIDevice.current.systemVersion,
    ]
    if let c = UploadStats.lastStatus { h["lastSendStatus"] = c }
    if let e = UploadStats.lastError { h["lastSendError"] = e }
    return h
  }
}

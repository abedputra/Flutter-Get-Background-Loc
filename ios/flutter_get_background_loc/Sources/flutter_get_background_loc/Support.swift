import Flutter
import Foundation

/// One RAW location fix. Mock scoring + filtering happen in the Dart
/// background isolate (single owner).
struct FixData {
  var latitude: Double
  var longitude: Double
  var timestamp: Int64
  var altitude: Double?
  var accuracy: Double?
  var verticalAccuracy: Double?
  var speed: Double?
  var speedAccuracy: Double?
  var bearing: Double?
  var bearingAccuracy: Double?
  var isMock = false
  var mockSuspected = false
  var mockReasons: [String] = []
  var imuRms: Double?
  var imuSamples: Int?
  var batteryLevel: Int?
  var isCharging: Bool?
  var pressureHpa: Double?
  var relativeAltitude: Double?
  var reducedAccuracy = false

  func toMap() -> [String: Any] {
    var m: [String: Any] = [
      "latitude": latitude, "longitude": longitude, "timestamp": timestamp,
      "platform": "ios", "provider": "ios", "isMock": isMock, "mockSuspected": mockSuspected,
      "mockReasons": mockReasons, "filtered": false, "reducedAccuracy": reducedAccuracy,
    ]
    let optionals: [String: Any?] = [
      "altitude": altitude, "accuracy": accuracy, "verticalAccuracy": verticalAccuracy,
      "speed": speed, "speedAccuracy": speedAccuracy, "bearing": bearing,
      "bearingAccuracy": bearingAccuracy, "imuRms": imuRms, "imuSamples": imuSamples,
      "batteryLevel": batteryLevel, "isCharging": isCharging,
      "pressureHpa": pressureHpa, "relativeAltitude": relativeAltitude,
    ]
    for (k, v) in optionals { if let v = v { m[k] = v } }
    return m
  }
}

private func onMain(_ block: @escaping () -> Void) {
  if Thread.isMainThread { block() } else { DispatchQueue.main.async(execute: block) }
}

/// One Flutter engine attached to the plugin (UI or background).
final class Endpoint {
  var sink: FlutterEventSink?
  var isBackground = false
}

/// Routes RAW fixes/config/commands to the background isolate (buffered until
/// it is ready) and processed fixes/send results/status to the UI isolate(s).
final class EventBus {
  static let shared = EventBus()
  private let maxPending = 1000
  private var endpoints: [Endpoint] = []
  private var pending: [[String: Any]] = []

  func register(_ e: Endpoint) { onMain { self.endpoints.append(e) } }
  func unregister(_ e: Endpoint) { onMain { self.endpoints.removeAll { $0 === e } } }

  var backgroundAttached: Bool { endpoints.contains { $0.isBackground && $0.sink != nil } }
  private var backgroundSink: FlutterEventSink? { endpoints.first { $0.isBackground && $0.sink != nil }?.sink }

  func toBackground(_ event: [String: Any]) {
    onMain {
      if let sink = self.backgroundSink {
        sink(event)
      } else {
        self.pending.append(event)
        if self.pending.count > self.maxPending { self.pending.removeFirst(self.pending.count - self.maxPending) }
      }
    }
  }

  func flushPending() {
    onMain {
      guard let sink = self.backgroundSink else { return }
      let p = self.pending
      self.pending.removeAll()
      p.forEach { sink($0) }
    }
  }

  func clearPending() { onMain { self.pending.removeAll() } }

  func toUi(_ event: [String: Any]) {
    onMain { for e in self.endpoints where !e.isBackground { e.sink?(event) } }
  }

  func status(_ status: String, _ message: String? = nil) {
    var e: [String: Any] = ["type": "status", "status": status]
    if let m = message { e["message"] = m }
    toUi(e)
  }

  func error(_ code: String, _ message: String?) {
    var e: [String: Any] = ["type": "error", "code": code]
    if let m = message { e["message"] = m }
    toUi(e)
  }
}

/// Upload statistics reported by the background isolate (for healthCheck).
enum UploadStats {
  static var queueSize = 0
  static var lastSendAt: Int64 = 0
  static var lastStatus: Int?
  static var lastError: String?

  static func update(_ m: [String: Any]) {
    if let q = m["queueSize"] as? NSNumber { queueSize = q.intValue }
    if let t = m["lastSendAt"] as? NSNumber { lastSendAt = t.int64Value }
    lastStatus = (m["statusCode"] as? NSNumber)?.intValue
    lastError = m["error"] as? String
  }
}

/// Persists the config (UserDefaults) so tracking can resume after relaunch.
enum ConfigStore {
  private static let configKey = "flutter_get_background_loc.config"
  private static let runningKey = "flutter_get_background_loc.wasRunning"

  static func save(_ config: [String: Any]) {
    if let data = try? JSONSerialization.data(withJSONObject: sanitize(config)) {
      UserDefaults.standard.set(data, forKey: configKey)
    }
  }

  private static func sanitize(_ v: Any) -> Any {
    if let d = v as? [String: Any] {
      return d.filter { !($0.value is NSNull) }.mapValues { sanitize($0) }
    }
    if let a = v as? [Any] { return a.map { sanitize($0) } }
    return v
  }

  static func load() -> [String: Any]? {
    guard let data = UserDefaults.standard.data(forKey: configKey) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
  }

  static var wasRunning: Bool {
    get { UserDefaults.standard.bool(forKey: runningKey) }
    set { UserDefaults.standard.set(newValue, forKey: runningKey) }
  }
}

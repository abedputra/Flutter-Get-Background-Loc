import CoreMotion
import Foundation

/// CoreMotion activity recognition (CMMotionActivityManager) and barometer
/// (CMAltimeter). Both need `NSMotionUsageDescription` in Info.plist: without it
/// they stay disabled (touching CoreMotion would crash the app), the IMU window
/// still works. Transitions are forwarded to the background isolate as
/// `{type: motion}` events; the Dart state machine owns the stop timeout.
final class MotionMonitor {
  static let shared = MotionMonitor()

  private let activityManager = CMMotionActivityManager()
  private let altimeter = CMAltimeter()
  private let queue = OperationQueue()
  private let lock = NSLock()

  private(set) var activityActive = false
  private(set) var barometerActive = false
  private(set) var lastEventAt: Date?
  private(set) var reRegistrations = 0
  private var activityStartedAt: Date?
  private var current: String?
  private var watchdog: Timer?
  private var watchdogInterval: TimeInterval = 600

  private var relativeAltitude: Double?
  private var pressureHpa: Double?

  private init() { queue.maxConcurrentOperationCount = 1 }

  static var hasUsageDescription: Bool {
    Bundle.main.object(forInfoDictionaryKey: "NSMotionUsageDescription") != nil
  }

  static var activityAvailable: Bool { CMMotionActivityManager.isActivityAvailable() }

  /// Motion & Fitness permission is granted.
  static var permissionGranted: Bool {
    guard hasUsageDescription, activityAvailable else { return false }
    return CMMotionActivityManager.authorizationStatus() == .authorized
  }

  /// Triggers the system prompt (a harmless history query) and reports the result.
  static func requestPermission(_ done: @escaping (Bool) -> Void) {
    guard hasUsageDescription, activityAvailable else { return done(false) }
    if CMMotionActivityManager.authorizationStatus() != .notDetermined { return done(permissionGranted) }
    let m = CMMotionActivityManager()
    let now = Date()
    m.queryActivityStarting(from: now.addingTimeInterval(-60), to: now, to: OperationQueue.main) { _, _ in
      DispatchQueue.main.async { done(permissionGranted) }
    }
  }

  // MARK: - config

  func configure(_ config: [String: Any]) {
    let motion = config["motion"] as? [String: Any] ?? [:]
    let baro = config["barometer"] as? [String: Any] ?? [:]
    let wantActivity = motion["enableActivityRecognition"] as? Bool ?? true
    let wantBaro = baro["enabled"] as? Bool ?? true
    watchdogInterval = max(60, ((motion["activityWatchdogMs"] as? NSNumber)?.doubleValue ?? 600_000) / 1000)
    if wantActivity { startActivity() } else { stopActivity() }
    if wantBaro { startBarometer() } else { stopBarometer() }
  }

  func stop() {
    stopActivity()
    stopBarometer()
  }

  // MARK: - activity

  private static func name(_ a: CMMotionActivity) -> String? {
    if a.automotive { return "vehicle" }
    if a.cycling { return "bicycle" }
    if a.running { return "running" }
    if a.walking { return "walking" }
    if a.stationary { return "still" }
    return nil // unknown
  }

  private func emit(_ activity: String, _ transition: String, _ date: Date) {
    EventBus.shared.toBackground([
      "type": "motion", "activity": activity, "transition": transition,
      "timestamp": Int64(date.timeIntervalSince1970 * 1000),
    ])
  }

  func startActivity() {
    guard !activityActive, Self.hasUsageDescription, Self.activityAvailable else { return }
    let auth = CMMotionActivityManager.authorizationStatus()
    if auth == .denied || auth == .restricted {
      EventBus.shared.status("activityRecognitionDenied", "Motion & Fitness not authorised; IMU-only motion detection")
      return
    }
    activityActive = true
    activityStartedAt = Date()
    activityManager.startActivityUpdates(to: queue) { [weak self] a in
      guard let self = self, let a = a, a.confidence != .low, let n = Self.name(a) else { return }
      self.lock.lock()
      let prev = self.current
      self.current = n
      self.lastEventAt = Date()
      self.lock.unlock()
      if prev == n { return }
      if let p = prev { self.emit(p, "exit", a.startDate) }
      self.emit(n, "enter", a.startDate)
    }
    DispatchQueue.main.async {
      self.watchdog?.invalidate()
      self.watchdog = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.checkWatchdog() }
    }
  }

  func stopActivity() {
    guard activityActive else { return }
    activityManager.stopActivityUpdates()
    activityActive = false
    current = nil
    DispatchQueue.main.async { self.watchdog?.invalidate(); self.watchdog = nil }
  }

  /// Silent for `activityWatchdogMs` -> restart the updates.
  private func checkWatchdog() {
    guard activityActive else { return }
    let ref = lastEventAt ?? activityStartedAt ?? Date()
    if Date().timeIntervalSince(ref) > watchdogInterval {
      reRegistrations += 1
      EventBus.shared.status("activityWatchdogRestart", "No activity update, restarting")
      activityManager.stopActivityUpdates()
      activityActive = false
      startActivity()
    }
  }

  // MARK: - barometer

  func startBarometer() {
    guard !barometerActive, Self.hasUsageDescription, CMAltimeter.isRelativeAltitudeAvailable() else { return }
    barometerActive = true
    altimeter.startRelativeAltitudeUpdates(to: queue) { [weak self] d, _ in
      guard let self = self, let d = d else { return }
      self.lock.lock()
      self.relativeAltitude = d.relativeAltitude.doubleValue
      self.pressureHpa = d.pressure.doubleValue * 10 // kPa -> hPa
      self.lock.unlock()
    }
  }

  func stopBarometer() {
    guard barometerActive else { return }
    altimeter.stopRelativeAltitudeUpdates()
    barometerActive = false
    lock.lock(); relativeAltitude = nil; pressureHpa = nil; lock.unlock()
  }

  /// (relative altitude m, pressure hPa); nil when the sensor is absent / unauthorised.
  func baroSnapshot() -> (Double, Double)? {
    lock.lock(); defer { lock.unlock() }
    guard let r = relativeAltitude, let p = pressureHpa else { return nil }
    return (r, p)
  }
}

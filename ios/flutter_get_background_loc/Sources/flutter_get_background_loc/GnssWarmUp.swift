import CoreLocation
import Foundation

/// Persisted time of the last accurate fix (iOS cannot tell GNSS fixes from Wi-Fi / cell fixes, so
/// a fix with a horizontal accuracy of 50 m or better stands in for "real GNSS fix").
enum GnssFixClock {
  private static let key = "flutter_get_background_loc.lastGnssFixAt"
  private static let minWriteIntervalMs: Int64 = 60_000
  private static let lock = NSLock()
  private static var cached: Int64 = 0

  /// Records [location] when it is accurate enough (throttled to one write a minute).
  static func record(_ location: CLLocation, force: Bool = false) {
    guard location.horizontalAccuracy > 0, location.horizontalAccuracy <= 50 else { return }
    let at = Int64(Date().timeIntervalSince1970 * 1000)
    lock.lock()
    defer { lock.unlock() }
    if !force && at - cached < minWriteIntervalMs { return }
    cached = at
    UserDefaults.standard.set(NSNumber(value: at), forKey: key)
  }

  /// Epoch milliseconds of the last accurate fix, nil when there was none.
  static func last() -> Int64? {
    lock.lock()
    defer { lock.unlock() }
    if cached > 0 { return cached }
    let v = (UserDefaults.standard.object(forKey: key) as? NSNumber)?.int64Value ?? 0
    if v > 0 { cached = v }
    return v > 0 ? v : nil
  }
}

/// Opt-in warm-up: a short CLLocationManager session with `kCLLocationAccuracyBest` that ends when a
/// fix reaches the target accuracy or the timeout elapses. iOS manages assistance data (ephemeris,
/// almanac) itself and exposes no API to refresh it, so this only makes the receiver acquire a fix.
/// It uses its own CLLocationManager and does not disturb the tracking service.
final class GnssWarmUp: NSObject, CLLocationManagerDelegate {
  private static var current: GnssWarmUp?

  private let manager = CLLocationManager()
  private let started = Date()
  private let target: Double
  private let timeout: TimeInterval
  private let network: Bool?
  private let trackingRunning: Bool
  private var completion: (([String: Any?]) -> Void)?
  private var timer: Timer?
  private var fixes = 0
  private var best: Double?
  private var firstFixMs: Int?

  private init(target: Double, timeout: TimeInterval, network: Bool?, trackingRunning: Bool,
               completion: @escaping ([String: Any?]) -> Void) {
    self.target = target
    self.timeout = timeout
    self.network = network
    self.trackingRunning = trackingRunning
    self.completion = completion
    super.init()
  }

  private static func failure(_ reason: String, _ message: String, network: Bool?, tracking: Bool,
                              started: Date = Date()) -> [String: Any?] {
    [
      "success": false, "reason": reason, "message": message,
      "elapsedMs": Int(Date().timeIntervalSince(started) * 1000),
      "networkAvailable": network, "trackingWasRunning": tracking, "provider": "corelocation",
      "completedAt": Int64(Date().timeIntervalSince1970 * 1000),
      "assistance": ["attempted": false, "accepted": [String](), "rejected": [String](),
                     "skippedReason": "managedByOs"] as [String: Any],
    ]
  }

  /// Starts a session; [completion] is called exactly once on the main thread.
  static func run(args: [String: Any], trackingRunning: Bool, network: Bool?,
                  completion: @escaping ([String: Any?]) -> Void) {
    let timeoutMs = max(1000, min(600_000, (args["timeoutMs"] as? NSNumber)?.intValue ?? 60_000))
    let targetRaw = (args["targetAccuracyM"] as? NSNumber)?.doubleValue ?? 25
    let target = targetRaw > 0 ? targetRaw : 25
    let requireNetwork = (args["requireNetwork"] as? Bool) == true
    let probe = CLLocationManager()
    let tracking = trackingRunning

    guard CLLocationManager.locationServicesEnabled() else {
      return completion(failure("locationDisabled", "Location Services are switched off", network: network, tracking: tracking))
    }
    switch probe.authorizationStatus {
    case .notDetermined, .denied, .restricted:
      return completion(failure("permissionDenied", "Location permission is not granted", network: network, tracking: tracking))
    default:
      break
    }
    if requireNetwork && network != true {
      return completion(failure("networkUnavailable", "requireNetwork is set and the device is offline", network: network, tracking: tracking))
    }
    if current != nil {
      return completion(failure("alreadyRunning", "A GNSS warm-up is already running", network: network, tracking: tracking))
    }
    let session = GnssWarmUp(target: target, timeout: TimeInterval(timeoutMs) / 1000, network: network,
                             trackingRunning: tracking, completion: completion)
    current = session
    session.begin()
  }

  private func begin() {
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyBest
    manager.distanceFilter = kCLDistanceFilterNone
    manager.pausesLocationUpdatesAutomatically = false
    manager.startUpdatingLocation()
    timer = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false) { [weak self] _ in
      self?.finish(reached: false)
    }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    for loc in locations where loc.horizontalAccuracy >= 0 {
      // Ignore stale cached fixes delivered right after the start.
      if loc.timestamp < started.addingTimeInterval(-5) { continue }
      fixes += 1
      if firstFixMs == nil { firstFixMs = Int(Date().timeIntervalSince(started) * 1000) }
      GnssFixClock.record(loc, force: true)
      if best == nil || loc.horizontalAccuracy < best! { best = loc.horizontalAccuracy }
      if loc.horizontalAccuracy <= target {
        finish(reached: true)
        return
      }
    }
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    let ns = error as NSError
    if ns.domain == kCLErrorDomain, CLError.Code(rawValue: ns.code) == .denied {
      finish(reached: false, reason: "permissionDenied", message: "Location access denied (kCLErrorDomain 1)")
    }
    // locationUnknown is transient: keep waiting until the timeout.
  }

  private func finish(reached: Bool, reason: String? = nil, message: String? = nil) {
    guard let done = completion else { return }
    completion = nil
    timer?.invalidate()
    manager.stopUpdatingLocation()
    manager.delegate = nil
    GnssWarmUp.current = nil
    let why = reason ?? (reached ? nil : (fixes == 0 ? "timeout" : "accuracyNotReached"))
    var text = message
    if text == nil && !reached {
      text = fixes == 0 ? "No fix within \(Int(timeout)) s"
        : "Best accuracy \(String(format: "%.1f", best ?? 0)) m, target \(target) m"
    }
    done([
      "success": reached, "reason": why, "message": text,
      "timeToFirstFixMs": firstFixMs,
      "elapsedMs": Int(Date().timeIntervalSince(started) * 1000),
      "accuracyMeters": best,
      "networkAvailable": network, "fixesReceived": fixes, "trackingWasRunning": trackingRunning,
      "provider": "corelocation", "completedAt": Int64(Date().timeIntervalSince1970 * 1000),
      "assistance": ["attempted": false, "accepted": [String](), "rejected": [String](),
                     "skippedReason": "managedByOs"] as [String: Any],
    ])
  }
}

import CoreLocation
import Foundation
import UIKit

/// Owns CLLocationManager. Native = location source only: RAW fixes go to the
/// background Dart isolate. Survival / relaunch:
///  * allowsBackgroundLocationUpdates + pausesLocationUpdatesAutomatically=false
///  * Significant Location Change Service (relaunches after force-quit, ~500 m)
///  * Dynamic geofence (CLCircularRegion) around the last fix, re-armed on each
///    exit; a region exit also relaunches a terminated app.
final class LocationTracker: NSObject, CLLocationManagerDelegate {
  static let shared = LocationTracker()
  private static let regionPrefix = "fgbl.dynamic"

  private let manager = CLLocationManager()
  private let imu = ImuMonitor()
  private var detectMock = true
  private var readBattery = true
  private var permissionWaiters: [(String) -> Void] = []
  private var useRegions = true
  private var geofenceRadius: CLLocationDistance = 200
  private var currentRegion: CLCircularRegion?

  private(set) var isRunning = false
  private(set) var startedAt: Int64 = 0
  private(set) var lastFixAt: Int64 = 0
  private(set) var fixCount = 0
  private(set) var lastFix: FixData?
  private(set) var geofenceExits = 0

  var imuActive: Bool { imu.active }
  var isBalanced: Bool { balanced }
  private var balanced = false
  private var activitySession: Any? // CLBackgroundActivitySession (iOS 17+)
  private var configuredDistanceFilter: CLLocationDistance = kCLDistanceFilterNone
  var geofenceActive: Bool { currentRegion != nil }

  override private init() {
    super.init()
    manager.delegate = self
  }

  private static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

  private var hasBackgroundMode: Bool {
    (Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String])?.contains("location") ?? false
  }

  // MARK: - control

  func start(config: [String: Any]) {
    ConfigStore.save(config)
    ConfigStore.wasRunning = true
    let ios = config["ios"] as? [String: Any] ?? [:]
    let distance = (config["distanceFilter"] as? NSNumber)?.doubleValue ?? 0

    manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
    manager.distanceFilter = distance > 0 ? distance : kCLDistanceFilterNone
    configuredDistanceFilter = manager.distanceFilter
    manager.activityType = Self.activityType(ios["activityType"] as? String)
    manager.pausesLocationUpdatesAutomatically = false
    if hasBackgroundMode {
      manager.allowsBackgroundLocationUpdates = true
      manager.showsBackgroundLocationIndicator = ios["showsBackgroundLocationIndicator"] as? Bool ?? true
    } else {
      EventBus.shared.error("missingBackgroundMode", "Add UIBackgroundModes=location to Info.plist")
    }
    UIDevice.current.isBatteryMonitoringEnabled = config["readBattery"] as? Bool ?? true
    useRegions = ios["useRegionMonitoring"] as? Bool ?? true
    geofenceRadius = (ios["geofenceRadiusMeters"] as? NSNumber)?.doubleValue ?? 200

    if !isRunning { startedAt = Self.nowMs() }
    // iOS 17+: keeps updates flowing in the background for *While Using* users
    // (must be created while the app is in the foreground).
    if #available(iOS 17.0, *), ios["useBackgroundActivitySession"] as? Bool ?? true,
       manager.authorizationStatus == .authorizedWhenInUse, activitySession == nil,
       UIApplication.shared.applicationState != .background {
      activitySession = CLBackgroundActivitySession()
    }
    isRunning = true
    let entry = config["backgroundEntrypoint"] as? [String: Any]
    BackgroundEngine.start(library: entry?["library"] as? String, function: entry?["function"] as? String) // single owner of filtering + upload

    manager.startUpdatingLocation()
    if (ios["useSignificantChanges"] as? Bool ?? true) && CLLocationManager.significantLocationChangeMonitoringAvailable() {
      manager.startMonitoringSignificantLocationChanges()
    }
    detectMock = (config["mock"] as? [String: Any])?["enabled"] as? Bool ?? true
    readBattery = config["readBattery"] as? Bool ?? true
    if config["enableImu"] as? Bool ?? true { imu.start() } else { imu.stop() }
    MotionMonitor.shared.configure(config) // activity recognition + barometer
    BackgroundRefresh.schedule() // optional BGAppRefreshTask (no-op unless registered)
    balanced = false
    EventBus.shared.toBackground(["type": "config", "config": config])
    EventBus.shared.status("started", "ios")
  }

  func stop() {
    ConfigStore.wasRunning = false
    manager.stopUpdatingLocation()
    manager.stopMonitoringSignificantLocationChanges()
    for r in manager.monitoredRegions where r.identifier.hasPrefix(Self.regionPrefix) {
      manager.stopMonitoring(for: r)
    }
    currentRegion = nil
    imu.stop()
    MotionMonitor.shared.stop()
    if #available(iOS 17.0, *) { (activitySession as? CLBackgroundActivitySession)?.invalidate() }
    activitySession = nil
    isRunning = false
    startedAt = 0
    BackgroundEngine.stop()
    EventBus.shared.status("stopped", "user")
  }

  /// Resume after a (background) relaunch if tracking was active.
  func restoreIfNeeded() {
    guard ConfigStore.wasRunning, !isRunning, let cfg = ConfigStore.load() else { return }
    let status = manager.authorizationStatus
    guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }
    start(config: cfg)
    EventBus.shared.status("restored", UIApplication.shared.applicationState == .background ? "background" : "foreground")
  }

  /// Balanced accuracy while STILL (called from the background isolate), full
  /// accuracy again on motion. iOS has no update-interval setting, so a
  /// distance filter + coarser desiredAccuracy is used.
  func setPriority(balanced b: Bool, minDistance: Double, accuracy: String?) -> Bool {
    guard isRunning else { return false }
    DispatchQueue.main.async {
      if self.balanced == b && !b { return }
      self.balanced = b
      if b {
        // STILL: coarse accuracy + distance filter. Updates are never stopped.
        self.manager.desiredAccuracy = Self.accuracy(accuracy)
        self.manager.distanceFilter = minDistance > 0 ? minDistance : 25
      } else {
        self.manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        self.manager.distanceFilter = self.configuredDistanceFilter
      }
      EventBus.shared.status("priorityChanged", b ? "balanced" : "high")
    }
    return true
  }

  private static func accuracy(_ s: String?) -> CLLocationAccuracy {
    switch s {
    case "bestForNavigation": return kCLLocationAccuracyBestForNavigation
    case "best": return kCLLocationAccuracyBest
    case "nearestTenMeters": return kCLLocationAccuracyNearestTenMeters
    case "kilometer": return kCLLocationAccuracyKilometer
    case "threeKilometers": return kCLLocationAccuracyThreeKilometers
    default: return kCLLocationAccuracyHundredMeters
    }
  }

  /// iOS 14+: one-time precise location. Resolves with `full` or `reduced`.
  func requestTemporaryFullAccuracy(purposeKey: String, _ done: @escaping (String) -> Void) {
    DispatchQueue.main.async {
      let current = { self.manager.accuracyAuthorization == .fullAccuracy ? "full" : "reduced" }
      if self.manager.accuracyAuthorization == .fullAccuracy { return done("full") }
      self.manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: purposeKey) { error in
        if let e = error { EventBus.shared.error("temporaryFullAccuracyFailed", e.localizedDescription) }
        DispatchQueue.main.async { done(current()) }
      }
    }
  }

  /// Drive mode: switch `CLLocationManager.activityType` at runtime
  /// (`IosConfig.driveActivityType` on enter, `IosConfig.activityType` on exit).
  func setActivityType(_ name: String) -> Bool {
    guard isRunning else { return false }
    DispatchQueue.main.async { self.manager.activityType = Self.activityType(name) }
    return true
  }

  private static func activityType(_ s: String?) -> CLActivityType {
    switch s {
    case "automotiveNavigation": return .automotiveNavigation
    case "fitness": return .fitness
    case "airborne": return .airborne
    case "other": return .other
    default: return .otherNavigation
    }
  }

  // MARK: - geofence

  private func rearmGeofence(around loc: CLLocation, force: Bool = false) {
    guard useRegions, isRunning, manager.authorizationStatus == .authorizedAlways,
          CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self),
          loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 100 else { return }
    if !force, let r = currentRegion {
      let center = CLLocation(latitude: r.center.latitude, longitude: r.center.longitude)
      if center.distance(from: loc) < r.radius * 0.5 { return }
    }
    if let r = currentRegion { manager.stopMonitoring(for: r) }
    let radius = min(max(geofenceRadius, 100), manager.maximumRegionMonitoringDistance)
    let region = CLCircularRegion(center: loc.coordinate, radius: radius, identifier: Self.regionPrefix)
    region.notifyOnExit = true
    region.notifyOnEntry = false
    manager.startMonitoring(for: region)
    currentRegion = region
  }

  func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
    guard region.identifier.hasPrefix(Self.regionPrefix) else { return }
    geofenceExits += 1
    currentRegion = nil
    if !isRunning { restoreIfNeeded() } else { manager.startUpdatingLocation() }
    EventBus.shared.status("geofenceExit", "\(geofenceExits)")
    if let loc = manager.location { rearmGeofence(around: loc, force: true) }
  }

  func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
    EventBus.shared.error("geofenceError", error.localizedDescription)
  }

  // MARK: - permissions

  func permissionStatus() -> String {
    switch manager.authorizationStatus {
    case .authorizedAlways: return "always"
    case .authorizedWhenInUse: return "whileInUse"
    case .denied, .restricted: return "deniedForever"
    case .notDetermined: return "denied"
    @unknown default: return "unknown"
    }
  }

  var preciseLocation: Bool { manager.accuracyAuthorization == .fullAccuracy }

  func requestWhenInUse(_ done: @escaping (String) -> Void) {
    guard manager.authorizationStatus == .notDetermined else { return done(permissionStatus()) }
    wait(done)
    manager.requestWhenInUseAuthorization()
  }

  func requestAlways(_ done: @escaping (String) -> Void) {
    let st = manager.authorizationStatus
    let askedKey = "flutter_get_background_loc.askedAlways"
    guard st == .notDetermined || (st == .authorizedWhenInUse && !UserDefaults.standard.bool(forKey: askedKey)) else {
      return done(permissionStatus())
    }
    UserDefaults.standard.set(true, forKey: askedKey)
    wait(done)
    manager.requestAlwaysAuthorization()
  }

  private func wait(_ done: @escaping (String) -> Void) {
    permissionWaiters.append(done)
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.resolveWaiters() }
  }

  private func resolveWaiters() {
    let s = permissionStatus()
    let w = permissionWaiters
    permissionWaiters.removeAll()
    w.forEach { $0(s) }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    if manager.authorizationStatus != .notDetermined { resolveWaiters() }
    EventBus.shared.status("authorization", permissionStatus())
  }

  // MARK: - updates

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    for loc in locations {
      handle(loc)
      GnssFixClock.record(loc)
    }
    if let last = locations.last { rearmGeofence(around: last) }
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    let ns = error as NSError
    if ns.domain == kCLErrorDomain {
      switch CLError.Code(rawValue: ns.code) {
      case .denied:
        // kCLErrorDomain 1: the user denied / revoked location access (or Location Services is off).
        // Core Location stops delivering fixes; tell the UI instead of failing silently.
        EventBus.shared.status("permissionDenied", "kCLErrorDomain 1: location access denied")
        EventBus.shared.error("permissionDenied", "Location access denied (kCLErrorDomain 1)")
        return
      case .locationUnknown:
        // Transient (0): Core Location keeps trying. Report quietly, it is not an error.
        EventBus.shared.status("locationUnknown", "kCLErrorDomain 0: no fix yet, still trying")
        return
      default:
        break
      }
    }
    EventBus.shared.error("locationError", "\(ns.domain) \(ns.code): \(error.localizedDescription)")
  }

  private func handle(_ loc: CLLocation) {
    var reasons: [String] = []
    var isMock = false
    var suspected = false
    if detectMock, let info = loc.sourceInformation {
      if info.isSimulatedBySoftware { isMock = true; reasons.append("isSimulatedBySoftware") }
      if info.isProducedByAccessory { suspected = true; reasons.append("isProducedByAccessory") }
    }
    let device = UIDevice.current
    let level = readBattery && device.batteryLevel >= 0 ? Int(device.batteryLevel * 100) : nil
    let charging: Bool? = !readBattery || device.batteryState == .unknown ? nil
      : (device.batteryState == .charging || device.batteryState == .full)
    let (imuRms, imuSamples) = imu.snapshot()
    let baro = MotionMonitor.shared.baroSnapshot()

    let fix = FixData(
      latitude: loc.coordinate.latitude,
      longitude: loc.coordinate.longitude,
      timestamp: Int64(loc.timestamp.timeIntervalSince1970 * 1000),
      altitude: loc.verticalAccuracy > 0 ? loc.ellipsoidalAltitude : nil,
      accuracy: loc.horizontalAccuracy >= 0 ? loc.horizontalAccuracy : nil,
      verticalAccuracy: loc.verticalAccuracy > 0 ? loc.verticalAccuracy : nil,
      speed: loc.speed >= 0 ? loc.speed : nil,
      speedAccuracy: loc.speedAccuracy >= 0 ? loc.speedAccuracy : nil,
      bearing: loc.course >= 0 ? loc.course : nil,
      bearingAccuracy: loc.courseAccuracy >= 0 ? loc.courseAccuracy : nil,
      isMock: isMock,
      mockSuspected: isMock || suspected,
      mockReasons: reasons,
      imuRms: imuRms,
      imuSamples: imu.active ? imuSamples : nil,
      batteryLevel: level,
      isCharging: charging,
      pressureHpa: baro?.1,
      relativeAltitude: baro?.0,
      reducedAccuracy: manager.accuracyAuthorization == .reducedAccuracy
    )
    lastFix = fix
    lastFixAt = Self.nowMs()
    fixCount += 1
    // RAW only; buffered until the background isolate is ready.
    EventBus.shared.toBackground(["type": "location", "fix": fix.toMap()])
  }
}

import BackgroundTasks
import Foundation
import Network
import UIKit

/// Optional `BGAppRefreshTask` that wakes the app now and then to retry the
/// persistent upload queue (iOS decides when; typically every >= 15 minutes).
///
/// Setup (documented in the README):
///  * Info.plist `BGTaskSchedulerPermittedIdentifiers` = [your identifier] and
///    `UIBackgroundModes` containing `fetch`;
///  * `FlutterGetBackgroundLocPlugin.registerBackgroundRefresh(identifier:)` from
///    `application(_:didFinishLaunchingWithOptions:)`, BEFORE it returns.
enum BackgroundRefresh {
  private static var identifier: String?
  private static var pending: BGAppRefreshTask?

  static func register(identifier id: String) {
    guard identifier == nil else { return }
    identifier = id
    BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: nil) { task in
      guard let t = task as? BGAppRefreshTask else { task.setTaskCompleted(success: false); return }
      handle(t)
    }
  }

  static var isRegistered: Bool { identifier != nil }

  static func schedule() {
    guard let id = identifier else { return }
    let req = BGAppRefreshTaskRequest(identifier: id)
    req.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
    do { try BGTaskScheduler.shared.submit(req) } catch {
      EventBus.shared.error("bgRefreshScheduleFailed", error.localizedDescription)
    }
  }

  private static func handle(_ task: BGAppRefreshTask) {
    schedule() // keep the chain going
    complete(false) // a previous task that never finished
    pending = task
    task.expirationHandler = { complete(false) }
    LocationTracker.shared.restoreIfNeeded()
    // The background isolate flushes the queue and answers `queueFlushed`.
    EventBus.shared.toBackground(["type": "command", "command": "flushQueue"])
    DispatchQueue.main.asyncAfter(deadline: .now() + 25) { complete(true) }
  }

  /// Called when the background isolate reports `queueFlushed`.
  static func complete(_ success: Bool) {
    DispatchQueue.main.async {
      pending?.setTaskCompleted(success: success)
      pending = nil
    }
  }
}

/// Short `beginBackgroundTask` / `endBackgroundTask` windows requested by the
/// background isolate around queue flushes.
enum BackgroundTasks_ {
  private static var tasks: [Int: UIBackgroundTaskIdentifier] = [:]
  private static var next = 1
  private static let lock = NSLock()

  static func begin(_ done: @escaping (Int?) -> Void) {
    DispatchQueue.main.async {
      lock.lock()
      let id = next
      next += 1
      lock.unlock()
      let t = UIApplication.shared.beginBackgroundTask(withName: "fgbl.flush") { end(id) }
      guard t != .invalid else { return done(nil) }
      lock.lock(); tasks[id] = t; lock.unlock()
      done(id)
    }
  }

  static func end(_ id: Int) {
    DispatchQueue.main.async {
      lock.lock()
      let t = tasks.removeValue(forKey: id)
      lock.unlock()
      if let t = t { UIApplication.shared.endBackgroundTask(t) }
    }
  }
}

/// Current transport (NWPathMonitor) for `wifiOnly` / `disableOnCellular`.
final class NetworkMonitor {
  static let shared = NetworkMonitor()
  private let monitor = NWPathMonitor()
  private let queue = DispatchQueue(label: "fgbl.network")
  private var type = "unknown"
  private let lock = NSLock()

  private init() {
    monitor.pathUpdateHandler = { [weak self] path in
      guard let self = self else { return }
      let t: String
      if path.status != .satisfied { t = "none" }
      else if path.usesInterfaceType(.wifi) { t = "wifi" }
      else if path.usesInterfaceType(.wiredEthernet) { t = "ethernet" }
      else if path.usesInterfaceType(.cellular) { t = "cellular" }
      else { t = "unknown" }
      self.lock.lock(); self.type = t; self.lock.unlock()
    }
    monitor.start(queue: queue)
  }

  var current: String { lock.lock(); defer { lock.unlock() }; return type }
}

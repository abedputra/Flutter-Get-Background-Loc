import CoreMotion
import Foundation

/// CoreMotion user-acceleration window for the IMU-vs-GNSS anti-spoofing
/// check. `snapshot()` returns the RMS |a| (m/s²) since the previous call.
final class ImuMonitor {
  private let motion = CMMotionManager()
  private let queue = OperationQueue()
  private let lock = NSLock()
  private var sumSq = 0.0
  private var count = 0
  private(set) var active = false

  var available: Bool { motion.isDeviceMotionAvailable }

  func start() {
    guard motion.isDeviceMotionAvailable, !active else { return }
    queue.maxConcurrentOperationCount = 1
    motion.deviceMotionUpdateInterval = 0.05 // 20 Hz
    motion.startDeviceMotionUpdates(to: queue) { [weak self] m, _ in
      guard let self = self, let a = m?.userAcceleration else { return }
      let g = 9.80665
      let s = (a.x * a.x + a.y * a.y + a.z * a.z) * g * g
      self.lock.lock()
      self.sumSq += s
      self.count += 1
      self.lock.unlock()
    }
    active = true
  }

  func stop() {
    motion.stopDeviceMotionUpdates()
    active = false
  }

  func snapshot() -> (Double?, Int) {
    lock.lock()
    defer { sumSq = 0; count = 0; lock.unlock() }
    return (count > 0 ? (sumSq / Double(count)).squareRoot() : nil, count)
  }
}

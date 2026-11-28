import '../models/location_config.dart';
import 'motion_tracker.dart';

/// Detects "the device is in a vehicle" with hysteresis.
///
/// Enter (all need the speed above [DriveConfig.minSpeedKmh]):
///  * OS activity `vehicle`, or
///  * filtered speed above [DriveConfig.enterSpeedKmh] for [DriveConfig.enterSustainMs].
///
/// Exit:
///  * speed below [DriveConfig.exitSpeedKmh] for [DriveConfig.exitSustainMs]
///    (a traffic light shorter than that never exits),
///  * a walking / running activity for [DriveConfig.activityExitMs] while the
///    speed is below [DriveConfig.minSpeedKmh],
///  * a `still` activity for [DriveConfig.exitSustainMs] while the speed is below
///    [DriveConfig.exitSpeedKmh],
///  * the motion state machine reporting [MotionState.still].
///
/// While the fix is mock-flagged nothing changes and the timers restart.
/// Pure logic: no sensors, no timers, driven by [update] / [onActivity].
class DriveModeDetector {
  /// Creates a DriveModeDetector.
  DriveModeDetector([this.config = const DriveConfig()]);

  /// The drive configuration in use.
  DriveConfig config;

  bool _active = false;
  String? _activity;
  int _activitySinceMs = 0;
  int? _fastSinceMs;
  int? _lowSinceMs;

  /// Why the last transition happened (diagnostics): `vehicleActivity`, `speed`,
  /// `lowSpeed`, `walking`, `stillActivity`, `motionStill`, `disabled`.
  String? lastReason;

  /// true while drive mode is active (and enabled).
  bool get active => _active && config.enabled;

  /// Leaves drive mode and clears the state.
  void reset() {
    _active = false;
    _activity = null;
    _fastSinceMs = null;
    _lowSinceMs = null;
    lastReason = null;
  }

  /// OS activity event (`vehicle`, `walking`, `still`, ...).
  void onActivity(String type, {bool entering = true, required int ts}) {
    if (!config.useActivity) return;
    if (entering) {
      if (_activity != type) _activitySinceMs = ts;
      _activity = type;
    } else if (_activity == type) {
      _activity = null;
    }
  }

  static bool _isWalking(String? a) => a == 'walking' || a == 'running' || a == 'on_foot';

  /// Feeds one fix. [speedMps] is the filtered speed (null = unknown: speed
  /// rules neither advance nor reset). Returns true when [active] changed.
  bool update({
    required int tsMs,
    double? speedMps,
    MotionState? motionState,
    bool mockFlagged = false,
  }) {
    final before = active;
    if (!config.enabled) {
      if (_active) lastReason = 'disabled';
      _active = false;
      return before;
    }
    if (mockFlagged) {
      _fastSinceMs = null;
      _lowSinceMs = null;
      return false;
    }
    final kmh = speedMps == null ? null : speedMps * 3.6;
    final act = config.useActivity ? _activity : null;
    final actMs = tsMs - _activitySinceMs;

    if (!_active) {
      if (kmh != null) {
        _fastSinceMs = kmh > config.enterSpeedKmh ? (_fastSinceMs ?? tsMs) : null;
      }
      final fastEnough = kmh != null && kmh > config.minSpeedKmh;
      final bySpeed = _fastSinceMs != null && tsMs - _fastSinceMs! >= config.enterSustainMs;
      final byActivity = act == 'vehicle';
      if (fastEnough && (bySpeed || byActivity)) {
        _active = true;
        _lowSinceMs = null;
        lastReason = byActivity ? 'vehicleActivity' : 'speed';
      }
    } else {
      if (kmh != null) {
        _lowSinceMs = kmh < config.exitSpeedKmh ? (_lowSinceMs ?? tsMs) : null;
      }
      String? exit;
      if (_lowSinceMs != null && tsMs - _lowSinceMs! >= config.exitSustainMs) {
        exit = 'lowSpeed';
      } else if (_isWalking(act) &&
          actMs >= config.activityExitMs &&
          kmh != null &&
          kmh < config.minSpeedKmh) {
        exit = 'walking';
      } else if (act == 'still' &&
          actMs >= config.exitSustainMs &&
          kmh != null &&
          kmh < config.exitSpeedKmh) {
        exit = 'stillActivity';
      } else if (motionState == MotionState.still) {
        exit = 'motionStill';
      }
      if (exit != null) {
        _active = false;
        _fastSinceMs = null;
        _lowSinceMs = null;
        lastReason = exit;
      }
    }
    return before != active;
  }
}

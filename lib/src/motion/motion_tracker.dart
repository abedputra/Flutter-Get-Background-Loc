import 'dart:math' as math;

import '../models/location_config.dart';
import '../models/location_fix.dart';

enum _Gnss { unknown, still, moving }

/// Result of the stop-timeout state machine.
enum MotionState {
  /// No IMU / activity evidence yet.
  unknown,

  /// Motion evidence seen within the stop timeout.
  moving,

  /// No motion evidence for [MotionConfig.stopTimeoutMs].
  still;

  /// Parses a state name; unknown values give [MotionState.unknown].
  static MotionState parse(Object? v) =>
      MotionState.values.firstWhere((e) => e.name == v, orElse: () => MotionState.unknown);
}

/// Motion state machine fed by the per-fix IMU window and by OS activity
/// recognition events (Android Activity Transition API / iOS CMMotionActivity).
///
/// * IMU RMS <= `imuStillRms` starts a *still window*; RMS above `imuMotionRms`
///   (hysteresis) for `imuMotionMinFixes` consecutive fixes (or one fix >= `imuStrongMotionRms`)
///   is motion evidence and clears it. While the OS activity AND the GNSS Doppler speed both say
///   still, the relaxed hand-jitter thresholds apply (`handJitterEnabled`).
/// * Activity `still` (enter) starts a still window (unless the IMU just saw
///   motion); a moving activity (walking, running, vehicle, bicycle, ...) is
///   motion evidence and clears it.
/// * GNSS Doppler speed (with `speedAccuracy`, hysteresis, consecutive fixes) is a third input:
///   "moving" is motion evidence; "still" never makes the state `still` by itself (it is only
///   a vote of the fast anchor).
/// * [state] becomes [MotionState.still] after `stopTimeoutMs` of stillness
///   (the "stop timeout"), and goes back to [MotionState.moving] on the first
///   evidence.
class MotionTracker {
  /// Creates a MotionTracker.
  MotionTracker([MotionConfig config = const MotionConfig()]) : _c = config;

  MotionConfig _c;

  int? _stillSince;
  int? _lastMotionTs;
  int? _activityMovingUntil;
  int? _lastFixTs;
  int? _latestTs;
  bool _imuSeen = false;
  bool _activitySeen = false;
  String? _activity;

  // GNSS Doppler speed input (hysteresis + consecutive fixes).
  _Gnss _gnss = _Gnss.unknown;
  int _gnssStillCount = 0;
  int _gnssMovingCount = 0;
  int? _gnssMovingSince;

  // Consecutive fixes with IMU RMS above the (possibly relaxed) motion threshold.
  int _imuHighRun = 0;

  /// The motion configuration in use.
  MotionConfig get config => _c;

  /// Last OS activity (`still`, `walking`, `running`, `vehicle`, `bicycle`, `onFoot`, ...).
  String? get activity => _activity;

  /// Newest timestamp seen (fix or activity event), ms.
  int? get latestTs => _latestTs;

  /// An IMU still window is open (any duration).
  bool get imuStill => _stillSince != null;

  /// The OS reports `still` right now.
  bool get activityStill => _activity != null && _stillActivities.contains(_activity);

  /// GNSS Doppler speed has been below `gnssStillSpeedMps` (usable `speedAccuracy`) for
  /// `gnssSpeedMinFixes` consecutive fixes. One vote only: never makes the state `still`.
  bool get gnssStill => _gnss == _Gnss.still;

  /// GNSS Doppler speed has been at/above `gnssMovingSpeedMps` for `gnssSpeedMinFixes`
  /// consecutive fixes (until it drops below `gnssStillSpeedMps`).
  bool get gnssMoving => _gnss == _Gnss.moving;

  /// How long [gnssMoving] has held, ms (0 when not moving).
  int gnssMovingForMs(int ts) => _gnssMovingSince == null ? 0 : math.max(0, ts - _gnssMovingSince!);

  /// Fast-anchor agreement: the IMU still window is at least [ms] old AND GNSS speed
  /// says still AND (unless [requireActivity] is false) the OS activity is `still`.
  bool isStillAgreed(int ts, int ms, {bool requireActivity = true}) =>
      isStillFor(ts, ms) && gnssStill && (!requireActivity || activityStill);

  /// Replaces the configuration.
  void configure(MotionConfig c) => _c = c;

  /// Clears the state.
  void reset() {
    _stillSince = null;
    _lastMotionTs = null;
    _activityMovingUntil = null;
    _lastFixTs = null;
    _latestTs = null;
    _imuSeen = false;
    _activitySeen = false;
    _activity = null;
    _gnss = _Gnss.unknown;
    _gnssStillCount = 0;
    _gnssMovingCount = 0;
    _gnssMovingSince = null;
    _imuHighRun = 0;
    _displacementSeen = false;
  }

  static const _stillActivities = {'still', 'stationary'};

  /// true when [a] is an OS activity that means movement.
  static bool isMovingActivity(String a) => !_stillActivities.contains(a) && a != 'unknown';

  bool _activityMoving(int ts) => _activityMovingUntil != null && ts <= _activityMovingUntil!;

  void _touch(int ts) => _latestTs = math.max(_latestTs ?? ts, ts);

  /// Feed the IMU window carried by [fix] (idempotent per timestamp).
  void onFix(LocationFix fix) {
    final ts = fix.timestamp.millisecondsSinceEpoch;
    if (ts == _lastFixTs) return;
    _lastFixTs = ts;
    onImu(rms: fix.imuRms, samples: fix.imuSamples, ts: ts);
    onSpeed(fix.speed, fix.speedAccuracy, ts: ts);
  }

  /// GNSS Doppler speed [mps] with its 1-sigma [accuracy] (m/s). Without a usable
  /// accuracy the sample is ignored and the input falls back to "unknown".
  void onSpeed(double? mps, double? accuracy, {required int ts}) {
    _touch(ts);
    if (!_c.gnssSpeedEnabled) return;
    if (mps == null || mps < 0 || accuracy == null || accuracy > _c.gnssSpeedMaxAccuracyMps) {
      _gnss = _Gnss.unknown;
      _gnssStillCount = _gnssMovingCount = 0;
      _gnssMovingSince = null;
      return;
    }
    if (mps < _c.gnssStillSpeedMps) {
      _gnssStillCount++;
      _gnssMovingCount = 0;
      if (_gnssStillCount >= _c.gnssSpeedMinFixes && _gnss != _Gnss.still) {
        _gnss = _Gnss.still;
        _gnssMovingSince = null;
      }
    } else if (mps >= _c.gnssMovingSpeedMps) {
      _gnssMovingCount++;
      _gnssStillCount = 0;
      if (_gnssMovingCount >= _c.gnssSpeedMinFixes && _gnss != _Gnss.moving) {
        _gnss = _Gnss.moving;
        _gnssMovingSince = ts;
      }
    } else {
      // Dead band between the two thresholds: keep the state, restart the counters.
      _gnssStillCount = _gnssMovingCount = 0;
      if (_gnss == _Gnss.unknown) return;
    }
    if (_gnss == _Gnss.moving) {
      // Moving by Doppler is motion evidence, exactly like IMU motion.
      _lastMotionTs = ts;
      _stillSince = null;
    }
  }

  /// Position-based motion evidence (the filter saw fixes moving steadily away from a
  /// stationary anchor): clears the still window, exactly like IMU or Doppler motion.
  void onDisplacement({required int ts}) {
    _touch(ts);
    _lastMotionTs = ts;
    _stillSince = null;
    _displacementSeen = true;
  }

  bool _displacementSeen = false;

  /// True while the hand-jitter agreement holds: the OS says `still` AND the GNSS Doppler speed
  /// says still (see [MotionConfig.handJitterEnabled]).
  bool get handJitterAgreement => _c.handJitterEnabled && activityStill && gnssStill;

  /// Feeds one IMU window: RMS acceleration, sample count and timestamp (ms).
  void onImu({double? rms, int? samples, required int ts}) {
    _touch(ts);
    if (rms == null || (samples ?? 0) < _c.minImuSamples) return;
    _imuSeen = true;
    final jitter = handJitterAgreement;
    final motionRms = jitter ? math.max(_c.imuMotionRms, _c.imuJitterMotionRms) : _c.imuMotionRms;
    final stillRms = jitter ? math.max(_c.imuStillRms, _c.imuJitterStillRms) : _c.imuStillRms;
    final minFixes = jitter ? _c.imuJitterMinFixes : _c.imuMotionMinFixes;
    if (rms > motionRms) {
      _imuHighRun++;
      // A strong shake counts at once (not in agreement mode: that is what a hand does).
      if (_imuHighRun >= minFixes || (!jitter && rms >= _c.imuStrongMotionRms)) {
        _lastMotionTs = ts;
        _stillSince = null;
      }
      return;
    }
    _imuHighRun = 0;
    if (rms <= stillRms && _stillSince == null && !_activityMoving(ts) && !gnssMoving) {
      _stillSince = ts;
    }
  }

  /// OS activity event. [entering] false = the transition *exit* of [type].
  void onActivity(String type, {bool entering = true, required int ts}) {
    _touch(ts);
    _activitySeen = true;
    final t = type.toLowerCase();
    if (entering) {
      _activity = t;
      if (isMovingActivity(t)) {
        _activityMovingUntil = ts + _c.stopTimeoutMs;
        _lastMotionTs = ts;
        _stillSince = null;
      } else if (_stillActivities.contains(t)) {
        _activityMovingUntil = null;
        final recentImuMotion = _lastMotionTs != null && ts - _lastMotionTs! < 5000;
        if (!recentImuMotion) _stillSince ??= ts;
      }
    } else {
      if (_activity == t) _activity = null;
      if (_stillActivities.contains(t)) {
        // Leaving STILL = starting to move.
        _lastMotionTs = ts;
        _stillSince = null;
      }
    }
  }

  /// Milliseconds the device has been still at [ts] (0 when moving).
  int stillForMs(int ts) => _stillSince == null ? 0 : math.max(0, ts - _stillSince!);

  /// true when the device has been still for at least [ms] at [ts].
  bool isStillFor(int ts, int ms) => _stillSince != null && ts - _stillSince! >= ms;

  /// Motion evidence (IMU above the motion threshold or a moving activity)
  /// within the last [withinMs].
  bool hasRecentMotion(int ts, {int withinMs = 15000}) =>
      (_lastMotionTs != null && ts - _lastMotionTs! <= withinMs) || _activityMoving(ts);

  /// The current motion state at [ts] (default: now).
  MotionState state([int? ts]) {
    final now = ts ?? _latestTs;
    if (now == null || (!_imuSeen && !_activitySeen && !_displacementSeen)) {
      return MotionState.unknown;
    }
    if (isStillFor(now, _c.stopTimeoutMs)) return MotionState.still;
    return MotionState.moving;
  }
}

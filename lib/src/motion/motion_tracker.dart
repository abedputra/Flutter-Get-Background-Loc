import 'dart:math' as math;

import '../models/location_config.dart';
import '../models/location_fix.dart';

/// Next Android still-probe interval (ms). When backoff is inactive, this is
/// [MotionConfig.stillProbeIntervalMs] (possibly 0 = off). When active, the
/// interval doubles from [currentMs] up to [MotionConfig.stillProbeMaxIntervalMs].
int nextStillProbeIntervalMs({
  required MotionConfig config,
  required bool backoffActive,
  int currentMs = 0,
}) {
  final base = config.stillProbeIntervalMs;
  if (base <= 0) return 0;
  if (!config.stillProbeBackoffEnabled || !backoffActive) return base;
  final start = currentMs > 0 ? currentMs : base;
  final doubled = start * 2;
  final cap = config.stillProbeMaxIntervalMs < base ? base : config.stillProbeMaxIntervalMs;
  if (doubled < base) return base;
  return doubled > cap ? cap : doubled;
}

enum _Gnss { unknown, still, moving }

/// Why a motion-evidence sample tried to clear the still window.
enum _WakeSource { imu, doppler, activity, displacement, geofence }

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
/// recognition events (Android Activity Transition *and* activity updates /
/// iOS CMMotionActivity).
///
/// * IMU RMS <= `imuStillRms` starts a *still window*; RMS above `imuMotionRms`
///   (hysteresis) for `imuMotionMinFixes` consecutive fixes (or one fix >= `imuStrongMotionRms`)
///   is motion evidence and clears it. While the OS activity AND the GNSS Doppler speed both say
///   still, the relaxed hand-jitter thresholds apply (`handJitterEnabled`).
/// * Activity `still` (enter) starts a still window (unless the IMU just saw
///   motion); a moving activity (walking, running, vehicle, bicycle, ...) is
///   motion evidence. While already [MotionState.still], that activity must be
///   sustained for [MotionConfig.motionTriggerDelayMs] and is cancelled if the
///   activity returns to still before the delay.
/// * GNSS Doppler speed (with `speedAccuracy`, hysteresis, consecutive fixes) is a third input:
///   "moving" is motion evidence; "still" never makes the state `still` by itself (it is only
///   a vote of the fast anchor).
/// * GNSS *displacement* (a trail of fixes moving away from the anchor) can reset the
///   stop-timeout window so a drive that started before still does not freeze, but it
///   cannot leave [MotionState.still] once that state is entered
///   ([MotionConfig.stationaryLockEnabled]).
/// * [state] becomes [MotionState.still] after `stopTimeoutMs` of stillness
///   (the "stop timeout"), and goes back to [MotionState.moving] on corroborated
///   evidence only (activity / IMU / Doppler, or the large-radius geofence fallback
///   when activity recognition is unavailable).
class MotionTracker {
  /// Creates a MotionTracker.
  MotionTracker([MotionConfig config = const MotionConfig()]) : _c = config;

  MotionConfig _c;

  int? _stillSince;
  int? _lastMotionTs;
  int? _activityMovingUntil;
  int? _lastFixTs;
  int? _latestTs;
  int? _trackingSince;
  bool _imuSeen = false;
  bool _activitySeen = false;
  String? _activity;
  int? _activityConfidence;

  // Delayed moving-activity wake (only applied while already still).
  int? _pendingMovingSince;
  String? _pendingMovingActivity;

  // Activity-recognition health, filled from native status events and onActivity.
  bool _activityPermitted = true;
  bool _activityRegistered = false;
  bool _activityFailed = false;
  int? _activityRegisteredAt;
  int? _lastActivityEventTs;

  // GNSS Doppler speed input (hysteresis + consecutive fixes).
  _Gnss _gnss = _Gnss.unknown;
  int _gnssStillCount = 0;
  int _gnssMovingCount = 0;
  int? _gnssMovingSince;

  // Consecutive fixes with IMU RMS above the (possibly relaxed) motion threshold.
  int _imuHighRun = 0;

  bool _displacementSeen = false;

  // Start-in-still / startup hold.
  bool _startupStill = false;
  int _startupStillImuCount = 0;
  int? _startupEvidenceSince;
  bool _startupHoldArmed = false;
  bool _startupHoldReleased = false;
  // Trip motion seen this session (ends start-in-still when startupStillStartOnly).
  bool _tripMotionSeen = false;
  double? _lastImuRms;
  bool _geofenceWakePending = false;

  // GNSS (re-)acquisition tracking for the Doppler wake guard.
  int? _lastSpeedSampleTs;
  int? _lastMovingDopplerTs;
  int? _acquireTs;
  // Last vehicle evidence (MotionConfig.stillProbeAfterVehicleWindowMs).
  int? _lastVehicleTs;
  // MotionConfig.speedEvidenceQualityGate: previous qualifying speed sample, IMU of this fix.
  int? _speedEvPrevTs;
  double? _speedEvPrevMps;
  int? _lastImuTs;
  int? _gnssStartTs; // first fix after >= speedEvidenceWarmUpAfterGapMs of silence

  // Wakes out of the stationary lock (still -> moving).
  int _wakeCount = 0;
  String? _lastWakeSource;
  int? _lastWakeTs;

  /// Number of corroborated wakes out of the stationary lock since [reset].
  /// The filter engine compares it between fixes to arm the lock-release gate
  /// on the first fix after any wake.
  int get wakeCount => _wakeCount;

  /// Source of the last wake out of the stationary lock: `imu`, `doppler`,
  /// `activity`, `displacement` or `geofence` (null before the first wake).
  String? get lastWakeSource => _lastWakeSource;

  /// When the last wake out of the stationary lock happened (ms), if any.
  int? get lastWakeTs => _lastWakeTs;

  /// The wake source while the device is moving after a wake out of the lock;
  /// null while still / locked or before the first wake.
  String? currentWakeSource([int? ts]) {
    if (_lastWakeSource == null) return null;
    final s = state(ts);
    return s == MotionState.moving ? _lastWakeSource : null;
  }

  /// The motion configuration in use.
  MotionConfig get config => _c;

  /// Last OS activity (`still`, `walking`, `running`, `vehicle`, `bicycle`, `onFoot`, ...).
  String? get activity => _activity;

  /// Last activity-recognition confidence (0-100), when the platform reports it.
  int? get activityConfidence => _activityConfidence;

  /// Moving activity waiting for [MotionConfig.motionTriggerDelayMs], if any.
  String? get pendingMovingActivity => _pendingMovingActivity;

  /// Whether native activity recognition last reported a successful registration.
  bool get activityRegistered => _activityRegistered;

  /// Newest timestamp seen (fix or activity event), ms.
  int? get latestTs => _latestTs;

  /// Timestamp of the last single usable GNSS speed sample at or above
  /// max([MotionConfig.gnssMovingSpeedMps], [MotionConfig.highAccuracyBoostMinSpeedMps]).
  /// Used only to raise the location priority; the motion state still needs
  /// [MotionConfig.gnssSpeedMinFixes] consecutive samples.
  int? get lastMovingDopplerTs => _lastMovingDopplerTs;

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

  /// A moving OS activity is currently counting as motion evidence at [ts].
  bool activityMovingAt(int ts) => _activityMoving(ts);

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
    _trackingSince = null;
    _imuSeen = false;
    _activitySeen = false;
    _activity = null;
    _activityConfidence = null;
    _pendingMovingSince = null;
    _pendingMovingActivity = null;
    _activityPermitted = true;
    _activityRegistered = false;
    _activityFailed = false;
    _activityRegisteredAt = null;
    _lastActivityEventTs = null;
    _gnss = _Gnss.unknown;
    _gnssStillCount = 0;
    _gnssMovingCount = 0;
    _gnssMovingSince = null;
    _imuHighRun = 0;
    _displacementSeen = false;
    _startupStill = false;
    _startupStillImuCount = 0;
    _startupEvidenceSince = null;
    _startupHoldArmed = false;
    _startupHoldReleased = false;
    _tripMotionSeen = false;
    _lastImuRms = null;
    _geofenceWakePending = false;
    _lastSpeedSampleTs = null;
    _lastMovingDopplerTs = null;
    _acquireTs = null;
    _lastVehicleTs = null;
    _speedEvPrevTs = null;
    _speedEvPrevMps = null;
    _lastImuTs = null;
    _gnssStartTs = null;
    _wakeCount = 0;
    _lastWakeSource = null;
    _lastWakeTs = null;
  }

  static const _stillActivities = {'still', 'stationary'};

  /// true when [a] is an OS activity that means movement.
  static bool isMovingActivity(String a) => !_stillActivities.contains(a) && a != 'unknown';

  /// Vehicle activities across platforms: Android [DetectedActivity.IN_VEHICLE],
  /// iOS [CMMotionActivity.automotive], both reported as `vehicle`; `in_vehicle` and
  /// `automotive` are accepted defensively in case a platform sends the raw name.
  static const _vehicleActivities = {'vehicle', 'in_vehicle', 'automotive'};

  /// true when [a] (any case) is a vehicle activity.
  static bool isVehicleActivity(String a) => _vehicleActivities.contains(a.toLowerCase());

  static const _pedestrianActivities = {
    'walking',
    'onfoot',
    'on_foot',
    'running',
    'on_bicycle',
    'bicycle',
    'cycling',
  };

  /// true when [a] (any case) is a pedestrian or bicycle gait (Doppler is often
  /// near zero while walking, so the odometer must not treat it as a stop).
  static bool isPedestrianActivity(String a) => _pedestrianActivities.contains(a.toLowerCase());

  bool _activityMoving(int ts) => _activityMovingUntil != null && ts <= _activityMovingUntil!;

  void _touch(int ts) => _latestTs = math.max(_latestTs ?? ts, ts);

  /// Feed the IMU window carried by [fix] (idempotent per timestamp).
  void onFix(LocationFix fix) {
    final ts = fix.timestamp.millisecondsSinceEpoch;
    if (ts == _lastFixTs) return;
    _lastFixTs = ts;
    _trackingSince ??= ts;
    onImu(rms: fix.imuRms, samples: fix.imuSamples, ts: ts);
    onSpeed(
      fix.speed,
      fix.speedAccuracy,
      ts: ts,
      horizontalAccuracy: fix.accuracy,
      satellites: fix.usedInFix,
    );
  }

  /// Native activity-recognition health (permission, registration, failures).
  void onActivityStatus({bool? permitted, bool? registered, bool? failed, int? ts}) {
    final now = ts ?? _latestTs ?? DateTime.now().millisecondsSinceEpoch;
    _touch(now);
    if (permitted != null) _activityPermitted = permitted;
    if (registered != null) {
      _activityRegistered = registered;
      if (registered) _activityRegisteredAt ??= now;
    }
    if (failed != null) _activityFailed = failed;
  }

  /// Activity recognition is disabled, denied, or has failed to register.
  bool get activityUnavailable =>
      !_c.enableActivityRecognition ||
      !_activityPermitted ||
      _activityFailed ||
      (_activityRegisteredAt != null && !_activityRegistered);

  /// True when activity recognition should be treated as dead at [ts]: unavailable,
  /// or no event arrived within the startup grace / watchdog window.
  bool activityDeadAt(int ts) {
    if (activityUnavailable) return true;
    if (!_activitySeen) {
      final start = _activityRegisteredAt ?? _trackingSince;
      if (start == null) return false;
      return ts - start >= _c.activityStartupGraceMs;
    }
    final last = _lastActivityEventTs;
    if (last == null) return false;
    final silentFor = ts - last;
    if (silentFor < _c.activityWatchdogMs) return false;
    final keepStill =
        _c.activitySilenceDoesNotArmGeofence &&
        activityStill &&
        (_activityConfidence ?? 0) >= _c.activityKeepaliveMinConfidence;
    if (!keepStill) return true;
    final cycles = silentFor ~/ _c.activityWatchdogMs;
    return cycles >= _c.activityDeadAfterSilentCycles;
  }

  /// The large-radius fallback may leave still at [ts].
  bool geofenceFallbackAllowed(int ts) =>
      _c.stationaryLockEnabled &&
      _c.stationaryGeofenceFallbackEnabled &&
      state(ts) == MotionState.still &&
      activityDeadAt(ts);

  /// GNSS Doppler / IMU / delayed activity has already left still, or would.
  bool get isStationaryLocked {
    final now = _latestTs;
    if (now == null || !_c.stationaryLockEnabled) return false;
    if (_startupStill) return true;
    return isStillFor(now, _c.stopTimeoutMs + 1);
  }

  /// Start-in-still has already confirmed [MotionState.still] before [MotionConfig.stopTimeoutMs].
  bool get startupStillActive => _startupStill;

  /// Trip motion (anything but IMU alone, or a wake out of the lock) has been
  /// seen since [reset]; with [MotionConfig.startupStillStartOnly] this ends start-in-still.
  bool get tripMotionSeen => _tripMotionSeen;

  /// Last IMU RMS (m/s²) that passed the sample-count gate, if any.
  double? get lastImuRms => _lastImuRms;

  /// Take (and clear) a geofence-wake flag set by [onGeofenceExit]. The filter
  /// uses this so the lock-release gate does not re-hold a geofence-confirmed fix.
  bool takeGeofenceWake() {
    if (!_geofenceWakePending) return false;
    _geofenceWakePending = false;
    return true;
  }

  /// Still-probe backoff is allowed: locked, OS activity is confidently still,
  /// and the last IMU window (if any) is still. Not used when AR is silent or dead.
  bool probeBackoffAgreed(int ts) {
    if (!_c.stillProbeBackoffEnabled) return false;
    if (afterVehicleProbeCap(ts)) return false;
    if (!isStationaryLocked) return false;
    if (activityDeadAt(ts) || activityUnavailable) return false;
    if (!activityStill || (_activityConfidence ?? 0) < _c.activityKeepaliveMinConfidence) {
      return false;
    }
    if (_lastImuRms != null && _lastImuRms! > _c.imuStillRms) return false;
    return true;
  }

  /// Last vehicle evidence (usable GNSS speed of at least
  /// [MotionConfig.stillProbeVehicleSpeedMps] or a vehicle activity), if any.
  int? get lastVehicleTs => _lastVehicleTs;

  /// Inside [MotionConfig.stillProbeAfterVehicleWindowMs] after the last
  /// vehicle evidence: the still-probe back-off is suspended.
  bool afterVehicleProbeCap(int ts) {
    final w = _c.stillProbeAfterVehicleWindowMs;
    final last = _lastVehicleTs;
    return w > 0 && last != null && ts >= last && ts - last <= w;
  }

  /// Still-probe interval (ms) to request inside the after-vehicle window, or
  /// null outside it (or when probes are off).
  int? afterVehicleProbeIntervalMs(int ts) {
    if (!afterVehicleProbeCap(ts)) return null;
    final base = _c.stillProbeIntervalMs;
    if (base <= 0) return null;
    final cap = _c.stillProbeAfterVehicleIntervalMs;
    if (cap <= 0) return null;
    final v = math.min(base, cap);
    return v < 10000 ? 10000 : v;
  }

  /// Startup publish hold: armed once IMU or activity has reported still, and
  /// released when still is confirmed, motion is corroborated, or the timeout elapses.
  bool shouldStartupHold(int ts) {
    if (!_c.startupHoldEnabled || _startupHoldReleased) return false;
    if (_startupStill || isStillFor(ts, _c.stopTimeoutMs)) return false;
    if (_activityMoving(ts) || gnssMoving || hasRecentMotion(ts)) {
      _startupHoldReleased = true;
      return false;
    }
    if (!_startupHoldArmed) return false;
    final start = _startupEvidenceSince ?? _trackingSince;
    if (start != null && ts - start >= _c.startupHoldTimeoutMs) {
      _startupHoldReleased = true;
      return false;
    }
    return true;
  }

  /// Confirm a geofence-style exit (the filter has already checked radius, implied
  /// speed and consecutive fixes).
  void onGeofenceExit({required int ts}) {
    _geofenceWakePending = true;
    _noteMotion(ts, _WakeSource.geofence);
  }

  /// Wake out of the stationary lock from a far, usable Doppler fix. The filter
  /// has already checked displacement (typically tens of metres, above indoor
  /// still-probe wander). Skips the IMU corroboration required for a plain
  /// Doppler wake, but still honours [MotionConfig.stationaryWakeOnDoppler].
  void onFarDopplerWake({required int ts}) {
    _noteMotion(ts, _WakeSource.doppler, skipDopplerImuCorroboration: true);
  }

  /// GNSS Doppler speed [mps] with its 1-sigma [accuracy] (m/s). Without a usable
  /// accuracy the sample is ignored and the input falls back to "unknown".
  /// [horizontalAccuracy] (m) and [satellites] (used in fix) feed
  /// [MotionConfig.speedEvidenceQualityGate]; unknown values are not checked.
  void onSpeed(
    double? mps,
    double? accuracy, {
    required int ts,
    double? horizontalAccuracy,
    int? satellites,
  }) {
    _touch(ts);
    final last = _lastSpeedSampleTs;
    if (last == null || ts - last > _c.dopplerAcquireGapMs) _acquireTs = ts;
    if (last == null || ts - last >= _c.speedEvidenceWarmUpAfterGapMs) _gnssStartTs = ts;
    _lastSpeedSampleTs = ts;
    if (!_c.gnssSpeedEnabled) return;
    // Any single usable moving-Doppler sample (also during a re-acquisition):
    // raises the location priority (MotionConfig.highAccuracyOnMovingDoppler),
    // never the motion state.
    // Both need a sample that passes MotionConfig.speedEvidenceQualityGate (0.13.6).
    final evidence = _speedEvidence(mps, accuracy, ts, horizontalAccuracy, satellites);
    if (evidence && mps! >= math.max(_c.gnssMovingSpeedMps, _c.highAccuracyBoostMinSpeedMps)) {
      _lastMovingDopplerTs = ts;
    }
    if (evidence && _c.stillProbeVehicleSpeedMps > 0 && mps! >= _c.stillProbeVehicleSpeedMps) {
      _lastVehicleTs = ts;
    }
    if (_c.dopplerWakeIgnoreAfterAcquireMs > 0 &&
        _acquireTs != null &&
        ts - _acquireTs! < _c.dopplerWakeIgnoreAfterAcquireMs &&
        isStationaryLocked) {
      // Re-acquisition transient while locked (e.g. still-probe start): ignore.
      return;
    }
    // A still vote needs the stricter still accuracy cap; motion uses the looser one.
    if (mps == null ||
        !(mps < _c.gnssStillSpeedMps
            ? _c.isUsableDopplerStillSpeed(mps, accuracy)
            : _c.isUsableDopplerSpeed(mps, accuracy))) {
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
      _noteMotion(ts, _WakeSource.doppler);
    }
  }

  /// Whether a moving GNSS speed sample counts as evidence for the
  /// high-accuracy boost and the after-vehicle window
  /// ([MotionConfig.speedEvidenceQualityGate]): good position accuracy and
  /// satellites, and either the IMU is not quiet or (outside the GNSS warm-up)
  /// the previous moving sample agrees. Must run after [_gnssStartTs] is
  /// updated for this sample.
  bool _speedEvidence(double? mps, double? accuracy, int ts, double? hAcc, int? sats) {
    final c = _c;
    final candidate =
        mps != null && mps >= c.gnssMovingSpeedMps && c.isUsableDopplerSpeed(mps, accuracy);
    if (!candidate) {
      // A still / unusable reading ends the run of consecutive moving samples.
      if (mps != null) _speedEvPrevTs = _speedEvPrevMps = null;
      return false;
    }
    if (!c.speedEvidenceQualityGate) return true;
    final quality =
        (c.speedEvidenceMaxAccuracyMeters <= 0 ||
            hAcc == null ||
            hAcc <= c.speedEvidenceMaxAccuracyMeters) &&
        (c.speedEvidenceMinSatellites <= 0 || sats == null || sats >= c.speedEvidenceMinSatellites);
    if (!quality) {
      _speedEvPrevTs = _speedEvPrevMps = null;
      return false;
    }
    final imu = _lastImuTs == ts && (_lastImuRms ?? 0) >= c.speedEvidenceImuMinRms;
    final warmUp =
        c.speedEvidenceWarmUpMs > 0 &&
        _gnssStartTs != null &&
        ts - _gnssStartTs! < c.speedEvidenceWarmUpMs;
    if (warmUp && !imu) {
      // Just after a GNSS start with a quiet phone: neither counts nor seeds agreement.
      _speedEvPrevTs = _speedEvPrevMps = null;
      return false;
    }
    final prevTs = _speedEvPrevTs, prev = _speedEvPrevMps;
    final agrees =
        prevTs != null &&
        prev != null &&
        ts > prevTs &&
        ts - prevTs <= c.speedEvidenceAgreeWindowMs &&
        (mps - prev).abs() <=
            math.max(c.speedEvidenceAgreeMps, c.speedEvidenceAgreeRatio * math.max(mps, prev));
    _speedEvPrevTs = ts;
    _speedEvPrevMps = mps;
    return imu || agrees;
  }

  /// Position-based motion evidence (the filter saw fixes moving steadily away from a
  /// stationary anchor): resets the stop-timeout window so a drive that began before
  /// still does not freeze. Once the state is already [MotionState.still], GNSS
  /// displacement is ignored (stationary lock).
  void onDisplacement({required int ts}) => _noteMotion(ts, _WakeSource.displacement);

  /// True while the hand-jitter agreement holds: the OS says `still` AND the GNSS Doppler speed
  /// says still (see [MotionConfig.handJitterEnabled]).
  bool get handJitterAgreement => _c.handJitterEnabled && activityStill && gnssStill;

  /// Feeds one IMU window: RMS acceleration, sample count and timestamp (ms).
  void onImu({double? rms, int? samples, required int ts}) {
    _touch(ts);
    if (rms == null || (samples ?? 0) < _c.minImuSamples) return;
    _imuSeen = true;
    _lastImuRms = rms;
    _lastImuTs = ts;
    final jitter = handJitterAgreement;
    final motionRms = jitter ? math.max(_c.imuMotionRms, _c.imuJitterMotionRms) : _c.imuMotionRms;
    final stillRms = jitter ? math.max(_c.imuStillRms, _c.imuJitterStillRms) : _c.imuStillRms;
    final minFixes = jitter ? _c.imuJitterMinFixes : _c.imuMotionMinFixes;
    if (rms > motionRms) {
      _imuHighRun++;
      _startupStillImuCount = 0;
      _startupEvidenceSince = null;
      // A strong shake counts at once (not in agreement mode: that is what a hand does).
      if (_imuHighRun >= minFixes || (!jitter && rms >= _c.imuStrongMotionRms)) {
        _noteMotion(ts, _WakeSource.imu);
      }
      return;
    }
    _imuHighRun = 0;
    if (rms <= stillRms) {
      _startupStillImuCount++;
      _startupEvidenceSince ??= ts;
      if (!_startupHoldReleased) _startupHoldArmed = true;
      _maybeStartupStill(ts);
      if (_stillSince == null && !_activityMoving(ts) && !gnssMoving) {
        _stillSince = ts;
      }
    } else {
      _startupStillImuCount = 0;
    }
  }

  /// OS activity event. [entering] false = the transition *exit* of [type].
  /// [confidence] is 0-100 when the platform reports it (activity updates).
  void onActivity(String type, {bool entering = true, required int ts, int? confidence}) {
    _touch(ts);
    _activitySeen = true;
    _lastActivityEventTs = ts;
    _activityFailed = false;
    if (confidence != null) _activityConfidence = confidence;
    final t = type.toLowerCase();
    if (entering) {
      _activity = t;
      if (isVehicleActivity(t)) _lastVehicleTs = ts;
      if (isMovingActivity(t)) {
        _maybeAcceptMovingActivity(t, ts);
      } else if (_stillActivities.contains(t)) {
        // A return to still cancels a pending delayed wake.
        _pendingMovingSince = null;
        _pendingMovingActivity = null;
        _activityMovingUntil = null;
        final recentImuMotion = _lastMotionTs != null && ts - _lastMotionTs! < 5000;
        if (!recentImuMotion) _stillSince ??= ts;
        if ((_activityConfidence ?? 0) >= _c.startupStillMinConfidence) {
          if (!_startupHoldReleased) _startupHoldArmed = true;
          _startupEvidenceSince ??= ts;
          _maybeStartupStill(ts);
        }
      }
    } else {
      if (_activity == t) _activity = null;
      if (_stillActivities.contains(t)) {
        // Leaving STILL = starting to move. Same delay rule as a moving activity.
        _maybeAcceptMovingActivity('unknown', ts);
      }
    }
  }

  void _maybeAcceptMovingActivity(String type, int ts) {
    final alreadyStill = _c.stationaryLockEnabled && state(ts) == MotionState.still;
    final delay = _c.motionTriggerDelayMs;
    if (alreadyStill && delay > 0) {
      _pendingMovingSince ??= ts;
      _pendingMovingActivity = type;
      _confirmDelayedActivity(ts);
      return;
    }
    _pendingMovingSince = null;
    _pendingMovingActivity = null;
    _activityMovingUntil = ts + _c.stopTimeoutMs;
    _noteMotion(ts, _WakeSource.activity);
  }

  void _confirmDelayedActivity(int ts) {
    final start = _pendingMovingSince;
    if (start == null) return;
    if (ts - start < _c.motionTriggerDelayMs) return;
    _pendingMovingSince = null;
    _pendingMovingActivity = null;
    _activityMovingUntil = ts + _c.stopTimeoutMs;
    _noteMotion(ts, _WakeSource.activity);
  }

  /// Apply a motion event, honouring the stationary lock and per-source wake flags.
  void _noteMotion(int ts, _WakeSource source, {bool skipDopplerImuCorroboration = false}) {
    _touch(ts);
    // GNSS displacement (and the other sources below) may reset the still
    // window on the same tick the stop timeout is reached, so a sparse drive
    // fix is not frozen the instant the timeout elapses. The lock applies only
    // once the device has already been still for longer than the timeout.
    final wasLocked =
        _c.stationaryLockEnabled && (_startupStill || isStillFor(ts, _c.stopTimeoutMs + 1));
    if (wasLocked &&
        source == _WakeSource.doppler &&
        _c.stationaryDopplerWakeRequiresImu &&
        !skipDopplerImuCorroboration &&
        !_dopplerWakeCorroborated(ts)) {
      return;
    }
    if (_c.stationaryLockEnabled && isStillFor(ts, _c.stopTimeoutMs + 1)) {
      switch (source) {
        case _WakeSource.displacement:
          return;
        case _WakeSource.imu:
          if (!_c.stationaryWakeOnImu) return;
        case _WakeSource.doppler:
          if (!_c.stationaryWakeOnDoppler) return;
        case _WakeSource.activity:
          if (!_c.stationaryWakeOnActivity) return;
        case _WakeSource.geofence:
          if (!_c.stationaryGeofenceFallbackEnabled) return;
      }
    }
    _lastMotionTs = ts;
    _stillSince = null;
    _startupStill = false;
    _startupStillImuCount = 0;
    _startupEvidenceSince = null;
    _startupHoldReleased = true;
    if (wasLocked || source != _WakeSource.imu) _tripMotionSeen = true;
    if (source == _WakeSource.displacement) _displacementSeen = true;
    if (source == _WakeSource.geofence) _displacementSeen = true;
    if (wasLocked) {
      _wakeCount++;
      _lastWakeSource = source.name;
      _lastWakeTs = ts;
    }
  }

  /// A Doppler wake out of the lock is corroborated by strong IMU motion, a
  /// moving (or pending moving) activity, or sustained Doppler motion.
  bool _dopplerWakeCorroborated(int ts) {
    if ((_lastImuRms ?? 0) >= _c.dopplerWakeImuMinRms) return true;
    if (_activityMoving(ts) || _pendingMovingActivity != null) return true;
    return _c.dopplerWakeSustainedMs > 0 && gnssMovingForMs(ts) >= _c.dopplerWakeSustainedMs;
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
    _confirmDelayedActivity(now);
    if (_startupStill) return MotionState.still;
    if (isStillFor(now, _c.stopTimeoutMs)) return MotionState.still;
    return MotionState.moving;
  }

  void _maybeStartupStill(int ts) {
    if (!_c.startupStillEnabled || _startupStill) return;
    if (_c.startupStillStartOnly && _tripMotionSeen) return;
    if (_activityMoving(ts) || gnssMoving) return;
    if (!activityStill || (_activityConfidence ?? 0) < _c.startupStillMinConfidence) return;
    if (_startupStillImuCount < _c.startupStillMinImuWindows) return;
    if (_c.startupStillConfirmMs > 0) {
      final start = _startupEvidenceSince;
      if (start == null || ts - start < _c.startupStillConfirmMs) return;
    }
    _startupStill = true;
    _stillSince ??= ts;
  }
}

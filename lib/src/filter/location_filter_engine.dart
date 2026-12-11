import 'dart:math' as math;

import '../geo.dart';
import '../models/indoor_state.dart';
import '../models/location_config.dart';
import '../models/location_fix.dart';
import '../motion/motion_tracker.dart';
import 'adaptive_ekf.dart';

/// Why a fix was accepted or dropped.
enum FilterDecision {
  /// The fix passed gating and was filtered.
  accepted,

  /// The filter is disabled: the raw fix was passed through unchanged.
  passthrough,

  /// The filter is still warming up; the fix is not emitted yet.
  warmingUp,

  /// The fix was rejected as a likely mock location (when `MockConfig` rejects them).
  rejectedMock,

  /// HDOP known (>= minSatellitesForHdop satellites) and above maxHdop.
  rejectedHdop,

  /// HDOP known and horizontal accuracy above accuracyThresholdMeters.
  rejectedAccuracy,

  /// Null-safe fallback: HDOP null or satellites < 4 and accuracy above
  /// fallbackAccuracyMeters.
  rejectedAccuracyNoHdop,

  /// Vertical accuracy is above the allowed limit.
  rejectedVerticalAccuracy,

  /// Reported or implied speed above maxSpeedKmh.
  rejectedSpeedJump,

  /// The fix was classed as an accuracy spike.
  rejectedSpike,

  /// EKF Mahalanobis gate (multipath jump).
  rejectedJump,

  /// Older than the last processed fix (batched / out-of-order delivery).
  rejectedStale,

  /// The motion state is still and the stationary lock is on: the last published
  /// point is re-emitted and this raw fix does not move the output.
  pinned,

  /// After a wake, the first new fix was not near the pin and had no consistent
  /// walking-or-faster trail / Doppler yet, so the pin is still published.
  pinnedRelease,

  /// Startup publish hold: a wandering trail is not published until still is
  /// confirmed, motion is corroborated, or the hold timeout elapses.
  startupHold,

  /// A provisional first location published at Start because the only available
  /// fix was too coarse for the normal quality gate. Not added to the odometer.
  initialCoarse,

  /// The provisional initial pin was replaced by a better fix. The hop is not
  /// added to the odometer and does not count as motion.
  initialRefine,

  /// Lock relocation ([FilterConfig.lockRelocateEnabled]): consecutive accurate
  /// fixes that agree with each other far from the pin moved the pinned point
  /// onto their cluster. The output is the new pin; the motion state is kept.
  relocated,

  /// Post-gap confirmation ([FilterConfig.postGapConfirmEnabled]): a fix far
  /// from the stop position after a long gap waits for agreeing fixes; the stop
  /// position is re-emitted as the held point.
  postGapHold,
}

/// Outcome of processing one raw fix: the decision, the raw fix and, when emitted, the filtered output.
class FilterResult {
  /// Creates a FilterResult.
  const FilterResult(this.decision, this.raw, [this.output, this.ekf, this.held, this.detail])
    : _accelStd = null,
      _nis = null;

  FilterResult._fromMap(
    this.decision,
    this.raw,
    this.output,
    this._accelStd,
    this._nis,
    this.held,
    this.detail,
  ) : ekf = null;

  /// Builds a FilterResult from a map; missing keys keep their defaults.
  factory FilterResult.fromMap(Map<dynamic, dynamic> m) => FilterResult._fromMap(
    FilterDecision.values.firstWhere(
      (d) => d.name == m['decision'],
      orElse: () => FilterDecision.passthrough,
    ),
    LocationFix.fromMap(m['raw'] as Map),
    m['output'] is Map ? LocationFix.fromMap(m['output'] as Map) : null,
    (m['ekfAccelStd'] as num?)?.toDouble(),
    (m['ekfNis'] as num?)?.toDouble(),
    m['held'] is Map ? LocationFix.fromMap(m['held'] as Map) : null,
    m['detail'] as String?,
  );

  final double? _accelStd;
  final double? _nis;

  /// Adaptive process noise (m/s²) of the EKF step (also across isolates).
  double? get ekfAccelStd => ekf?.accelStd ?? _accelStd;

  /// Normalized innovation squared of the EKF step.
  double? get ekfNis => ekf?.nis ?? _nis;

  /// What the filter decided for this fix.
  final FilterDecision decision;

  /// Raw fix enriched with the mock heuristics.
  final LocationFix raw;

  /// Cleaned fix, null when dropped.
  final LocationFix? output;

  /// EKF diagnostics of this step (null when the EKF did not run).
  final EkfStep? ekf;

  /// Last good filtered fix re-emitted with `quality == held` when this raw fix
  /// was rejected (null when nothing to hold, hold disabled or too old).
  final LocationFix? held;

  /// Human readable reason of a rejection, e.g. `hAcc 32.0 m > 15.0 m`.
  final String? detail;

  /// Distance (m) from the stationary anchor to the raw fix, when anchored.
  double? get distanceToAnchor => (output ?? held ?? raw).distanceToAnchor;

  /// Whether the filter considers the device to be leaving the anchor.
  bool get leavingAnchor => (output ?? held ?? raw).leavingAnchor;

  /// Cumulative published distance (m) after this fix.
  double? get odometer => (output ?? held ?? raw).odometer;

  /// A fresh filtered fix was produced (good / degraded / coarse).
  bool get accepted => output != null;

  /// A rejected raw fix (a real rejection, not warm-up / passthrough).
  bool get rejected =>
      output == null &&
      decision != FilterDecision.warmingUp &&
      decision != FilterDecision.pinned &&
      decision != FilterDecision.pinnedRelease &&
      decision != FilterDecision.startupHold &&
      decision != FilterDecision.postGapHold;

  /// What should be published: the fresh fix, otherwise the held one.
  LocationFix? get emitted => output ?? held;

  /// Serializes this FilterResult to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {
    'decision': decision.name,
    'raw': raw.toMap(),
    'output': output?.toMap(),
    'held': held?.toMap(),
    if (detail != null) 'detail': detail,
    if (distanceToAnchor != null) 'distanceToAnchor': distanceToAnchor,
    'leavingAnchor': leavingAnchor,
    if (odometer != null) 'odometer': odometer,
    if (raw.activity != null) 'activity': raw.activity,
    if (raw.activityConfidence != null) 'activityConfidence': raw.activityConfidence,
    if (raw.imuRms != null) 'imuRms': raw.imuRms,
    if ((output ?? held ?? raw).wakeSource != null)
      'wakeSource': (output ?? held ?? raw).wakeSource,
    if (ekf != null) 'ekfAccelStd': ekf!.accelStd,
    if (ekf != null) 'ekfNis': ekf!.nis,
  };

  @override
  String toString() => 'FilterResult(${decision.name}, ${output ?? held ?? raw})';
}

/// Cleaning pipeline (pure Dart, runs in the background isolate):
///
/// 1. Mock rejection (optional).
/// 2. **Null-safe quality gate** – HDOP + hAccuracy when the geometry is known
///    (HDOP != null and >= 4 satellites), otherwise accuracy-only fallback.
///    Fixes above the gate but below `indoor.coarseMaxAccuracyMeters` (30 m)
///    are *coarse*: fused by the EKF with R from hAcc instead of dropped.
/// 3. Optional hard vertical accuracy gate (off by default; confidence only).
/// 4. Abnormal speed gate (reported or implied > 150 km/h by default).
/// 5. Warm-up buffer (good fixes only).
/// 6. Accuracy-spike rejection.
/// 7. **Stationary anchor** – after the IMU says still for a while, freeze the
///    position at the accuracy-weighted mean of recent fixes (zero velocity,
///    tiny Q); leave only on motion AND consecutive far-away fixes.
/// 8. **Kinematic Adaptive EKF** with a multipath gate. Re-initialisation is
///    guarded: only when the rejected fixes agree, are accurate and motion was
///    seen; otherwise the filter holds and inflates its covariance.
///    0.8.0: while anchored, a fix beyond the exit radius never reaches the EKF
///    (anchor hold) and Doppler "moving" releases the anchor; the anchor engages
///    sooner when IMU, activity and GNSS speed agree (fast anchor).
/// 9. Rejected fixes re-emit the last good fix as `held` with growing accuracy.
class LocationFilterEngine {
  /// Creates a LocationFilterEngine.
  LocationFilterEngine({
    FilterConfig config = const FilterConfig(),
    double maxAccuracyMeters = 15,
    IndoorConfig indoor = const IndoorConfig(),
    MotionConfig motionConfig = const MotionConfig(),
  }) : _config = config,
       _maxAccuracy = maxAccuracyMeters,
       _indoor = indoor,
       motion = MotionTracker(motionConfig),
       _ekf = _buildEkf(config, indoor);

  FilterConfig _config;
  IndoorConfig _indoor;
  double _maxAccuracy;
  AdaptiveKinematicEkf _ekf;

  /// Motion state machine (IMU + activity). Shared with the pipeline.
  final MotionTracker motion;

  /// Vehicle motion model for the EKF. Set by the pipeline while drive mode is
  /// active (and `drive.vehicleModel`); null = the normal (walking/still) model.
  VehicleModel? vehicleModel;

  final List<double> _recentAccuracy = [];
  int? _warmStartMs;
  int _stableCount = 0;
  bool _warmedUp = false;
  int? _lastTsMs;
  LocationFix? _lastRawFix;
  LocationFix? _prevRawFix;
  int? _lastNearPinTs;
  bool _geofenceBlocked = false;
  LocationFix? _lastGood;
  LocationFix? _lastOutput;
  int _speedRejections = 0;
  final List<LocationFix> _rejectBuffer = [];
  final List<_Sample> _recent = [];
  bool _anchored = false;
  int? _anchoredSinceMs; // when the current anchor was set
  int? _lastOutsideAnchorMs; // last fix outside the anchor's exit radius
  bool _gapTrail = false; // a motion trail existed just before the last gap reset
  double _anchorLat = 0;
  double _anchorLng = 0;
  int _outside = 0;
  final _trail = <_TrailSample>[]; // outward trail of fixes away from the anchor
  int _geofenceFar = 0;
  double _odometer = 0;
  bool _releaseGateActive = false;
  final List<LocationFix> _releaseTrail = [];
  LocationFix? _releaseSeed;
  int _fastDopplerStreak = 0;
  int? _fastLastTs;
  final List<LocationFix> _spikeBuffer = [];
  int _spikeRejects = 0;
  int _fixSeq = 0; // every in-order raw fix processed
  int _spikeLastSeq = -1; // sequence of the last spike-buffered fix
  bool _skipOdometerHop = false;
  int _wakeSeen = 0;
  String? _wakeSourceArmed;
  LocationFix? _odoAnchor; // last committed odometer point (net-displacement rule)
  // Large skip-hop held until the next fixes confirm it ([FilterConfig.odometerConfirmLargeHop]).
  double _pendingHopMeters = 0;
  LocationFix? _pendingHopPin;
  double _pendingHopRadius = 0;
  int _pendingHopConfirms = 0;
  LocationFix? _largeHopPin; // set by _addOdometerCore when it credits a large hop
  double _largeHopDist = 0;
  bool _largeHopTrail = false; // the large hop was credited on a motion trail
  // Raw fixes with a moving GNSS speed ([FilterConfig.odometerHopMotionTrail]).
  final List<int> _trailDopplerTs = [];
  // Last published point before a gap reset ([FilterConfig.odometerBridgeGap]).
  LocationFix? _gapPin;
  // Gap bridge waiting for an accurate point / for motion evidence (0.13.5).
  bool _gapAwaitAccurate = false;
  int? _gapFirstRawTs; // first raw fix after the gap that set _gapPin
  int? _gapAwaitSinceMs;
  LocationFix? _gapBridgePin;
  LocationFix? _gapBridgeArrival;
  int _gapBridgeDeadlineMs = 0;
  // Lock relocation run ([FilterConfig.lockRelocateEnabled]).
  final List<LocationFix> _relocBuf = [];
  int? _relocNearTs; // last fix near the pin
  int? _relocFarSinceTs; // first far fix since then
  bool _relocDopplerEvidence = false; // usable moving Doppler on an accurate far fix
  bool _relocMotionEvidence = false; // IMU / activity motion seen during the far episode
  // Short relocation after an unobserved interval ([FilterConfig.lockRelocateNearMinDistanceMeters]).
  int? _lastAccurateObsTs; // last raw fix with accuracy <= lockRelocateMaxAccuracyMeters
  int? _obsGapMs; // time from that fix to the current one
  bool _lastAccurateObsNear =
      false; // that fix was within lockRelocateNearMinDistanceMeters of the pin
  bool _prevObsNear = false; // _lastAccurateObsNear before the current fix
  bool _relocNearEpisode = false; // far episode began after an unobserved interval
  int? _relocNearGapMs; // that unobserved interval
  // Post-gap confirmation ([FilterConfig.postGapConfirmEnabled]).
  int? _postGapSinceMs;
  LocationFix? _postGapRef;
  final List<LocationFix> _postGapBuf = [];
  bool _postGapNoCredit = false; // confirmed by agreement only: hop not odometered
  // Previous strict fix during warm-up ([FilterConfig.warmUpFastAccuracyMeters]).
  LocationFix? _warmPrevFast;
  LocationFix? _trailPrevRaw; // previous raw fix for the trail consistency check
  double _odoPending = 0; // path since _odoAnchor not yet committed
  LocationFix? _startupHoldOrigin;
  int? _sessionStartMs;
  bool _initialCoarseActive = false;
  bool _sessionHasPublished = false;
  bool _imuSecondSourceRequired = false;
  bool _imuSecondSourceMet = false;
  int _pinFarStreak = 0;
  int? _pinFarSince;
  int _pinImuFarStreak = 0;
  int _pinFarSeq = -1;

  /// How often the anchor was left on a trail of fixes moving away from it (see
  /// `IndoorConfig.anchorTrailExitEnabled`).
  int trailExitCount = 0;

  /// True while anchored and at least [IndoorConfig.leavingAnchorMinFixes] consecutive
  /// fixes lie outside the exit radius (or that many outward-trail samples have been
  /// collected). A single far probe fix is not enough.
  bool get leavingAnchor {
    if (!_anchored) return false;
    final n = _indoor.leavingAnchorMinFixes;
    return _trail.length >= n || _outside >= n;
  }

  /// Cumulative published distance (m) of fixes that passed the odometer accuracy threshold.
  double get odometer => _odometer;

  /// Distance (m) from the current anchor to [fix], or null when not anchored.
  double? distanceFromAnchor(LocationFix fix) =>
      _anchored ? haversineMeters(_anchorLat, _anchorLng, fix.latitude, fix.longitude) : null;

  /// How often the EKF was restarted on a steady moving trail of rejected fixes.
  int trailReinitCount = 0;
  final List<_Sample> _far = []; // consecutive far fixes while anchored (re-anchor cluster)
  double _inflation = 1;

  /// Counters for diagnostics / tests.
  int reinitCount = 0;

  /// Fixes accepted by the Doppler-consistent gate relief ([FilterConfig.ekfGateDopplerRelief]).
  int gateReliefCount = 0;

  /// Number of stale (out-of-order) fixes dropped.
  int staleCount = 0;

  /// Number of held fixes produced so far.
  int heldCount = 0;

  /// Locked pins moved by [FilterConfig.lockRelocateEnabled].
  int relocateCount = 0;

  /// Fixes held by [FilterConfig.postGapConfirmEnabled].
  int postGapHoldCount = 0;

  /// Fixes dropped by the anchor hold (far from a frozen anchor, no motion exit).
  int anchorHeldCount = 0;

  /// Anchors moved onto a persistent far cluster (formed on a drifting position).
  int reanchorCount = 0;

  /// Anchors engaged by the fast path (IMU + activity + GNSS speed agreement).
  int fastAnchorCount = 0;

  /// The filter configuration in use.
  FilterConfig get config => _config;

  /// The indoor configuration in use.
  IndoorConfig get indoor => _indoor;

  /// The accuracy limit in metres.
  double get maxAccuracyMeters => _maxAccuracy;

  /// true once the warm-up has finished.
  bool get isWarmedUp => _warmedUp;

  /// true while the position is frozen by the stationary anchor.
  bool get isAnchored => _anchored;

  /// When the current stationary anchor was set (null when not anchored).
  int? get anchoredSinceMs => _anchored ? _anchoredSinceMs : null;

  /// Timestamp of the last raw fix that fell outside the anchor's exit radius
  /// while anchored (null when none since the last reset).
  int? get lastOutsideAnchorMs => _lastOutsideAnchorMs;

  /// The underlying adaptive EKF (for diagnostics).
  AdaptiveKinematicEkf get ekf => _ekf;

  /// The last emitted fix, null before the first one.
  LocationFix? get lastOutput => _lastOutput;

  static AdaptiveKinematicEkf _buildEkf(FilterConfig c, IndoorConfig ic) => AdaptiveKinematicEkf(
    initialAccelStd: c.initialAccelStd,
    minAccelStd: c.minAccelStd,
    maxAccelStd: c.maxAccelStd,
    adaptationRate: c.adaptationRate,
    mahalanobisGate: c.mahalanobisGate,
    maxConsecutiveRejections: c.maxConsecutiveRejections,
    // With the indoor path the engine owns gap handling and re-init.
    resetAfterGapMs: ic.enabled ? 1 << 40 : c.resetAfterGapMs,
    autoReinit: !ic.enabled,
    defaultCourseStdDeg: c.defaultCourseStdDeg,
    stationaryMaxPositionStd: ic.anchorMaxPositionStdMeters,
  );

  /// Replaces the configuration (keeps the filter state where possible).
  void configure(
    FilterConfig config, {
    double? maxAccuracyMeters,
    IndoorConfig? indoor,
    MotionConfig? motionConfig,
  }) {
    _config = config;
    if (maxAccuracyMeters != null) _maxAccuracy = maxAccuracyMeters;
    if (indoor != null) _indoor = indoor;
    if (motionConfig != null) motion.configure(motionConfig);
    _ekf = _buildEkf(config, _indoor);
    // A mid-run configure / preset switch must not zero a distance already driven.
    reset(keepOdometer: _config.odometerPreserveAcrossGap);
  }

  /// Clears all state, as after a start.
  ///
  /// [keepOdometer] keeps the cumulative odometer across a GNSS gap or a mid-run
  /// reconfigure (see [FilterConfig.odometerPreserveAcrossGap]). The distance
  /// travelled during the gap itself is not guessed: the first fix after the gap
  /// is a skip-hop (the odometer window anchor is reset below), so the value can
  /// lag reality but never over-counts. An explicit reset leaves it at 0.
  void reset({bool keepOdometer = false}) {
    _recentAccuracy.clear();
    _warmStartMs = null;
    _stableCount = 0;
    _warmPrevFast = null;
    _gapPin = null;
    _gapTrail = false;
    _clearGapBridgeWait();
    _clearReloc();
    _endPostGap();
    _lastOutsideAnchorMs = null;
    if (!keepOdometer) {
      _trailDopplerTs.clear();
      _trailPrevRaw = null;
    }
    _warmedUp = false;
    _lastTsMs = null;
    _lastRawFix = null;
    _prevRawFix = null;
    _lastNearPinTs = null;
    _geofenceBlocked = false;
    _lastGood = null;
    _lastOutput = null;
    _speedRejections = 0;
    _rejectBuffer.clear();
    _recent.clear();
    _anchored = false;
    _far.clear();
    _outside = 0;
    _trail.clear();
    _geofenceFar = 0;
    if (!keepOdometer) {
      _odometer = 0;
      _sessionHasPublished = false;
      _clearPendingHop();
    }
    _releaseGateActive = false;
    _clearReleaseState();
    _clearPinFarState();
    _clearSpikeState();
    _skipOdometerHop = false;
    _wakeSeen = motion.wakeCount;
    _wakeSourceArmed = null;
    _odoAnchor = null;
    _odoPending = 0;
    _startupHoldOrigin = null;
    _sessionStartMs = null;
    _initialCoarseActive = false;
    _clearImuSecondSource();
    _fixSeq = 0;
    _inflation = 1;
    _primedTs = null;
    _ekf.reset();
  }

  /// Null-safe HDOP / accuracy gate. Returns the rejection or null if OK.
  FilterDecision? qualityGate(LocationFix fix) {
    final c = _config;
    final acc = fix.accuracy ?? double.infinity;
    final hdop = fix.hdop;
    final sats = fix.usedInFix;
    final geometryKnown = hdop != null && sats != null && sats >= c.minSatellitesForHdop;
    if (geometryKnown) {
      if (hdop > c.maxHdop) return FilterDecision.rejectedHdop;
      if (acc > _maxAccuracy) return FilterDecision.rejectedAccuracy;
    } else if (acc > c.fallbackAccuracyMeters) {
      return FilterDecision.rejectedAccuracyNoHdop;
    }
    final vMax = c.maxVerticalAccuracyMeters;
    final vAcc = fix.verticalAccuracy;
    if (vMax != null && vAcc != null && vAcc > vMax) return FilterDecision.rejectedVerticalAccuracy;
    return null;
  }

  String _gateDetail(LocationFix fix, FilterDecision d) {
    final acc = fix.accuracy;
    String m(double? v) => v == null ? 'n/a' : '${v.toStringAsFixed(1)} m';
    switch (d) {
      case FilterDecision.rejectedHdop:
        return 'HDOP ${fix.hdop?.toStringAsFixed(1)} > ${_config.maxHdop} (${fix.usedInFix} sats)';
      case FilterDecision.rejectedAccuracy:
        return 'hAcc ${m(acc)} > ${m(_maxAccuracy)}';
      case FilterDecision.rejectedAccuracyNoHdop:
        return 'hAcc ${m(acc)} > ${m(_config.fallbackAccuracyMeters)} (HDOP unknown / sats < ${_config.minSatellitesForHdop})';
      case FilterDecision.rejectedVerticalAccuracy:
        return 'vAcc ${m(fix.verticalAccuracy)} > ${m(_config.maxVerticalAccuracyMeters)}';
      default:
        return d.name;
    }
  }

  /// True when the reported speed or the jump from the last good fix implies
  /// more than [FilterConfig.maxSpeedKmh].
  bool isSpeedJump(LocationFix fix, {int? previousRawTs}) {
    final maxMps = _config.maxSpeedKmh / 3.6;
    if ((fix.speed ?? 0) > maxMps) return true;
    if (_impliedJump(fix, _lastGood, maxMps, withMargin: true)) return true;
    final cap = _config.maxImpliedSpeedMps;
    if (_config.impliedSpeedFromPublishedEnabled && cap > 0) {
      final published = _lastOutput ?? _lastGood;
      final prevFix = previousRawTs == null ? _lastRawFix : _prevRawFix;
      final prevTs = previousRawTs ?? prevFix?.timestamp.millisecondsSinceEpoch;
      if (_publishedImpliedJump(fix, published, cap, prevTs, prevFix)) {
        return true;
      }
    }
    return false;
  }

  /// Implied speed between [prev] and [fix] above [maxMps]. [withMargin] subtracts the
  /// combined horizontal accuracies (raw-to-raw gate). The published-point gate uses
  /// no margin so a 65 m indoor snap in under a second is rejected at 60 m/s.
  bool _impliedJump(
    LocationFix fix,
    LocationFix? prev,
    double maxMps, {
    required bool withMargin,
    int? notBeforeMs,
  }) {
    if (prev == null) return false;
    var start = prev.timestamp.millisecondsSinceEpoch;
    final ts = fix.timestamp.millisecondsSinceEpoch;
    if (notBeforeMs != null && notBeforeMs > start && notBeforeMs < ts) {
      start = notBeforeMs;
    }
    final dt = (ts - start) / 1000.0;
    if (dt <= 0) return false;
    final d = haversineMeters(prev.latitude, prev.longitude, fix.latitude, fix.longitude);
    var slack = 0.0;
    if (withMargin) {
      slack = (prev.accuracy ?? 0) + (fix.accuracy ?? 0);
      if (_indoorWeighted(fix) && !_stillNow) slack *= _indoor.robust.movingJumpMarginFactor;
    }
    return math.max(0.0, d - slack) / dt > maxMps;
  }

  /// Implied speed from the last published point, with no accuracy margin.
  ///
  /// The interval is the time since the previous raw fix *while that raw fix was
  /// still at the published point*. Once a previous raw is already far away, only
  /// the incremental step is tested, so a second consistent fix at 200 m is not
  /// treated as a 200 m/s jump.
  bool _publishedImpliedJump(
    LocationFix fix,
    LocationFix? published,
    double maxMps,
    int? previousRawTs,
    LocationFix? previousRaw,
  ) {
    if (published == null) return false;
    final ts = fix.timestamp.millisecondsSinceEpoch;
    if (previousRaw != null) {
      final away = haversineMeters(
        published.latitude,
        published.longitude,
        previousRaw.latitude,
        previousRaw.longitude,
      );
      final dt = (ts - previousRaw.timestamp.millisecondsSinceEpoch) / 1000.0;
      if (dt <= 0) return false;
      if (away > 25) {
        final step = haversineMeters(
          previousRaw.latitude,
          previousRaw.longitude,
          fix.latitude,
          fix.longitude,
        );
        return step / dt > maxMps;
      }
      final d = haversineMeters(
        published.latitude,
        published.longitude,
        fix.latitude,
        fix.longitude,
      );
      return d / dt > maxMps;
    }
    return _impliedJump(fix, published, maxMps, withMargin: false, notBeforeMs: previousRawTs);
  }

  /// True when the optional robust detector currently says `indoor` for [fix].
  bool _indoorWeighted(LocationFix fix) =>
      _indoor.robust.enabled && fix.indoorState == IndoorState.indoor;

  /// The device is considered still (anchored or IMU still) as opposed to moving.
  bool get _stillNow => _anchored || motion.imuStill;

  static bool _isSoftGate(FilterDecision d) =>
      d == FilterDecision.rejectedHdop ||
      d == FilterDecision.rejectedAccuracy ||
      d == FilterDecision.rejectedAccuracyNoHdop;

  // Lock state sampled by [primeFix] for the fix with this timestamp.
  int? _primedTs;
  bool _primedLocked = false;
  int _primedStillMs = 0;

  /// Samples the stationary lock for [fix] before a caller feeds the same fix to [motion].
  ///
  /// [process] reads the lock *before* the fix's IMU / Doppler update so that a wake
  /// still arms the lock-release gate. A caller that updates the motion tracker first
  /// (the `LocationPipeline` does, for the indoor scorer) calls this beforehand;
  /// [process] then uses the sampled state for the fix with the same timestamp.
  void primeFix(LocationFix fix) {
    final ts = fix.timestamp.millisecondsSinceEpoch;
    _primedTs = ts;
    _primedLocked = _shouldPin(ts);
    _primedStillMs = motion.stillForMs(ts);
  }

  /// Processes one raw fix and returns the decision (and the filtered output when accepted).
  FilterResult process(LocationFix fix) {
    final c = _config;
    final ic = _indoor;
    if (!c.enabled) return FilterResult(FilterDecision.passthrough, fix, fix);

    final ts = fix.timestamp.millisecondsSinceEpoch;
    final prevRawTs = _lastTsMs;
    if (_lastTsMs != null && ts < _lastTsMs!) {
      // Batched / out-of-order delivery: never feed the EKF backwards in time.
      staleCount++;
      return FilterResult(
        FilterDecision.rejectedStale,
        fix,
        null,
        null,
        null,
        'older than last update by ${(_lastTsMs! - ts)} ms',
      );
    }
    _fixSeq++;
    {
      final prevObs = _lastAccurateObsTs;
      _obsGapMs = prevObs == null ? null : ts - prevObs;
      _prevObsNear = _lastAccurateObsNear;
      final a = fix.accuracy;
      if (a != null && a <= c.lockRelocateMaxAccuracyMeters) {
        _lastAccurateObsTs = ts;
        final pin = _lastOutput;
        _lastAccurateObsNear =
            pin != null &&
            haversineMeters(pin.latitude, pin.longitude, fix.latitude, fix.longitude) <=
                c.lockRelocateNearMinDistanceMeters;
      }
    }
    // Sample the lock before this fix's IMU / AR / Doppler can clear it, so a
    // corroborated wake still arms the lock-release gate.
    final primed = _primedTs == ts;
    _primedTs = null;
    final lockedBefore = primed ? _primedLocked : _shouldPin(ts);
    final stillMsBefore = primed ? _primedStillMs : motion.stillForMs(ts);
    motion.onFix(fix);
    // Evaluate a far Doppler wake *before* a gap reset can drop the pin.
    _maybeFarDopplerWake(fix, ts);

    // Post-gap confirmation: remember the stop position before a reset drops it.
    final postGapStart =
        c.postGapConfirmEnabled && prevRawTs != null && ts - prevRawTs >= c.postGapConfirmMinGapMs;
    final postGapRef = postGapStart ? _lastOutput : null;
    if (_lastTsMs != null && ts - _lastTsMs! > c.resetAfterGapMs) {
      // Keep warm-up / EKF / anchor across a gap while the IMU says still.
      final keep = ic.enabled && motion.imuStill;
      if (!keep) {
        final before = _lastOutput;
        // Motion the filter refused to follow just before the gap (trail fixes
        // after the last published point, e.g. a creep held by the anchor): the
        // window would otherwise prune it on this fix.
        final trailBefore =
            before != null &&
            _hasMotionTrail(_lastTsMs!, after: before.timestamp.millisecondsSinceEpoch);
        reset(keepOdometer: c.odometerPreserveAcrossGap);
        if (c.odometerBridgeGap &&
            c.odometerPreserveAcrossGap &&
            before != null &&
            // Measured from the last raw fix: a pinned stop stays the stop position
            // however old its publish time is (7 Dec 13:10-13:27 WIB).
            ts - (prevRawTs ?? before.timestamp.millisecondsSinceEpoch) <=
                c.odometerGapBridgeMaxMs) {
          _gapPin = before;
          _gapTrail = trailBefore;
          _gapFirstRawTs = ts;
        }
      }
      _clearSpikeState();
    }
    if (postGapStart) {
      _postGapBuf.clear();
      _postGapRef = postGapRef;
      _postGapSinceMs = postGapRef == null ? null : ts;
    }
    _noteTrailDoppler(fix, ts);
    _armOnWake(wasLocked: lockedBefore, stillMsBefore: stillMsBefore);
    _lastTsMs = ts;
    _sessionStartMs ??= ts;
    _prevRawFix = _lastRawFix;
    _lastRawFix = fix;
    final pinRef = _lastOutput ?? _lastGood;
    if (pinRef == null ||
        haversineMeters(pinRef.latitude, pinRef.longitude, fix.latitude, fix.longitude) <= 25) {
      _lastNearPinTs = ts;
      _geofenceBlocked = false;
    }

    if (c.rejectMock && (fix.isMock || fix.mockSuspected)) {
      return FilterResult(
        FilterDecision.rejectedMock,
        fix,
        null,
        null,
        null,
        'mock score ${fix.mockScore.toStringAsFixed(2)} ${fix.mockReasons.join(",")}',
      );
    }

    // ---- 1. quality gate -> tier (good / coarse) or rejection
    var coarse = false;
    final gate = fix.reducedAccuracy ? null : qualityGate(fix);
    if (fix.reducedAccuracy) {
      coarse = true; // iOS approximate location: always coarse, whatever hAcc is
    } else if (gate != null) {
      final acc = fix.accuracy ?? double.infinity;
      if (ic.enabled && _isSoftGate(gate) && acc <= ic.coarseMaxAccuracyMeters) {
        coarse = true;
      } else {
        final initial = _tryInitialCoarse(fix, ts, acc, gate);
        if (initial != null) return initial;
        _stableCount = 0;
        return _reject(gate, fix, _gateDetail(fix, gate));
      }
    }

    // ---- 2. speed jump
    if (isSpeedJump(fix, previousRawTs: prevRawTs)) {
      _speedRejections++;
      _geofenceBlocked = true;
      if (!ic.enabled) {
        if (_speedRejections <= c.maxConsecutiveRejections) {
          return _reject(
            FilterDecision.rejectedSpeedJump,
            fix,
            'speed jump > ${c.maxSpeedKmh} km/h',
          );
        }
        _ekf.reset();
        if (c.odometerSkipReinitHop) _skipOdometerHop = true;
      } else {
        _pushReject(fix);
        if (_speedRejections <= c.maxConsecutiveRejections || !_clusterAgrees(ts)) {
          if (_ekf.isInitialized) _inflate();
          return _reject(
            FilterDecision.rejectedSpeedJump,
            fix,
            'speed jump > ${c.maxSpeedKmh} km/h (re-anchor blocked: rejected fixes disagree / inaccurate / no motion)',
          );
        }
        _ekf.reset(); // rejected fixes agree: our reference was wrong
        _rejectBuffer.clear();
        _anchored = false;
        reinitCount++;
        if (c.odometerSkipReinitHop) _skipOdometerHop = true;
      }
    }
    _speedRejections = 0;

    final acc = fix.accuracy ?? c.fallbackAccuracyMeters;

    // A better fix may replace the provisional Start pin even while still locked.
    // The hop is not odometered and does not count as a wake.
    if (_shouldRefineInitial(acc)) {
      return _publishInitial(fix, ts, FilterDecision.initialRefine);
    }

    // Stationary lock: pin the last published point. GNSS cannot leave still;
    // only a corroborated wake (AR / IMU / Doppler) or the large-radius fallback can.
    if (lockedBefore) {
      _maybeGeofenceWake(fix, ts, acc);
    }
    if (motion.takeGeofenceWake()) {
      // A geofence-confirmed departure already passed the large-radius + implied-speed
      // checks: do not re-hold that fix in the release gate.
      _releaseGateActive = false;
      _clearReleaseState();
      _wakeSeen = motion.wakeCount;
      if (_config.odometerSkipLockReleaseHop) _skipOdometerHop = true;
    } else if (lockedBefore && !_shouldPin(ts)) {
      // A corroborated wake just left still. Hold the pin until the release gate passes.
      if (_config.lockReleaseGateEnabled) {
        _releaseGateActive = true;
        _clearReleaseState();
      }
    }
    if (_shouldPin(ts)) {
      return _maybeRelocate(fix, ts, acc, coarse) ?? _pin(fix);
    }
    if (_releaseGateActive && _config.lockReleaseGateEnabled) {
      if (!_releaseSatisfied(fix, ts, acc) || _imuOnlyFarJumpBlocked(fix, ts, acc)) {
        final moved = _maybeRelocate(fix, ts, acc, coarse);
        if (moved != null) return moved;
        return _pin(
          fix,
          decision: FilterDecision.pinnedRelease,
          detail: _imuOnlyFarJumpBlocked(fix, ts, acc)
              ? 'IMU-only wake after a long still: waiting for activity or Doppler'
              : 'lock release gate${_wakeSourceArmed == null ? '' : ' (wake: $_wakeSourceArmed)'}: '
                    'waiting for a near-pin fix or a consistent trail',
        );
      }
      _releaseGateActive = false;
      _clearReleaseState();
      _wakeSourceArmed = null;
      if (_config.odometerSkipLockReleaseHop) _skipOdometerHop = true;
    }
    if (_imuOnlyFarJumpBlocked(fix, ts, acc)) {
      final moved = _maybeRelocate(fix, ts, acc, coarse);
      if (moved != null) return moved;
      return _pin(
        fix,
        decision: FilterDecision.pinnedRelease,
        detail: 'IMU-only wake after a long still: waiting for activity or Doppler',
      );
    }
    _clearReloc();
    // After a long gap, a far fix waits for agreeing fixes (the stop is held).
    final postGap = _postGapHold(fix, ts, acc);
    if (postGap != null) return postGap;
    // After a published departure, reset pin-far streaks. Done here so the
    // IMU-only check above can still see a pin-hold that just satisfied.
    _clearPinFarState();
    _lastGood = fix;

    // ---- 3. warm-up (strict fixes only; coarse fixes never wait)
    if (!_warmedUp && !coarse) {
      _warmStartMs ??= ts;
      _stableCount = acc <= c.warmUpAccuracyMeters ? _stableCount + 1 : 0;
      final elapsed = ts - _warmStartMs!;
      var settled = _stableCount >= c.warmUpStableCount && elapsed >= c.warmUpMinDurationMs;
      if (!settled) settled = _fastWarmUp(fix, ts, acc);
      if (settled || elapsed >= c.warmUpMaxDurationMs) {
        _warmedUp = true;
      } else {
        _pushAccuracy(acc);
        return _reject(FilterDecision.warmingUp, fix, 'warm-up');
      }
    }

    // ---- 4. spike
    if (!coarse) {
      if (_recentAccuracy.length >= 5) {
        final sorted = [..._recentAccuracy]..sort();
        final median = sorted[sorted.length ~/ 2];
        if (acc > math.max(median * c.spikeFactor, c.spikeMinMeters)) {
          // A spike run only counts while the fixes are consecutive: any fix that
          // was consumed by another gate in between breaks it.
          if (_spikeLastSeq >= 0 && _fixSeq - _spikeLastSeq != 1) _clearSpikeState();
          _spikeLastSeq = _fixSeq;
          _spikeRejects++;
          _spikeBuffer.add(fix);
          final keep = math.max(c.spikeAgreeFixes, 1);
          while (_spikeBuffer.length > keep) {
            _spikeBuffer.removeAt(0);
          }
          if (_spikeAgreed(fix, acc)) {
            // A smooth accuracy rise rather than a lone spike: adopt the buffer
            // as the new accuracy baseline instead of leaving the point behind.
            _recentAccuracy
              ..clear()
              ..addAll(_spikeBuffer.map((f) => f.accuracy ?? c.fallbackAccuracyMeters));
            _spikeBuffer.clear();
            _spikeRejects = 0;
          } else {
            return _reject(
              FilterDecision.rejectedSpike,
              fix,
              'hAcc ${acc.toStringAsFixed(1)} m > ${c.spikeFactor}x median ${median.toStringAsFixed(1)} m',
            );
          }
        } else {
          _clearSpikeState();
        }
      }
      _pushAccuracy(acc);
    }

    if (!c.ekfEnabled) {
      final held = _startupHoldIfFar(fix, ts);
      if (held != null) return held;
      final out = _finish(fix, null, coarse);
      return FilterResult(FilterDecision.accepted, fix, out);
    }

    // ---- 5. stationary anchor bookkeeping
    if (ic.enabled && ic.anchorEnabled) _updateAnchor(fix, ts, acc);

    // ---- 5b. anchor hold: a far fix never reaches the EKF while anchored. Time-independent,
    // so a persistent jump cannot win just because P grew while it was being rejected.
    if (_anchored && ic.anchorHoldEnabled) {
      final d = haversineMeters(_anchorLat, _anchorLng, fix.latitude, fix.longitude);
      var holdR = math.max(ic.anchorExitMinMeters, ic.anchorExitAccuracyFactor * acc);
      if (_indoorWeighted(fix)) holdR *= ic.robust.stillAnchorFactor; // stronger anchor indoors
      if (d > holdR) {
        // A persistent tight far cluster moves the anchor onto it (this fix then falls through
        // to the EKF); otherwise the fix is ignored.
        if (!_reanchorOnCluster(fix, ts, acc)) {
          anchorHeldCount++;
          return _reject(
            FilterDecision.rejectedJump,
            fix,
            'anchored: ${d.toStringAsFixed(0)} m from the anchor (> ${holdR.toStringAsFixed(0)} m), no motion exit',
          );
        }
      }
    }

    // ---- 6. EKF
    // Indoor + moving: inflate the GNSS measurement noise instead of dropping the fix.
    final ekfAcc = _indoorWeighted(fix) && !_stillNow ? acc * ic.robust.movingNoiseFactor : acc;
    EkfStep runEkf() => _ekf.process(
      latitude: fix.latitude,
      longitude: fix.longitude,
      accuracy: ekfAcc,
      timestampMs: ts,
      speed: coarse ? null : fix.speed,
      speedAccuracy: fix.speedAccuracy,
      bearing: coarse ? null : fix.bearing,
      bearingAccuracy: fix.bearingAccuracy,
      speedStdFloor: fix.pseudorangeRateUncertainty,
      vehicleModel: vehicleModel,
    );
    var step = runEkf();
    // An anchored fix the EKF disagrees with is part of a possible persistent cluster: when it
    // has persisted long enough the anchor moves onto it and the fix is fused there.
    if (!step.accepted && _anchored && _reanchorOnCluster(fix, ts, acc)) step = runEkf();
    if (step.accepted && _anchored) _far.clear(); // the anchor is still supported
    // Moving and the gate refused an accurate fix whose step from the previous raw fix
    // matches the Doppler speed: the filter fell behind (pulling away), not a jump.
    if (!step.accepted &&
        !_anchored &&
        c.ekfGateDopplerRelief &&
        _dopplerConsistentStep(fix, ts, acc)) {
      _ekf.inflate(c.ekfGateReliefInflation);
      final retry = runEkf();
      if (retry.accepted) {
        step = retry;
        gateReliefCount++;
      }
    }

    if (!step.accepted) {
      if (!ic.enabled) {
        return _reject(
          FilterDecision.rejectedJump,
          fix,
          'Mahalanobis ${step.positionMahalanobis.toStringAsFixed(1)} > ${c.mahalanobisGate}',
          step,
        );
      }
      if (_anchored) {
        // Frozen on the anchor: a disagreeing fix is simply ignored.
        return _reject(
          FilterDecision.rejectedJump,
          fix,
          'anchored: Mahalanobis ${step.positionMahalanobis.toStringAsFixed(1)} > ${c.mahalanobisGate}',
          step,
        );
      }
      _pushReject(fix);
      _inflate();
      // The rejected fixes form a steady moving trail (for example after a turn without
      // Doppler speed): restart on the newest fix with the trail's speed and heading.
      final trail = _movingTrail();
      if (trail != null) {
        final held = _startupHoldIfFar(fix, ts);
        if (held != null) return held;
        final re = _ekf.reinitAt(
          latitude: fix.latitude,
          longitude: fix.longitude,
          accuracy: acc,
          timestampMs: ts,
          speed: trail.$1,
          speedAccuracy: math.max(1.0, trail.$1 * 0.3),
          bearing: trail.$2,
        );
        motion.onDisplacement(ts: ts);
        _rejectBuffer.clear();
        _inflation = 1;
        reinitCount++;
        trailReinitCount++;
        _recent.clear();
        return FilterResult(FilterDecision.accepted, fix, _finish(fix, re, coarse), re);
      }
      if (_rejectBuffer.length >= c.maxConsecutiveRejections && _clusterAgrees(ts)) {
        final held = _startupHoldIfFar(fix, ts);
        if (held != null) return held;
        final centroid = _centroid(_rejectBuffer);
        final re = _ekf.reinitAt(
          latitude: centroid.$1,
          longitude: centroid.$2,
          accuracy: centroid.$3,
          timestampMs: ts,
        );
        _rejectBuffer.clear();
        _inflation = 1;
        reinitCount++;
        _recent.clear();
        if (c.odometerSkipReinitHop) _skipOdometerHop = true;
        return FilterResult(FilterDecision.accepted, fix, _finish(fix, re, coarse), re);
      }
      return _reject(
        FilterDecision.rejectedJump,
        fix,
        'Mahalanobis ${step.positionMahalanobis.toStringAsFixed(1)} > ${c.mahalanobisGate} (${_rejectBuffer.length}/${c.maxConsecutiveRejections}, hold)',
        step,
      );
    }
    _rejectBuffer.clear();
    _inflation = 1;
    final held = _startupHoldIfFar(fix, ts);
    if (held != null) return held;
    return FilterResult(FilterDecision.accepted, fix, _finish(fix, step, coarse), step);
  }

  // ------------------------------------------------------------------ anchor

  void _updateAnchor(LocationFix fix, int ts, double acc) {
    final ic = _indoor;
    if (_anchored) {
      final d = haversineMeters(_anchorLat, _anchorLng, fix.latitude, fix.longitude);
      var exitR = math.max(ic.anchorExitMinMeters, ic.anchorExitAccuracyFactor * acc);
      if (_indoorWeighted(fix)) exitR *= ic.robust.stillAnchorFactor; // stronger anchor indoors
      _outside = d > exitR ? _outside + 1 : 0;
      if (d > exitR) _lastOutsideAnchorMs = ts;
      final outsideExit =
          _outside >= ic.anchorExitConsecutive &&
          motion.hasRecentMotion(ts, withinMs: ic.motionRecentMs);
      // GNSS Doppler says "moving" (hysteresis + consecutive fixes): walking / bike / car
      // leave the anchor at once, even while the fixes are still inside the exit radius.
      final speedExit = ic.anchorSpeedExitEnabled && motion.gnssMoving;
      final trailExit = !outsideExit && !speedExit && _trailExit(ic, d, exitR, acc, fix, ts);
      if (trailExit) {
        trailExitCount++;
        // Resets the stop-timeout window when not yet still. Ignored once still
        // (stationary lock): GNSS displacement cannot leave still by itself.
        motion.onDisplacement(ts: ts);
      }
      if (outsideExit || speedExit || trailExit) {
        _trail.clear();
        // Real movement: leave the anchor and restart on the newest fix.
        _anchored = false;
        _outside = 0;
        _recent.clear();
        _ekf.reinitAt(
          latitude: fix.latitude,
          longitude: fix.longitude,
          accuracy: acc,
          timestampMs: ts,
          speed: fix.speed,
          speedAccuracy: fix.speedAccuracy,
          bearing: fix.bearing,
        );
      }
    } else {
      _recent.add(_Sample(fix.latitude, fix.longitude, acc, ts));
      while (_recent.length > ic.anchorWindow) {
        _recent.removeAt(0);
      }
      final slow =
          motion.isStillFor(ts, ic.anchorAfterStillMs) && _recent.length >= ic.anchorMinFixes;
      // Fast path: IMU still + OS activity still + GNSS speed still all agree.
      final fast =
          !slow &&
          ic.fastAnchorEnabled &&
          _recent.length >= ic.fastAnchorMinFixes &&
          motion.isStillAgreed(
            ts,
            ic.fastAnchorAfterStillMs,
            requireActivity: ic.fastAnchorRequireActivity,
          );
      if (slow || fast) {
        if (fast) fastAnchorCount++;
        var sw = 0.0, slat = 0.0, slng = 0.0;
        for (final s in _recent) {
          final w = 1 / math.pow(math.max(s.acc, 1.0), 2);
          sw += w;
          slat += w * s.lat;
          slng += w * s.lng;
        }
        _anchorLat = slat / sw;
        _anchorLng = slng / sw;
        final anchorAcc = math.max(2.0, math.sqrt(1 / sw));
        _ekf.anchorAt(
          latitude: _anchorLat,
          longitude: _anchorLng,
          accuracy: anchorAcc,
          timestampMs: ts,
        );
        _anchored = true;
        _anchoredSinceMs = ts;
        _outside = 0;
      }
    }
  }

  /// Speed (m/s) and bearing (deg) when the buffered rejected fixes form a steady moving
  /// trail: accurate fixes, every step at least `anchorTrailMinStepMeters` and plausible
  /// (below `maxSpeedKmh`), mostly straight (start-to-end >= 70 % of the path) and at least
  /// walking pace overall. Null otherwise. A static or jittering cluster never qualifies.
  (double, double)? _movingTrail() {
    final ic = _indoor;
    final b = _rejectBuffer;
    if (!ic.anchorTrailExitEnabled || b.length < _config.maxConsecutiveRejections) return null;
    var path = 0.0;
    for (var i = 0; i < b.length; i++) {
      if ((b[i].accuracy ?? double.infinity) > ic.anchorTrailMaxAccuracyMeters) return null;
      if (i == 0) continue;
      final a = b[i - 1], f = b[i];
      final dt = (f.timestamp.millisecondsSinceEpoch - a.timestamp.millisecondsSinceEpoch) / 1000.0;
      if (dt <= 0) return null;
      final d = haversineMeters(a.latitude, a.longitude, f.latitude, f.longitude);
      if (d < ic.anchorTrailMinStepMeters || d / dt > _config.maxSpeedKmh / 3.6) return null;
      path += d;
    }
    final first = b.first, last = b.last;
    final span = haversineMeters(first.latitude, first.longitude, last.latitude, last.longitude);
    final dt =
        (last.timestamp.millisecondsSinceEpoch - first.timestamp.millisecondsSinceEpoch) / 1000.0;
    if (dt <= 0 || span < 0.7 * path) return null;
    final speed = span / dt;
    if (speed < motion.config.gnssMovingSpeedMps) return null;
    return (speed, bearingDegrees(first.latitude, first.longitude, last.latitude, last.longitude));
  }

  /// Feeds the outward-trail detector with the distance [d] of the newest fix from the anchor;
  /// true when the trail is long enough to leave the anchor.
  bool _trailExit(IndoorConfig ic, double d, double exitR, double acc, LocationFix fix, int ts) {
    if (!ic.anchorTrailExitEnabled) return false;
    if (d <= exitR || acc > ic.anchorTrailMaxAccuracyMeters) {
      _trail.clear();
      return false;
    }
    final minStep = ic.anchorTrailScaleMinStep
        ? math.max(ic.anchorTrailMinStepMeters, acc * ic.anchorTrailMinStepAccuracyFactor)
        : ic.anchorTrailMinStepMeters;
    if (_trail.isNotEmpty && d - _trail.last.d < minStep) {
      _trail
        ..clear()
        ..add(_TrailSample(d, ts, fix.latitude, fix.longitude));
      return false;
    }
    _trail.add(_TrailSample(d, ts, fix.latitude, fix.longitude));
    final n = _trail.length;
    final farStep = n >= 2 && _trail[n - 1].d - _trail[n - 2].d >= ic.anchorTrailFarStepMeters;
    if (n < ic.anchorTrailMinFixes && !farStep) return false;
    // Strict fallback: walking-pace, mostly straight path. A 2-4 m indoor creep
    // (or a teleport) does not qualify.
    var path = 0.0;
    for (var i = 1; i < n; i++) {
      path += haversineMeters(_trail[i - 1].lat, _trail[i - 1].lng, _trail[i].lat, _trail[i].lng);
    }
    final first = _trail.first, last = _trail.last;
    final span = haversineMeters(first.lat, first.lng, last.lat, last.lng);
    final dt = (last.ts - first.ts) / 1000.0;
    if (dt <= 0 || path <= 0) return false;
    if (span < 0.7 * path) return false;
    if (span / dt < motion.config.gnssMovingSpeedMps) return false;
    return true;
  }

  /// Collects the fixes that contradict the anchor (far from it, or refused by the EKF) and moves
  /// the anchor onto them once they have persisted for `anchorReanchorAfterMs` and at least 70 %
  /// of them agree with their own median (robust against the occasional multipath outlier).
  /// A fix the EKF accepts while anchored clears the collection. A cluster farther than
  /// `anchorReanchorMaxMeters` from the anchor is a jump, not drift, and is never adopted.
  /// Returns true when it re-anchored.
  bool _reanchorOnCluster(LocationFix fix, int ts, double acc) {
    final ic = _indoor;
    if (!ic.anchorReanchorEnabled) return false;
    if (motion.gnssMoving) {
      _far.clear();
      return false;
    }
    if (acc > ic.anchorReanchorMaxAccuracyMeters) {
      return false; // not usable evidence, keep the rest
    }
    _far.add(_Sample(fix.latitude, fix.longitude, acc, ts));
    final keepMs = (ic.anchorReanchorAfterMs * 1.5).round();
    while (_far.isNotEmpty && ts - _far.first.ts > keepMs) {
      _far.removeAt(0);
    }
    if (_far.length < ic.anchorReanchorMinFixes || ts - _far.first.ts < ic.anchorReanchorAfterMs) {
      return false;
    }
    double median(List<double> v) {
      final s = [...v]..sort();
      return s[s.length ~/ 2];
    }

    final mLat = median([for (final s in _far) s.lat]);
    final mLng = median([for (final s in _far) s.lng]);
    final mAcc = median([for (final s in _far) s.acc]);
    final radius = math.max(6.0, 2 * mAcc);
    final inliers = [
      for (final s in _far)
        if (haversineMeters(mLat, mLng, s.lat, s.lng) <= radius) s,
    ];
    if (inliers.length < 0.7 * _far.length) return false;
    var sw = 0.0, slat = 0.0, slng = 0.0;
    for (final s in inliers) {
      final w = 1 / math.pow(math.max(s.acc, 1.0), 2);
      sw += w;
      slat += w * s.lat;
      slng += w * s.lng;
    }
    final newLat = slat / sw, newLng = slng / sw;
    if (haversineMeters(_anchorLat, _anchorLng, newLat, newLng) > ic.anchorReanchorMaxMeters) {
      return false;
    }
    _anchorLat = newLat;
    _anchorLng = newLng;
    _ekf.anchorAt(
      latitude: _anchorLat,
      longitude: _anchorLng,
      accuracy: math.max(2.0, math.sqrt(1 / sw)),
      timestampMs: ts,
    );
    _far.clear();
    _outside = 0;
    reanchorCount++;
    return true;
  }

  // ------------------------------------------------------- guarded re-init

  /// "Hold and inflate": grow P per rejection, capped so inflation alone can
  /// never open the gate for a persistent jump.
  /// True when [fix] and the previous raw fix are accurate, carry a usable Doppler speed
  /// of at least [FilterConfig.ekfGateReliefMinSpeedMps], and the step between them is
  /// consistent with those speeds (3 sigma plus both accuracies).
  bool _dopplerConsistentStep(LocationFix fix, int ts, double acc) {
    final c = _config;
    final v = fix.speed, sa = fix.speedAccuracy;
    if (v == null || sa == null || v < c.ekfGateReliefMinSpeedMps) return false;
    if (sa > c.ekfGateReliefMaxSpeedAccuracyMps || acc > c.ekfGateReliefMaxAccuracyMeters) {
      return false;
    }
    final prev = _prevRawFix;
    if (prev == null) return false;
    final pa = prev.accuracy ?? double.infinity;
    if (pa > c.ekfGateReliefMaxAccuracyMeters) return false;
    final dt = (ts - prev.timestamp.millisecondsSinceEpoch) / 1000.0;
    if (dt <= 0 || dt > 3) return false;
    final d = haversineMeters(prev.latitude, prev.longitude, fix.latitude, fix.longitude);
    final vPrev = prev.speed ?? v;
    final margin = 3 * sa + (acc + pa) / dt;
    final implied = d / dt;
    return implied <= math.max(v, vPrev) + margin && implied >= math.min(v, vPrev) - margin;
  }

  void _inflate() {
    final f = _indoor.reinitInflation;
    if (_inflation * f > _indoor.reinitMaxInflation) return;
    _inflation *= f;
    _ekf.inflate(f);
  }

  void _pushReject(LocationFix f) {
    _rejectBuffer.add(f);
    while (_rejectBuffer.length > _config.maxConsecutiveRejections) {
      _rejectBuffer.removeAt(0);
    }
  }

  /// Accuracy-weighted centroid (lat, lng, accuracy) of [fixes].
  (double, double, double) _centroid(List<LocationFix> fixes) {
    var sw = 0.0, slat = 0.0, slng = 0.0;
    for (final f in fixes) {
      final w = 1 / math.pow(math.max(f.accuracy ?? 15, 1.0), 2);
      sw += w;
      slat += w * f.latitude;
      slng += w * f.longitude;
    }
    return (slat / sw, slng / sw, math.max(2.0, math.sqrt(1 / sw)));
  }

  /// The rejected fixes may re-initialise the filter only when they
  /// (a) number [FilterConfig.maxConsecutiveRejections], (b) each have
  /// hAcc <= reinitMaxAccuracyMeters, (c) agree with each other (consecutive
  /// jumps within reinitAgreementMeters + reported speed * dt) and (d) the IMU /
  /// activity shows motion (or no IMU exists at all).
  bool _clusterAgrees(int ts) {
    final ic = _indoor;
    final b = _rejectBuffer;
    if (b.length < _config.maxConsecutiveRejections) return false;
    for (final f in b) {
      if ((f.accuracy ?? double.infinity) > ic.reinitMaxAccuracyMeters) return false;
    }
    for (var i = 1; i < b.length; i++) {
      final a = b[i - 1], f = b[i];
      final dt = math.max(
        0.0,
        (f.timestamp.millisecondsSinceEpoch - a.timestamp.millisecondsSinceEpoch) / 1000.0,
      );
      final d = haversineMeters(a.latitude, a.longitude, f.latitude, f.longitude);
      final v = math.max(a.speed ?? 0, f.speed ?? 0);
      if (d > ic.reinitAgreementMeters + v * dt) return false;
    }
    final unknown = motion.state(ts) == MotionState.unknown;
    return unknown || motion.hasRecentMotion(ts, withinMs: ic.motionRecentMs);
  }

  // ------------------------------------------------------------------ output

  FixQuality _quality(LocationFix fix, bool coarse) {
    if (coarse) return FixQuality.coarse;
    final vAcc = fix.verticalAccuracy;
    final degraded =
        fix.indoorLikely ||
        (vAcc != null && vAcc > _config.verticalConfidenceMeters) ||
        (fix.accuracy ?? 0) > _config.degradedAccuracyMeters;
    return degraded ? FixQuality.degraded : FixQuality.good;
  }

  LocationFix _finish(LocationFix fix, EkfStep? step, bool coarse) {
    // The first quality-path accept after a provisional pin also skips the hop.
    if (_initialCoarseActive) {
      _skipOdometerHop = true;
      _initialCoarseActive = false;
    }
    final ts = fix.timestamp.millisecondsSinceEpoch;
    final out = fix.copyWith(
      latitude: step?.latitude,
      longitude: step?.longitude,
      accuracy: step?.accuracy,
      speed: _anchored ? 0 : step?.speed,
      bearing: step?.bearing,
      filtered: true,
      rawLatitude: fix.latitude,
      rawLongitude: fix.longitude,
      rawAccuracy: fix.accuracy,
      quality: _quality(fix, coarse),
      ageMs: 0,
      stationary: _anchored,
      motionState: motion.state(ts).name,
      activity: motion.activity,
    );
    _addOdometer(out, fix);
    final done = _annotate(out, FilterDecision.accepted, raw: fix);
    _sessionHasPublished = true;
    _lastOutput = done;
    return done;
  }

  /// Arms the lock-release gate (and the odometer skip-hop) on the first fix
  /// after any wake out of the stationary lock ([FilterConfig.wakeReleaseGateOnAnyWake]).
  ///
  /// [wasLocked] is the lock state sampled *before* this fix updated the motion
  /// tracker. Only a wake that actually leaves a still lock discards the hop: while
  /// the phone is already driving, an IMU bump (speed bump, pothole) must not skip
  /// real distance or hold the position (field run 2026-11-30 lost 220 m this way).
  void _clearImuSecondSource() {
    _imuSecondSourceRequired = false;
    _imuSecondSourceMet = false;
  }

  void _pollImuSecondSource(LocationFix fix, int ts) {
    if (!_imuSecondSourceRequired || _imuSecondSourceMet) return;
    final src = motion.lastWakeSource;
    if (src == 'activity' || src == 'doppler') {
      _imuSecondSourceMet = true;
      return;
    }
    if (motion.gnssMoving || motion.pendingMovingActivity != null || motion.activityMovingAt(ts)) {
      _imuSecondSourceMet = true;
      return;
    }
    if (_config.imuOnlyWakeConfirmOnUsableDoppler) {
      final v = fix.speed;
      if (v != null &&
          v >= motion.config.gnssMovingSpeedMps &&
          motion.config.isUsableDopplerSpeed(v, fix.speedAccuracy)) {
        _imuSecondSourceMet = true;
      }
    }
  }

  bool _imuOnlyFarJumpBlocked(LocationFix fix, int ts, double acc) {
    final c = _config;
    if (!c.imuOnlyWakeSecondSourceEnabled || c.imuOnlyWakeConfirmMs <= 0) {
      return false;
    }
    _pollImuSecondSource(fix, ts);
    if (!_imuSecondSourceRequired || _imuSecondSourceMet) return false;
    if (_pinHoldReleaseSatisfied(fix, ts, acc)) {
      _imuSecondSourceMet = true;
      return false;
    }
    final pin = _lastOutput ?? _lastGood;
    if (pin == null) return false;
    final d = haversineMeters(pin.latitude, pin.longitude, fix.latitude, fix.longitude);
    final near = math.max(c.lockReleaseMinDistanceMeters, acc * c.lockReleaseAccuracyFactor);
    return d > near;
  }

  void _armOnWake({required bool wasLocked, required int stillMsBefore}) {
    final wc = motion.wakeCount;
    if (wc < _wakeSeen) _wakeSeen = wc; // motion tracker was reset
    if (wc == _wakeSeen) return;
    _wakeSeen = wc;
    final source = motion.lastWakeSource;
    if (_config.imuOnlyWakeSecondSourceEnabled &&
        _config.imuOnlyWakeConfirmMs > 0 &&
        source == 'imu' &&
        stillMsBefore >= _config.imuOnlyWakeMinStillMs) {
      _imuSecondSourceRequired = true;
      _imuSecondSourceMet = false;
    } else if (source == 'activity' || source == 'doppler') {
      _imuSecondSourceMet = true;
    }
    if (!_config.wakeReleaseGateOnAnyWake) return;
    if (_config.lockReleaseSkipHopOnlyFromStill && !wasLocked) return;
    // A displacement wake comes from a validated moving trail; a geofence wake
    // already passed the large-radius checks (handled where it is taken).
    if (source == 'displacement' || source == 'geofence') return;
    _wakeSourceArmed = source;
    if (_config.lockReleaseGateEnabled && (_lastOutput ?? _lastGood) != null) {
      _releaseGateActive = true;
      _clearReleaseState();
    }
    if (_config.odometerSkipLockReleaseHop) _skipOdometerHop = true;
  }

  void _resetOdometerWindow(LocationFix at) {
    _odoAnchor = at;
    _odoPending = 0;
  }

  void _clearPendingHop() {
    _pendingHopMeters = 0;
    _pendingHopPin = null;
    _pendingHopRadius = 0;
    _pendingHopConfirms = 0;
  }

  /// Two consecutive accurate fixes that agree end the warm-up
  /// ([FilterConfig.warmUpFastAccuracyMeters]).
  bool _fastWarmUp(LocationFix fix, int ts, double acc) {
    final lim = _config.warmUpFastAccuracyMeters;
    // Session start only: after a gap or a re-initialisation the normal warm-up
    // keeps guarding against an indoor fix that happens to agree once.
    if (lim <= 0 || acc > lim || _sessionHasPublished) {
      _warmPrevFast = null;
      return false;
    }
    final p = _warmPrevFast;
    _warmPrevFast = fix;
    if (p == null) return false;
    final dt = ts - p.timestamp.millisecondsSinceEpoch;
    if (dt <= 0 || dt > 3000) return false;
    final pAcc = p.accuracy ?? lim;
    final d = haversineMeters(p.latitude, p.longitude, fix.latitude, fix.longitude);
    return d <= math.max(acc + pAcc, 5.0);
  }

  /// Records a raw fix whose GNSS speed says it is travelling
  /// ([FilterConfig.odometerHopMotionTrail]).
  void _noteTrailDoppler(LocationFix fix, int ts) {
    final c = _config;
    if (!c.odometerHopMotionTrail && !c.odometerBridgeGap) return;
    final win = c.odometerHopTrailWindowMs;
    while (_trailDopplerTs.isNotEmpty && ts - _trailDopplerTs.first > win) {
      _trailDopplerTs.removeAt(0);
    }
    final prev = _trailPrevRaw;
    _trailPrevRaw = fix;
    final v = fix.speed;
    if (v == null ||
        v < math.max(c.odometerHopTrailMinSpeedMps, motion.config.gnssMovingSpeedMps)) {
      return;
    }
    final va = fix.speedAccuracy;
    if (va != null && va >= 0 && v <= va) return;
    // The fix must also have moved like its Doppler says since the previous raw
    // fix: indoor GNSS can report a walking-pace speed while the phone lies still.
    if (prev == null) return;
    final dt = (ts - prev.timestamp.millisecondsSinceEpoch) / 1000.0;
    if (dt <= 0) return;
    final d = haversineMeters(prev.latitude, prev.longitude, fix.latitude, fix.longitude);
    final acc = fix.accuracy ?? c.fallbackAccuracyMeters;
    if (dt * 1000 <= c.odometerHopTrailStepMaxMs) {
      // Consecutive fixes: the step speed must match the Doppler (an indoor
      // ghost jumps far faster, a still phone not at all).
      final implied = d / dt;
      if (implied < 0.4 * v || implied > 2.5 * v + 2.0) return;
    } else {
      // After a sparse (low-power / probe) interval: a clear displacement that
      // the Doppler speed could have covered. The step speed is not compared:
      // the vehicle may have started part-way through the interval.
      if (d < math.max(2 * acc, 15.0) || d > v * dt + 2 * acc) return;
    }
    _trailDopplerTs.add(ts);
  }

  /// A recent moving-Doppler trail exists at [ts].
  bool _hasMotionTrail(int ts, {int? after}) {
    final c = _config;
    if (c.odometerHopTrailMinFixes <= 0) return false;
    final win = c.odometerHopTrailWindowMs;
    var n = 0;
    for (final t in _trailDopplerTs) {
      if (t <= ts && ts - t <= win && (after == null || t > after)) n++;
    }
    return n >= c.odometerHopTrailMinFixes;
  }

  /// Distance currently held back by [FilterConfig.odometerConfirmLargeHop]
  /// (0 when nothing is pending). Not yet part of [odometer].
  double get pendingOdometerMeters => _pendingHopMeters;

  void _addOdometer(LocationFix out, [LocationFix? raw]) {
    final c = _config;
    final pin = _pendingHopPin;
    if (pin != null) {
      final d = haversineMeters(pin.latitude, pin.longitude, out.latitude, out.longitude);
      if (d <= _pendingHopRadius) {
        // Back near where we were before the hop: it was a bad fix, not travel.
        _clearPendingHop();
      } else {
        _pendingHopConfirms++;
        if (_pendingHopConfirms >= c.odometerLargeHopConfirmFixes) {
          _odometer += _pendingHopMeters;
          _clearPendingHop();
        }
      }
    }
    final before = _odometer;
    _largeHopPin = null;
    _largeHopTrail = false;
    _addOdometerCore(out, raw);
    final hopPin = _largeHopPin;
    final trail = _largeHopTrail;
    _largeHopPin = null;
    _largeHopTrail = false;
    if (hopPin != null && c.odometerConfirmLargeHop && c.odometerLargeHopConfirmFixes > 0) {
      final credited = _odometer - before;
      if (credited > 0) {
        _odometer = before;
        _pendingHopMeters += credited;
        _pendingHopPin = hopPin;
        // A trail hop may be shorter than the skip cap: use half the hop so the
        // next fixes of a real departure do not count as "back near the pin".
        _pendingHopRadius = trail
            ? math.max(5.0, _largeHopDist * 0.5)
            : math.max(c.odometerSkipHopMaxMeters, _largeHopDist * 0.5);
        _pendingHopConfirms = 0;
      }
    }
  }

  void _addOdometerCore(LocationFix out, [LocationFix? raw]) {
    final c = _config;
    final ts = out.timestamp.millisecondsSinceEpoch;
    final bridgePin = _gapBridgePin;
    if (bridgePin != null) {
      // A gap bridge waiting for motion evidence ([FilterConfig.odometerGapBridgeConfirmMs]).
      if (ts > _gapBridgeDeadlineMs) {
        _clearGapBridgeWait();
      } else if (motion.state(ts) != MotionState.still &&
          (_hasMotionTrail(ts, after: _gapBridgeArrival!.timestamp.millisecondsSinceEpoch - 1) ||
              _gapDopplerEvidence(raw))) {
        final arrival = _gapBridgeArrival!;
        _odometer += haversineMeters(
          bridgePin.latitude,
          bridgePin.longitude,
          arrival.latitude,
          arrival.longitude,
        );
        _clearGapBridgeWait();
      }
    }
    if (_postGapNoCredit) {
      _postGapNoCredit = false;
      if (_gapPin == null && _lastOutput != null) {
        _skipOdometerHop = false;
        _resetOdometerWindow(out);
        return;
      }
    }
    final gapPin = _gapPin;
    if (gapPin != null && (_lastOutput == null || _gapAwaitAccurate)) {
      // First (accurate) published point after a gap reset ([FilterConfig.odometerBridgeGap]).
      final cap = c.odometerAccuracyThresholdMeters;
      final acc = out.accuracy ?? double.infinity;
      final accOk = cap <= 0 || acc <= cap;
      if (!accOk && c.odometerGapBridgeAwaitAccurate) {
        // A coarse first point does not consume the bridge
        // ([FilterConfig.odometerGapBridgeAwaitAccurate]).
        final since = _gapAwaitSinceMs ??= ts;
        if (ts - since <= c.odometerGapBridgeAwaitMs) {
          _gapAwaitAccurate = true;
          _resetOdometerWindow(out);
          return;
        }
      }
      // After a deferred (coarse) first point, the motion evidence must come from
      // fixes after it: a Doppler blip on the coarse fix itself is not enough.
      final deferredSince = _gapAwaitAccurate ? _gapAwaitSinceMs : null;
      _gapPin = null;
      _gapAwaitAccurate = false;
      _gapAwaitSinceMs = null;
      final dt = (ts - gapPin.timestamp.millisecondsSinceEpoch) / 1000.0;
      final hop = haversineMeters(gapPin.latitude, gapPin.longitude, out.latitude, out.longitude);
      final geometryOk =
          dt > 0 &&
          accOk &&
          hop > math.max(acc, c.odometerSkipHopMaxMeters * 0.25) &&
          hop / dt <= c.maxSpeedKmh / 3.6;
      // The post-gap trail must start after the first post-gap fix: a Doppler
      // blip on that (often coarse, held or deferred) fix alone is not travel.
      final after = math.max(deferredSince ?? 0, _gapFirstRawTs ?? 0);
      final evidence =
          (after > 0 ? _hasMotionTrail(ts, after: after) : _hasMotionTrail(ts)) ||
          _gapTrail ||
          _gapDopplerEvidence(raw);
      _gapFirstRawTs = null;
      final ok = geometryOk && evidence && motion.state(ts) != MotionState.still;
      _gapTrail = false;
      if (ok) {
        _odometer += hop;
        _largeHopPin = gapPin;
        _largeHopDist = hop;
        _largeHopTrail = true;
      } else if (geometryOk && c.odometerGapBridgeConfirmMs > 0) {
        _gapBridgePin = gapPin;
        _gapBridgeArrival = out;
        _gapBridgeDeadlineMs = ts + c.odometerGapBridgeConfirmMs;
      }
      _resetOdometerWindow(out);
      return;
    }
    if (gapPin != null) {
      _gapPin = null;
      _gapTrail = false;
      _gapAwaitAccurate = false;
      _gapAwaitSinceMs = null;
    }
    if (_skipOdometerHop) {
      _skipOdometerHop = false;
      final prevOut = _lastOutput;
      // The skip exists to drop a residual indoor snap (tens of metres). A hop
      // larger than the cap is credited only with recent motion evidence or a
      // young pin ([FilterConfig.odometerSkipHopMaxPinAgeMs]).
      final hopCap = c.odometerSkipHopMaxMeters;
      var discard = hopCap <= 0;
      if (!discard && prevOut != null) {
        final hop = haversineMeters(
          prevOut.latitude,
          prevOut.longitude,
          out.latitude,
          out.longitude,
        );
        final trail = c.odometerHopMotionTrail && _hasMotionTrail(ts);
        if (hop <= hopCap) {
          discard = !trail;
          if (trail) {
            _largeHopPin = prevOut;
            _largeHopDist = hop;
            _largeHopTrail = true;
          }
        } else {
          final maxAge = c.odometerSkipHopMaxPinAgeMs;
          if (maxAge >= 0) {
            final age = ts - prevOut.timestamp.millisecondsSinceEpoch;
            final young = maxAge > 0 && age <= maxAge;
            final evidence = motion.hasRecentMotion(ts, withinMs: c.odometerMotionEvidenceWindowMs);
            discard = !young && !evidence;
          }
          // maxAge < 0: 0.13.3 behaviour, any hop above the cap is credited.
          if (discard && trail) discard = false;
          if (!discard) {
            _largeHopPin = prevOut;
            _largeHopDist = hop;
            _largeHopTrail = trail;
          }
        }
      }
      if (discard) {
        _resetOdometerWindow(out);
        return;
      }
    }
    final cap = c.odometerAccuracyThresholdMeters;
    final acc = out.accuracy ?? double.infinity;
    if (cap > 0 && acc > cap) return;
    final prev = _lastOutput;
    if (prev == null) {
      _resetOdometerWindow(out);
      return;
    }
    // A trail-confirmed hop ([FilterConfig.odometerHopMotionTrail]) skips the
    // Doppler-still hold and the Doppler cap: the arrival fix's speed says
    // nothing about the travel that already happened.
    var trailHop = _largeHopTrail && _largeHopPin != null;
    if (!trailHop &&
        c.odometerHopMotionTrail &&
        c.odometerHoldWhenDopplerStill &&
        raw != null &&
        raw.speed != null &&
        raw.speed! >= 0 &&
        raw.speed! < motion.config.gnssStillSpeedMps) {
      // A large step that the Doppler-still hold would drop (the car crept on
      // between sparse fixes and has just stopped again) is credited on a recent
      // moving-Doppler trail, through the large-hop confirmation.
      final step = haversineMeters(prev.latitude, prev.longitude, out.latitude, out.longitude);
      final accOut = out.accuracy ?? c.fallbackAccuracyMeters;
      if (step >= math.max(c.odometerSkipHopMaxMeters * 0.5, 2 * accOut) && _hasMotionTrail(ts)) {
        trailHop = true;
        _largeHopPin = prev;
        _largeHopDist = step;
        _largeHopTrail = true;
      }
    }
    if (c.odometerHoldWhenDopplerStill && raw != null && !trailHop) {
      final v = raw.speed;
      // A reported speed below the still threshold is enough: parked hops often
      // carry a poor speedAccuracy, which would fail isUsableDopplerSpeed and
      // otherwise credit an 80 m snap. Pedestrian gaits are exempt.
      if (v != null && v >= 0 && v < motion.config.gnssStillSpeedMps) {
        final act = motion.activity;
        final pedestrian = act != null && MotionTracker.isPedestrianActivity(act);
        if (!pedestrian) {
          _resetOdometerWindow(out);
          return;
        }
      }
    }
    if (c.odometerRequireMotionEvidence && !trailHop) {
      final state = motion.state(ts);
      var evidence =
          state == MotionState.unknown ||
          (state == MotionState.moving &&
              motion.hasRecentMotion(ts, withinMs: c.odometerMotionEvidenceWindowMs));
      if (evidence &&
          c.odometerVehicleNeedsSpeedOrImu &&
          state == MotionState.moving &&
          !_odometerVehicleEvidenceOk(raw, ts)) {
        evidence = false;
      }
      if (!evidence) {
        _resetOdometerWindow(out);
        return;
      }
    }
    var step = haversineMeters(prev.latitude, prev.longitude, out.latitude, out.longitude);
    if (c.odometerDopplerConsistency && raw != null && !trailHop) {
      final v = raw.speed;
      final va = raw.speedAccuracy;
      final usable =
          v != null && v >= 0 && (va == null || motion.config.isUsableDopplerSpeed(v, va));
      final dt = (ts - prev.timestamp.millisecondsSinceEpoch) / 1000.0;
      if (usable && dt > 0) {
        final limit = (v + (va ?? 0)) * dt + (raw.accuracy ?? out.accuracy ?? 0);
        if (step > limit) step = limit;
      }
    }
    final minNet = c.odometerMinNetDisplacementMeters;
    if (minNet <= 0) {
      _odometer += step;
      return;
    }
    final anchor = _odoAnchor ??= prev;
    _odoPending += step;
    final net = haversineMeters(anchor.latitude, anchor.longitude, out.latitude, out.longitude);
    final age = ts - anchor.timestamp.millisecondsSinceEpoch;
    if (net >= minNet) {
      var credit = age <= c.odometerNetWindowMs ? math.max(_odoPending, net) : net;
      if (c.odometerDopplerConsistency && raw != null && !trailHop) {
        final v = raw.speed;
        final va = raw.speedAccuracy;
        final usable =
            v != null && v >= 0 && (va == null || motion.config.isUsableDopplerSpeed(v, va));
        final dtA = age / 1000.0;
        if (usable && dtA > 0) {
          final limit = (v + (va ?? 0)) * dtA + (raw.accuracy ?? out.accuracy ?? 0);
          if (credit > limit) credit = limit;
        }
      }
      _odometer += credit;
      _resetOdometerWindow(out);
    } else if (age > c.odometerNetWindowMs) {
      // Stale wandering around one spot: drop the path, keep the anchor.
      _odoPending = 0;
    }
  }

  /// Vehicle activity counts as odometer evidence only with IMU motion or
  /// moving Doppler. Pedestrian gaits always count.
  bool _odometerVehicleEvidenceOk(LocationFix? raw, int ts) {
    final act = motion.activity;
    if (act == null || !MotionTracker.isVehicleActivity(act)) return true;
    if (MotionTracker.isPedestrianActivity(act)) return true;
    final imu = motion.lastImuRms;
    if (imu != null && imu >= motion.config.imuMotionRms) return true;
    final v = raw?.speed;
    final va = raw?.speedAccuracy;
    if (v != null &&
        v >= motion.config.gnssMovingSpeedMps &&
        (va == null || motion.config.isUsableDopplerSpeed(v, va))) {
      return true;
    }
    return false;
  }

  FilterResult _reject(FilterDecision d, LocationFix fix, String detail, [EkfStep? step]) {
    return FilterResult(d, _annotate(fix, d), null, step, _held(fix, decision: d), detail);
  }

  /// Last good filtered fix, aged: accuracy = acc + k * sqrt(age s) unless the
  /// phone is anchored (stationary) where the position stays reliable.
  LocationFix? _held(LocationFix fix, {FilterDecision decision = FilterDecision.rejectedJump}) {
    final ic = _indoor;
    final base = _lastOutput;
    if (!ic.enabled || !ic.holdEnabled || base == null) return null;
    final ts = fix.timestamp.millisecondsSinceEpoch;
    final age = ts - base.timestamp.millisecondsSinceEpoch;
    // An anchored (stationary) position does not expire: it is the best estimate for as long as
    // the anchor holds.
    if (age < 0 || (age > ic.holdMaxAgeMs && !(_anchored && base.stationary))) return null;
    final growth = base.stationary ? 0.0 : ic.holdAccuracyGrowth * math.sqrt(age / 1000.0);
    heldCount++;
    return _annotate(
      fix.copyWith(
        latitude: base.latitude,
        longitude: base.longitude,
        accuracy: (base.accuracy ?? 0) + growth,
        speed: base.stationary ? 0 : base.speed,
        bearing: base.bearing,
        filtered: true,
        rawLatitude: fix.latitude,
        rawLongitude: fix.longitude,
        rawAccuracy: fix.accuracy,
        quality: FixQuality.held,
        ageMs: age,
        stationary: base.stationary || motion.state(ts) == MotionState.still,
        motionState: motion.state(ts).name,
        activity: motion.activity,
      ),
      decision,
      raw: fix,
    );
  }

  FilterResult? _tryInitialCoarse(LocationFix fix, int ts, double acc, FilterDecision gate) {
    if (!_config.initialFixEnabled || _lastOutput != null) return null;
    if (_config.initialFixOnlyAtSessionStart && _sessionHasPublished) return null;
    final start = _sessionStartMs ?? ts;
    if (ts - start > _config.initialFixTimeoutMs) return null;
    if (!_isSoftGate(gate)) return null;
    if (acc > _config.initialFixMaxAccuracyMeters) return null;
    return _publishInitial(fix, ts, FilterDecision.initialCoarse);
  }

  bool _shouldRefineInitial(double acc) {
    if (!_config.initialFixEnabled || !_initialCoarseActive || _lastOutput == null) {
      return false;
    }
    if (acc.isInfinite) return false;
    return acc <= _config.initialFixRefineAccuracyMeters;
  }

  FilterResult _publishInitial(LocationFix fix, int ts, FilterDecision decision) {
    final acc = fix.accuracy ?? _config.fallbackAccuracyMeters;
    final asCoarse = decision == FilterDecision.initialCoarse;
    if (_config.ekfEnabled) {
      _ekf.reinitAt(
        latitude: fix.latitude,
        longitude: fix.longitude,
        accuracy: acc,
        timestampMs: ts,
        speed: fix.speed,
        speedAccuracy: fix.speedAccuracy,
        bearing: fix.bearing,
      );
    }
    if (_anchored) {
      _anchorLat = fix.latitude;
      _anchorLng = fix.longitude;
      _outside = 0;
      _trail.clear();
    }
    _startupHoldOrigin = null;
    _skipOdometerHop = true;
    _warmedUp = true;
    _initialCoarseActive = asCoarse;
    final out = fix.copyWith(
      filtered: true,
      rawLatitude: fix.latitude,
      rawLongitude: fix.longitude,
      rawAccuracy: fix.accuracy,
      quality: asCoarse ? FixQuality.coarse : _quality(fix, false),
      ageMs: 0,
      stationary: _anchored || motion.isStationaryLocked,
      motionState: motion.state(ts).name,
      activity: motion.activity,
    );
    _addOdometer(out, fix);
    final done = _annotate(out, decision, raw: fix);
    _sessionHasPublished = true;
    _lastOutput = done;
    if (!asCoarse) _lastGood = fix;
    final label = asCoarse
        ? 'initial coarse fix: hAcc ${acc.toStringAsFixed(1)} m (provisional, not odometered)'
        : 'initial pin refined to hAcc ${acc.toStringAsFixed(1)} m (hop not odometered)';
    return FilterResult(decision, _annotate(fix, decision), done, null, null, label);
  }

  /// Hold an otherwise-accepted fix that has already left the first published
  /// cluster while start-in-still is still pending. Same-spot / near-origin
  /// fixes fall through so warm-up and the fast-anchor path can finish.
  bool _startupHoldFar(LocationFix fix, int ts) {
    if (!motion.shouldStartupHold(ts)) {
      _startupHoldOrigin = null;
      return false;
    }
    _startupHoldOrigin ??= _lastOutput ?? _lastGood;
    final origin = _startupHoldOrigin;
    if (origin == null) return false;
    final r = _config.lockReleaseMinDistanceMeters;
    return haversineMeters(origin.latitude, origin.longitude, fix.latitude, fix.longitude) > r;
  }

  FilterResult? _startupHoldIfFar(LocationFix fix, int ts) {
    if (!_startupHoldFar(fix, ts)) return null;
    return _pin(
      fix,
      decision: FilterDecision.startupHold,
      detail: 'startup hold: waiting for still or motion',
    );
  }

  void _clearGapBridgeWait() {
    _gapFirstRawTs = null;
    _gapAwaitAccurate = false;
    _gapAwaitSinceMs = null;
    _gapBridgePin = null;
    _gapBridgeArrival = null;
    _gapBridgeDeadlineMs = 0;
  }

  /// A usable moving GNSS speed on [raw] ([FilterConfig.odometerGapBridgeDopplerEvidence]).
  bool _gapDopplerEvidence(LocationFix? raw) {
    if (!_config.odometerGapBridgeDopplerEvidence || raw == null) return false;
    final v = raw.speed;
    if (v == null) return false;
    final minV = math.max(_config.odometerGapBridgeMinSpeedMps, motion.config.gnssMovingSpeedMps);
    if (v < minV) return false;
    final va = raw.speedAccuracy;
    return va == null || va <= 0 || motion.config.isUsableDopplerSpeed(v, va);
  }

  void _endPostGap() {
    _postGapSinceMs = null;
    _postGapRef = null;
    _postGapBuf.clear();
    _postGapNoCredit = false;
  }

  /// [FilterConfig.postGapConfirmEnabled]: holds the stop position while a far
  /// fix after a long gap is not yet confirmed by agreeing fixes.
  FilterResult? _postGapHold(LocationFix fix, int ts, double acc) {
    final c = _config;
    final since = _postGapSinceMs;
    final ref = _postGapRef;
    if (!c.postGapConfirmEnabled || since == null || ref == null) return null;
    if (ts - since > c.postGapConfirmWindowMs || c.postGapConfirmFixes <= 1) {
      _endPostGap();
      return null;
    }
    final d = haversineMeters(ref.latitude, ref.longitude, fix.latitude, fix.longitude);
    if (d <= math.max(c.postGapConfirmMinMeters, c.postGapConfirmAccuracyFactor * acc)) {
      _endPostGap();
      return null;
    }
    if (c.postGapConfirmTrustDoppler &&
        fix.accuracy != null &&
        acc <= c.postGapConfirmTrustAccuracyMeters) {
      final v = fix.speed;
      final va = fix.speedAccuracy;
      if (v != null &&
          va != null &&
          va > 0 &&
          v >= math.max(2.0, motion.config.gnssMovingSpeedMps) &&
          motion.config.isUsableDopplerSpeed(v, va)) {
        _endPostGap();
        return null;
      }
    }
    if (_postGapBuf.isNotEmpty) {
      final last = _postGapBuf.last;
      final dt = (ts - last.timestamp.millisecondsSinceEpoch) / 1000.0;
      final step = haversineMeters(last.latitude, last.longitude, fix.latitude, fix.longitude);
      final near = math.max(c.postGapConfirmAgreeMeters, (last.accuracy ?? acc) + acc);
      final agree = step <= near || (dt > 0 && step / dt <= c.postGapConfirmMaxSpeedMps);
      if (!agree) _postGapBuf.clear();
    }
    _postGapBuf.add(fix);
    if (_postGapBuf.length >= c.postGapConfirmFixes) {
      final firstTs = _postGapBuf.first.timestamp.millisecondsSinceEpoch;
      _endPostGap();
      // Agreement alone shows where the phone is, not that it travelled: the
      // hop from the stop is odometered only on a moving-Doppler trail after
      // the first held fix (or by the gap bridge after a reset).
      _postGapNoCredit = !_hasMotionTrail(ts, after: firstTs);
      return null;
    }
    postGapHoldCount++;
    return _holdAt(
      ref,
      fix,
      FilterDecision.postGapHold,
      'post-gap: ${d.toStringAsFixed(0)} m from the stop, '
      '${_postGapBuf.length}/${c.postGapConfirmFixes} agreeing fixes',
    );
  }

  /// Re-emits [ref] as the held point for [fix] (does not change the output).
  FilterResult _holdAt(LocationFix ref, LocationFix fix, FilterDecision decision, String detail) {
    final ts = fix.timestamp.millisecondsSinceEpoch;
    final held = _annotate(
      ref.copyWith(
        timestamp: fix.timestamp,
        rawLatitude: fix.latitude,
        rawLongitude: fix.longitude,
        rawAccuracy: fix.accuracy,
        quality: FixQuality.held,
        ageMs: ts - ref.timestamp.millisecondsSinceEpoch,
        motionState: motion.state(ts).name,
        activity: motion.activity,
      ),
      decision,
      raw: fix,
    );
    heldCount++;
    return FilterResult(decision, _annotate(fix, decision), null, null, held, detail);
  }

  void _clearReloc() {
    _relocBuf.clear();
    _relocNearTs = null;
    _relocFarSinceTs = null;
    _relocDopplerEvidence = false;
    _relocMotionEvidence = false;
    _relocNearEpisode = false;
    _relocNearGapMs = null;
  }

  /// Weighted centre (lat, lng) and best accuracy of the relocation run.
  (double, double, double) _relocCentre() {
    var sw = 0.0;
    var lat = 0.0;
    var lng = 0.0;
    var best = double.infinity;
    for (final f in _relocBuf) {
      final a = math.max(f.accuracy ?? _config.lockRelocateMaxAccuracyMeters, 1.0);
      final w = 1 / (a * a);
      sw += w;
      lat += f.latitude * w;
      lng += f.longitude * w;
      if (a < best) best = a;
    }
    return (lat / sw, lng / sw, best);
  }

  bool _relocAgrees() {
    final (lat, lng, _) = _relocCentre();
    final r = _config.lockRelocateClusterMeters;
    for (final f in _relocBuf) {
      if (haversineMeters(lat, lng, f.latitude, f.longitude) > r) return false;
    }
    return true;
  }

  /// [FilterConfig.lockRelocateEnabled]: moves a locked pin onto a run of
  /// agreeing accurate far fixes. Returns null when the pin stays.
  FilterResult? _maybeRelocate(LocationFix fix, int ts, double acc, bool coarse) {
    final c = _config;
    if (!c.lockRelocateEnabled || c.lockRelocateMinFixes <= 0) return null;
    final pin = _lastOutput;
    if (pin == null) {
      _relocBuf.clear();
      return null;
    }
    final d = haversineMeters(pin.latitude, pin.longitude, fix.latitude, fix.longitude);
    final nearMin = c.lockRelocateNearMinDistanceMeters;
    final nearOn = nearMin > 0 && nearMin < c.lockRelocateMinDistanceMeters;
    // With the short rule on, "near the pin" is within nearMin; otherwise within the long rule.
    if (d <= (nearOn ? nearMin : c.lockRelocateMinDistanceMeters)) {
      // Near the pin: the teleport guard measures from here.
      _relocNearTs = ts;
      _relocFarSinceTs = null;
      _relocDopplerEvidence = false;
      _relocMotionEvidence = false;
      _relocNearEpisode = false;
      _relocBuf.clear();
      return null;
    }
    if (_relocFarSinceTs == null) {
      // A far episode begins: short relocation only after an unobserved interval
      // (a walk between sparse fixes appears as a jump; indoor drift grows at 1 Hz).
      // The last accurate fix before the gap must have agreed with the pin: a
      // cluster already seen drifting away at 1 Hz is not a walk (7 Dec 18:10 WIB).
      _relocNearEpisode =
          nearOn && _prevObsNear && _obsGapMs != null && _obsGapMs! >= c.lockRelocateNearMinGapMs;
      _relocNearGapMs = _relocNearEpisode ? _obsGapMs : null;
    }
    final shortBand = d <= c.lockRelocateMinDistanceMeters;
    if (shortBand) {
      final sats = fix.usedInFix;
      final nearQuality =
          !coarse &&
          fix.accuracy != null &&
          acc <= c.lockRelocateNearMaxAccuracyMeters &&
          (c.lockRelocateNearMinSatellites <= 0 ||
              sats == null ||
              sats >= c.lockRelocateNearMinSatellites);
      if (!_relocNearEpisode) {
        // Continuous observation: the 150 m rule applies and this fix is "near"
        // as in 0.13.5 (the teleport guard measures from here).
        _relocNearTs = ts;
        _relocFarSinceTs = null;
        _relocDopplerEvidence = false;
        _relocMotionEvidence = false;
        _relocBuf.clear();
        return null;
      }
      _relocFarSinceTs ??= ts;
      if (d <= math.max(nearMin, c.lockRelocateAccuracyFactor * acc) || !nearQuality) {
        // Inside its own accuracy radius or not accurate enough: neither counts nor breaks.
        _noteRelocEvidence(fix, ts, acc, coarse);
        return null;
      }
    } else if (d <= math.max(c.lockRelocateMinDistanceMeters, c.lockRelocateAccuracyFactor * acc)) {
      _relocBuf.clear();
      return null;
    }
    _relocFarSinceTs ??= ts;
    _noteRelocEvidence(fix, ts, acc, coarse);
    // An inaccurate fix neither counts nor breaks the run.
    if (coarse || fix.accuracy == null || acc > c.lockRelocateMaxAccuracyMeters) return null;
    final prevBufTs = _relocBuf.isEmpty ? null : _relocBuf.last.timestamp.millisecondsSinceEpoch;
    _relocBuf.add(fix);
    var span = c.lockRelocateMaxSpanMs;
    if (c.lockRelocateSpanIntervalFactor > 0 && prevBufTs != null && c.lockRelocateMinFixes > 1) {
      // Sparse fixes (low power, probes): the run may span (n - 1) intervals.
      final scaled =
          (c.lockRelocateSpanIntervalFactor * (c.lockRelocateMinFixes - 1) * (ts - prevBufTs))
              .round();
      span = math.max(span, math.min(scaled, math.max(c.lockRelocateMaxSpanLimitMs, span)));
    }
    while (_relocBuf.isNotEmpty && ts - _relocBuf.first.timestamp.millisecondsSinceEpoch > span) {
      _relocBuf.removeAt(0);
    }
    while (_relocBuf.length > 1 && !_relocAgrees()) {
      _relocBuf.removeAt(0);
    }
    if (_relocBuf.length < c.lockRelocateMinFixes) return null;
    final (lat, lng, best) = _relocCentre();
    final moved = haversineMeters(pin.latitude, pin.longitude, lat, lng);
    if (c.lockRelocateMaxSpeedMps > 0) {
      // Teleport guard: how fast would the phone have had to move to get there?
      final nearTs = _relocNearTs ?? pin.timestamp.millisecondsSinceEpoch;
      final dt = ((_relocFarSinceTs ?? ts) - nearTs) / 1000.0;
      if (dt <= 0 || moved / dt > c.lockRelocateMaxSpeedMps) return null;
    }
    final n = _relocBuf.length;
    final nearGap = _relocNearGapMs;
    // Credit the distance only when the episode showed the phone moving:
    // stationary indoor fixes can agree on a point far from a stale pin.
    final credit =
        c.lockRelocateCreditOdometer &&
        (!c.lockRelocateCreditRequiresMotion || _relocHasMotionEvidence());
    _clearReloc();
    _relocNearTs = ts;
    if (c.ekfEnabled) {
      _ekf.reinitAt(latitude: lat, longitude: lng, accuracy: best, timestampMs: ts);
    }
    if (_anchored) {
      _anchorLat = lat;
      _anchorLng = lng;
      _outside = 0;
      _trail.clear();
      _far.clear();
    }
    final out = fix.copyWith(
      latitude: lat,
      longitude: lng,
      accuracy: best,
      speed: 0,
      filtered: true,
      rawLatitude: fix.latitude,
      rawLongitude: fix.longitude,
      rawAccuracy: fix.accuracy,
      quality: _quality(fix, false),
      ageMs: 0,
      stationary: true,
      motionState: motion.state(ts).name,
      activity: motion.activity,
    );
    _clearPendingHop();
    if (credit) _odometer += moved;
    _resetOdometerWindow(out);
    final done = _annotate(out, FilterDecision.relocated, raw: fix);
    _sessionHasPublished = true;
    _lastOutput = done;
    _lastGood = fix;
    _lastNearPinTs = ts;
    _geofenceBlocked = false;
    _geofenceFar = 0;
    _startupHoldOrigin = null;
    _clearReleaseState();
    _clearPinFarState();
    relocateCount++;
    return FilterResult(
      FilterDecision.relocated,
      _annotate(fix, FilterDecision.relocated),
      done,
      null,
      null,
      'lock relocated ${moved.toStringAsFixed(0)} m onto $n agreeing fixes'
      '${moved <= c.lockRelocateMinDistanceMeters ? ' (short, after ${((nearGap ?? 0) / 1000).round()} s unobserved)' : ''}'
      '${credit ? ' (odometered)' : (c.lockRelocateCreditOdometer ? ' (not odometered: no motion evidence)' : '')}',
    );
  }

  /// Records motion evidence of the current relocation episode: a usable
  /// Doppler speed of at least [FilterConfig.lockRelocateCreditMinSpeedMps] on
  /// an accurate fix with enough satellites (not a network fix with a made-up
  /// speed), or IMU / activity motion (the fix's own IMU RMS at or above
  /// [MotionConfig.dopplerWakeImuMinRms], or [MotionTracker.hasRecentMotion]).
  void _noteRelocEvidence(LocationFix fix, int ts, double acc, bool coarse) {
    final c = _config;
    final v = fix.speed;
    final sats = fix.usedInFix;
    final minSats = c.lockReleaseFarDopplerMinSatellites;
    if (!coarse &&
        v != null &&
        v >= c.lockRelocateCreditMinSpeedMps &&
        acc <= c.lockRelocateMaxAccuracyMeters &&
        (minSats <= 0 || sats == null || sats >= minSats) &&
        motion.config.isUsableDopplerSpeed(v, fix.speedAccuracy)) {
      _relocDopplerEvidence = true;
    }
    final imu = fix.imuRms;
    if ((imu != null && imu >= motion.config.dopplerWakeImuMinRms) ||
        motion.hasRecentMotion(ts, withinMs: c.lockRelocateCreditMotionWindowMs)) {
      _relocMotionEvidence = true;
    }
  }

  bool _relocHasMotionEvidence() => _relocDopplerEvidence || _relocMotionEvidence;

  bool _shouldPin(int ts) => motion.config.stationaryLockEnabled && motion.isStationaryLocked;

  /// Re-emit the last published point; do not let this raw fix move the output.
  FilterResult _pin(
    LocationFix fix, {
    FilterDecision decision = FilterDecision.pinned,
    String detail = 'stationary lock: position pinned',
  }) {
    final held = _held(fix, decision: decision);
    if (held == null && _lastOutput != null) {
      // Hold disabled or expired: still pin by copying the last output.
      final ts = fix.timestamp.millisecondsSinceEpoch;
      final pin = _annotate(
        _lastOutput!.copyWith(
          timestamp: fix.timestamp,
          rawLatitude: fix.latitude,
          rawLongitude: fix.longitude,
          rawAccuracy: fix.accuracy,
          quality: FixQuality.held,
          ageMs: ts - _lastOutput!.timestamp.millisecondsSinceEpoch,
          stationary: true,
          motionState: motion.state(ts).name,
          activity: motion.activity,
        ),
        decision,
        raw: fix,
      );
      return FilterResult(decision, _annotate(fix, decision), null, null, pin, detail);
    }
    // Pin or startup hold with no published point yet: accept this first good
    // fix as the origin, then later raws are held against it.
    if (held == null && _lastOutput == null) {
      final first = _finish(fix, null, (fix.accuracy ?? 0) > _config.degradedAccuracyMeters);
      return FilterResult(decision, _annotate(fix, decision), first, null, null, detail);
    }
    return FilterResult(decision, _annotate(fix, decision), null, null, held, detail);
  }

  bool _releaseSatisfied(LocationFix fix, int ts, double acc) {
    final pin = _lastOutput ?? _lastGood;
    if (pin == null) return true;
    final d = haversineMeters(pin.latitude, pin.longitude, fix.latitude, fix.longitude);
    final near = math.max(
      _config.lockReleaseMinDistanceMeters,
      acc * _config.lockReleaseAccuracyFactor,
    );
    if (d <= near) {
      if (_config.pinPublishedWhileLocked) {
        // Still at the pin: keep holding it. A consistent trail, the vehicle
        // fast path, or a pin-hold release (distance / max-hold / IMU) can
        // still release from here (fall through).
      } else {
        _clearReleaseState();
        return true;
      }
    }
    if (_pinHoldReleaseSatisfied(fix, ts, acc)) {
      _clearReleaseState();
      return true;
    }
    if (_config.lockReleaseVehicleFastWake && _fastVehicleRelease(fix, ts, acc)) {
      _clearReleaseState();
      return true;
    }
    final maxMps = _config.maxImpliedSpeedMps > 0
        ? _config.maxImpliedSpeedMps
        : _config.maxSpeedKmh / 3.6;
    final minMps = motion.config.gnssMovingSpeedMps > 0 ? motion.config.gnssMovingSpeedMps : 0.7;
    // Prefer the trail, but a stale trail is treated as empty so its fix is not
    // dropped. With `lockReleaseFromPreviousRaw` off this measures from the pin
    // (0.13.1 behaviour); with it on, from the previous raw fix (or a seed).
    LocationFix? prev;
    final fromPrevRaw = _config.lockReleaseFromPreviousRaw;
    if (_releaseTrail.isNotEmpty) {
      final last = _releaseTrail.last;
      if (ts - last.timestamp.millisecondsSinceEpoch > _config.lockReleasePrevRawMaxAgeMs) {
        _releaseTrail.clear();
        prev = fromPrevRaw ? (_prevRawForRelease(ts) ?? _seedForRelease(ts)) : pin;
        if (prev == null) {
          _releaseSeed = fix; // seed only, not a valid step
          return false;
        }
      } else {
        prev = last;
      }
    } else {
      prev = fromPrevRaw ? (_prevRawForRelease(ts) ?? _seedForRelease(ts)) : pin;
      if (prev == null) {
        // A seed is never a valid step, so the trail still needs the full
        // lockReleaseMinFixes valid steps.
        _releaseSeed = fix;
        return false;
      }
    }
    final dt = (ts - prev.timestamp.millisecondsSinceEpoch) / 1000.0;
    // Out-of-order fixes keep the trail: the next fix still measures from it.
    if (dt <= 0) return false;
    final step = haversineMeters(prev.latitude, prev.longitude, fix.latitude, fix.longitude);
    final implied = step / dt;
    if (implied < minMps || implied > maxMps) {
      _clearReleaseState();
      return false;
    }
    _releaseTrail.add(fix);
    return _releaseTrail.length >= _config.lockReleaseMinFixes;
  }

  /// The previous raw fix, when it is a valid reference for a release step:
  /// option enabled, accuracy within [FilterConfig.lockReleaseMaxAccuracyMeters]
  /// and age within [FilterConfig.lockReleasePrevRawMaxAgeMs]. Never the fix
  /// currently being processed (`process()` assigns `_prevRawFix` before the gate).
  LocationFix? _prevRawForRelease(int ts) {
    if (!_config.lockReleaseFromPreviousRaw) return null;
    final p = _prevRawFix;
    if (p == null) return null;
    return _releaseRefUsable(p, ts) ? p : null;
  }

  /// The seed captured earlier in this release attempt, when it is still a valid
  /// reference (accuracy + age). null means "seed this fix instead".
  LocationFix? _seedForRelease(int ts) {
    final seed = _releaseSeed;
    if (seed == null) return null;
    return _releaseRefUsable(seed, ts) ? seed : null;
  }

  /// true when [p] can be the previous point of a release step: accuracy within
  /// [FilterConfig.lockReleaseMaxAccuracyMeters] and age within
  /// [FilterConfig.lockReleasePrevRawMaxAgeMs].
  bool _releaseRefUsable(LocationFix p, int ts) {
    final a = p.accuracy ?? double.infinity;
    if (a > _config.lockReleaseMaxAccuracyMeters) return false;
    final age = ts - p.timestamp.millisecondsSinceEpoch;
    return age >= 0 && age <= _config.lockReleasePrevRawMaxAgeMs;
  }

  /// Fast vehicle release from Doppler. `speedAccuracy` <= 0 is treated as missing
  /// (many Android plugins send 0 instead of null), so `speed >= factor * 0` cannot
  /// pass falsely. A soft veto applies while the OS still says still and the IMU is
  /// quiet, but only when Doppler is weak, so a real departure is not delayed.
  bool _fastVehicleRelease(LocationFix fix, int ts, double acc) {
    if (acc > _config.lockReleaseMaxAccuracyMeters) {
      _clearFastStreak();
      return false;
    }
    final v = fix.speed;
    final va = (fix.speedAccuracy != null && fix.speedAccuracy! > 0) ? fix.speedAccuracy : null;
    final act = motion.activity;
    // Doppler is weak when speedAccuracy is missing or the speed is below ~2 sigma.
    final weak = va == null || v == null || v < 2 * _config.lockReleaseFastSpeedAccFactor * va;
    if (weak && act != null && (act == 'still' || act == 'stationary') && motion.imuStill) {
      _clearFastStreak();
      return false;
    }
    if (v == null || v < _config.lockReleaseFastSpeedMps) {
      _clearFastStreak();
      return false;
    }
    final usable = va == null || v >= _config.lockReleaseFastSpeedAccFactor * va;
    if (!usable) {
      _clearFastStreak();
      return false;
    }
    if (_fastLastTs != null && ts - _fastLastTs! > _config.lockReleaseFastMaxGapMs) {
      _fastDopplerStreak = 0;
    }
    _fastDopplerStreak++;
    _fastLastTs = ts;
    if (va == null) {
      // No speed accuracy: always require the full streak (no activity shortcut).
      return _fastDopplerStreak >= _config.lockReleaseFastMinFixes;
    }
    if (_fastDopplerStreak >= _config.lockReleaseFastMinFixes) return true;
    return act != null && MotionTracker.isVehicleActivity(act);
  }

  void _clearFastStreak() {
    _fastDopplerStreak = 0;
    _fastLastTs = null;
  }

  /// Clears the release trail, its seed and the fast-path streak. Called on every
  /// path that ends a release attempt (reset, gap, near / fast / trail release and
  /// an invalid implied step), so a leftover seed cannot leak into the next cycle.
  void _clearReleaseState() {
    _releaseTrail.clear();
    _releaseSeed = null;
    _clearFastStreak();
    // Pin-far streaks are not cleared here: an invalid trail step must not
    // wipe a distance / max-hold / IMU release that is still accumulating.
  }

  void _clearPinFarState() {
    _pinFarStreak = 0;
    _pinFarSince = null;
    _pinImuFarStreak = 0;
    _pinFarSeq = -1;
  }

  double _pinDistanceRadius(double acc) {
    final c = _config;
    return math.max(c.pinDistanceReleaseMeters, acc * c.pinDistanceReleaseAccuracyFactor);
  }

  void _updatePinFarState(LocationFix fix, int ts, double acc) {
    if (_pinFarSeq == _fixSeq) return;
    _pinFarSeq = _fixSeq;
    final pin = _lastOutput ?? _lastGood;
    if (pin == null) {
      _clearPinFarState();
      return;
    }
    final d = haversineMeters(pin.latitude, pin.longitude, fix.latitude, fix.longitude);
    final farR = _pinDistanceRadius(acc);
    if (d <= farR) {
      _pinFarStreak = 0;
      _pinFarSince = null;
    } else {
      _pinFarStreak++;
      _pinFarSince ??= ts;
    }
    final near = math.max(
      _config.lockReleaseMinDistanceMeters,
      acc * _config.lockReleaseAccuracyFactor,
    );
    final rms = fix.imuRms ?? 0;
    if (d > near && rms >= motion.config.imuMotionRms) {
      _pinImuFarStreak++;
    } else {
      _pinImuFarStreak = 0;
    }
  }

  /// Distance, max-hold, or IMU-sustained release while [FilterConfig.pinPublishedWhileLocked]
  /// is holding the published point. Does not require Doppler or activity agreement.
  bool _pinHoldReleaseSatisfied(LocationFix fix, int ts, double acc) {
    if (!_config.pinPublishedWhileLocked) return false;
    _updatePinFarState(fix, ts, acc);
    final c = _config;
    if (c.pinDistanceReleaseEnabled &&
        c.pinDistanceReleaseMinFixes > 0 &&
        _pinFarStreak >= c.pinDistanceReleaseMinFixes) {
      return true;
    }
    if (c.pinMaxHoldMs > 0 && _pinFarSince != null && ts - _pinFarSince! >= c.pinMaxHoldMs) {
      return true;
    }
    if (c.pinImuReleaseEnabled &&
        c.pinImuReleaseMinFixes > 0 &&
        _pinImuFarStreak >= c.pinImuReleaseMinFixes) {
      return true;
    }
    if (_farDopplerRelease(fix, ts, acc)) return true;
    return false;
  }

  /// Usable Doppler at or above [FilterConfig.lockReleaseFastSpeedMps] and at
  /// least [FilterConfig.lockReleaseFarDopplerMeters] from the published pin.
  bool _farDopplerRelease(LocationFix fix, int ts, double acc) {
    final minD = _config.lockReleaseFarDopplerMeters;
    if (minD <= 0 || !_config.lockReleaseVehicleFastWake) return false;
    final v = fix.speed;
    if (v == null || v < _config.lockReleaseFastSpeedMps) return false;
    if (!motion.config.isUsableDopplerSpeed(v, fix.speedAccuracy)) return false;
    // A coarse network fix can carry a fused speed (8 Dec 2026: 70 m, 0
    // satellites, 23.8 m/s indoors). Only trust a GNSS-quality fix.
    final maxAcc = _config.lockReleaseFarDopplerMaxAccuracyMeters;
    if (maxAcc > 0 && acc > maxAcc) return false;
    final minSats = _config.lockReleaseFarDopplerMinSatellites;
    final sats = fix.usedInFix;
    if (minSats > 0 && sats != null && sats < minSats) return false;
    final pin = _lastOutput ?? _lastGood;
    if (pin == null) return false;
    final d = haversineMeters(pin.latitude, pin.longitude, fix.latitude, fix.longitude);
    final factor = _config.lockReleaseFarDopplerAccuracyFactor;
    return d >= math.max(minD, factor > 0 ? factor * acc : 0.0);
  }

  /// Wake a still lock on a far, usable Doppler fix (see [_farDopplerRelease]).
  void _maybeFarDopplerWake(LocationFix fix, int ts) {
    if (!motion.isStationaryLocked) return;
    final acc = fix.accuracy ?? 0;
    if (_farDopplerRelease(fix, ts, acc)) {
      motion.onFarDopplerWake(ts: ts);
    }
  }

  /// Large-radius fallback when activity recognition is unavailable or silent.
  /// Requires a plausible implied speed from the pinned point (not a teleport)
  /// and [MotionConfig.stationaryRadiusMinFixes] consecutive fixes beyond the radius.
  void _maybeGeofenceWake(LocationFix fix, int ts, double acc) {
    if (!motion.geofenceFallbackAllowed(ts) || _geofenceBlocked) {
      if (!motion.geofenceFallbackAllowed(ts)) _geofenceFar = 0;
      if (_geofenceBlocked) _geofenceFar = 0;
      return;
    }
    final pin = _lastOutput ?? _lastGood;
    if (pin == null) {
      _geofenceFar = 0;
      return;
    }
    final d = haversineMeters(pin.latitude, pin.longitude, fix.latitude, fix.longitude);
    final cap = motion.config.stationaryRadiusMeters;
    if (d <= cap) {
      _geofenceFar = 0;
      return;
    }
    final maxMps = _config.maxImpliedSpeedMps > 0
        ? _config.maxImpliedSpeedMps
        : _config.maxSpeedKmh / 3.6;
    final prev = _prevRawFix;
    if (prev != null) {
      final stepDt = (ts - prev.timestamp.millisecondsSinceEpoch) / 1000.0;
      if (stepDt > 0) {
        final step = haversineMeters(prev.latitude, prev.longitude, fix.latitude, fix.longitude);
        // A single raw sample that teleports cannot take the geofence fallback.
        if (step / stepDt > maxMps) {
          _geofenceFar = 0;
          // A teleport on the way to a far cluster cannot later count as a
          // slow drive from the last time we were at the pin.
          _geofenceBlocked = true;
          return;
        }
      }
    }
    final pinTs = _lastNearPinTs ?? pin.timestamp.millisecondsSinceEpoch;
    final dt = (ts - pinTs) / 1000.0;
    if (dt <= 0) {
      _geofenceFar = 0;
      return;
    }
    final implied = d / dt;
    // Overall motion from the last time we were at the pin (not a stale
    // published timestamp after a teleport already happened).
    if (implied > maxMps || implied < motion.config.gnssMovingSpeedMps) {
      _geofenceFar = 0;
      return;
    }
    final accCap = _config.odometerAccuracyThresholdMeters;
    if (accCap > 0 && acc > accCap) return; // not usable, keep the run
    _geofenceFar++;
    if (_geofenceFar >= motion.config.stationaryRadiusMinFixes) {
      _geofenceFar = 0;
      _anchored = false;
      _outside = 0;
      _trail.clear();
      _ekf.reinitAt(
        latitude: fix.latitude,
        longitude: fix.longitude,
        accuracy: acc,
        timestampMs: ts,
        speed: fix.speed,
        speedAccuracy: fix.speedAccuracy,
        bearing: fix.bearing,
      );
      motion.onGeofenceExit(ts: ts);
    }
  }

  LocationFix _annotate(LocationFix fix, FilterDecision decision, {LocationFix? raw}) {
    final src = raw ?? fix;
    return fix.copyWith(
      activity: motion.activity ?? fix.activity,
      activityConfidence: motion.activityConfidence ?? fix.activityConfidence,
      distanceToAnchor: distanceFromAnchor(src),
      leavingAnchor: leavingAnchor,
      filterDecision: decision.name,
      odometer: _odometer,
      wakeSource: motion.currentWakeSource(fix.timestamp.millisecondsSinceEpoch),
    );
  }

  void _pushAccuracy(double a) {
    _recentAccuracy.add(a);
    if (_recentAccuracy.length > 10) _recentAccuracy.removeAt(0);
  }

  void _clearSpikeState() {
    _spikeBuffer.clear();
    _spikeRejects = 0;
    _spikeLastSeq = -1;
  }

  /// true when a run of spike-rejected fixes should be accepted: either
  /// [FilterConfig.spikeAgreeFixes] consecutive fixes agree in accuracy **and**
  /// move plausibly (a smooth accuracy rise, not a position hop), or the rejection
  /// streak outlasted [FilterConfig.spikeMaxConsecutiveRejects] (a steadily rising
  /// accuracy never agrees). Every candidate must stay within
  /// [FilterConfig.spikeAgreeMaxAccuracyMeters], so a stable indoor 50 m cluster is
  /// never accepted just because it agrees.
  bool _spikeAgreed(LocationFix fix, double acc) {
    final c = _config;
    if (acc > c.spikeAgreeMaxAccuracyMeters) return false;
    if (c.spikeMaxConsecutiveRejects > 0 && _spikeRejects > c.spikeMaxConsecutiveRejects) {
      return true;
    }
    if (c.spikeAgreeFixes <= 0 || _spikeBuffer.length < c.spikeAgreeFixes) return false;
    final accs = [for (final f in _spikeBuffer) f.accuracy ?? double.infinity];
    if (accs.any((a) => a > c.spikeAgreeMaxAccuracyMeters)) return false;
    final lo = accs.reduce(math.min);
    final hi = accs.reduce(math.max);
    if (lo <= 0 || hi / lo > c.spikeAgreeRatio) return false;
    final maxMps = c.maxImpliedSpeedMps > 0 ? c.maxImpliedSpeedMps : c.maxSpeedKmh / 3.6;
    final minMps = motion.config.gnssMovingSpeedMps > 0 ? motion.config.gnssMovingSpeedMps : 0.7;
    for (var i = 1; i < _spikeBuffer.length; i++) {
      final a = _spikeBuffer[i - 1];
      final b = _spikeBuffer[i];
      final dt = (b.timestamp.millisecondsSinceEpoch - a.timestamp.millisecondsSinceEpoch) / 1000.0;
      if (dt <= 0) return false;
      final v = haversineMeters(a.latitude, a.longitude, b.latitude, b.longitude) / dt;
      if (v < minMps || v > maxMps) return false;
    }
    return true;
  }
}

class _Sample {
  const _Sample(this.lat, this.lng, this.acc, this.ts);
  final double lat;
  final double lng;
  final double acc;
  final int ts;
}

class _TrailSample {
  const _TrailSample(this.d, this.ts, this.lat, this.lng);
  final double d;
  final int ts;
  final double lat;
  final double lng;
}

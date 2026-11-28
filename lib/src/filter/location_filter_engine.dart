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

  /// A fresh filtered fix was produced (good / degraded / coarse).
  bool get accepted => output != null;

  /// A rejected raw fix (a real rejection, not warm-up / passthrough).
  bool get rejected => output == null && decision != FilterDecision.warmingUp;

  /// What should be published: the fresh fix, otherwise the held one.
  LocationFix? get emitted => output ?? held;

  /// Serializes this FilterResult to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {
    'decision': decision.name,
    'raw': raw.toMap(),
    'output': output?.toMap(),
    'held': held?.toMap(),
    if (detail != null) 'detail': detail,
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
  LocationFix? _lastGood;
  LocationFix? _lastOutput;
  int _speedRejections = 0;
  final List<LocationFix> _rejectBuffer = [];
  final List<_Sample> _recent = [];
  bool _anchored = false;
  double _anchorLat = 0;
  double _anchorLng = 0;
  int _outside = 0;
  final _trail = <double>[]; // distances from the anchor of the current outward trail

  /// How often the anchor was left on a trail of fixes moving away from it (see
  /// `IndoorConfig.anchorTrailExitEnabled`).
  int trailExitCount = 0;

  /// True while anchored and the newest fix(es) lie outside the exit radius: the device may be
  /// leaving. The background runtime uses it to end the low-power priority early, so the
  /// trail can be confirmed with dense fixes instead of one fix every 30 s.
  bool get leavingAnchor => _anchored && (_trail.isNotEmpty || _outside > 0);

  /// How often the EKF was restarted on a steady moving trail of rejected fixes.
  int trailReinitCount = 0;
  final List<_Sample> _far = []; // consecutive far fixes while anchored (re-anchor cluster)
  double _inflation = 1;

  /// Counters for diagnostics / tests.
  int reinitCount = 0;

  /// Number of stale (out-of-order) fixes dropped.
  int staleCount = 0;

  /// Number of held fixes produced so far.
  int heldCount = 0;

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
    reset();
  }

  /// Clears all state, as after a start.
  void reset() {
    _recentAccuracy.clear();
    _warmStartMs = null;
    _stableCount = 0;
    _warmedUp = false;
    _lastTsMs = null;
    _lastGood = null;
    _lastOutput = null;
    _speedRejections = 0;
    _rejectBuffer.clear();
    _recent.clear();
    _anchored = false;
    _far.clear();
    _outside = 0;
    _trail.clear();
    _inflation = 1;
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
  bool isSpeedJump(LocationFix fix) {
    final maxMps = _config.maxSpeedKmh / 3.6;
    if ((fix.speed ?? 0) > maxMps) return true;
    final prev = _lastGood;
    if (prev == null) return false;
    final dt =
        (fix.timestamp.millisecondsSinceEpoch - prev.timestamp.millisecondsSinceEpoch) / 1000.0;
    if (dt <= 0) return false;
    final d = haversineMeters(prev.latitude, prev.longitude, fix.latitude, fix.longitude);
    var margin = (prev.accuracy ?? 0) + (fix.accuracy ?? 0);
    // Indoor + moving: multipath jumps are likelier, so the slack of the test grows
    // (the fix is down-weighted in the EKF instead of being treated as a jump).
    if (_indoorWeighted(fix) && !_stillNow) margin *= _indoor.robust.movingJumpMarginFactor;
    return math.max(0.0, d - margin) / dt > maxMps;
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

  /// Processes one raw fix and returns the decision (and the filtered output when accepted).
  FilterResult process(LocationFix fix) {
    final c = _config;
    final ic = _indoor;
    if (!c.enabled) return FilterResult(FilterDecision.passthrough, fix, fix);

    final ts = fix.timestamp.millisecondsSinceEpoch;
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
    motion.onFix(fix);

    if (_lastTsMs != null && ts - _lastTsMs! > c.resetAfterGapMs) {
      // Keep warm-up / EKF / anchor across a gap while the IMU says still.
      final keep = ic.enabled && motion.imuStill;
      if (!keep) reset();
    }
    _lastTsMs = ts;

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
        _stableCount = 0;
        return _reject(gate, fix, _gateDetail(fix, gate));
      }
    }

    // ---- 2. speed jump
    if (isSpeedJump(fix)) {
      _speedRejections++;
      if (!ic.enabled) {
        if (_speedRejections <= c.maxConsecutiveRejections) {
          return _reject(
            FilterDecision.rejectedSpeedJump,
            fix,
            'speed jump > ${c.maxSpeedKmh} km/h',
          );
        }
        _ekf.reset();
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
      }
    }
    _speedRejections = 0;
    _lastGood = fix;

    final acc = fix.accuracy ?? c.fallbackAccuracyMeters;

    // ---- 3. warm-up (strict fixes only; coarse fixes never wait)
    if (!_warmedUp && !coarse) {
      _warmStartMs ??= ts;
      _stableCount = acc <= c.warmUpAccuracyMeters ? _stableCount + 1 : 0;
      final elapsed = ts - _warmStartMs!;
      final settled = _stableCount >= c.warmUpStableCount && elapsed >= c.warmUpMinDurationMs;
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
          return _reject(
            FilterDecision.rejectedSpike,
            fix,
            'hAcc ${acc.toStringAsFixed(1)} m > ${c.spikeFactor}x median ${median.toStringAsFixed(1)} m',
          );
        }
      }
      _pushAccuracy(acc);
    }

    if (!c.ekfEnabled) {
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
      final outsideExit =
          _outside >= ic.anchorExitConsecutive &&
          motion.hasRecentMotion(ts, withinMs: ic.motionRecentMs);
      // GNSS Doppler says "moving" (hysteresis + consecutive fixes): walking / bike / car
      // leave the anchor at once, even while the fixes are still inside the exit radius.
      final speedExit = ic.anchorSpeedExitEnabled && motion.gnssMoving;
      final trailExit = !outsideExit && !speedExit && _trailExit(ic, d, exitR, acc);
      if (trailExit) {
        trailExitCount++;
        motion.onDisplacement(ts: ts); // the device is moving: leave low-power / still mode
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
  bool _trailExit(IndoorConfig ic, double d, double exitR, double acc) {
    if (!ic.anchorTrailExitEnabled) return false;
    if (d <= exitR || acc > ic.anchorTrailMaxAccuracyMeters) {
      _trail.clear();
      return false;
    }
    if (_trail.isNotEmpty && d - _trail.last < ic.anchorTrailMinStepMeters) {
      _trail
        ..clear()
        ..add(d); // not moving outward: restart the trail from this fix
      return false;
    }
    _trail.add(d);
    if (_trail.length >= ic.anchorTrailMinFixes) return true;
    final n = _trail.length;
    return n >= 2 && _trail[n - 1] - _trail[n - 2] >= ic.anchorTrailFarStepMeters;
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
    _lastOutput = out;
    return out;
  }

  FilterResult _reject(FilterDecision d, LocationFix fix, String detail, [EkfStep? step]) {
    return FilterResult(d, fix, null, step, _held(fix), detail);
  }

  /// Last good filtered fix, aged: accuracy = acc + k * sqrt(age s) unless the
  /// phone is anchored (stationary) where the position stays reliable.
  LocationFix? _held(LocationFix fix) {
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
    return fix.copyWith(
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
      stationary: base.stationary,
      motionState: motion.state(ts).name,
      activity: motion.activity,
    );
  }

  void _pushAccuracy(double a) {
    _recentAccuracy.add(a);
    if (_recentAccuracy.length > 10) _recentAccuracy.removeAt(0);
  }
}

class _Sample {
  const _Sample(this.lat, this.lng, this.acc, this.ts);
  final double lat;
  final double lng;
  final double acc;
  final int ts;
}

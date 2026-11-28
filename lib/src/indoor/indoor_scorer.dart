import '../models/indoor_state.dart';
import '../models/location_config.dart';
import '../models/location_fix.dart';

/// "Probably indoors / inside a high-rise canyon" score per fix.
///
/// Cues (weight): used satellites < 4 (0.35), mean CN0 of used satellites
/// < 28 dB-Hz (0.35) and < 20 dB-Hz (+0.30), at least 8 visible but < 40 % used
/// (0.25), hAcc > 20 m (0.30) or > 40 m (0.50), non-GPS provider such as
/// `network` (0.25) / fused fix without satellites (0.25), IMU still (0.15).
/// Combined `1 - Π(1 - w)`; `indoorLikely = score >= indoorLikelyThreshold` (0.5).
/// Low C/N0 together with many-visible-few-used is enough on its own: a phone
/// next to a window sees plenty of satellites, but weakly (measured 22-25 dB-Hz
/// on a high-floor window vs 35-45 outdoors).
///
/// Wi-Fi radio off (0.10, only together with a poor accuracy; Android).
///
/// iOS has no satellite data: only the accuracy and IMU cues apply.
///
/// ## Robust mode (opt-in)
///
/// With `IndoorConfig.robust.enabled` the scorer instead produces a 0..1 indoor score
/// and a tri-state [IndoorState] (`indoor` / `outdoor` / `unknown`). Android combines
/// the average accuracy, the top-4 and the mean C/N0 and the used-satellite count; iOS uses the
/// accuracy only; a `network` fix floors the score. The state changes only after the
/// score has stayed beyond a threshold for a time window (hysteresis), measured with the
/// fix timestamps. See [RobustIndoorConfig] for every threshold. `indoorLikely` is then
/// `indoorState == IndoorState.indoor` and `indoorScore` is the robust score.
/// The scorer is stateful in this mode: use one instance per tracking session and call
/// [reset] when a new session begins.
class IndoorScorer {
  /// Creates a IndoorScorer.
  IndoorScorer([this.config = const IndoorConfig()]);

  /// The indoor configuration in use.
  IndoorConfig config;

  /// Weight of every indoor cue; the cues combine as `1 - product(1 - w)`.
  static const weights = {
    'fewSatellites': 0.35,
    'lowCn0': 0.35,
    'veryLowCn0': 0.30,
    'manyVisibleFewUsed': 0.25,
    'highAccuracy': 0.30,
    'veryHighAccuracy': 0.50,
    'nonGpsProvider': 0.25,
    'imuStill': 0.15,
    'wifiOff': 0.10,
  };

  // Robust-mode state (unused while `config.robust.enabled` is false).
  final _accSamples = <(int, double)>[]; // (timestamp ms, horizontal accuracy m)
  IndoorState _state = IndoorState.unknown;
  double _score = 0;
  int? _lastGoodMs;
  int? _aboveSince;
  int _aboveCount = 0;
  int? _belowSince;
  int _belowCount = 0;

  /// Forgets the accuracy history and the hysteresis state of the robust detector.
  void reset() {
    _accSamples.clear();
    _state = IndoorState.unknown;
    _score = 0;
    _lastGoodMs = null;
    _aboveSince = null;
    _aboveCount = 0;
    _belowSince = null;
    _belowCount = 0;
  }

  /// Scores [fix] and returns it with `indoorScore`, `indoorLikely` and `indoorReasons` set.
  ///
  /// In robust mode `indoorState` is set as well.
  LocationFix assess(LocationFix fix, {bool imuStill = false}) {
    if (!config.enabled) return fix; // opt-out: nothing computed, nothing emitted
    if (config.robust.enabled) return _assessRobust(fix);
    final reasons = <String>[];
    final fired = <double>[];
    void hit(String r) {
      reasons.add(r);
      fired.add(weights[r]!);
    }

    final used = fix.usedInFix;
    if (used != null && used < config.indoorMinSatellites) hit('fewSatellites');
    final cn0 = fix.cn0;
    if (cn0 != null && cn0 > 0 && cn0 < config.indoorMinCn0) {
      hit('lowCn0');
      if (cn0 < config.indoorVeryLowCn0) hit('veryLowCn0');
    }
    final vis = fix.satellites;
    if (vis != null && used != null && vis >= 8 && used / vis < config.indoorUsedRatio) {
      hit('manyVisibleFewUsed');
    }
    final acc = fix.accuracy;
    if (acc != null) {
      if (acc > config.indoorVeryHighAccuracyMeters) {
        hit('veryHighAccuracy');
      } else if (acc > config.indoorHighAccuracyMeters) {
        hit('highAccuracy');
      }
    }
    final p = fix.provider;
    if (p == 'network' || p == 'passive' || (p == 'fused' && used != null && used == 0)) {
      hit('nonGpsProvider');
    }
    if (imuStill) hit('imuStill');
    // Wi-Fi radio off (Android): no access-point positioning. Only counts when the
    // fix is already poor, so it explains a degraded indoor fix rather than creating one.
    if (fix.wifiOn == false && acc != null && acc > config.indoorHighAccuracyMeters) hit('wifiOff');

    var keep = 1.0;
    for (final w in fired) {
      keep *= 1 - w;
    }
    final score = 1 - keep;
    return fix.copyWith(
      indoorScore: score,
      indoorLikely: config.enabled && score >= config.indoorLikelyThreshold,
      indoorReasons: reasons,
    );
  }

  /// Linear 0 (at [outdoor]) .. 1 (at [indoor]); works for either direction.
  static double _ramp(double v, {required double outdoor, required double indoor}) {
    if (indoor == outdoor) return v == indoor ? 1.0 : 0.0;
    return ((v - outdoor) / (indoor - outdoor)).clamp(0.0, 1.0).toDouble();
  }

  LocationFix _assessRobust(LocationFix fix) {
    final r = config.robust;
    final ts = fix.timestamp.millisecondsSinceEpoch;
    final ios = fix.platform == 'ios';
    final reasons = <String>[];

    // Recent-accuracy average (the newest fix is always included).
    final acc = fix.accuracy;
    if (acc != null) {
      _accSamples.add((ts, acc));
      _accSamples.removeWhere((e) => ts - e.$1 > r.accuracyWindowMs && e.$1 != ts);
    }
    var weightSum = 0.0;
    var scoreSum = 0.0;
    var totalWeight = ios
        ? 1.0
        : r.weightAccuracy + r.weightCn0 + r.weightCn0Mean + r.weightSatellites;

    void cue(String name, double weight, double value) {
      if (weight <= 0) return;
      weightSum += weight;
      scoreSum += weight * value;
      if (value >= 0.5) reasons.add(name);
    }

    if (_accSamples.isNotEmpty) {
      final avg = _accSamples.fold<double>(0, (a, e) => a + e.$2) / _accSamples.length;
      cue(
        'poorAccuracy',
        ios ? 1.0 : r.weightAccuracy,
        ios
            ? _ramp(avg, outdoor: r.iosAccuracyOutdoorMeters, indoor: r.iosAccuracyIndoorMeters)
            : _ramp(avg, outdoor: r.accuracyOutdoorMeters, indoor: r.accuracyIndoorMeters),
      );
    }
    if (!ios) {
      final top4 = fix.cn0Top4;
      if (top4 != null && top4 > 0) {
        cue(
          'lowTop4Cn0',
          r.weightCn0,
          _ramp(top4, outdoor: r.cn0OutdoorDbHz, indoor: r.cn0IndoorDbHz),
        );
      }
      final used = fix.usedInFix;
      // Mean over the used satellites; native falls back to all visible ones when none is
      // used, which says nothing about the sky, so it only counts with used > 0.
      final mean = fix.cn0;
      if (mean != null && mean > 0 && used != null && used > 0) {
        cue(
          'lowMeanCn0',
          r.weightCn0Mean,
          _ramp(mean, outdoor: r.cn0MeanOutdoorDbHz, indoor: r.cn0MeanIndoorDbHz),
        );
      }
      if (used != null) {
        cue(
          'fewSatellites',
          r.weightSatellites,
          _ramp(used.toDouble(), outdoor: r.satellitesOutdoor.toDouble(), indoor: 0),
        );
      }
    }
    if (totalWeight <= 0) totalWeight = 1;

    final network = fix.provider == 'network';
    final hasData = weightSum > 0 && weightSum / totalWeight >= r.minCoverage;
    if (hasData || network) {
      var score = hasData ? scoreSum / weightSum : 0.0;
      if (network && score < r.networkFloor) {
        score = r.networkFloor;
        reasons.add('networkProvider');
      }
      _score = score;
      _lastGoodMs = ts;
      _advanceState(score, ts, r);
    } else {
      reasons
        ..clear()
        ..add('insufficientData');
      final last = _lastGoodMs;
      if (last == null || ts - last > r.staleHoldMs) {
        _state = IndoorState.unknown;
        _aboveSince = _belowSince = null;
        _aboveCount = _belowCount = 0;
      }
      // Within staleHoldMs the previous score and state are held.
    }

    return fix.copyWith(
      indoorScore: _score,
      indoorLikely: _state == IndoorState.indoor,
      indoorReasons: reasons,
      indoorState: _state,
    );
  }

  /// Time-window hysteresis: a threshold must hold for a duration (and at least two fixes).
  void _advanceState(double score, int ts, RobustIndoorConfig r) {
    if (score >= r.indoorEnterScore) {
      _aboveSince ??= ts;
      _aboveCount++;
    } else {
      _aboveSince = null;
      _aboveCount = 0;
    }
    if (score < r.indoorExitScore) {
      _belowSince ??= ts;
      _belowCount++;
    } else {
      _belowSince = null;
      _belowCount = 0;
    }
    final enter = _aboveSince != null && _aboveCount >= 2 && ts - _aboveSince! >= r.indoorEnterMs;
    final exit = _belowSince != null && _belowCount >= 2 && ts - _belowSince! >= r.indoorExitMs;
    switch (_state) {
      case IndoorState.indoor:
        if (exit) _state = IndoorState.outdoor;
      case IndoorState.outdoor:
        if (enter) {
          _state = IndoorState.indoor;
        } else if (score >= r.indoorExitScore) {
          _state = IndoorState.unknown; // no longer clearly open sky, not yet indoor
        }
      case IndoorState.unknown:
        if (enter) {
          _state = IndoorState.indoor;
        } else if (exit) {
          _state = IndoorState.outdoor;
        }
    }
  }
}

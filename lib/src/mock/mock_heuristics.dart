import 'dart:math' as math;

import '../geo.dart';
import '../models/location_config.dart';
import '../models/location_fix.dart';

/// Multi-layer anti-spoofing without QUERY_ALL_PACKAGES.
///
/// Layers (weight):
/// * OS flags – `isMock` / `isFromMockProvider` / `isSimulatedBySoftware` (1.0)
/// * IMU vs GNSS – GNSS moved > 10 m (+ accuracy margin) while the
///   accelerometer says the phone is lying still (0.6) – unless the jump is
///   below 3x the accuracy or the fix looks indoor (`indoorLikely`, jump < 100 m):
///   then it is reported as the zero-weight reason `indoorDrift`
/// * Teleport – implied speed between fixes above `teleportSpeedKmh` (0.5)
/// * Native suspicion – GPS fix with 0 satellites used, accessory source (0.4)
/// * Developer options enabled (0.05, hint only, never counts as a signal)
///
/// Combined score = 1 - Π(1 - w_i). `mockSuspected` is set by an OS mock flag
/// alone, or by heuristics only when the score passes the threshold **and** at
/// least `minIndependentSignals` (default 2) different heuristic layers fired:
/// a single noisy cue (e.g. GNSS multipath wander next to a window while the
/// phone lies still) must never accuse an honest user. Play Integrity is a separate, server-side
/// verified layer (see [FlutterGetBackgroundLoc.requestIntegrityToken]).
class MockHeuristics {
  /// Creates a MockHeuristics.
  MockHeuristics([this.config = const MockConfig()]);

  /// The mock-detection configuration in use.
  MockConfig config;

  /// OS-level reasons that alone prove a mock location.
  static const hardOsReasons = {
    'isMock',
    'fromMockProvider',
    'isSimulatedBySoftware',
    'extrasMockLocation',
  };

  /// Weight of every heuristic layer; the layers combine into the mock score.
  static const weights = {
    'os': 1.0,
    'imuStationaryButMoved': 0.6,
    'teleport': 0.5,
    'native': 0.4,
    'developerOptions': 0.05,
  };

  LocationFix? _anchor;
  LocationFix? _prev;

  /// Clears the heuristic state.
  void reset() {
    _anchor = null;
    _prev = null;
  }

  bool _isStill(LocationFix f) =>
      f.imuRms != null &&
      (f.imuSamples ?? 0) >= config.minImuSamples &&
      f.imuRms! <= config.imuStationaryRms;

  /// Returns [raw] enriched with `mockScore`, `mockReasons`, `mockSuspected`.
  LocationFix evaluate(LocationFix raw) {
    if (!config.enabled) return raw;
    final reasons = <String>{};
    final fired = <double>[];
    var signals = 0; // independent heuristic layers

    final osHard = raw.isMock || raw.mockReasons.any(hardOsReasons.contains);
    if (osHard) {
      fired.add(weights['os']!);
      reasons.addAll(raw.mockReasons.where(hardOsReasons.contains));
      if (raw.isMock && reasons.isEmpty) reasons.add('isMock');
    }
    final nativeSoft = raw.mockReasons.where((r) => !hardOsReasons.contains(r)).toList();
    if (nativeSoft.isNotEmpty) {
      fired.add(weights['native']!);
      signals++;
      reasons.addAll(nativeSoft);
    }

    // IMU vs GNSS
    if (_isStill(raw)) {
      final a = _anchor;
      if (a == null) {
        _anchor = raw;
      } else {
        final d = haversineMeters(a.latitude, a.longitude, raw.latitude, raw.longitude);
        final margin =
            config.accuracyFactor *
            math.sqrt(math.pow(a.accuracy ?? 0, 2) + math.pow(raw.accuracy ?? 0, 2));
        if (d > config.minDisplacementMeters + margin) {
          // Honest indoor users drift 20-60 m with the phone on the desk.
          // Small jumps relative to the accuracy (or any jump < indoorDriftMaxMeters
          // while the fix looks indoor) are drift, not spoofing.
          final maxAcc = math.max(a.accuracy ?? 0, raw.accuracy ?? 0);
          // A poor sky view (indoorScore >= 0.3: low C/N0, many visible but few used...) wanders too.
          final poorSky = raw.indoorLikely || raw.indoorScore >= 0.3;
          final drift =
              d < config.driftAccuracyFactor * maxAcc ||
              (poorSky && d < config.indoorDriftMaxMeters);
          if (drift) {
            reasons.add('indoorDrift');
          } else {
            fired.add(weights['imuStationaryButMoved']!);
            signals++;
            reasons.add('imuStationaryButMoved');
          }
        }
      }
    } else {
      _anchor = null; // phone moved (or no IMU data): restart the window
    }

    // Teleport
    final p = _prev;
    if (p != null) {
      final dt = (raw.timestamp.millisecondsSinceEpoch - p.timestamp.millisecondsSinceEpoch) / 1000;
      if (dt > 0) {
        final d = haversineMeters(p.latitude, p.longitude, raw.latitude, raw.longitude);
        final implied = math.max(0.0, d - (p.accuracy ?? 0) - (raw.accuracy ?? 0)) / dt * 3.6;
        if (implied > config.teleportSpeedKmh) {
          fired.add(weights['teleport']!);
          signals++;
          reasons.add('teleport');
        }
      }
    }
    _prev = raw;

    if (raw.developerOptionsEnabled == true) {
      fired.add(weights['developerOptions']!);
      reasons.add('developerOptions');
    }

    var keep = 1.0;
    for (final w in fired) {
      keep *= 1 - w;
    }
    final score = 1 - keep;
    return raw.copyWith(
      mockScore: score,
      mockReasons: reasons.toList(),
      mockSuspected:
          osHard || (score >= config.suspectThreshold && signals >= config.minIndependentSignals),
    );
  }
}

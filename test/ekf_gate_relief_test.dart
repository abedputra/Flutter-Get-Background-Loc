// 0.13.5: Doppler-consistent EKF gate relief (FilterConfig.ekfGateDopplerRelief).
// Synthetic Eiffel Tower offsets only.
import 'dart:math' as math;

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

/// A car creeps east at ~1 m/s for 40 s, then pulls away at 3 m/s² to 14 m/s.
/// Fixes are accurate (2 m) with a good Doppler speed. Returns rejected-jump count
/// and the worst distance between the published point and the true position after
/// the pull-away starts.
({int rejected, double worst, int relief}) pullAway(FilterConfig c, {double? multipathAt}) {
  final e = LocationFilterEngine(config: c);
  e.motion.onActivity('vehicle', ts: t0.millisecondsSinceEpoch, confidence: 90);
  final n = Noise(9);
  var x = 0.0, v = 1.0;
  var rejected = 0;
  var worst = 0.0;
  LocationFix? last;
  for (var i = 0; i <= 70; i++) {
    if (i > 40) v = math.min(14, v + 3);
    x += v;
    var north = n.gaussian(0.8);
    final east = x + n.gaussian(0.8);
    if (multipathAt != null && i == 55) north += multipathAt; // one far fix
    final (la, ln) = offset(baseLat, baseLng, east, north);
    final f = LocationFix(
      latitude: la,
      longitude: ln,
      timestamp: t0.add(Duration(seconds: i)),
      accuracy: 2,
      speed: v + n.gaussian(0.2),
      speedAccuracy: 1.0,
      bearing: 90 + n.gaussian(2),
      bearingAccuracy: 5,
      usedInFix: 20,
      hdop: 0.8,
      imuRms: 1.5,
      imuSamples: 20,
    );
    final r = e.process(f);
    if (r.decision == FilterDecision.rejectedJump && i > 40) rejected++;
    last = r.output ?? last;
    if (i > 40 && last != null) {
      final (te, tn) = offset(baseLat, baseLng, x, 0);
      worst = math.max(worst, haversineMeters(last.latitude, last.longitude, te, tn));
    }
  }
  return (rejected: rejected, worst: worst, relief: e.gateReliefCount);
}

void main() {
  test('pulling away after creeping: accurate Doppler-consistent fixes are not gated out', () {
    final on = pullAway(const FilterConfig());
    final off = pullAway(const FilterConfig(ekfGateDopplerRelief: false));
    // ignore: avoid_print
    print(
      'pull-away  relief off: ${off.rejected} rejected, worst ${off.worst.toStringAsFixed(1)} m | '
      'on: ${on.rejected} rejected, worst ${on.worst.toStringAsFixed(1)} m, relief ${on.relief}',
    );
    expect(off.rejected, greaterThan(0), reason: 'the scenario must reproduce the gate lag');
    expect(on.rejected, lessThan(off.rejected));
    expect(on.worst, lessThan(off.worst));
  });

  test('a multipath jump inconsistent with Doppler is still rejected', () {
    final r = pullAway(const FilterConfig(), multipathAt: 40);
    final clean = pullAway(const FilterConfig());
    expect(r.rejected, greaterThan(clean.rejected), reason: 'the 40 m fix is gated');
  });

  test('config round trip', () {
    const c = FilterConfig(
      ekfGateDopplerRelief: false,
      ekfGateReliefMinSpeedMps: 4,
      ekfGateReliefMaxSpeedAccuracyMps: 2,
      ekfGateReliefMaxAccuracyMeters: 8,
      ekfGateReliefInflation: 3,
    );
    final r = FilterConfig.fromMap(c.toMap());
    expect(r.ekfGateDopplerRelief, isFalse);
    expect(r.ekfGateReliefMinSpeedMps, 4);
    expect(r.ekfGateReliefMaxSpeedAccuracyMps, 2);
    expect(r.ekfGateReliefMaxAccuracyMeters, 8);
    expect(r.ekfGateReliefInflation, 3);
    const d = FilterConfig();
    expect(d.ekfGateDopplerRelief, isTrue);
    expect(d.ekfGateReliefMinSpeedMps, 3.0);
    expect(d.ekfGateReliefMaxSpeedAccuracyMps, 2.5);
    expect(d.ekfGateReliefMaxAccuracyMeters, 10.0);
    expect(d.ekfGateReliefInflation, 4.0);
  });
}

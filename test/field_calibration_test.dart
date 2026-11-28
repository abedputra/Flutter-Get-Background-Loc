import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

/// Values measured on a real phone lying still next to a window on a high floor of
/// a building, developer options ON, no mock app.
/// Before the retune: indoorLikely was false (score 0.496) and an IMU-only
/// heuristic flagged `mockSuspected` on ~30 % of the fixes.
LocationFix mk(
  num s, {
  double east = 0,
  double acc = 3,
  double? cn0,
  int? used,
  int? vis,
  String provider = 'fused',
  bool? dev,
  double? imuRms,
  int? imuSamples,
}) {
  final (lat, lng) = offset(baseLat, baseLng, east, 0);
  return LocationFix(
    latitude: lat,
    longitude: lng,
    timestamp: t0.add(Duration(milliseconds: (s * 1000).round())),
    accuracy: acc,
    cn0: cn0,
    usedInFix: used,
    satellites: vis,
    provider: provider,
    developerOptionsEnabled: dev,
    imuRms: imuRms,
    imuSamples: imuSamples,
  );
}

void main() {
  final scorer = IndoorScorer();
  final mock = MockHeuristics();

  LocationFix window(
    num s, {
    double east = 0,
    double cn0 = 23.7,
    int used = 20,
    int vis = 75,
    double acc = 3,
  }) {
    final f = mk(
      s,
      east: east,
      acc: acc,
      cn0: cn0,
      used: used,
      vis: vis,
      dev: true,
      imuRms: 0.085,
      imuSamples: 89,
    );
    return mock.evaluate(scorer.assess(f, imuStill: true));
  }

  test('window fix: C/N0 ~24, 20 of 75 used, phone still => indoorLikely', () {
    final f = scorer.assess(mk(0, cn0: 23.7, used: 20, vis: 75), imuStill: true);
    expect(f.indoorReasons, containsAll(['lowCn0', 'manyVisibleFewUsed', 'imuStill']));
    expect(f.indoorScore, closeTo(1 - 0.65 * 0.75 * 0.85, 1e-9)); // 0.586 (was 0.496)
    expect(f.indoorLikely, isTrue);
  });

  test('low C/N0 + many visible/few used is enough even without the IMU cue', () {
    final f = scorer.assess(mk(0, cn0: 24.7, used: 24, vis: 75));
    expect(f.indoorLikely, isTrue); // 0.51
  });

  test('very low C/N0 adds its own cue', () {
    final f = scorer.assess(mk(0, cn0: 18, used: 20, vis: 30));
    expect(f.indoorReasons, containsAll(['lowCn0', 'veryLowCn0']));
    expect(f.indoorLikely, isTrue);
  });

  test('open sky (C/N0 38, 30 of 60 used, still) is NOT indoor', () {
    final f = scorer.assess(mk(0, cn0: 38, used: 30, vis: 60), imuStill: true);
    expect(f.indoorReasons, ['imuStill']);
    expect(f.indoorLikely, isFalse);
  });

  test('window GNSS wander of 14 m while still is drift, not a mock (developer options on)', () {
    window(0);
    final f = window(5, east: 14);
    expect(f.indoorLikely, isTrue);
    expect(f.mockReasons, isNot(contains('imuStationaryButMoved')));
    expect(f.mockSuspected, isFalse);
    expect(f.mockScore, closeTo(0.05, 1e-9));
  });

  test('even outside an indoor-looking sky, one IMU/GNSS mismatch alone does not flag', () {
    final clear = MockHeuristics();
    clear.evaluate(mk(0, cn0: 38, used: 30, vis: 60, dev: true, imuRms: 0.05, imuSamples: 50));
    final f = clear.evaluate(
      mk(5, east: 20, cn0: 38, used: 30, vis: 60, dev: true, imuRms: 0.05, imuSamples: 50),
    );
    expect(f.mockReasons, contains('imuStationaryButMoved'));
    expect(f.mockScore, greaterThan(0.5)); // 0.62 as measured
    expect(f.mockSuspected, isFalse);
  });
}

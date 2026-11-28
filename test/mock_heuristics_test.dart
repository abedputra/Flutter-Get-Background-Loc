import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

void main() {
  late MockHeuristics h;
  setUp(() => h = MockHeuristics());

  test('genuine fix scores 0', () {
    final f = h.evaluate(fixAt(0, imuRms: 0.5, imuSamples: 20));
    expect(f.mockScore, 0);
    expect(f.mockSuspected, isFalse);
    expect(f.mockReasons, isEmpty);
  });

  test('OS mock flag => score 1 and suspected', () {
    final f = h.evaluate(fixAt(0, isMock: true, mockReasons: ['isMock']));
    expect(f.mockScore, 1.0);
    expect(f.mockSuspected, isTrue);
    expect(f.mockReasons, contains('isMock'));
  });

  test('IMU still but GNSS moved > 10 m => imuStationaryButMoved', () {
    h.evaluate(fixAt(0, accuracy: 3, imuRms: 0.02, imuSamples: 20));
    final f = h.evaluate(fixAt(5, east: 25, accuracy: 3, imuRms: 0.03, imuSamples: 20));
    expect(f.mockReasons, contains('imuStationaryButMoved'));
    expect(f.mockScore, closeTo(0.6, 1e-9));
    // A single heuristic layer is only a hint, never an accusation.
    expect(f.mockSuspected, isFalse);
    expect(f.mockByOsFlag, isFalse);
  });

  test('two independent heuristic layers (IMU + teleport) => suspected, but not an OS flag', () {
    h.evaluate(fixAt(0, accuracy: 3, imuRms: 0.02, imuSamples: 20));
    final f = h.evaluate(fixAt(1, east: 5000, accuracy: 3, imuRms: 0.02, imuSamples: 20));
    expect(f.mockReasons, containsAll(['imuStationaryButMoved', 'teleport']));
    expect(f.mockSuspected, isTrue);
    expect(f.mockByHeuristics, isTrue);
    expect(f.mockByOsFlag, isFalse);
  });

  test('OS flag is reported as mockByOsFlag', () {
    final f = h.evaluate(fixAt(0, isMock: true, mockReasons: ['isMock']));
    expect(f.mockByOsFlag, isTrue);
    expect(f.mockByHeuristics, isFalse);
  });

  test('developer options alone never flags (any number of fixes)', () {
    for (var i = 0; i < 20; i++) {
      final base = fixAt(i, accuracy: 3, imuRms: 0.5, imuSamples: 20);
      final f = h.evaluate(
        LocationFix(
          latitude: base.latitude,
          longitude: base.longitude,
          timestamp: base.timestamp,
          accuracy: 3,
          imuRms: 0.5,
          imuSamples: 20,
          developerOptionsEnabled: true,
        ),
      );
      expect(f.mockSuspected, isFalse);
      expect(f.mockReasons, ['developerOptions']);
    }
  });

  test('IMU still and GNSS drift within accuracy margin => not flagged', () {
    h.evaluate(fixAt(0, accuracy: 8, imuRms: 0.02, imuSamples: 20));
    final f = h.evaluate(fixAt(5, east: 15, accuracy: 8, imuRms: 0.02, imuSamples: 20));
    expect(f.mockReasons, isNot(contains('imuStationaryButMoved')));
  });

  test('phone moving (IMU active) => not flagged even if GNSS moves', () {
    h.evaluate(fixAt(0, accuracy: 3, imuRms: 0.02, imuSamples: 20));
    final f = h.evaluate(fixAt(5, east: 25, accuracy: 3, imuRms: 1.2, imuSamples: 20));
    expect(f.mockReasons, isEmpty);
  });

  test('missing / too few IMU samples => IMU layer inactive', () {
    h.evaluate(fixAt(0, accuracy: 3));
    expect(h.evaluate(fixAt(5, east: 25, accuracy: 3)).mockReasons, isEmpty);
    h.evaluate(fixAt(6, accuracy: 3, imuRms: 0.01, imuSamples: 2));
    expect(
      h.evaluate(fixAt(7, east: 60, accuracy: 3, imuRms: 0.01, imuSamples: 2)).mockReasons,
      isEmpty,
    );
  });

  test('teleport + native suspicion combine into a higher score', () {
    h.evaluate(fixAt(0, accuracy: 3));
    final f = h.evaluate(
      fixAt(1, east: 5000, accuracy: 3, mockReasons: ['gpsFixWithoutSatellites']),
    );
    expect(f.mockReasons, containsAll(['teleport', 'gpsFixWithoutSatellites']));
    expect(f.mockScore, closeTo(1 - 0.5 * 0.6, 1e-9));
    expect(f.isMock, isFalse); // hard OS flag stays false
    expect(f.mockSuspected, isTrue);
  });
}

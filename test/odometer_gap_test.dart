// 0.13.2: the odometer survives a GNSS-gap reset (it used to go back to 0).
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

LocationFix drive(num second, double east) => fixAt(
  second,
  east: east,
  accuracy: 5,
  speed: 4,
  speedAccuracy: 0.3,
  imuRms: 0.6,
  imuSamples: 20,
);

void main() {
  test('odometer is kept across a gap reset (default)', () {
    final e = LocationFilterEngine();
    for (var i = 0; i <= 120; i++) {
      e.process(drive(i, i * 4.0));
    }
    final before = e.odometer;
    expect(before, greaterThan(150), reason: 'warm-up distance was already credited');

    // 130 s gap while the IMU reports motion -> the filter resets.
    e.process(drive(250, 1000));

    expect(e.odometer, greaterThanOrEqualTo(before), reason: 'gap reset must not zero it');

    for (var i = 251; i <= 262; i++) {
      e.process(drive(i, 1000 + (i - 250) * 4.0));
    }
    expect(e.odometer, greaterThan(before + 10), reason: 'new distance still accumulates');
  });

  test('odometerPreserveAcrossGap: false restores the 0.13.1 zeroing', () {
    final e = LocationFilterEngine(config: const FilterConfig(odometerPreserveAcrossGap: false));
    for (var i = 0; i <= 120; i++) {
      e.process(drive(i, i * 4.0));
    }
    final before = e.odometer;
    expect(before, greaterThan(150));

    e.process(drive(250, 1000));
    expect(e.odometer, lessThan(before));
    expect(e.odometer, 0);
  });

  test('an explicit reset still zeroes the odometer', () {
    final e = LocationFilterEngine();
    for (var i = 0; i <= 40; i++) {
      e.process(drive(i, i * 4.0));
    }
    expect(e.odometer, greaterThan(0));
    e.reset();
    expect(e.odometer, 0);
    expect(e.lastOutput, isNull);
  });

  test('a mid-run configure keeps the odometer (preset switch)', () {
    final e = LocationFilterEngine();
    for (var i = 0; i <= 40; i++) {
      e.process(drive(i, i * 4.0));
    }
    final before = e.odometer;
    expect(before, greaterThan(50));
    e.configure(const FilterConfig());
    expect(e.odometer, closeTo(before, 0.001));
  });

  test('a mid-trip gap does not publish initialCoarse', () {
    final e = LocationFilterEngine();
    for (var i = 0; i <= 40; i++) {
      e.process(drive(i, i * 4.0));
    }
    expect(e.lastOutput, isNotNull);
    final r = e.process(
      fixAt(
        250,
        east: 1000,
        accuracy: 50,
        speed: 4,
        speedAccuracy: 0.3,
        imuRms: 0.6,
        imuSamples: 20,
      ),
    );
    expect(
      r.decision,
      isNot(FilterDecision.initialCoarse),
      reason: 'gap reset must not start a new coarse pin: ${r.decision} ${r.detail}',
    );
    expect(e.odometer, greaterThan(0));
  });

  test('initialFixOnlyAtSessionStart: false restores a mid-trip initialCoarse', () {
    final e = LocationFilterEngine(config: const FilterConfig(initialFixOnlyAtSessionStart: false));
    for (var i = 0; i <= 40; i++) {
      e.process(drive(i, i * 4.0));
    }
    final r = e.process(
      fixAt(
        250,
        east: 1000,
        accuracy: 50,
        speed: 4,
        speedAccuracy: 0.3,
        imuRms: 0.6,
        imuSamples: 20,
      ),
    );
    expect(r.decision, FilterDecision.initialCoarse);
  });

  test('an explicit reset still allows initialCoarse at the new session start', () {
    final e = LocationFilterEngine();
    for (var i = 0; i <= 40; i++) {
      e.process(drive(i, i * 4.0));
    }
    e.reset();
    final r = e.process(fixAt(0, east: 0, accuracy: 50, imuRms: 0.05, imuSamples: 20));
    expect(r.decision, FilterDecision.initialCoarse);
  });

  test('initialFixOnlyAtSessionStart round-trips and defaults to true', () {
    expect(const FilterConfig().initialFixOnlyAtSessionStart, isTrue);
    expect(
      FilterConfig.fromMap({'initialFixOnlyAtSessionStart': false}).initialFixOnlyAtSessionStart,
      isFalse,
    );
    expect(FilterConfig.fromMap({}).initialFixOnlyAtSessionStart, isTrue);
  });
}

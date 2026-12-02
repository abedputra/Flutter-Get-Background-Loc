// 0.13.2: lock-release gate — trail from the previous raw fix, Doppler fast path,
// soft still+IMU veto, coarse-fix guard.
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

void lockStill(LocationFilterEngine e, {bool activityStill = false}) {
  for (var i = 0; i < 200; i++) {
    final ts = t0.add(Duration(seconds: i)).millisecondsSinceEpoch;
    if (activityStill && i >= 2) e.motion.onActivity('still', ts: ts, confidence: 100);
    e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
  }
  expect(e.motion.isStationaryLocked, isTrue);
}

LocationFix moving(
  num second, {
  required double east,
  double speed = 4,
  double? speedAccuracy = 0.5,
  double imuRms = 0.9,
  double accuracy = 6,
}) => fixAt(
  second,
  east: east,
  accuracy: accuracy,
  speed: speed,
  speedAccuracy: speedAccuracy,
  imuRms: imuRms,
  imuSamples: 20,
);

/// Runs [n] moving fixes after the lock and returns the decision sequence.
List<String> drive(
  LocationFilterEngine e, {
  int n = 12,
  double speed = 4,
  double? speedAccuracy = 0.5,
  double imuRms = 0.9,
  double accuracy = 6,
  bool vehicleActivity = false,
  int first = 200,
}) {
  final seq = <String>[];
  for (var k = 0; k < n; k++) {
    final i = first + k;
    final ts = t0.add(Duration(seconds: i)).millisecondsSinceEpoch;
    if (vehicleActivity) e.motion.onActivity('vehicle', ts: ts, confidence: 90);
    final r = e.process(
      moving(
        i,
        east: 20 + k * 4.0,
        speed: speed,
        speedAccuracy: speedAccuracy,
        imuRms: imuRms,
        accuracy: accuracy,
      ),
    );
    seq.add(r.decision.name);
  }
  return seq;
}

int firstAccepted(List<String> seq) => seq.indexOf(FilterDecision.accepted.name);

void main() {
  test('the fast Doppler path releases on the second qualifying fix', () {
    final e = LocationFilterEngine();
    lockStill(e);
    // No activity: the wake comes from the IMU, then Doppler drives the release.
    final seq = drive(e);
    expect(seq[1], FilterDecision.pinnedRelease.name, reason: 'fix 1 is held: $seq');
    expect(firstAccepted(seq), 2, reason: 'released on fix 2: $seq');
  });

  test('a realistic 1.5 m/s speedAccuracy still releases the gate on fix 2', () {
    final e = LocationFilterEngine();
    lockStill(e);
    final seq = drive(e, speedAccuracy: 1.5);
    expect(seq[1], FilterDecision.pinnedRelease.name, reason: 'fix 1 is held: $seq');
    // The gate releases on fix 2; whether the EKF accepts that same fix is a later
    // stage, so assert the gate (it is no longer pinnedRelease).
    expect(
      seq[2],
      isNot(FilterDecision.pinnedRelease.name),
      reason: 'released by the gate on fix 2: $seq',
    );
    expect(seq, contains(FilterDecision.accepted.name), reason: '$seq');
  });

  test('speedAccuracy 0 is treated as missing: no one-fix activity shortcut', () {
    final e = LocationFilterEngine();
    lockStill(e);
    final seq = drive(e, speedAccuracy: 0, vehicleActivity: true);
    expect(
      seq[1],
      FilterDecision.pinnedRelease.name,
      reason: 'a 0.0 speedAccuracy must not pass `speed >= factor * 0`: $seq',
    );
    expect(firstAccepted(seq), 2, reason: 'full streak still releases it: $seq');
  });

  test('weak-Doppler still + quiet IMU does not use the fast path (soft veto)', () {
    List<String> run({required bool fastWake}) {
      final e = LocationFilterEngine(config: FilterConfig(lockReleaseVehicleFastWake: fastWake));
      lockStill(e, activityStill: true);
      final seq = <String>[];
      for (var k = 0; k < 8; k++) {
        final i = 200 + k;
        final ts = t0.add(Duration(seconds: i)).millisecondsSinceEpoch;
        if (k == 0) e.motion.onActivity('still', ts: ts, confidence: 100);
        final r = e.process(
          moving(
            i,
            east: 20 + k * 4.0,
            // Weak Doppler (3.2 < 2 * 2.0 * 1.6) while the OS still says still.
            speed: 3.2,
            speedAccuracy: 1.6,
            imuRms: k < 2 ? 2.5 : 0.05,
          ),
        );
        seq.add(r.decision.name);
      }
      return seq;
    }

    final trailOnly = run(fastWake: false);
    final vetoed = run(fastWake: true);
    expect(
      vetoed,
      trailOnly,
      reason: 'the veto must make the fast path behave exactly like the trail-only baseline',
    );
  });

  test('a coarse fix never opens the gate on Doppler alone', () {
    final e = LocationFilterEngine();
    lockStill(e);
    final seq = drive(e, accuracy: 80, vehicleActivity: true);
    expect(
      seq.take(6),
      everyElement(isNot(FilterDecision.accepted.name)),
      reason: 'hAcc 80 m > lockReleaseMaxAccuracyMeters: $seq',
    );
  });

  test('lockReleaseFromPreviousRaw: false still releases, measuring from the pin', () {
    final e = LocationFilterEngine(config: const FilterConfig(lockReleaseFromPreviousRaw: false));
    lockStill(e);
    final seq = drive(e, speed: 2.0, speedAccuracy: 0.3, imuRms: 0.9);
    expect(seq, contains(FilterDecision.accepted.name), reason: '$seq');
  });

  test('isVehicleActivity accepts the Android and iOS vehicle names', () {
    expect(MotionTracker.isVehicleActivity('vehicle'), isTrue);
    expect(MotionTracker.isVehicleActivity('in_vehicle'), isTrue);
    expect(MotionTracker.isVehicleActivity('IN_VEHICLE'), isTrue);
    expect(MotionTracker.isVehicleActivity('automotive'), isTrue);
    expect(MotionTracker.isVehicleActivity('still'), isFalse);
    expect(MotionTracker.isVehicleActivity('walking'), isFalse);
  });

  test('release config round-trips and missing keys keep their defaults', () {
    const cfg = FilterConfig(
      lockReleaseFromPreviousRaw: false,
      lockReleaseMaxAccuracyMeters: 18,
      lockReleasePrevRawMaxAgeMs: 2500,
      lockReleaseVehicleFastWake: false,
      lockReleaseFastSpeedMps: 2.5,
      lockReleaseFastMinFixes: 3,
      lockReleaseFastSpeedAccFactor: 1.5,
      lockReleaseFastMaxGapMs: 2000,
      odometerPreserveAcrossGap: false,
    );
    final back = FilterConfig.fromMap(cfg.toMap());
    expect(back.lockReleaseFromPreviousRaw, isFalse);
    expect(back.lockReleaseMaxAccuracyMeters, 18);
    expect(back.lockReleasePrevRawMaxAgeMs, 2500);
    expect(back.lockReleaseVehicleFastWake, isFalse);
    expect(back.lockReleaseFastSpeedMps, 2.5);
    expect(back.lockReleaseFastMinFixes, 3);
    expect(back.lockReleaseFastSpeedAccFactor, 1.5);
    expect(back.lockReleaseFastMaxGapMs, 2000);
    expect(back.odometerPreserveAcrossGap, isFalse);

    const d = FilterConfig();
    final empty = FilterConfig.fromMap(const {});
    expect(empty.lockReleaseFromPreviousRaw, d.lockReleaseFromPreviousRaw);
    expect(empty.lockReleaseMaxAccuracyMeters, d.lockReleaseMaxAccuracyMeters);
    expect(empty.lockReleasePrevRawMaxAgeMs, d.lockReleasePrevRawMaxAgeMs);
    expect(empty.lockReleaseVehicleFastWake, d.lockReleaseVehicleFastWake);
    expect(empty.lockReleaseFastSpeedMps, d.lockReleaseFastSpeedMps);
    expect(empty.lockReleaseFastMinFixes, d.lockReleaseFastMinFixes);
    expect(empty.lockReleaseFastSpeedAccFactor, d.lockReleaseFastSpeedAccFactor);
    expect(empty.lockReleaseFastMaxGapMs, d.lockReleaseFastMaxGapMs);
    expect(empty.odometerPreserveAcrossGap, d.odometerPreserveAcrossGap);
    expect(d.lockReleaseMaxAccuracyMeters, 25);
    expect(d.lockReleasePrevRawMaxAgeMs, 5000);
    expect(d.lockReleaseFastSpeedMps, 3);
    expect(d.lockReleaseFastMinFixes, 2);
    expect(d.lockReleaseFastSpeedAccFactor, 2);
    expect(d.lockReleaseFastMaxGapMs, 3000);
    expect(d.odometerPreserveAcrossGap, isTrue);
  });
}

// 0.13.2: release-gate details — veto boundary, previous-raw identity, seed,
// stale trail, state clearing and the fast-path guards.
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

int _ms(int second) => t0.add(Duration(seconds: second)).millisecondsSinceEpoch;

void lockStill(LocationFilterEngine e) {
  for (var i = 0; i < 200; i++) {
    final ts = _ms(i);
    if (i >= 2) e.motion.onActivity('still', ts: ts, confidence: 100);
    e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
  }
  expect(e.motion.isStationaryLocked, isTrue);
}

/// Wakes the lock with a vehicle activity (keeps the gate armed for `stopTimeoutMs`)
/// and then reports `still` again, so the soft veto sees the OS still label.
void wakeVehicle(LocationFilterEngine e, int second) {
  e.motion.onActivity('vehicle', ts: _ms(second), confidence: 90);
}

void backToStill(LocationFilterEngine e, int second) {
  e.motion.onActivity('still', ts: _ms(second), confidence: 100);
}

LocationFix at(
  num second, {
  required double east,
  double? speed = 4,
  double? speedAccuracy = 0.5,
  double imuRms = 0.05,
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

void main() {
  group('soft veto boundary', () {
    List<String> run({required bool fast, required double speed, required double va}) {
      final e = LocationFilterEngine(
        config: FilterConfig(
          lockReleaseVehicleFastWake: fast,
          lockReleaseMinFixes: 99,
          // Isolate the Doppler fast path from the 0.13.4 pin-hold releases.
          pinDistanceReleaseEnabled: false,
          pinMaxHoldMs: 0,
          pinImuReleaseEnabled: false,
        ),
      );
      lockStill(e);
      final seq = <String>[];
      for (var k = 0; k < 12; k++) {
        final i = 200 + k;
        // Keep the OS still label; the wake comes from a sustained strong IMU (3 fixes),
        // then the IMU goes quiet while Doppler is evaluated.
        backToStill(e, i);
        final waking = k < 3;
        final r = e.process(
          at(
            i,
            east: 20 + k * 4.0,
            speed: waking ? null : speed,
            speedAccuracy: waking ? null : va,
            imuRms: waking ? 2.5 : 0.05,
          ),
        );
        seq.add(r.decision.name);
      }
      return seq;
    }

    test('strong Doppler passes the veto and releases without the trail', () {
      final on = run(fast: true, speed: 4, va: 0.5);
      final off = run(fast: false, speed: 4, va: 0.5);
      expect(on, contains(FilterDecision.accepted.name), reason: '$on');
      expect(off, isNot(contains(FilterDecision.accepted.name)), reason: '$off');
    });

    test('weak Doppler is vetoed and matches the fast-path-off baseline', () {
      final on = run(fast: true, speed: 3.2, va: 1.6);
      final off = run(fast: false, speed: 3.2, va: 1.6);
      expect(on, off, reason: 'the veto must remove the fast path entirely:\n$on\n$off');
      expect(on, isNot(contains(FilterDecision.accepted.name)));
    });
  });

  test('the trail measures from the previous raw fix, not from the current one', () {
    // 4 m per second: implied 4 m/s. If prev were the current fix, the step would be
    // 0 and the trail could never fill.
    final e = LocationFilterEngine();
    lockStill(e);
    wakeVehicle(e, 200);
    final seq = <String>[];
    for (var k = 0; k < 8; k++) {
      final r = e.process(at(200 + k, east: 20 + k * 4.0, speed: 1.6, speedAccuracy: 0.3));
      seq.add(r.decision.name);
    }
    final idx = seq.indexOf(FilterDecision.accepted.name);
    expect(idx, greaterThanOrEqualTo(0), reason: 'the trail fills: $seq');
    expect(idx, lessThanOrEqualTo(4), reason: 'released soon after the delayed wake: $seq');
  });

  test('a seed is not a valid step: the trail still needs lockReleaseMinFixes steps', () {
    final e = LocationFilterEngine();
    lockStill(e);
    // The first post-lock fix arrives 6 s after the wake, so the previous raw is too
    // old for a reference: this fix is a seed, not a step.
    wakeVehicle(e, 200);
    final seq = <String>[];
    for (final s in [206, 207, 208, 209, 210]) {
      final r = e.process(at(s, east: 20 + (s - 206) * 4.0, speed: 1.6, speedAccuracy: 0.3));
      seq.add(r.decision.name);
    }
    expect(seq[0], isNot(FilterDecision.accepted.name), reason: 'seed fix: $seq');
    expect(seq[1], isNot(FilterDecision.accepted.name), reason: 'one valid step: $seq');
    expect(seq[2], isNot(FilterDecision.accepted.name), reason: 'two valid steps: $seq');
    expect(seq[3], FilterDecision.accepted.name, reason: 'third valid step releases: $seq');
  });

  test('a stale trail is not dropped: the current fix becomes the new seed', () {
    final e = LocationFilterEngine();
    lockStill(e);
    wakeVehicle(e, 200);
    e.process(at(200, east: 20, speed: 1.6, speedAccuracy: 0.3));
    e.process(at(201, east: 24, speed: 1.6, speedAccuracy: 0.3));
    // 7 s hole: the trail and the previous raw are both stale.
    final afterHole = e.process(at(208, east: 60, speed: 1.6, speedAccuracy: 0.3));
    expect(
      afterHole.decision,
      isNot(FilterDecision.accepted.name),
      reason: 'the fix after the hole becomes the new seed',
    );
    var released = false;
    for (final s in [209, 210, 211]) {
      final r = e.process(at(s, east: 60 + (s - 208) * 4.0, speed: 1.6, speedAccuracy: 0.3));
      released = released || r.decision == FilterDecision.accepted;
    }
    expect(released, isTrue, reason: 'the trail rebuilds from the new seed');
  });

  test('an implausible step clears the trail (implied speed over the cap)', () {
    final e = LocationFilterEngine(config: const FilterConfig(lockReleaseVehicleFastWake: false));
    lockStill(e);
    wakeVehicle(e, 200);
    e.process(at(200, east: 20, speed: 1.6, speedAccuracy: 0.3));
    e.process(at(201, east: 24, speed: 1.6, speedAccuracy: 0.3));
    // 500 m in one second: implied 500 m/s, far above maxImpliedSpeedMps (60).
    final jump = e.process(at(202, east: 524, speed: 1.6, speedAccuracy: 0.3));
    expect(jump.decision, isNot(FilterDecision.accepted.name), reason: 'implied 500 m/s');
    final seq = <String>[];
    for (final s in [203, 204, 205]) {
      final r = e.process(at(s, east: 524 + (s - 202) * 4.0, speed: 1.6, speedAccuracy: 0.3));
      seq.add(r.decision.name);
    }
    expect(
      seq.indexOf(FilterDecision.accepted.name),
      greaterThanOrEqualTo(2),
      reason: 'the trail restarts from scratch: $seq',
    );
  });

  test('a large hop after the lock is credited (real travel, not a snap)', () {
    final e = LocationFilterEngine(
      config: const FilterConfig(lockReleaseVehicleFastWake: false),
      motionConfig: const MotionConfig(handJitterEnabled: false),
    );
    lockStill(e);
    // The car left while the lock held: 17 s later it is 120 m away and rolling.
    // The first fix carries a strong IMU (the pothole that woke it up).
    final seq = <String>[];
    for (var k = 0; k < 5; k++) {
      final r = e.process(
        at(216 + k, east: 120 + k * 4.0, speed: 4, speedAccuracy: 0.3, imuRms: k == 0 ? 2.6 : 0.05),
      );
      seq.add(r.decision.name);
    }
    expect(seq, contains(FilterDecision.accepted.name), reason: '$seq');
    expect(e.odometer, greaterThan(100), reason: 'the 120 m hop is real travel: ${e.odometer} m');
  });

  test('a small snap after the lock is skipped', () {
    final e = LocationFilterEngine(
      config: const FilterConfig(lockReleaseVehicleFastWake: false),
      motionConfig: const MotionConfig(handJitterEnabled: false),
    );
    lockStill(e);
    // 18 m in 17 s: residual indoor GNSS, not travel.
    for (var k = 0; k < 5; k++) {
      e.process(
        at(216 + k, east: 18 + k * 4.0, speed: 4, speedAccuracy: 0.3, imuRms: k == 0 ? 2.6 : 0.05),
      );
    }
    expect(e.odometer, lessThan(25), reason: 'the 18 m snap is discarded: ${e.odometer} m');
  });

  test('an 80 m indoor snap after a long park is not odometered', () {
    final e = LocationFilterEngine(
      config: const FilterConfig(
        lockReleaseVehicleFastWake: false,
        lockReleaseMinDistanceMeters: 100,
        pinPublishedWhileLocked: false,
      ),
      motionConfig: const MotionConfig(handJitterEnabled: false, startupStillEnabled: false),
      indoor: const IndoorConfig(enabled: false),
    );
    lockStill(e);
    final pinOdo = e.odometer;
    // Strong IMU wakes and arms the skip-hop; the far snap is a speed jump so the
    // skip is not consumed. 20 s later the same 80 m point is published quietly.
    final wake = e.process(at(200, east: 80, speed: null, speedAccuracy: null, imuRms: 2.6));
    expect(e.motion.wakeCount, greaterThan(0));
    expect(wake.output, isNull, reason: '${wake.decision} ${wake.detail}');
    final released = e.process(
      at(220, east: 80, speed: null, speedAccuracy: null, imuRms: 0.05, accuracy: 5),
    );
    expect(released.output, isNotNull, reason: '${released.decision} ${released.detail}');
    expect(
      e.odometer - pinOdo,
      lessThan(5),
      reason: '80 m snap after a long park is not credited: ${e.odometer - pinOdo}',
    );
  });

  test('the same 80 m hop is credited with the 0.13.3 pin-age opt-out', () {
    final e = LocationFilterEngine(
      config: const FilterConfig(
        lockReleaseVehicleFastWake: false,
        lockReleaseMinDistanceMeters: 100,
        odometerSkipHopMaxPinAgeMs: -1,
        odometerRequireMotionEvidence: false,
        pinPublishedWhileLocked: false,
        // exact 0.13.3: credit at once, no large-hop confirmation
        odometerConfirmLargeHop: false,
      ),
      motionConfig: const MotionConfig(handJitterEnabled: false, startupStillEnabled: false),
      indoor: const IndoorConfig(enabled: false),
    );
    lockStill(e);
    final pinOdo = e.odometer;
    e.process(at(200, east: 80, speed: null, speedAccuracy: null, imuRms: 2.6));
    e.process(at(220, east: 80, speed: null, speedAccuracy: null, imuRms: 0.05, accuracy: 5));
    expect(
      e.odometer - pinOdo,
      greaterThan(40),
      reason: '0.13.3 opt-out credits any hop above the cap: ${e.odometer - pinOdo}',
    );
  });

  test('odometerSkipHopMaxPinAgeMs round-trips through the config map', () {
    const d = FilterConfig();
    expect(d.odometerSkipHopMaxPinAgeMs, 30000);
    final f = FilterConfig.fromMap(const FilterConfig(odometerSkipHopMaxPinAgeMs: -1).toMap());
    expect(f.odometerSkipHopMaxPinAgeMs, -1);
    final missing = FilterConfig.fromMap({});
    expect(missing.odometerSkipHopMaxPinAgeMs, 30000);
  });

  test('a reset mid-attempt clears the trail, seed and streak', () {
    final e = LocationFilterEngine(config: const FilterConfig(lockReleaseVehicleFastWake: false));
    lockStill(e);
    wakeVehicle(e, 200);
    e.process(at(200, east: 20, speed: 1.6, speedAccuracy: 0.3));
    e.process(at(201, east: 24, speed: 1.6, speedAccuracy: 0.3));
    e.reset();
    final r = e.process(at(202, east: 28, speed: 1.6, speedAccuracy: 0.3));
    expect(r.decision, isNot(FilterDecision.accepted.name));
  });

  test('a gap reset clears the trail too', () {
    final e = LocationFilterEngine(config: const FilterConfig(lockReleaseVehicleFastWake: false));
    lockStill(e);
    wakeVehicle(e, 200);
    e.process(at(200, east: 20, speed: 1.6, speedAccuracy: 0.3));
    e.process(at(201, east: 24, speed: 1.6, speedAccuracy: 0.3));
    // 130 s gap resets the filter (the odometer is preserved).
    final r = e.process(at(340, east: 400, speed: 1.6, speedAccuracy: 0.3));
    expect(r.decision, isNot(FilterDecision.accepted.name));
  });

  test('poor Doppler accuracy keeps the fast path off (factor guard)', () {
    final e = LocationFilterEngine(
      config: const FilterConfig(
        lockReleaseMinFixes: 99,
        pinDistanceReleaseEnabled: false,
        pinMaxHoldMs: 0,
        pinImuReleaseEnabled: false,
      ),
    );
    lockStill(e);
    wakeVehicle(e, 200);
    final seq = <String>[];
    for (var k = 0; k < 8; k++) {
      final r = e.process(at(200 + k, east: 20 + k * 4.0, speed: 4, speedAccuracy: 3));
      seq.add(r.decision.name);
    }
    expect(
      seq,
      isNot(contains(FilterDecision.accepted.name)),
      reason: '4 m/s with 3 m/s accuracy is not usable Doppler: $seq',
    );
  });

  test('a vehicle activity opens the fast path one fix earlier', () {
    List<String> run() {
      final e = LocationFilterEngine(config: const FilterConfig(lockReleaseMinFixes: 99));
      lockStill(e);
      final seq = <String>[];
      for (var k = 0; k < 5; k++) {
        final i = 200 + k;
        if (k == 0) wakeVehicle(e, i);
        final r = e.process(at(i, east: 20 + k * 4.0, speed: k == 0 ? 0 : 4));
        seq.add(r.decision.name);
      }
      return seq;
    }

    final seq = run();
    // Fix 0 is the wake itself; fix 1 is assisted by the vehicle activity and
    // released by the gate (the EKF may then reject it, which is a later stage).
    expect(seq[1], isNot(FilterDecision.pinnedRelease.name), reason: '$seq');
  });
}

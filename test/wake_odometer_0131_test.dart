// 0.13.1: Doppler wake guards, wake-armed release gate and odometer rules.
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

int _ms(num s) => t0.add(Duration(milliseconds: (s * 1000).round())).millisecondsSinceEpoch;

/// 200 s of a still phone at the origin: state `still`, lock engaged.
LocationFilterEngine parked({
  FilterConfig filter = const FilterConfig(),
  MotionConfig motion = const MotionConfig(),
}) {
  final e = LocationFilterEngine(config: filter, motionConfig: motion);
  for (var i = 0; i < 200; i++) {
    e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
  }
  expect(e.motion.state(), MotionState.still);
  return e;
}

void main() {
  group('Doppler wake guards', () {
    test('a Doppler spike right after GNSS re-acquisition does not wake the lock', () {
      final e = parked();
      // 60 s without fixes (balanced / still), then a still probe re-acquires with 2-5 m/s.
      final speeds = [5.0, 4.5, 3.2, 1.4, 0.4, 0.2, 0.1, 0.1];
      for (var k = 0; k < speeds.length; k++) {
        e.process(
          fixAt(
            260 + k,
            east: k.isEven ? 2 : -2,
            speed: speeds[k],
            speedAccuracy: 0.4,
            imuRms: 0.05,
            imuSamples: 20,
          ),
        );
      }
      expect(e.motion.state(), MotionState.still);
      expect(e.motion.wakeCount, 0);
    });

    test('with the acquire guard and IMU requirement off, the same spike wakes (0.13.0)', () {
      final e = parked(
        motion: const MotionConfig(
          dopplerWakeIgnoreAfterAcquireMs: 0,
          stationaryDopplerWakeRequiresImu: false,
        ),
      );
      for (final (k, v) in [5.0, 4.5, 3.2, 1.4].indexed) {
        e.process(fixAt(260 + k, speed: v, speedAccuracy: 0.4, imuRms: 0.05, imuSamples: 20));
      }
      expect(e.motion.state(), MotionState.moving);
      expect(e.motion.lastWakeSource, 'doppler');
    });

    test('treadmill-level vibration does not corroborate a Doppler wake', () {
      final e = parked(motion: const MotionConfig(stationaryWakeOnImu: false));
      for (var k = 0; k < 10; k++) {
        e.process(fixAt(200 + k, speed: 1.6, speedAccuracy: 0.4, imuRms: 0.9, imuSamples: 20));
      }
      expect(e.motion.state(), MotionState.still);
    });

    test('a moving activity corroborates Doppler at once (low-IMU vehicle)', () {
      final e = parked();
      e.motion.onActivity('in_vehicle', ts: _ms(200), confidence: 90);
      for (var k = 0; k < 6; k++) {
        e.process(
          fixAt(
            204 + k,
            east: k * 10.0,
            speed: 10,
            speedAccuracy: 0.4,
            imuRms: 0.05,
            imuSamples: 20,
          ),
        );
      }
      expect(e.motion.state(), MotionState.moving);
      expect(e.motion.lastWakeSource, 'activity');
    });
  });

  group('wake-armed release gate', () {
    test('an IMU wake arms the gate even when the woken fix is rejected early', () {
      final e = parked();
      final pin = e.lastOutput!;
      final odo = e.odometer;
      // Shake (strong IMU) together with a 25 m indoor snap, then jitter around it.
      final results = <FilterResult>[];
      for (var k = 0; k < 6; k++) {
        results.add(
          e.process(
            fixAt(
              200 + k,
              east: 25 + (k.isEven ? 0.5 : -0.5),
              accuracy: 3.3,
              speed: 0.05,
              speedAccuracy: 0.3,
              imuRms: 2.5,
              imuSamples: 20,
            ),
          ),
        );
      }
      expect(e.motion.wakeCount, greaterThan(0));
      expect(e.motion.lastWakeSource, 'imu');
      for (final r in results) {
        final out = r.emitted;
        if (out == null) continue;
        expect(
          haversineMeters(out.latitude, out.longitude, pin.latitude, pin.longitude),
          lessThan(2),
          reason: 'jitter around the snap is not a consistent trail: stay on the pin',
        );
      }
      expect(e.odometer - odo, lessThan(1));
    });

    test('a real walk after an IMU wake is released and odometered', () {
      final e = parked();
      final odo = e.odometer;
      for (var k = 0; k < 80; k++) {
        e.process(
          fixAt(
            200 + k,
            east: k * 1.4,
            accuracy: 4,
            speed: 1.4,
            speedAccuracy: 0.3,
            imuRms: 2.2,
            imuSamples: 20,
          ),
        );
      }
      expect(e.motion.state(), MotionState.moving);
      final walked = 79 * 1.4;
      expect(e.odometer - odo, greaterThan(walked * 0.8));
      expect(e.odometer - odo, lessThan(walked * 1.1));
      expect(e.lastOutput!.wakeSource, 'imu');
    });
  });

  group('odometer rules', () {
    test('jitter while moving around one spot is not odometered', () {
      final n = Noise(7);
      final e = LocationFilterEngine();
      for (var i = 0; i < 300; i++) {
        e.process(
          fixAt(
            i,
            east: n.gaussian(2),
            north: n.gaussian(2),
            accuracy: 4,
            imuRms: 0.6,
            imuSamples: 20,
          ),
        );
      }
      expect(e.motion.state(), MotionState.moving);
      expect(e.odometer, lessThan(10));
    });

    test('jitter is odometered with the 0.13.1 odometer rules off (control)', () {
      final n = Noise(7);
      final e = LocationFilterEngine(
        config: const FilterConfig(
          odometerRequireMotionEvidence: false,
          odometerMinNetDisplacementMeters: 0,
          odometerDopplerConsistency: false,
        ),
      );
      for (var i = 0; i < 300; i++) {
        e.process(
          fixAt(
            i,
            east: n.gaussian(2),
            north: n.gaussian(2),
            accuracy: 4,
            imuRms: 0.6,
            imuSamples: 20,
          ),
        );
      }
      expect(e.odometer, greaterThan(10));
    });

    test('a hop that Doppler says did not happen is capped', () {
      final e = LocationFilterEngine(
        config: const FilterConfig(odometerMinNetDisplacementMeters: 0),
      );
      for (var i = 0; i < 40; i++) {
        e.process(
          fixAt(
            i,
            east: i * 1.0,
            accuracy: 3,
            speed: 1.0,
            speedAccuracy: 0.2,
            imuRms: 2.0,
            imuSamples: 20,
          ),
        );
      }
      final before = e.odometer;
      // 12 m jump in 1 s while Doppler says 1 m/s.
      e.process(
        fixAt(
          40,
          east: 52,
          accuracy: 3,
          speed: 1.0,
          speedAccuracy: 0.2,
          imuRms: 2.0,
          imuSamples: 20,
        ),
      );
      expect(e.odometer - before, lessThan(1.2 + 3 + 0.01));
    });

    test('a vehicle without IMU or activity still accrues distance once Doppler wakes', () {
      final e = parked();
      final odo = e.odometer;
      for (var k = 0; k < 90; k++) {
        e.process(
          fixAt(
            200 + k,
            east: k * 12.0,
            accuracy: 5,
            speed: 12,
            speedAccuracy: 0.4,
            imuRms: 0.05,
            imuSamples: 20,
          ),
        );
      }
      expect(e.motion.state(), MotionState.moving);
      expect(e.odometer - odo, greaterThan(500), reason: '~1 km driven, minus the wake delay');
    });
  });

  test('0.13.1 options round-trip through the config map and keep documented defaults', () {
    const f = FilterConfig();
    expect(f.wakeReleaseGateOnAnyWake, isTrue);
    expect(f.odometerRequireMotionEvidence, isTrue);
    expect(f.odometerMotionEvidenceWindowMs, 15000);
    expect(f.odometerMinNetDisplacementMeters, 8.0);
    expect(f.odometerNetWindowMs, 30000);
    expect(f.odometerSkipReinitHop, isTrue);
    expect(f.odometerDopplerConsistency, isTrue);
    const m = MotionConfig();
    expect(m.dopplerWakeIgnoreAfterAcquireMs, 10000);
    expect(m.dopplerAcquireGapMs, 5000);
    expect(m.stationaryDopplerWakeRequiresImu, isTrue);
    expect(m.dopplerWakeImuMinRms, 1.5);
    expect(m.dopplerWakeSustainedMs, 20000);

    final f2 = FilterConfig.fromMap(
      const FilterConfig(
        wakeReleaseGateOnAnyWake: false,
        odometerRequireMotionEvidence: false,
        odometerMotionEvidenceWindowMs: 5000,
        odometerMinNetDisplacementMeters: 3,
        odometerNetWindowMs: 10000,
        odometerSkipReinitHop: false,
        odometerDopplerConsistency: false,
      ).toMap(),
    );
    expect(f2.wakeReleaseGateOnAnyWake, isFalse);
    expect(f2.odometerRequireMotionEvidence, isFalse);
    expect(f2.odometerMotionEvidenceWindowMs, 5000);
    expect(f2.odometerMinNetDisplacementMeters, 3);
    expect(f2.odometerNetWindowMs, 10000);
    expect(f2.odometerSkipReinitHop, isFalse);
    expect(f2.odometerDopplerConsistency, isFalse);
    final m2 = MotionConfig.fromMap(
      const MotionConfig(
        dopplerWakeIgnoreAfterAcquireMs: 0,
        dopplerAcquireGapMs: 2000,
        stationaryDopplerWakeRequiresImu: false,
        dopplerWakeImuMinRms: 1.0,
        dopplerWakeSustainedMs: 0,
      ).toMap(),
    );
    expect(m2.dopplerWakeIgnoreAfterAcquireMs, 0);
    expect(m2.dopplerAcquireGapMs, 2000);
    expect(m2.stationaryDopplerWakeRequiresImu, isFalse);
    expect(m2.dopplerWakeImuMinRms, 1.0);
    expect(m2.dopplerWakeSustainedMs, 0);
  });

  test('wakeSource round-trips through LocationFix and MotionUpdate maps', () {
    final fix = fixAt(0).copyWith(wakeSource: 'imu');
    expect(LocationFix.fromMap(fix.toMap()).wakeSource, 'imu');
    expect(
      MotionUpdate.fromMap({'state': 'moving', 'wakeSource': 'doppler'}).wakeSource,
      'doppler',
    );
  });
}

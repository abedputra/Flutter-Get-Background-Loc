// Synthetic replay (no real coordinates): a phone parked long enough to be anchored, then
// driven away in a car holder with a smooth IMU and without usable Doppler speed.
// Before 0.11.0 the anchor swallowed the whole drive (every fix "anchored ... no motion exit")
// and the EKF could stay stuck after a turn; the outward-trail exit and the moving-trail
// re-init fix both.
import 'dart:math' as math;

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

/// 400 m east along a "canal road", then 200 m south into a side street.
(double, double) route(double s) => s <= 400 ? (s, 0) : (400, -(s - 400));

class DriveRun {
  int outputs = 0;
  int fixes = 0;
  double maxError = 0;
  final errors = <double>[];
  late LocationFilterEngine engine;
}

DriveRun drive({
  IndoorConfig indoor = const IndoorConfig(),
  MotionConfig motion = const MotionConfig(),
  bool doppler = false,
  double imu = 0.3,
  int everySeconds = 1,
  double speedMps = 8,
  double noise = 0,
}) {
  final run = DriveRun();
  final e = run.engine = LocationFilterEngine(indoor: indoor, motionConfig: motion);
  final n = Noise(7);
  // Parked for 2 min: anchored.
  for (var i = 0; i < 120; i++) {
    e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
  }
  expect(e.isAnchored, isTrue);
  for (var k = 0; k * speedMps <= 600; k += everySeconds) {
    final s = k * speedMps;
    final (east, north) = route(s);
    final f = fixAt(
      120 + k,
      east: east + n.gaussian(noise),
      north: north + n.gaussian(noise),
      accuracy: 5,
      speed: doppler ? speedMps : null,
      speedAccuracy: doppler ? 0.5 : null,
      bearing: doppler ? (s <= 400 ? 90 : 180) : null,
      imuRms: imu,
      imuSamples: 20,
    );
    run.fixes++;
    final r = e.process(f);
    final o = r.output ?? r.held;
    if (r.output != null) run.outputs++;
    if (o != null) {
      final d = haversineMeters(o.latitude, o.longitude, f.latitude, f.longitude);
      run.errors.add(d);
      run.maxError = math.max(run.maxError, d);
    }
  }
  return run;
}

double p90(List<double> v) => ([...v]..sort())[(v.length * 0.9).floor().clamp(0, v.length - 1)];

void main() {
  group('leaving the anchor when driving away without motion sensors', () {
    test('smooth IMU, no Doppler: the output follows the road', () {
      final r = drive();
      expect(r.engine.isAnchored, isFalse);
      expect(r.engine.trailExitCount, 1);
      expect(r.outputs / r.fixes, greaterThan(0.8));
      expect(p90(r.errors), lessThan(15));
      expect(r.engine.motion.state(), MotionState.moving);
    });

    test('mounted phone (IMU 0.05) with GNSS noise still follows the road', () {
      final r = drive(imu: 0.05, noise: 2);
      expect(r.engine.isAnchored, isFalse);
      expect(r.outputs / r.fixes, greaterThan(0.8));
      expect(p90(r.errors), lessThan(20));
    });

    test('the 90-degree turn without Doppler re-initializes on the moving trail', () {
      final r = drive();
      expect(r.engine.trailReinitCount, greaterThanOrEqualTo(1));
      // The last fixes (after the turn) are tracked closely.
      expect(r.errors.sublist(r.errors.length - 10).reduce(math.max), lessThan(15));
    });

    test('sparse low-power fixes (every 30 s) release the anchor after two outward fixes', () {
      final r = drive(everySeconds: 30);
      expect(r.engine.isAnchored, isFalse);
      expect(r.engine.trailExitCount, 1);
    });

    test('with Doppler speed nothing changes (speed exit as before)', () {
      final r = drive(doppler: true);
      expect(r.engine.trailExitCount, 0);
      expect(r.outputs, r.fixes);
    });

    test(
      'anchorTrailExitEnabled: false keeps the anchor when the geofence fallback is also off',
      () {
        final r = drive(
          indoor: const IndoorConfig(anchorTrailExitEnabled: false),
          motion: const MotionConfig(stationaryGeofenceFallbackEnabled: false),
        );
        expect(r.engine.isAnchored, isTrue);
        expect(r.outputs, lessThan(5));
        expect(r.maxError, greaterThan(400)); // the output stayed at the parking spot
      },
    );
  });

  group('a still phone keeps its anchor', () {
    LocationFilterEngine parked() {
      final e = LocationFilterEngine();
      for (var i = 0; i < 120; i++) {
        e.process(fixAt(i, speed: null, imuRms: 0.05, imuSamples: 20));
      }
      expect(e.isAnchored, isTrue);
      return e;
    }

    test('a static far multipath cluster does not count as a trail', () {
      final e = parked();
      for (var i = 120; i < 240; i++) {
        e.process(fixAt(i, east: 45, accuracy: 4, speed: null, imuRms: 0.05, imuSamples: 20));
      }
      expect(e.trailExitCount, 0);
    });

    test('a jittering far cluster (back and forth) does not count as a trail', () {
      final e = parked();
      for (var i = 120; i < 240; i++) {
        final east = 40.0 + (i.isEven ? 6 : -6);
        e.process(fixAt(i, east: east, accuracy: 4, speed: null, imuRms: 0.05, imuSamples: 20));
      }
      expect(e.trailExitCount, 0);
      expect(e.isAnchored, isTrue);
    });

    test('a slow outward drift (1 m per fix) does not count as a trail', () {
      final e = parked();
      for (var i = 120; i < 180; i++) {
        final east = 26.0 + (i - 120);
        e.process(fixAt(i, east: east, accuracy: 4, speed: null, imuRms: 0.05, imuSamples: 20));
      }
      expect(e.trailExitCount, 0);
    });

    test('inaccurate outward fixes do not count as a trail', () {
      final e = parked();
      for (var i = 120; i < 140; i++) {
        final east = 30.0 + 8 * (i - 120);
        e.process(fixAt(i, east: east, accuracy: 35, speed: null, imuRms: 0.05, imuSamples: 20));
      }
      expect(e.trailExitCount, 0);
    });
  });

  test('trail options round-trip through the config map', () {
    const cfg = LocationConfig(
      indoor: IndoorConfig(anchorTrailExitEnabled: false, anchorTrailMinFixes: 4),
    );
    final back = LocationConfig.fromMap(cfg.toMap()).indoor;
    expect(back.anchorTrailExitEnabled, isFalse);
    expect(back.anchorTrailMinFixes, 4);
  });

  test('still probe options round-trip through the config map', () {
    const cfg = LocationConfig(
      motion: MotionConfig(stillProbeIntervalMs: 90000, stillProbeDurationMs: 15000),
    );
    final m = cfg.toMap()['motion'] as Map;
    expect(m['stillProbeIntervalMs'], 90000);
    expect(m['stillProbeDurationMs'], 15000);
    final back = LocationConfig.fromMap(cfg.toMap()).motion;
    expect(back.stillProbeIntervalMs, 90000);
    expect(back.stillProbeDurationMs, 15000);
    expect(const MotionConfig().stillProbeIntervalMs, 120000);
  });

  // The field failure: the low-power request delivered nothing for ~17 min while driving. The
  // native silence probe then delivers a 1 Hz burst far from the parked spot. After the stop
  // timeout the stationary lock is on, so a plausible implied-speed geofence fallback (AR is
  // silent in this synthetic drive) must leave still; a teleport would stay pinned.
  test('a probe burst after a long silence leaves the anchor quickly', () {
    final e = LocationFilterEngine();
    for (var i = 0; i < 120; i++) {
      e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
    }
    expect(e.isAnchored, isTrue);
    const gap = 1000; // s without any fix
    var firstOut = -1;
    for (var k = 0; k < 20; k++) {
      final east = 1200.0 + k * 9; // driving east, ~9 m/s
      final r = e.process(
        fixAt(120 + gap + k, east: east, accuracy: 6, speed: null, imuRms: 0.3, imuSamples: 20),
      );
      final o = r.output;
      if (o != null && firstOut < 0) {
        final f = fixAt(120 + gap + k, east: east);
        if (haversineMeters(o.latitude, o.longitude, f.latitude, f.longitude) < 30) firstOut = k;
      }
    }
    expect(e.isAnchored, isFalse);
    expect(firstOut, inInclusiveRange(0, 5));
    expect(e.motion.state(), MotionState.moving);
  });

  test('after the stop timeout a real drive-away is still detected (geofence fallback)', () {
    // Park longer than stopTimeoutMs so the lock is engaged, then drive.
    final e = LocationFilterEngine();
    for (var i = 0; i < 200; i++) {
      e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
    }
    expect(e.motion.state(), MotionState.still);
    var firstOut = -1;
    for (var k = 0; k * 8 <= 600; k++) {
      final s = k * 8.0;
      final (east, north) = route(s);
      final f = fixAt(200 + k, east: east, north: north, accuracy: 5, imuRms: 0.05, imuSamples: 20);
      final out = e.process(f).output;
      if (out != null && firstOut < 0) {
        if (haversineMeters(out.latitude, out.longitude, f.latitude, f.longitude) < 30) {
          firstOut = k;
        }
      }
    }
    expect(e.motion.state(), MotionState.moving);
    expect(e.isAnchored, isFalse);
    expect(firstOut, greaterThanOrEqualTo(0));
    expect(
      firstOut,
      lessThan(30),
      reason: 'a real 8 m/s drive must be followed within ~150 m + 2 fixes',
    );
  });

  test('after the stop timeout Doppler or IMU still wakes a real drive', () {
    final e = LocationFilterEngine();
    for (var i = 0; i < 200; i++) {
      e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
    }
    expect(e.motion.state(), MotionState.still);
    // A smooth (low-IMU) vehicle without activity recognition: since 0.13.1 Doppler
    // alone needs `dopplerWakeSustainedMs` (20 s) of moving speed to wake the lock.
    for (var k = 0; k < 30; k++) {
      e.process(
        fixAt(
          200 + k,
          east: k * 8.0,
          accuracy: 5,
          speed: 8,
          speedAccuracy: 0.4,
          imuRms: 0.05,
          imuSamples: 20,
        ),
      );
    }
    expect(e.motion.state(), MotionState.moving);
    expect(e.motion.lastWakeSource, isNotNull);
  });

  test('0.13.0 behaviour: Doppler alone wakes at once with the IMU requirement off', () {
    final e = LocationFilterEngine(
      motionConfig: const MotionConfig(stationaryDopplerWakeRequiresImu: false),
    );
    for (var i = 0; i < 200; i++) {
      e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
    }
    expect(e.motion.state(), MotionState.still);
    for (var k = 0; k < 10; k++) {
      e.process(
        fixAt(
          200 + k,
          east: k * 8.0,
          accuracy: 5,
          speed: 8,
          speedAccuracy: 0.4,
          imuRms: 0.05,
          imuSamples: 20,
        ),
      );
    }
    expect(e.motion.state(), MotionState.moving);
    expect(e.motion.lastWakeSource, 'doppler');
  });
}

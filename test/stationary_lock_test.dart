import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

LocationFilterEngine parked({int seconds = 200, MotionConfig motion = const MotionConfig()}) {
  final e = LocationFilterEngine(motionConfig: motion);
  for (var i = 0; i < seconds; i++) {
    e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
  }
  expect(e.motion.state(), MotionState.still);
  return e;
}

void main() {
  group('stationary lock', () {
    test('pins the last good point and ignores GNSS displacement', () {
      final e = parked();
      final pin = e.lastOutput!;
      for (var i = 200; i < 230; i++) {
        final r = e.process(
          fixAt(i, east: 60, accuracy: 5, speed: null, imuRms: 0.05, imuSamples: 20),
        );
        expect(r.decision, FilterDecision.pinned);
        final out = r.emitted!;
        expect(
          haversineMeters(out.latitude, out.longitude, pin.latitude, pin.longitude),
          lessThan(2),
        );
      }
      expect(e.motion.state(), MotionState.still);
    });

    test('a 2-4 m/step creep from a far cluster does not leave still', () {
      final e = parked();
      final pin = e.lastOutput!;
      var east = 59.5;
      for (var i = 200; i < 220; i++) {
        east += i.isEven ? 2.1 : 3.9;
        e.process(fixAt(i, east: east, accuracy: 6.1, speed: null, imuRms: 0.05, imuSamples: 20));
      }
      expect(e.motion.state(), MotionState.still);
      expect(e.trailExitCount, 0);
      final out = e.lastOutput!;
      expect(
        haversineMeters(out.latitude, out.longitude, pin.latitude, pin.longitude),
        lessThan(2),
      );
    });

    test('implied-speed gate rejects a 70 m/s snap from the published point', () {
      final e = parked();
      final r = e.process(
        fixAt(200.94, east: 65.5, accuracy: 6, speed: null, imuRms: 0.05, imuSamples: 20),
      );
      expect(r.decision, anyOf(FilterDecision.rejectedSpeedJump, FilterDecision.pinned));
      expect(e.motion.state(), MotionState.still);
      if (r.emitted != null) {
        final pin = e.lastOutput!;
        // Stay on the parked point, not the snap.
        expect(haversineMeters(pin.latitude, pin.longitude, baseLat, baseLng), lessThan(15));
      }
    });

    test('implied-speed gate rejects a 186 m/s snap from the published point', () {
      final e = parked();
      final first = e.process(fixAt(200.94, east: 65.5, accuracy: 6, imuRms: 0.05, imuSamples: 20));
      expect(first.decision, anyOf(FilterDecision.rejectedSpeedJump, FilterDecision.pinned));
      final second = e.process(fixAt(201.94, east: 250, accuracy: 3, imuRms: 0.05, imuSamples: 20));
      expect(second.decision, anyOf(FilterDecision.rejectedSpeedJump, FilterDecision.pinned));
      expect(e.motion.state(), MotionState.still);
    });

    test(
      'a moving activity leaves still only after motionTriggerDelay, and is cancelled by still',
      () {
        final e = parked();
        e.motion.onActivity(
          'walking',
          ts: t0.add(const Duration(seconds: 200)).millisecondsSinceEpoch,
        );
        expect(
          e.motion.state(t0.add(const Duration(seconds: 201)).millisecondsSinceEpoch),
          MotionState.still,
        );
        e.motion.onActivity(
          'still',
          ts: t0.add(const Duration(seconds: 202)).millisecondsSinceEpoch,
        );
        expect(
          e.motion.state(t0.add(const Duration(seconds: 206)).millisecondsSinceEpoch),
          MotionState.still,
        );

        e.motion.onActivity(
          'walking',
          ts: t0.add(const Duration(seconds: 210)).millisecondsSinceEpoch,
        );
        expect(
          e.motion.state(t0.add(const Duration(seconds: 212)).millisecondsSinceEpoch),
          MotionState.still,
        );
        expect(
          e.motion.state(t0.add(const Duration(seconds: 214)).millisecondsSinceEpoch),
          MotionState.moving,
        );
      },
    );

    test('sustained IMU above the motion RMS leaves still', () {
      final e = parked();
      FilterResult? last;
      for (var i = 200; i < 206; i++) {
        last = e.process(fixAt(i, imuRms: 0.8, imuSamples: 20, speed: 0, speedAccuracy: 0.3));
      }
      expect(e.motion.state(), MotionState.moving);
      expect(last!.decision, isNot(FilterDecision.pinned));
    });

    test('Doppler at walking pace for N fixes after a wake leaves still', () {
      final e = parked();
      for (var i = 200; i < 205; i++) {
        e.process(
          // Walking: Doppler at walking pace with walking-level IMU (>= dopplerWakeImuMinRms).
          fixAt(i, east: i - 200.0, speed: 1.5, speedAccuracy: 0.3, imuRms: 1.8, imuSamples: 20),
        );
      }
      expect(e.motion.state(), MotionState.moving);
    });

    test('Doppler with low IMU needs sustained motion before it leaves still', () {
      final e = parked();
      for (var i = 200; i < 210; i++) {
        e.process(
          fixAt(i, east: i - 200.0, speed: 1.5, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20),
        );
      }
      expect(e.motion.state(), MotionState.still);
      for (var i = 210; i < 230; i++) {
        e.process(
          fixAt(i, east: i - 200.0, speed: 1.5, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20),
        );
      }
      expect(e.motion.state(), MotionState.moving);
      expect(e.motion.lastWakeSource, 'doppler');
    });

    test('geofence fallback leaves still after a plausible drive when AR is dead', () {
      final e = parked();
      // activityStartupGraceMs is 60 s; parked 200 s with no AR events => AR dead.
      expect(
        e.motion.geofenceFallbackAllowed(
          t0.add(const Duration(seconds: 200)).millisecondsSinceEpoch,
        ),
        isTrue,
      );
      FilterResult? last;
      // 200 m in 40 s = 5 m/s, two accurate fixes beyond 150 m.
      for (final t in [240, 241]) {
        last = e.process(
          fixAt(t, east: 200, accuracy: 5, speed: null, imuRms: 0.05, imuSamples: 20),
        );
      }
      expect(e.motion.state(), MotionState.moving);
      expect(last!.decision, isNot(FilterDecision.pinned));
      expect(
        haversineMeters(last.emitted!.latitude, last.emitted!.longitude, baseLat, baseLng),
        greaterThan(100),
      );
    });

    test('a teleport beyond the radius does not take the geofence fallback', () {
      final e = parked();
      e.process(fixAt(200.5, east: 200, accuracy: 5, imuRms: 0.05, imuSamples: 20));
      e.process(fixAt(201.0, east: 200, accuracy: 5, imuRms: 0.05, imuSamples: 20));
      expect(e.motion.state(), MotionState.still);
    });

    test('a still-probe burst of indoor jumps stays pinned', () {
      final e = parked();
      final pin = e.lastOutput!;
      // 1 Hz high-accuracy burst, positions snap around 60-220 m away.
      final bursts = [60.0, 62.0, 65.5, 188.0, 221.0, 220.0, 215.0];
      for (var i = 0; i < bursts.length; i++) {
        e.process(fixAt(200 + i * 0.2, east: bursts[i], accuracy: 4, imuRms: 0.05, imuSamples: 20));
      }
      expect(e.motion.state(), MotionState.still);
      expect(
        haversineMeters(
          e.lastOutput!.latitude,
          e.lastOutput!.longitude,
          pin.latitude,
          pin.longitude,
        ),
        lessThan(2),
      );
    });
  });

  test('new 0.12.0 options round-trip through the config map and keep documented defaults', () {
    const cfg = LocationConfig(
      filter: FilterConfig(maxImpliedSpeedMps: 45, odometerAccuracyThresholdMeters: 15),
      motion: MotionConfig(
        motionTriggerDelayMs: 5000,
        stationaryRadiusMeters: 200,
        activityRecognitionIntervalMs: 8000,
      ),
      indoor: IndoorConfig(leavingAnchorMinFixes: 4, anchorTrailScaleMinStep: false),
    );
    final back = LocationConfig.fromMap(cfg.toMap());
    expect(back.filter.maxImpliedSpeedMps, 45);
    expect(back.filter.odometerAccuracyThresholdMeters, 15);
    expect(back.motion.motionTriggerDelayMs, 5000);
    expect(back.motion.stationaryRadiusMeters, 200);
    expect(back.motion.activityRecognitionIntervalMs, 8000);
    expect(back.indoor.leavingAnchorMinFixes, 4);
    expect(back.indoor.anchorTrailScaleMinStep, isFalse);
    expect(const FilterConfig().maxImpliedSpeedMps, 60);
    expect(const FilterConfig().odometerAccuracyThresholdMeters, 20);
    expect(const MotionConfig().stationaryLockEnabled, isTrue);
    expect(const MotionConfig().motionTriggerDelayMs, 3000);
    expect(const MotionConfig().activityRecognitionIntervalMs, 10000);
    expect(const MotionConfig().activityStartupGraceMs, 60000);
    expect(const MotionConfig().stationaryRadiusMeters, 150);
    expect(const MotionConfig().stationaryRadiusMinFixes, 2);
    expect(const IndoorConfig().leavingAnchorMinFixes, 3);
    expect(const IndoorConfig().anchorTrailScaleMinStep, isTrue);
    expect(const IndoorConfig().anchorTrailMinStepAccuracyFactor, 0.5);
  });
}

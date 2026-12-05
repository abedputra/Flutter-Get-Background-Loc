import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'indoor_models_test.dart' show SpyPlatform;
import 'test_utils.dart';

int ms(num second) => t0.millisecondsSinceEpoch + (second * 1000).round();

LocationFix fx(num second, {double imu = 0.05, double? speed = 0, double accuracy = 5}) => fixAt(
  second,
  accuracy: accuracy,
  speed: speed,
  speedAccuracy: speed == null ? null : 0.3,
  imuRms: imu,
  imuSamples: 20,
);

/// OS says still + Doppler says still (3 fixes).
MotionTracker agreed() {
  final m = MotionTracker();
  m.onActivity('still', ts: ms(0));
  for (var i = 0; i < 4; i++) {
    m.onFix(fx(i));
  }
  expect(m.handJitterAgreement, isTrue);
  return m;
}

void main() {
  group('sustained motion (0.9.0)', () {
    test('one weak fix above the motion threshold does not reset the still window', () {
      final m = MotionTracker();
      m.onFix(fx(0, speed: null));
      expect(m.imuStill, isTrue);
      m.onFix(fx(1, imu: 0.6, speed: null));
      expect(m.imuStill, isTrue);
      m.onFix(fx(2, imu: 0.05, speed: null));
      m.onFix(fx(3, imu: 0.6, speed: null));
      m.onFix(fx(4, imu: 0.6, speed: null));
      expect(m.imuStill, isFalse); // two in a row
    });

    test('a strong shake counts at once', () {
      final m = MotionTracker();
      m.onFix(fx(0, speed: null));
      m.onFix(fx(1, imu: 2.5, speed: null));
      expect(m.imuStill, isFalse);
    });

    test('imuMotionMinFixes: 1 restores the old single-fix behaviour', () {
      final m = MotionTracker(const MotionConfig(imuMotionMinFixes: 1));
      m.onFix(fx(0, speed: null));
      m.onFix(fx(1, imu: 0.5, speed: null));
      expect(m.imuStill, isFalse);
    });
  });

  group('hand-jitter agreement (0.9.0)', () {
    test('a hand-held phone (RMS 0.4-1.0) keeps the still countdown while activity + Doppler say still', () {
      final m = agreed();
      var t = 4;
      for (var i = 0; i < 400; i++) {
        m.onFix(fx(t++, imu: i.isEven ? 0.45 : 0.9));
      }
      expect(m.imuStill, isTrue);
      expect(m.state(ms(t)), MotionState.still);
    });

    test('the same signal without agreement is motion (strict thresholds)', () {
      final m = MotionTracker();
      for (var i = 0; i < 20; i++) {
        m.onFix(fx(i, imu: 0.6, speed: null));
      }
      expect(m.imuStill, isFalse);
      expect(m.state(ms(20)), MotionState.moving);
    });

    test('real motion still ends the window: 5 consecutive fixes above the jitter threshold', () {
      final m = agreed();
      for (var i = 0; i < 4; i++) {
        m.onFix(fx(10 + i, imu: 2.2));
      }
      expect(m.imuStill, isTrue); // a pick-up lasting a few seconds is tolerated
      m.onFix(fx(14, imu: 2.2));
      expect(m.imuStill, isFalse);
    });

    test('activity leaving still restores the strict thresholds immediately', () {
      final m = agreed();
      m.onActivity('still', entering: false, ts: ms(10));
      expect(m.handJitterAgreement, isFalse);
      expect(m.imuStill, isFalse);
    });

    test('handJitterEnabled: false = strict thresholds even with agreement', () {
      final m = MotionTracker(const MotionConfig(handJitterEnabled: false));
      m.onActivity('still', ts: ms(0));
      for (var i = 0; i < 4; i++) {
        m.onFix(fx(i));
      }
      expect(m.handJitterAgreement, isFalse);
      m.onFix(fx(10, imu: 0.5));
      m.onFix(fx(11, imu: 0.5));
      expect(m.imuStill, isFalse);
    });

    test('new MotionConfig fields round trip', () {
      const c = MotionConfig(
        imuMotionMinFixes: 3,
        imuStrongMotionRms: 3.0,
        handJitterEnabled: false,
        imuJitterStillRms: 0.8,
        imuJitterMotionRms: 1.2,
        imuJitterMinFixes: 7,
        balancedWhenAnchored: false,
        fullTrackingWhileStill: true,
      );
      final r = MotionConfig.fromMap(c.toMap());
      expect(r.imuMotionMinFixes, 3);
      expect(r.imuStrongMotionRms, 3.0);
      expect(r.handJitterEnabled, isFalse);
      expect(r.imuJitterStillRms, 0.8);
      expect(r.imuJitterMotionRms, 1.2);
      expect(r.imuJitterMinFixes, 7);
      expect(r.balancedWhenAnchored, isFalse);
      expect(r.fullTrackingWhileStill, isTrue);
      const d = MotionConfig();
      expect(d.handJitterEnabled, isTrue);
      expect(d.balancedWhenAnchored, isTrue);
      expect(d.fullTrackingWhileStill, isFalse);
    });
  });

  group('large-accuracy fixes never move the position (0.9.0)', () {
    test('hAcc above 30 m is rejected and the last good position is re-emitted as held', () {
      final e = LocationFilterEngine();
      for (var i = 0; i < 12; i++) {
        e.process(fx(i, speed: null));
      }
      final base = e.lastOutput!;
      for (final acc in [31.0, 45.0, 80.0, 109.0]) {
        final r = e.process(fixAt(20 + acc, east: 60, accuracy: acc, imuRms: 0.05, imuSamples: 20));
        expect(r.output, isNull, reason: 'acc $acc');
        expect(r.held, isNotNull);
        expect(
          haversineMeters(base.latitude, base.longitude, r.held!.latitude, r.held!.longitude),
          lessThan(1.0),
        );
      }
    });

    test('coarseMaxAccuracyMeters can still be raised back to 50', () {
      final e = LocationFilterEngine(indoor: const IndoorConfig(coarseMaxAccuracyMeters: 50));
      for (var i = 0; i < 12; i++) {
        e.process(fx(i, speed: null));
      }
      final r = e.process(fixAt(13, accuracy: 40, imuRms: 0.05, imuSamples: 20));
      expect(r.output?.quality, FixQuality.coarse);
    });
  });

  group('low power while anchored (0.9.0)', () {
    Future<(SpyPlatform, BackgroundRuntime)> boot(MotionConfig m) async {
      final cfg = LocationConfig(motion: m);
      final fake = SpyPlatform({'config': cfg.toMap()});
      final rt = BackgroundRuntime(platform: fake);
      await rt.start();
      fake.controller.add({
        'type': 'motion',
        'activity': 'still',
        'transition': 'enter',
        'timestamp': ms(0),
      });
      await Future<void>.delayed(Duration.zero);
      return (fake, rt);
    }

    Future<void> feed(SpyPlatform fake, int from, int to, {double imu = 0.05}) async {
      for (var i = from; i < to; i++) {
        fake.controller.add({'type': 'location', 'fix': fx(i, imu: imu).toMap()});
      }
      await Future<void>.delayed(Duration.zero);
    }

    test('balanced priority 90 s after the fast anchor (0.13.5), high again on motion', () async {
      final (fake, rt) = await boot(const MotionConfig());
      await feed(fake, 1, 40);
      expect(rt.pipeline!.engine.isAnchored, isTrue);
      // A short stop (traffic light, parking lot) keeps high accuracy.
      expect(fake.priorities, isEmpty);
      await feed(fake, 40, 140);
      expect(
        rt.pipeline!.motion.state(ms(140)),
        isNot(MotionState.still),
      ); // below the 180 s timeout
      expect(fake.priorities, contains('balanced/30000'));
      fake.controller.add({
        'type': 'motion',
        'activity': 'walking',
        'transition': 'enter',
        'timestamp': ms(141),
      });
      await Future<void>.delayed(Duration.zero);
      expect(fake.priorities.last, startsWith('high'));
      await rt.dispose();
    });

    test('anchoredLowPowerDelayMs: 0 switches soon after the fast anchor (pre-0.13.5)', () async {
      final (fake, rt) = await boot(const MotionConfig(anchoredLowPowerDelayMs: 0));
      await feed(fake, 1, 40);
      expect(rt.pipeline!.engine.isAnchored, isTrue);
      expect(rt.pipeline!.motion.state(ms(40)), isNot(MotionState.still));
      expect(fake.priorities, contains('balanced/30000'));
      await rt.dispose();
    });

    test('balancedWhenAnchored: false waits for the stop timeout (old behaviour)', () async {
      final (fake, rt) = await boot(const MotionConfig(balancedWhenAnchored: false));
      await feed(fake, 1, 40);
      expect(rt.pipeline!.engine.isAnchored, isTrue);
      expect(fake.priorities, isEmpty);
      await rt.dispose();
    });
  });

  group('re-anchor on a persistent cluster (0.9.0)', () {
    // Anchor on a stationary spot, then the receiver settles 18 m away (inside the 25 m hold
    // radius, so the EKF - not the hold radius - refuses the fixes).
    LocationFilterEngine anchoredAtOrigin({IndoorConfig indoor = const IndoorConfig()}) {
      // Re-anchor is an internal correction of a drifted anchor. The 0.12.0
      // stationary lock pins the published point instead; disable it here so
      // the 0.9.0 behaviour stays covered.
      final e = LocationFilterEngine(
        indoor: indoor,
        motionConfig: const MotionConfig(stationaryLockEnabled: false),
      );
      e.motion.onActivity('still', ts: ms(0));
      for (var i = 0; i < 40; i++) {
        e.process(fx(i));
      }
      expect(e.isAnchored, isTrue);
      return e;
    }

    LocationFix far(int i, {double east = 18, double acc = 3}) => fixAt(
      i,
      east: east + (i.isEven ? 0.5 : -0.5),
      accuracy: acc,
      speed: 0,
      speedAccuracy: 0.3,
      imuRms: 0.05,
      imuSamples: 20,
    );

    test('a cluster that persists 120 s moves the anchor; before that the fixes are ignored', () {
      final e = anchoredAtOrigin();
      for (var i = 40; i < 140; i++) {
        e.process(far(i));
      }
      expect(e.reanchorCount, 0);
      for (var i = 140; i < 200; i++) {
        e.process(far(i));
      }
      expect(e.reanchorCount, 1);
      expect(e.isAnchored, isTrue);
      final out = e.process(far(200)).output!;
      final (_, lng) = offset(baseLat, baseLng, 18, 0);
      expect(haversineMeters(baseLat, lng, out.latitude, out.longitude), lessThan(3));
    });

    test('occasional multipath outliers do not stop the cluster (70 % inliers)', () {
      final e = anchoredAtOrigin();
      for (var i = 40; i < 220; i++) {
        e.process(i % 5 == 0 ? far(i, east: 30) : far(i));
      }
      expect(e.reanchorCount, greaterThanOrEqualTo(1));
    });

    test('inaccurate far fixes (> 8 m) never count as a cluster', () {
      final e = anchoredAtOrigin();
      for (var i = 40; i < 300; i++) {
        e.process(far(i, acc: 12));
      }
      expect(e.reanchorCount, 0);
    });

    test('a jump beyond anchorReanchorMaxMeters is never adopted without motion', () {
      final e = anchoredAtOrigin();
      for (var i = 40; i < 300; i++) {
        e.process(far(i, east: 80));
      }
      expect(e.reanchorCount, 0);
      expect(e.process(far(300, east: 80)).output, isNull);
    });

    test('anchorReanchorEnabled: false keeps the anchor for good', () {
      final e = anchoredAtOrigin(indoor: const IndoorConfig(anchorReanchorEnabled: false));
      for (var i = 40; i < 300; i++) {
        e.process(far(i));
      }
      expect(e.reanchorCount, 0);
      final r = e.process(far(300));
      expect(r.output, isNull);
    });

    test('an anchored position is re-emitted as held beyond holdMaxAgeMs', () {
      final e = anchoredAtOrigin(
        indoor: const IndoorConfig(anchorReanchorEnabled: false, holdMaxAgeMs: 60000),
      );
      for (var i = 40; i < 200; i++) {
        e.process(far(i));
      }
      final r = e.process(far(200));
      expect(r.output, isNull);
      expect(r.held, isNotNull);
    });

    test('config round trip', () {
      const c = IndoorConfig(
        anchorReanchorEnabled: false,
        anchorReanchorAfterMs: 90000,
        anchorReanchorMinFixes: 10,
        anchorReanchorMaxAccuracyMeters: 6,
        anchorReanchorMaxMeters: 25,
      );
      final r = IndoorConfig.fromMap(c.toMap());
      expect(r.anchorReanchorEnabled, isFalse);
      expect(r.anchorReanchorAfterMs, 90000);
      expect(r.anchorReanchorMinFixes, 10);
      expect(r.anchorReanchorMaxAccuracyMeters, 6);
      expect(r.anchorReanchorMaxMeters, 25);
      expect(const IndoorConfig().anchorReanchorEnabled, isTrue);
    });
  });
}

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

int ms(num second) => t0.millisecondsSinceEpoch + (second * 1000).round();

/// Fix with explicit IMU window and Doppler speed.
LocationFix fx(
  num second, {
  double east = 0,
  double north = 0,
  double accuracy = 5,
  double? speed = 0,
  double? speedAccuracy = 0.3,
  double imu = 0.05,
  double? bearing,
}) => fixAt(
  second,
  east: east,
  north: north,
  accuracy: accuracy,
  speed: speed,
  speedAccuracy: speed == null ? null : speedAccuracy,
  bearing: bearing,
  imuRms: imu,
  imuSamples: 20,
);

void main() {
  group('anchor hold (0.8.0)', () {
    // Drives the engine to an anchor with the legacy 45 s path (no activity/speed).
    LocationFilterEngine anchored({IndoorConfig indoor = const IndoorConfig()}) {
      final e = LocationFilterEngine(indoor: indoor);
      for (var i = 0; i < 70; i++) {
        e.process(fx(i, speed: null));
      }
      expect(e.isAnchored, isTrue);
      return e;
    }

    for (final jump in [50.0, 80.0]) {
      test('a persistent ${jump.toInt()} m jump held for > 2 min keeps the output put', () {
        final e = anchored();
        final base = e.lastOutput!;
        for (var i = 70; i < 70 + 150; i++) {
          // Still phone, GNSS says it moved: the same wrong cluster for 150 s.
          final r = e.process(fx(i, east: jump, accuracy: 3, speed: null));
          final o = r.output ?? r.held;
          expect(o, isNotNull);
          expect(
            haversineMeters(base.latitude, base.longitude, o!.latitude, o.longitude),
            lessThan(2.5),
            reason: 'second $i',
          );
        }
        expect(e.isAnchored, isTrue);
        expect(e.anchorHeldCount + e.heldCount, greaterThan(100));
      });
    }

    test('legacy behaviour (hold + cap off) snapped to the jump after ~1-2 min', () {
      final e = anchored(
        indoor: const IndoorConfig(anchorHoldEnabled: false, anchorMaxPositionStdMeters: 0),
      );
      final base = e.lastOutput!;
      var snapped = false;
      for (var i = 70; i < 70 + 400; i++) {
        final r = e.process(fx(i, east: 60, accuracy: 3, speed: null));
        final o = r.output;
        if (o != null &&
            haversineMeters(base.latitude, base.longitude, o.latitude, o.longitude) > 30) {
          snapped = true;
          break;
        }
      }
      expect(snapped, isTrue, reason: 'documents the 0.7.x leak this release fixes');
    });

    test('the covariance cap alone (hold off) also keeps the output put', () {
      final e = anchored(indoor: const IndoorConfig(anchorHoldEnabled: false));
      final base = e.lastOutput!;
      for (var i = 70; i < 70 + 200; i++) {
        final o = e.process(fx(i, east: 60, accuracy: 3, speed: null)).output;
        if (o != null) {
          expect(
            haversineMeters(base.latitude, base.longitude, o.latitude, o.longitude),
            lessThan(5),
          );
        }
      }
      expect(e.isAnchored, isTrue);
    });

    test('real walking exits promptly through the Doppler speed (and follows the track)', () {
      final e = anchored();
      var exitAt = -1;
      LocationFix? out;
      for (var k = 0; k < 30; k++) {
        final i = 70 + k;
        final r = e.process(fx(i, east: 1.4 * (k + 1), speed: 1.4, imu: 2.0, bearing: 90));
        out = r.output ?? out;
        if (!e.isAnchored && exitAt < 0) exitAt = k;
      }
      expect(exitAt, inInclusiveRange(0, 5), reason: 'exit within a few fixes');
      expect(out!.stationary, isFalse);
      // Follows the walker (east of the anchor) instead of being stuck.
      expect(haversineMeters(baseLat, baseLng, out.latitude, out.longitude), greaterThan(25));
    });

    test('walking without a Doppler speed still exits: motion + consecutive outside fixes', () {
      final e = anchored();
      var exitAt = -1;
      for (var k = 0; k < 60; k++) {
        e.process(fx(70 + k, east: 1.4 * (k + 1), speed: null, imu: 2.0));
        if (!e.isAnchored && exitAt < 0) exitAt = k;
      }
      expect(exitAt, inInclusiveRange(15, 30)); // 25 m exit radius at 1.4 m/s + 3 fixes
    });

    test('anchorSpeedExitEnabled=false: Doppler alone does not release the anchor', () {
      final e = anchored(indoor: const IndoorConfig(anchorSpeedExitEnabled: false));
      for (var k = 0; k < 10; k++) {
        e.process(fx(70 + k, east: 1.4 * (k + 1), speed: 1.4, imu: 2.0));
      }
      expect(
        e.isAnchored,
        isTrue,
      ); // 14 m: inside the exit radius, so only the speed rule could exit
    });
  });

  group('fast anchor (0.8.0)', () {
    /// Seconds (from the first fix) until the engine anchors, or -1.
    int anchorAt({
      IndoorConfig indoor = const IndoorConfig(),
      bool activityStill = true,
      double? speed = 0,
      double speedAccuracy = 0.3,
      double imu = 0.05,
      int seconds = 80,
    }) {
      final e = LocationFilterEngine(indoor: indoor);
      if (activityStill) e.motion.onActivity('still', ts: ms(0));
      for (var i = 0; i < seconds; i++) {
        e.process(fx(i, speed: speed, speedAccuracy: speedAccuracy, imu: imu));
        if (e.isAnchored) return i;
      }
      return -1;
    }

    test('IMU still + activity still + GNSS speed still: anchors after ~10 s, not 45 s', () {
      final s = anchorAt();
      expect(s, inInclusiveRange(9, 15));
    });

    test('keeps the 45 s fallback without the activity vote', () {
      expect(anchorAt(activityStill: false), inInclusiveRange(44, 60));
    });

    test('fastAnchorRequireActivity=false: IMU + GNSS speed are enough', () {
      expect(
        anchorAt(
          activityStill: false,
          indoor: const IndoorConfig(fastAnchorRequireActivity: false),
        ),
        inInclusiveRange(9, 15),
      );
    });

    test('no Doppler speed, or an unusable speedAccuracy, falls back to 45 s', () {
      expect(anchorAt(speed: null), inInclusiveRange(44, 60));
      expect(anchorAt(speedAccuracy: 2.5), inInclusiveRange(44, 60));
    });

    test(
      'moving Doppler speed blocks the anchor even when the IMU is quiet (smooth car / train)',
      () {
        expect(anchorAt(speed: 15, seconds: 120), -1);
      },
    );

    test('fastAnchorEnabled=false restores the 45 s anchor', () {
      expect(
        anchorAt(indoor: const IndoorConfig(fastAnchorEnabled: false)),
        inInclusiveRange(44, 60),
      );
    });

    test('vehicle idling at a red light (activity vehicle, speed 0, engine vibration) is not anchored fast', () {
      final e = LocationFilterEngine();
      e.motion.onActivity('vehicle', ts: ms(0));
      for (var i = 0; i < 40; i++) {
        e.process(fx(i, speed: 0, imu: 0.1));
      }
      expect(e.isAnchored, isFalse);
      expect(e.fastAnchorCount, 0);
    });

    test('counts fast anchors', () {
      final e = LocationFilterEngine();
      e.motion.onActivity('still', ts: ms(0));
      for (var i = 0; i < 20; i++) {
        e.process(fx(i));
      }
      expect(e.isAnchored, isTrue);
      expect(e.fastAnchorCount, 1);
    });
  });

  group('GNSS Doppler speed input (0.8.0)', () {
    MotionTracker tracker([MotionConfig c = const MotionConfig()]) => MotionTracker(c);

    void speeds(MotionTracker m, double mps, int n, {double acc = 0.3, int from = 0}) {
      for (var i = 0; i < n; i++) {
        m.onSpeed(mps, acc, ts: ms(from + i));
      }
    }

    test(
      'hysteresis: still < 0.5, moving >= 1.0, dead band keeps the state; 3 consecutive fixes',
      () {
        final m = tracker();
        speeds(m, 0.1, 2);
        expect(m.gnssStill, isFalse);
        speeds(m, 0.1, 1, from: 2);
        expect(m.gnssStill, isTrue);
        speeds(m, 0.7, 10, from: 3); // dead band
        expect(m.gnssStill, isTrue);
        speeds(m, 1.2, 2, from: 13);
        expect(m.gnssMoving, isFalse);
        speeds(m, 1.2, 1, from: 15);
        expect(m.gnssMoving, isTrue);
        speeds(m, 0.7, 5, from: 16); // dead band again: stays moving
        expect(m.gnssMoving, isTrue);
        speeds(m, 0.2, 3, from: 21);
        expect(m.gnssMoving, isFalse);
        expect(m.gnssStill, isTrue);
      },
    );

    test('an unusable speedAccuracy (null or too large) means unknown', () {
      final m = tracker();
      speeds(m, 0.0, 5);
      expect(m.gnssStill, isTrue);
      m.onSpeed(0.0, null, ts: ms(6));
      expect(m.gnssStill, isFalse);
      speeds(m, 0.0, 5, acc: 3.0, from: 7);
      expect(m.gnssStill, isFalse);
      expect(m.gnssMoving, isFalse);
    });

    test('Doppler "still" alone never makes the state still', () {
      final m = tracker();
      speeds(m, 0.0, 600); // ten minutes of speed 0, no IMU, no activity
      expect(m.gnssStill, isTrue);
      expect(m.imuStill, isFalse);
      expect(m.state(ms(600)), MotionState.unknown);
      // With IMU motion evidence it stays "moving".
      m.onImu(rms: 2.0, samples: 20, ts: ms(601));
      speeds(m, 0.0, 600, from: 601);
      expect(m.state(ms(1200)), isNot(MotionState.still));
    });

    test('Doppler "moving" is motion evidence: ends the still window and blocks a new one', () {
      final m = tracker();
      m.onImu(rms: 0.05, samples: 20, ts: ms(0));
      expect(m.imuStill, isTrue);
      speeds(m, 1.5, 3, from: 1);
      expect(m.gnssMoving, isTrue);
      expect(m.imuStill, isFalse);
      expect(m.hasRecentMotion(ms(4)), isTrue);
      m.onImu(rms: 0.05, samples: 20, ts: ms(5));
      expect(
        m.imuStill,
        isFalse,
        reason: 'a quiet IMU in a smooth vehicle must not open a still window',
      );
    });

    test('gnssSpeedEnabled=false ignores the speed (0.7.x behaviour)', () {
      final m = tracker(const MotionConfig(gnssSpeedEnabled: false));
      speeds(m, 1.5, 5);
      expect(m.gnssMoving, isFalse);
      speeds(m, 0.0, 5, from: 6);
      expect(m.gnssStill, isFalse);
    });

    test('new config fields round-trip through toMap / fromMap', () {
      const indoor = IndoorConfig(
        anchorHoldEnabled: false,
        anchorMaxPositionStdMeters: 3.5,
        anchorSpeedExitEnabled: false,
        fastAnchorEnabled: false,
        fastAnchorAfterStillMs: 7000,
        fastAnchorMinFixes: 4,
        fastAnchorRequireActivity: false,
      );
      final i2 = IndoorConfig.fromMap(indoor.toMap());
      expect(i2.anchorHoldEnabled, isFalse);
      expect(i2.anchorMaxPositionStdMeters, 3.5);
      expect(i2.anchorSpeedExitEnabled, isFalse);
      expect(i2.fastAnchorEnabled, isFalse);
      expect(i2.fastAnchorAfterStillMs, 7000);
      expect(i2.fastAnchorMinFixes, 4);
      expect(i2.fastAnchorRequireActivity, isFalse);
      const motion = MotionConfig(
        gnssSpeedEnabled: false,
        gnssStillSpeedMps: 0.4,
        gnssMovingSpeedMps: 1.5,
        gnssSpeedMaxAccuracyMps: 0.8,
        gnssSpeedMinFixes: 5,
      );
      final m2 = MotionConfig.fromMap(motion.toMap());
      expect(m2.gnssSpeedEnabled, isFalse);
      expect(m2.gnssStillSpeedMps, 0.4);
      expect(m2.gnssMovingSpeedMps, 1.5);
      expect(m2.gnssSpeedMaxAccuracyMps, 0.8);
      expect(m2.gnssSpeedMinFixes, 5);
      // Defaults.
      const d = IndoorConfig();
      expect(d.anchorHoldEnabled && d.anchorSpeedExitEnabled && d.fastAnchorEnabled, isTrue);
      expect(d.fastAnchorAfterStillMs, 10000);
      expect(const MotionConfig().gnssSpeedEnabled, isTrue);
      // Missing keys (config saved by 0.7.x) fall back to the defaults.
      expect(IndoorConfig.fromMap(const {}).fastAnchorEnabled, isTrue);
      expect(MotionConfig.fromMap(const {}).gnssMovingSpeedMps, 1.0);
    });
  });
}

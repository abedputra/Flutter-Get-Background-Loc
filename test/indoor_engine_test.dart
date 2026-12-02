import 'dart:math' as math;

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

void main() {
  late LocationFilterEngine engine;
  setUp(() => engine = LocationFilterEngine());

  /// Warm up with good fixes; returns the last second used.
  int warm({(double, int)? imu, int n = 8}) {
    for (var i = 0; i < n; i++) {
      engine.process(fixWith(i, accuracy: 5, imu: imu));
    }
    return n - 1;
  }

  group('1. degraded output path', () {
    test('fix between 15 m and 30 m is accepted as coarse (EKF R from hAcc)', () {
      warm();
      final r = engine.process(fixWith(10, accuracy: 30, east: 12));
      expect(r.decision, FilterDecision.accepted);
      expect(r.output!.quality, FixQuality.coarse);
      // A coarse fix hardly moves a tight track: R = 30²/2 dominates.
      final (_, lng) = offset(baseLat, baseLng, 0, 0);
      expect(haversineMeters(baseLat, lng, r.output!.latitude, r.output!.longitude), lessThan(6));
    });

    test('coarse fixes never wait for warm-up', () {
      final r = engine.process(fixWith(0, accuracy: 28));
      expect(r.decision, FilterDecision.accepted);
      expect(r.output!.quality, FixQuality.coarse);
    });

    test(
      'above the coarse limit: rejected, last good fix re-emitted as held with growing accuracy',
      () {
        warm();
        final base = engine.lastOutput!;
        final baseAcc = base.accuracy!;
        final r1 = engine.process(fixWith(17, accuracy: 80)); // 10 s after last good (t=7)
        expect(r1.decision, FilterDecision.rejectedAccuracyNoHdop);
        expect(r1.detail, contains('hAcc'));
        expect(r1.accepted, isFalse);
        expect(r1.rejected, isTrue);
        final h1 = r1.held!;
        expect(h1.quality, FixQuality.held);
        expect(h1.ageMs, 10000);
        expect(h1.latitude, base.latitude);
        expect(h1.accuracy, closeTo(baseAcc + 2.0 * math.sqrt(10), 1e-6));
        expect(h1.timestamp, fixAt(17).timestamp);

        var r2 = engine.process(fixWith(17, accuracy: 80));
        for (var t = 27; t <= 107; t += 10) {
          r2 = engine.process(fixWith(t, accuracy: 80));
        }
        expect(r2.held!.ageMs, 100000);
        expect(r2.held!.accuracy!, greaterThan(h1.accuracy!));
        expect(r2.held!.accuracy, closeTo(baseAcc + 2.0 * math.sqrt(100), 1e-6));
        expect(r2.emitted, same(r2.held));
      },
    );

    test('held stops after holdMaxAgeMs; can be disabled', () {
      engine.configure(const FilterConfig(), indoor: const IndoorConfig(holdMaxAgeMs: 20000));
      warm();
      expect(engine.process(fixWith(20, accuracy: 80)).held, isNotNull);
      expect(engine.process(fixWith(40, accuracy: 80)).held, isNull);
      engine.configure(const FilterConfig(), indoor: const IndoorConfig(holdEnabled: false));
      warm();
      expect(engine.process(fixWith(20, accuracy: 80)).held, isNull);
    });

    test('indoor.enabled=false restores strict gating (no coarse, no held)', () {
      engine.configure(const FilterConfig(), indoor: const IndoorConfig(enabled: false));
      warm();
      final r = engine.process(fixWith(10, accuracy: 30));
      expect(r.decision, FilterDecision.rejectedAccuracyNoHdop);
      expect(r.held, isNull);
    });

    test('mock rejection never re-emits a held fix', () {
      engine.configure(const FilterConfig(rejectMock: true));
      warm();
      final r = engine.process(fixAt(9, isMock: true));
      expect(r.decision, FilterDecision.rejectedMock);
      expect(r.held, isNull);
    });

    test('vAcc is confidence-only by default: degraded, not dropped', () {
      warm();
      final r = engine.process(fixWith(9, verticalAccuracy: 45));
      expect(r.accepted, isTrue);
      expect(r.output!.quality, FixQuality.degraded);
      final good = engine.process(fixWith(10, verticalAccuracy: 8, accuracy: 4));
      expect(good.output!.quality, FixQuality.good);
    });

    test('indoorLikely fix is degraded', () {
      warm();
      expect(engine.process(fixWith(9, indoorLikely: true)).output!.quality, FixQuality.degraded);
    });

    test('gap does not reset warm-up/EKF while the IMU says still', () {
      warm(imu: imuStill);
      final r = engine.process(fixWith(300, accuracy: 6, imu: imuStill));
      // A long still gap keeps warm-up / the EKF; the stationary lock re-emits the
      // last published point instead of a new accepted fix.
      expect(r.decision, FilterDecision.pinned);
      expect(engine.isWarmedUp, isTrue);
      expect(r.emitted, isNotNull);
    });

    test('gap still resets when the phone moved', () {
      warm(imu: imuStill);
      final r = engine.process(fixWith(300, accuracy: 6, imu: imuMoving));
      expect(r.decision, FilterDecision.warmingUp);
    });
  });

  group('2. stationary anchor', () {
    test('freezes after the still window at the accuracy-weighted mean, speed 0', () {
      final n = Noise(7);
      LocationFix? last;
      var anchoredAt = -1;
      for (var i = 0; i < 100; i++) {
        final r = engine.process(
          fixWith(i, east: n.gaussian(6), north: n.gaussian(6), accuracy: 10, imu: imuStill),
        );
        last = r.output ?? last;
        if (engine.isAnchored && anchoredAt < 0) anchoredAt = i;
      }
      expect(anchoredAt, inInclusiveRange(40, 60)); // anchorAfterStillMs = 45 s
      expect(last!.stationary, isTrue);
      expect(last.speed, 0);
      expect(engine.ekf.isStationary, isTrue);
      // anchor is close to the true position and stays put
      final err = haversineMeters(baseLat, baseLng, last.latitude, last.longitude);
      expect(err, lessThan(4));
      expect(last.accuracy!, lessThan(6));
    });

    test('stays anchored for far fixes while the phone is still (drift)', () {
      for (var i = 0; i < 70; i++) {
        engine.process(fixWith(i, accuracy: 8, imu: imuStill));
      }
      expect(engine.isAnchored, isTrue);
      final before = engine.lastOutput!;
      for (var i = 70; i < 85; i++) {
        engine.process(fixWith(i, east: 45, accuracy: 8, imu: imuStill));
      }
      expect(engine.isAnchored, isTrue);
      expect(
        haversineMeters(
          before.latitude,
          before.longitude,
          engine.lastOutput!.latitude,
          engine.lastOutput!.longitude,
        ),
        lessThan(2),
      );
    });

    test('leaves only on motion AND consecutive outside fixes', () {
      for (var i = 0; i < 70; i++) {
        engine.process(fixWith(i, accuracy: 8, imu: imuStill));
      }
      expect(engine.isAnchored, isTrue);
      // motion but fixes still inside the radius: stays
      for (var i = 70; i < 75; i++) {
        engine.process(fixWith(i, east: 3, accuracy: 8, imu: imuMoving));
      }
      expect(engine.isAnchored, isTrue);
      // outside fixes (>25 m) + motion for 3 consecutive fixes: leaves
      for (var i = 75; i < 79; i++) {
        engine.process(fixWith(i, east: 40, accuracy: 8, imu: imuMoving));
      }
      expect(engine.isAnchored, isFalse);
      final out = engine.process(fixWith(79, east: 40, accuracy: 8, imu: imuMoving)).output!;
      expect(out.stationary, isFalse);
      final e = haversineMeters(
        baseLat,
        offset(baseLat, baseLng, 40, 0).$2,
        out.latitude,
        out.longitude,
      );
      expect(e, lessThan(6)); // restarted on the new location
    });

    test('exit radius scales with accuracy (2x acc)', () {
      for (var i = 0; i < 70; i++) {
        engine.process(fixWith(i, accuracy: 8, imu: imuStill));
      }
      // 40 m away but acc 30 -> radius max(25, 60) = 60 m: inside, so no exit
      for (var i = 70; i < 78; i++) {
        engine.process(fixWith(i, east: 40, accuracy: 30, imu: imuMoving));
      }
      expect(engine.isAnchored, isTrue);
    });

    test('anchor can be disabled', () {
      engine.configure(const FilterConfig(), indoor: const IndoorConfig(anchorEnabled: false));
      for (var i = 0; i < 100; i++) {
        engine.process(fixWith(i, accuracy: 8, imu: imuStill));
      }
      expect(engine.isAnchored, isFalse);
    });
  });

  group('3. guarded EKF re-initialisation', () {
    List<FilterDecision> feed(
      int from,
      int count, {
      double east = 40,
      double acc = 5,
      (double, int)? imu,
    }) => [
      for (var i = 0; i < count; i++)
        engine.process(fixWith(from + i, east: east, accuracy: acc, imu: imu)).decision,
    ];

    test('EKF gate path never re-initialises: first disagreeing fixes are held', () {
      warm(imu: imuStill);
      final r = engine.process(fixWith(8, east: 40, imu: imuStill));
      expect(r.decision, FilterDecision.rejectedJump);
      expect(r.held!.quality, FixQuality.held);
      expect(r.held!.longitude, closeTo(baseLng, 1e-4)); // still the old position
      feed(9, 10, imu: imuStill);
      expect(engine.reinitCount, 0);
    });

    test('persistent jump + phone still -> held forever, no re-init', () {
      warm(imu: imuStill);
      final d = feed(8, 15, east: 4000, imu: imuStill);
      expect(d, everyElement(FilterDecision.rejectedSpeedJump));
      expect(engine.reinitCount, 0);
      final held = engine.process(fixWith(23, east: 4000, imu: imuStill)).held!;
      expect(held.longitude, closeTo(baseLng, 1e-4));
    });

    test('persistent agreeing accurate jump + motion -> re-init onto the cluster', () {
      warm(imu: imuStill);
      final d = feed(8, 8, east: 400, imu: imuMoving);
      expect(d.first, FilterDecision.rejectedSpeedJump);
      expect(engine.reinitCount, 1);
      expect(d.last, FilterDecision.accepted);
      final out = engine.lastOutput!;
      final target = offset(baseLat, baseLng, 400, 0);
      expect(haversineMeters(target.$1, target.$2, out.latitude, out.longitude), lessThan(8));
    });

    test('rejected fixes with accuracy > 15 m never re-init (multipath cluster indoors)', () {
      warm(imu: imuStill);
      feed(8, 12, east: 400, acc: 25, imu: imuMoving);
      expect(engine.reinitCount, 0);
    });

    test('rejected fixes that disagree with each other never re-init', () {
      warm(imu: imuStill);
      for (var i = 0; i < 12; i++) {
        engine.process(fixWith(8 + i, east: i.isEven ? 400 : -400, accuracy: 5, imu: imuMoving));
      }
      expect(engine.reinitCount, 0);
    });

    test('legacy mode (indoor disabled) keeps the unconditional EKF re-init', () {
      engine.configure(const FilterConfig(), indoor: const IndoorConfig(enabled: false));
      warm();
      feed(8, 10);
      expect(engine.ekf.state[0].isFinite, isTrue);
      // legacy: after >5 rejections the EKF re-initialised onto the new location
      final out = engine.process(fixWith(18, east: 40)).output;
      expect(out, isNotNull);
    });
  });
}

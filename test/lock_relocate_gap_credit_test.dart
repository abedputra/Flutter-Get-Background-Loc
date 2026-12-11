// 0.13.5 fixes E / F / gap credit / G from the 7 Dec 2026 field test.
// Synthetic Eiffel Tower offsets only (test_utils.dart), never real coordinates.
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

int _ms(num second) =>
    t0.add(Duration(milliseconds: (second * 1000).round())).millisecondsSinceEpoch;

/// 200 s at the origin with OS `still`: the stationary lock pins the origin.
void lockStill(LocationFilterEngine e) {
  for (var i = 0; i < 200; i++) {
    if (i >= 2) e.motion.onActivity('still', ts: _ms(i), confidence: 100);
    e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
  }
  expect(e.motion.isStationaryLocked, isTrue);
}

LocationFix still(num s, {double east = 0, double north = 0, double accuracy = 5}) => fixAt(
  s,
  east: east,
  north: north,
  accuracy: accuracy,
  speed: 0,
  speedAccuracy: 0.3,
  imuRms: 0.05,
  imuSamples: 20,
);

/// A walking-speed fix (Doppler 1.3 m/s, IMU walking) like the 7 Dec start walk.
LocationFix walk(
  num s, {
  double east = 0,
  double accuracy = 4,
  double? speed = 1.3,
  double imu = 2.0,
}) => fixAt(
  s,
  east: east,
  accuracy: accuracy,
  speed: speed,
  speedAccuracy: speed == null ? null : 0.3,
  imuRms: imu,
  imuSamples: 20,
);

LocationFix drive(num s, double east, {double accuracy = 3, double? speed = 6}) => fixAt(
  s,
  east: east,
  accuracy: accuracy,
  speed: speed,
  speedAccuracy: speed == null ? null : 0.3,
  imuRms: 0.6,
  imuSamples: 20,
);

double _distToOrigin(LocationFix f) {
  final (lat, lng) = offset(baseLat, baseLng, 0, 0);
  return haversineMeters(lat, lng, f.latitude, f.longitude);
}

void main() {
  group('E: lock relocation', () {
    test(
      'three agreeing accurate far fixes with walking speed move the pin and credit the move once',
      () {
        final e = LocationFilterEngine();
        lockStill(e);
        final before = e.odometer;
        final r1 = e.process(walk(600, east: 300));
        final r2 = e.process(walk(614, east: 304));
        expect(r1.decision, FilterDecision.pinned);
        expect(r2.decision, FilterDecision.pinned);
        final r3 = e.process(walk(628, east: 298));
        expect(r3.decision, FilterDecision.relocated);
        expect(r3.output, isNotNull);
        expect(_distToOrigin(r3.output!), closeTo(300, 6));
        expect(e.odometer - before, closeTo(300, 6), reason: 'credited when the move is seen');
        expect(e.motion.isStationaryLocked, isTrue, reason: 'the motion state is not changed');
        expect(e.relocateCount, 1);
        // Later fixes at the new spot stay pinned there; nothing is credited twice.
        final r4 = e.process(walk(642, east: 301));
        expect(r4.emitted, isNotNull);
        expect(_distToOrigin(r4.emitted!), closeTo(300, 6));
        expect(e.odometer - before, closeTo(300, 6));
      },
    );

    test('an indoor teleport (23 m -> 200 m in one second) does not relocate', () {
      final e = LocationFilterEngine();
      lockStill(e);
      e.process(still(200, east: 23, accuracy: 3));
      final seen = <FilterDecision>{};
      for (var s = 201; s < 260; s++) {
        seen.add(e.process(still(s, east: 200, accuracy: 3)).decision);
      }
      expect(seen.contains(FilterDecision.relocated), isFalse);
      expect(e.odometer, lessThan(1));
    });

    test('disagreeing far fixes do not relocate', () {
      final e = LocationFilterEngine();
      lockStill(e);
      final rs = [
        e.process(still(600, east: 300)),
        e.process(still(614, north: 300)),
        e.process(still(628, east: -300)),
        e.process(still(642, north: -300)),
      ];
      expect(rs.any((r) => r.decision == FilterDecision.relocated), isFalse);
    });

    test('inaccurate far fixes neither count nor relocate', () {
      final e = LocationFilterEngine();
      lockStill(e);
      for (var s = 600; s < 700; s += 10) {
        expect(
          e.process(still(s, east: 300, accuracy: 25)).decision,
          isNot(FilterDecision.relocated),
        );
      }
    });

    test('lockRelocateEnabled: false keeps the pre-fix pin', () {
      final e = LocationFilterEngine(config: const FilterConfig(lockRelocateEnabled: false));
      lockStill(e);
      for (final s in [600, 614, 628, 642]) {
        expect(e.process(still(s, east: 300)).decision, FilterDecision.pinned);
      }
      expect(e.odometer, lessThan(1));
    });

    test(
      'stationary indoor fixes relocate the point but credit 0 m (8 Dec review of 7 Dec 18:32)',
      () {
        final e = LocationFilterEngine();
        lockStill(e);
        final before = e.odometer;
        e.process(still(600, east: 300));
        e.process(still(614, east: 304));
        final r3 = e.process(still(628, east: 298, accuracy: 4));
        expect(r3.decision, FilterDecision.relocated);
        expect(r3.detail, contains('not odometered'));
        expect(_distToOrigin(r3.output!), closeTo(300, 6), reason: 'the point still moves');
        expect(e.odometer - before, lessThan(0.5), reason: 'no motion evidence, no distance');
        expect(e.motion.isStationaryLocked, isTrue);
        // The new spot stays pinned and nothing is credited later either.
        e.process(still(642, east: 301));
        expect(e.odometer - before, lessThan(0.5));
      },
    );

    test('a coarse network fix with a made-up speed is not motion evidence', () {
      final e = LocationFilterEngine();
      lockStill(e);
      final before = e.odometer;
      // 70 m, 0 satellites, 24 m/s on the way, then three still accurate fixes.
      e.process(
        fixAt(
          590,
          east: 250,
          accuracy: 70,
          speed: 23.8,
          speedAccuracy: 1.5,
          usedInFix: 0,
          imuRms: 0.05,
          imuSamples: 20,
        ),
      );
      e.process(still(600, east: 300));
      e.process(still(614, east: 304));
      final r3 = e.process(still(628, east: 298, accuracy: 4));
      expect(r3.decision, FilterDecision.relocated);
      expect(e.odometer - before, lessThan(0.5));
    });

    test('IMU motion alone (speed 0) counts as evidence', () {
      final e = LocationFilterEngine();
      lockStill(e);
      final before = e.odometer;
      e.process(walk(600, east: 300, speed: 0, imu: 2.0));
      e.process(walk(614, east: 304, speed: 0, imu: 2.0));
      final r3 = e.process(walk(628, east: 298, speed: 0, imu: 2.0));
      expect(r3.decision, FilterDecision.relocated);
      expect(e.odometer - before, closeTo(300, 6));
    });

    test(
      'lockRelocateCreditRequiresMotion: false credits stationary relocations (0.13.5 earlier)',
      () {
        final e = LocationFilterEngine(
          config: const FilterConfig(lockRelocateCreditRequiresMotion: false),
        );
        lockStill(e);
        final before = e.odometer;
        e.process(still(600, east: 300));
        e.process(still(614, east: 304));
        expect(e.process(still(628, east: 298, accuracy: 4)).decision, FilterDecision.relocated);
        expect(e.odometer - before, closeTo(300, 6));
      },
    );

    test('lockRelocateCreditMinSpeedMps raises the Doppler threshold', () {
      final e = LocationFilterEngine(
        config: const FilterConfig(lockRelocateCreditMinSpeedMps: 2.0),
      );
      lockStill(e);
      final before = e.odometer;
      // 1.3 m/s Doppler, IMU quiet: below the 2.0 threshold.
      e.process(walk(600, east: 300, imu: 0.05));
      e.process(walk(614, east: 304, imu: 0.05));
      expect(e.process(walk(628, east: 298, imu: 0.05)).decision, FilterDecision.relocated);
      expect(e.odometer - before, lessThan(0.5));
    });

    test('relocation credit keys default and round-trip', () {
      const d = FilterConfig();
      expect(d.lockRelocateCreditRequiresMotion, isTrue);
      expect(d.lockRelocateCreditMinSpeedMps, 1.0);
      expect(d.lockRelocateCreditMotionWindowMs, 30000);
      final back = LocationConfig.fromMap(
        const LocationConfig(
          filter: FilterConfig(
            lockRelocateCreditRequiresMotion: false,
            lockRelocateCreditMinSpeedMps: 2.5,
            lockRelocateCreditMotionWindowMs: 10000,
          ),
        ).toMap(),
      ).filter;
      expect(back.lockRelocateCreditRequiresMotion, isFalse);
      expect(back.lockRelocateCreditMinSpeedMps, 2.5);
      expect(back.lockRelocateCreditMotionWindowMs, 10000);
      expect(LocationConfig.fromMap({}).filter.lockRelocateCreditRequiresMotion, isTrue);
    });

    test('lockRelocateCreditOdometer: false moves the pin without crediting', () {
      final e = LocationFilterEngine(config: const FilterConfig(lockRelocateCreditOdometer: false));
      lockStill(e);
      e.process(still(600, east: 300));
      e.process(still(614, east: 300));
      expect(e.process(still(628, east: 300)).decision, FilterDecision.relocated);
      expect(e.odometer, lessThan(1));
    });
  });

  group('gap credit', () {
    // 0-120 s driving east at 4 m/s, then a 400 s gap (above the old 5 min
    // bridge limit), a coarse first fix ~1 km on, then accurate fixes at 6 m/s.
    double runGap(FilterConfig c) {
      final e = LocationFilterEngine(config: c);
      for (var i = 0; i <= 120; i++) {
        e.process(
          fixAt(i, east: i * 4.0, speed: 4, speedAccuracy: 0.3, imuRms: 0.6, imuSamples: 20),
        );
      }
      final before = e.odometer;
      e.process(drive(520, 1480, accuracy: 18, speed: null));
      for (var s = 535; s <= 560; s++) {
        e.process(drive(s, 1480 + (s - 520) * 6.0));
      }
      return e.odometer - before;
    }

    test('a coarse first post-gap fix does not consume the bridge; moving Doppler credits it', () {
      final credited = runGap(const FilterConfig());
      // ~1,000 m across the gap + ~150 m driven after it.
      expect(credited, greaterThan(1050));
      expect(credited, lessThan(1300));
    });

    test('odometerBridgeGap: false drops the distance across the gap', () {
      expect(runGap(const FilterConfig(odometerBridgeGap: false)), lessThan(300));
    });

    test('a Doppler blip on the first post-gap fix alone is not credited', () {
      final e = LocationFilterEngine();
      for (var i = 0; i <= 120; i++) {
        e.process(
          fixAt(i, east: i * 4.0, speed: 4, speedAccuracy: 0.3, imuRms: 0.6, imuSamples: 20),
        );
      }
      final before = e.odometer;
      // 280 s gap, a coarse fix 80 m on with 3.6 m/s, then a phone lying still there.
      e.process(drive(400, 560, accuracy: 25, speed: 3.6));
      for (var s = 401; s <= 440; s++) {
        e.process(drive(s, 560, accuracy: 8, speed: 0));
      }
      expect(e.odometer - before, lessThan(20));
    });
  });

  group('G: post-gap confirmation', () {
    test('a single poor fix after a long gap is not published; the stop is held', () {
      final e = LocationFilterEngine();
      lockStill(e);
      // Leave the lock (vehicle activity), then a 20 min gap and one 29 m fix 160 m away.
      e.motion.onActivity('vehicle', ts: _ms(205), confidence: 90);
      final r = e.process(
        fixAt(
          1400,
          east: 160,
          accuracy: 29,
          speed: 4.3,
          speedAccuracy: 1.5,
          imuRms: 0.05,
          imuSamples: 20,
        ),
      );
      expect(r.output, isNull);
      final shown = r.emitted;
      expect(shown, isNotNull);
      expect(_distToOrigin(shown!), lessThan(5), reason: 'the stop position stays published');
      // The phone is really at the stop: accurate fixes there end the check.
      for (var s = 1401; s <= 1420; s++) {
        final x = e.process(still(s, east: 2, accuracy: 6));
        if (x.emitted != null) expect(_distToOrigin(x.emitted!), lessThan(30));
      }
      expect(e.odometer, lessThan(5));
    });

    test('three agreeing far fixes confirm the new position (not odometered without evidence)', () {
      final e = LocationFilterEngine();
      for (var i = 0; i <= 120; i++) {
        e.process(
          fixAt(i, east: i * 4.0, speed: 4, speedAccuracy: 0.3, imuRms: 0.6, imuSamples: 20),
        );
      }
      final before = e.odometer;
      final decisions = <FilterDecision>[];
      LocationFix? last;
      for (var s = 400; s <= 440; s++) {
        final r = e.process(
          fixAt(
            s,
            east: 680,
            accuracy: 12,
            speed: 0,
            speedAccuracy: 0.3,
            imuRms: 0.6,
            imuSamples: 20,
          ),
        );
        decisions.add(r.decision);
        last = r.output ?? last;
      }
      expect(decisions.take(2), everyElement(FilterDecision.postGapHold));
      expect(decisions.contains(FilterDecision.accepted), isTrue);
      final (lat, lng) = offset(baseLat, baseLng, 680, 0);
      expect(haversineMeters(lat, lng, last!.latitude, last.longitude), lessThan(20));
      expect(
        e.odometer - before,
        lessThan(5),
        reason: 'agreement shows where, not that it travelled',
      );
    });

    test('an accurate fix with usable moving Doppler confirms at once', () {
      final e = LocationFilterEngine();
      lockStill(e);
      e.motion.onActivity('vehicle', ts: _ms(205), confidence: 90);
      final r = e.process(drive(1400, 1500, accuracy: 3, speed: 6.6));
      expect(r.decision, isNot(FilterDecision.postGapHold));
    });

    test('postGapConfirmEnabled: false publishes the first far fix as before', () {
      final e = LocationFilterEngine(config: const FilterConfig(postGapConfirmEnabled: false));
      lockStill(e);
      e.motion.onActivity('vehicle', ts: _ms(205), confidence: 90);
      final r = e.process(
        fixAt(
          1400,
          east: 160,
          accuracy: 29,
          speed: 4.3,
          speedAccuracy: 1.5,
          imuRms: 0.05,
          imuSamples: 20,
        ),
      );
      expect(r.decision, isNot(FilterDecision.postGapHold));
    });
  });

  group('F: still-probe cap after a drive', () {
    test('vehicle Doppler suspends the back-off and caps the interval for the window', () {
      final m = MotionTracker(const MotionConfig(stillProbeIntervalMs: 300000));
      final t = _ms(0);
      // 0.13.6 speed-evidence gate: a single sample needs IMU motion on the same fix.
      m.onImu(rms: 0.6, samples: 20, ts: t);
      m.onSpeed(8, 0.5, ts: t);
      expect(m.afterVehicleProbeCap(t + 60000), isTrue);
      expect(m.afterVehicleProbeIntervalMs(t + 60000), 120000);
      expect(m.probeBackoffAgreed(t + 60000), isFalse);
      expect(m.afterVehicleProbeCap(t + 1800001), isFalse);
      expect(m.afterVehicleProbeIntervalMs(t + 1800001), isNull);
    });

    test('a vehicle activity also opens the window; walking speed does not', () {
      final m = MotionTracker(const MotionConfig());
      m.onSpeed(1.4, 0.3, ts: _ms(0));
      expect(m.afterVehicleProbeCap(_ms(10)), isFalse);
      m.onActivity('in_vehicle', ts: _ms(20), confidence: 90);
      expect(m.afterVehicleProbeCap(_ms(30)), isTrue);
      expect(
        m.afterVehicleProbeIntervalMs(_ms(30)),
        120000,
        reason: 'min(stillProbeIntervalMs, cap)',
      );
    });

    test('stillProbeAfterVehicleWindowMs: 0 disables the cap', () {
      final m = MotionTracker(const MotionConfig(stillProbeAfterVehicleWindowMs: 0));
      m.onSpeed(8, 0.5, ts: _ms(0));
      expect(m.afterVehicleProbeCap(_ms(10)), isFalse);
      expect(m.afterVehicleProbeIntervalMs(_ms(10)), isNull);
    });
  });

  test('new keys round-trip through toMap / fromMap', () {
    const f = FilterConfig(
      lockRelocateMinFixes: 4,
      lockRelocateMinDistanceMeters: 200,
      lockRelocateMaxSpeedMps: 9,
      odometerGapBridgeAwaitAccurate: false,
      odometerGapBridgeConfirmMs: 0,
      postGapConfirmFixes: 5,
      postGapConfirmTrustDoppler: false,
    );
    final f2 = FilterConfig.fromMap(f.toMap());
    expect(f2.lockRelocateMinFixes, 4);
    expect(f2.lockRelocateMinDistanceMeters, 200);
    expect(f2.lockRelocateMaxSpeedMps, 9);
    expect(f2.odometerGapBridgeAwaitAccurate, isFalse);
    expect(f2.odometerGapBridgeConfirmMs, 0);
    expect(f2.postGapConfirmFixes, 5);
    expect(f2.postGapConfirmTrustDoppler, isFalse);
    expect(const FilterConfig().odometerGapBridgeMaxMs, 900000);
    const m = MotionConfig(
      stillProbeAfterVehicleWindowMs: 600000,
      stillProbeAfterVehicleIntervalMs: 60000,
      stillProbeSignificantMotionWake: false,
      stillProbeSignificantMotionMinGapMs: 90000,
    );
    final m2 = MotionConfig.fromMap(m.toMap());
    expect(m2.stillProbeAfterVehicleWindowMs, 600000);
    expect(m2.stillProbeAfterVehicleIntervalMs, 60000);
    expect(m2.stillProbeSignificantMotionWake, isFalse);
    expect(m2.stillProbeSignificantMotionMinGapMs, 90000);
  });
}

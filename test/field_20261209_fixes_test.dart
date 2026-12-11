// 0.13.6 fixes from the 8-9 Dec 2026 field tests: the speed-evidence quality
// gate (bad speed reading must not boost or restart the after-vehicle window),
// short lock relocation after an unobserved interval (walks under 150 m while
// parked), and the after-vehicle backup alarm config. Synthetic Eiffel Tower
// offsets only (test_utils.dart), never real coordinates.
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

int _ms(num second) =>
    t0.add(Duration(milliseconds: (second * 1000).round())).millisecondsSinceEpoch;

/// 200 s at the origin (1 Hz) with OS `still`: the stationary lock pins the origin.
LocationFilterEngine lockedEngine({
  FilterConfig filter = const FilterConfig(),
  MotionConfig motion = const MotionConfig(),
}) {
  final e = LocationFilterEngine(config: filter, motionConfig: motion);
  for (var i = 0; i < 200; i++) {
    if (i >= 2) e.motion.onActivity('still', ts: _ms(i), confidence: 100);
    e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20, usedInFix: 12));
  }
  expect(e.motion.isStationaryLocked, isTrue);
  return e;
}

LocationFix speedFix(
  num s, {
  required double speed,
  double accuracy = 6,
  double imu = 0.015,
  int? sats = 12,
  double east = 0,
}) => fixAt(
  s,
  east: east,
  accuracy: accuracy,
  speed: speed,
  speedAccuracy: 1.0,
  usedInFix: sats,
  imuRms: imu,
  imuSamples: 20,
);

/// A parked fix (no speed) at [east] m from the origin.
LocationFix parked(num s, double east, {double accuracy = 4, int? sats = 12, double imu = 0.05}) =>
    fixAt(
      s,
      east: east,
      accuracy: accuracy,
      speed: 0,
      speedAccuracy: 0.3,
      usedInFix: sats,
      imuRms: imu,
      imuSamples: 20,
    );

double _distToOrigin(LocationFix f) => haversineMeters(baseLat, baseLng, f.latitude, f.longitude);

void main() {
  group('config', () {
    test('0.13.6 keys default and round-trip', () {
      const f = FilterConfig();
      expect(f.lockRelocateNearMinDistanceMeters, 50);
      expect(f.lockRelocateNearMaxAccuracyMeters, 8);
      expect(f.lockRelocateNearMinSatellites, 8);
      expect(f.lockRelocateNearMinGapMs, 60000);
      expect(f.lockRelocateSpanIntervalFactor, 1.5);
      expect(f.lockRelocateMaxSpanLimitMs, 600000);
      const m = MotionConfig();
      expect(m.speedEvidenceQualityGate, isTrue);
      expect(m.speedEvidenceMaxAccuracyMeters, 20);
      expect(m.speedEvidenceMinSatellites, 4);
      expect(m.speedEvidenceWarmUpMs, 5000);
      expect(m.speedEvidenceWarmUpAfterGapMs, 60000);
      expect(m.speedEvidenceAgreeMps, 2.0);
      expect(m.speedEvidenceAgreeRatio, 0.35);
      expect(m.speedEvidenceAgreeWindowMs, 30000);
      expect(m.speedEvidenceImuMinRms, 0.15);
      expect(m.stillProbeAfterVehicleBackupAlarm, 'exact');
      expect(m.stillProbeAfterVehicleBackupGraceMs, 15000);

      const cfg = LocationConfig(
        filter: FilterConfig(
          lockRelocateNearMinDistanceMeters: 60,
          lockRelocateNearMaxAccuracyMeters: 6,
          lockRelocateNearMinSatellites: 10,
          lockRelocateNearMinGapMs: 90000,
          lockRelocateSpanIntervalFactor: 2,
          lockRelocateMaxSpanLimitMs: 300000,
        ),
        motion: MotionConfig(
          speedEvidenceQualityGate: false,
          speedEvidenceMaxAccuracyMeters: 15,
          speedEvidenceMinSatellites: 6,
          speedEvidenceWarmUpMs: 8000,
          speedEvidenceWarmUpAfterGapMs: 30000,
          speedEvidenceAgreeMps: 1.5,
          speedEvidenceAgreeRatio: 0.2,
          speedEvidenceAgreeWindowMs: 20000,
          speedEvidenceImuMinRms: 0.3,
          stillProbeAfterVehicleBackupAlarm: 'alarmClock',
          stillProbeAfterVehicleBackupGraceMs: 30000,
        ),
      );
      final b = LocationConfig.fromMap(cfg.toMap());
      expect(b.filter.lockRelocateNearMinDistanceMeters, 60);
      expect(b.filter.lockRelocateNearMaxAccuracyMeters, 6);
      expect(b.filter.lockRelocateNearMinSatellites, 10);
      expect(b.filter.lockRelocateNearMinGapMs, 90000);
      expect(b.filter.lockRelocateSpanIntervalFactor, 2);
      expect(b.filter.lockRelocateMaxSpanLimitMs, 300000);
      expect(b.motion.speedEvidenceQualityGate, isFalse);
      expect(b.motion.speedEvidenceMaxAccuracyMeters, 15);
      expect(b.motion.speedEvidenceMinSatellites, 6);
      expect(b.motion.speedEvidenceWarmUpMs, 8000);
      expect(b.motion.speedEvidenceWarmUpAfterGapMs, 30000);
      expect(b.motion.speedEvidenceAgreeMps, 1.5);
      expect(b.motion.speedEvidenceAgreeRatio, 0.2);
      expect(b.motion.speedEvidenceAgreeWindowMs, 20000);
      expect(b.motion.speedEvidenceImuMinRms, 0.3);
      expect(b.motion.stillProbeAfterVehicleBackupAlarm, 'alarmClock');
      expect(b.motion.stillProbeAfterVehicleBackupGraceMs, 30000);
      final empty = LocationConfig.fromMap({});
      expect(empty.filter.lockRelocateNearMinDistanceMeters, 50);
      expect(empty.motion.speedEvidenceQualityGate, isTrue);
      expect(empty.motion.stillProbeAfterVehicleBackupAlarm, 'exact');
    });
  });

  group('bug 1: speed-evidence quality gate', () {
    test(
      '9 Dec 08:42 replica: 31 / 29.5 m fixes at 4.1 / 13.2 m/s, quiet IMU, after a probe gap',
      () {
        final e = lockedEngine();
        e.process(speedFix(290, speed: 4.1, accuracy: 31, sats: 9));
        e.process(speedFix(292, speed: 13.2, accuracy: 29.5, sats: 9));
        expect(e.motion.lastMovingDopplerTs, isNull, reason: 'no high-accuracy boost');
        expect(e.motion.lastVehicleTs, isNull, reason: 'no after-vehicle window restart');
        expect(e.motion.afterVehicleProbeCap(_ms(292)), isFalse);
      },
    );

    test('the same readings with the gate off behave like 0.13.5 (boost + window)', () {
      final e = lockedEngine(motion: const MotionConfig(speedEvidenceQualityGate: false));
      e.process(speedFix(290, speed: 4.1, accuracy: 31, sats: 9));
      expect(e.motion.lastMovingDopplerTs, _ms(290));
      expect(e.motion.lastVehicleTs, _ms(290));
    });

    test('a drive-off moving the phone boosts on its first fix, even right after a probe gap', () {
      // 4 Dec 21:39:34 shape: acc 7.6 m, 50 sats, IMU 0.35, 92 s after the previous fix.
      final e = lockedEngine();
      e.process(speedFix(291, speed: 4.5, accuracy: 7.6, imu: 0.35, sats: 50));
      expect(e.motion.lastMovingDopplerTs, _ms(291));
      expect(e.motion.lastVehicleTs, _ms(291));
      expect(e.motion.afterVehicleProbeCap(_ms(300)), isTrue);
    });

    test('quiet IMU: two agreeing accurate samples at a 14 s cadence boost on the second', () {
      final e = lockedEngine();
      e.process(speedFix(213, speed: 5.0));
      expect(e.motion.lastMovingDopplerTs, isNull, reason: 'one quiet sample is not enough');
      e.process(speedFix(227, speed: 5.6));
      expect(e.motion.lastMovingDopplerTs, _ms(227));
      expect(e.motion.lastVehicleTs, _ms(227));
    });

    test('quiet IMU: disagreeing samples (4.1 then 13.2 m/s) do not count', () {
      final e = lockedEngine();
      e.process(speedFix(213, speed: 4.1));
      e.process(speedFix(215, speed: 13.2));
      expect(e.motion.lastMovingDopplerTs, isNull);
      expect(e.motion.lastVehicleTs, isNull);
    });

    test('quiet IMU: samples in the GNSS warm-up neither count nor seed agreement', () {
      final e = lockedEngine();
      e.process(speedFix(290, speed: 5.0));
      e.process(speedFix(292, speed: 5.4));
      expect(e.motion.lastMovingDopplerTs, isNull, reason: 'both inside the 5 s warm-up');
      e.process(speedFix(296, speed: 5.2));
      expect(e.motion.lastMovingDopplerTs, isNull, reason: 'first sample after warm-up only seeds');
      e.process(speedFix(298, speed: 5.3));
      expect(e.motion.lastMovingDopplerTs, _ms(298));
    });

    test('too few satellites fail the gate even with IMU motion', () {
      final e = lockedEngine();
      e.process(speedFix(213, speed: 5.0, imu: 0.8, sats: 3));
      expect(e.motion.lastMovingDopplerTs, isNull);
      e.process(speedFix(215, speed: 5.0, imu: 0.8, sats: null));
      expect(e.motion.lastMovingDopplerTs, _ms(215), reason: 'unknown satellites are not checked');
    });
  });

  group('bug 3: short lock relocation after an unobserved interval', () {
    test('a 90 m walk between sparse fixes moves the pin, credits 0 m without motion evidence', () {
      final e = lockedEngine();
      final before = e.odometer;
      // 130 s with no fix (screen off, low power), then three agreeing accurate fixes.
      final r1 = e.process(parked(330, 90));
      final r2 = e.process(parked(332, 91));
      expect(r1.decision, isNot(FilterDecision.relocated));
      expect(r2.decision, isNot(FilterDecision.relocated));
      final r3 = e.process(parked(334, 89));
      expect(r3.decision, FilterDecision.relocated, reason: '${r3.detail}');
      expect(_distToOrigin(r3.output!), closeTo(90, 3));
      expect(r3.detail, contains('unobserved'));
      expect(e.odometer - before, lessThan(0.5), reason: 'E: no motion evidence, no credit');
      expect(e.motion.isStationaryLocked, isTrue);
    });

    test('the same walk with walking IMU / Doppler is credited once', () {
      final e = lockedEngine();
      final before = e.odometer;
      FilterResult? last;
      for (final (s, east) in [(330, 90.0), (332, 91.0), (334, 89.0)]) {
        last = e.process(
          fixAt(
            s,
            east: east,
            accuracy: 4,
            speed: 1.3,
            speedAccuracy: 0.3,
            usedInFix: 12,
            imuRms: 2.0,
            imuSamples: 20,
          ),
        );
      }
      // Walking evidence may also release the lock; either way the point follows and
      // the walk is counted once (about 90 m).
      expect(_distToOrigin((last!.output ?? last.emitted)!), closeTo(90, 5));
      expect(e.odometer - before, inInclusiveRange(80, 100));
    });

    test('gradual 1 Hz indoor drift to 90 m is not followed', () {
      final e = lockedEngine();
      final seen = <FilterDecision>{};
      for (var s = 200; s <= 500; s++) {
        seen.add(e.process(parked(s, (s - 200) * 0.3)).decision);
      }
      expect(seen.contains(FilterDecision.relocated), isFalse);
      expect(e.odometer, lessThan(1));
    });

    test('a gap after the cluster already drifted away (last fix 60 m out) is not a walk', () {
      final e = lockedEngine();
      for (var s = 200; s <= 400; s++) {
        e.process(parked(s, (s - 200) * 0.3));
      }
      final rs = [
        for (final s in [520, 522, 524, 526]) e.process(parked(s, 90)),
      ];
      expect(rs.any((r) => r.decision == FilterDecision.relocated), isFalse);
    });

    test('fixes inside max(50 m, 10 x accuracy) or worse than 8 m do not relocate', () {
      final e = lockedEngine();
      final rs = [
        // 70 m with 8 m accuracy: inside 10 x 8 = 80 m.
        for (final s in [330, 332, 334, 336]) e.process(parked(s, 70, accuracy: 8)),
        // 100 m with 12 m accuracy: above the 8 m short-rule accuracy.
        for (final s in [338, 340, 342, 344]) e.process(parked(s, 100, accuracy: 12)),
        // Too few satellites.
        for (final s in [346, 348, 350, 352]) e.process(parked(s, 100, sats: 6)),
      ];
      expect(rs.any((r) => r.decision == FilterDecision.relocated), isFalse);
    });

    test('a gap shorter than lockRelocateNearMinGapMs keeps the 150 m rule', () {
      final e = lockedEngine();
      final rs = [
        for (final s in [230, 232, 234, 236]) e.process(parked(s, 90)),
      ];
      expect(rs.any((r) => r.decision == FilterDecision.relocated), isFalse);
    });

    test('lockRelocateNearMinDistanceMeters: 0 restores the 0.13.5 rule', () {
      final e = lockedEngine(filter: const FilterConfig(lockRelocateNearMinDistanceMeters: 0));
      final rs = [
        for (final s in [330, 332, 334, 336]) e.process(parked(s, 90)),
      ];
      expect(rs.any((r) => r.decision == FilterDecision.relocated), isFalse);
    });

    test('span scales with a 120 s fix interval; factor 0 keeps the fixed 180 s span', () {
      FilterDecision run(FilterConfig f) {
        final e = lockedEngine(filter: f);
        e.process(parked(320, 90));
        e.process(parked(440, 91));
        return e.process(parked(560, 89)).decision;
      }

      expect(run(const FilterConfig()), FilterDecision.relocated);
      expect(
        run(const FilterConfig(lockRelocateSpanIntervalFactor: 0)),
        isNot(FilterDecision.relocated),
      );
    });

    test('a still parked day stays put (0 m) with sparse accurate fixes near the pin', () {
      final e = lockedEngine();
      final n = Noise(7);
      for (var s = 320; s < 4000; s += 120) {
        for (var k = 0; k < 3; k++) {
          e.process(parked(s + 2 * k, n.gaussian(4), accuracy: 5));
        }
      }
      expect(e.relocateCount, 0);
      expect(e.odometer, lessThan(1));
    });
  });
}

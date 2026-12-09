// 0.13.5 (8 Dec 2026 field test): the far-Doppler release / wake only trusts
// a GNSS-quality fix (H), and the after-vehicle still-probe mode (F) is
// configurable. Synthetic fixes around a public landmark (test_utils).
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

LocationFilterEngine parkedEngine({FilterConfig config = const FilterConfig(ekfEnabled: false)}) {
  final e = LocationFilterEngine(
    config: config,
    motionConfig: const MotionConfig(handJitterEnabled: false, startupStillEnabled: false),
    indoor: const IndoorConfig(enabled: false),
  );
  for (var i = 0; i < 200; i++) {
    final ts = t0.add(Duration(seconds: i)).millisecondsSinceEpoch;
    if (i >= 2) e.motion.onActivity('still', ts: ts, confidence: 90);
    e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20, usedInFix: 12));
  }
  return e;
}

/// Distance of the published point from the pin (0 when the fix was dropped
/// and nothing was published).
double fromPin(FilterResult r, LocationFix pin) {
  final out = r.emitted;
  if (out == null) return 0;
  return haversineMeters(out.latitude, out.longitude, pin.latitude, pin.longitude);
}

void main() {
  group('config', () {
    test('far-Doppler quality keys default and round-trip', () {
      const d = FilterConfig();
      expect(d.lockReleaseFarDopplerMaxAccuracyMeters, 20);
      expect(d.lockReleaseFarDopplerMinSatellites, 4);
      expect(d.lockReleaseFarDopplerAccuracyFactor, 2.0);
      const cfg = LocationConfig(
        filter: FilterConfig(
          lockReleaseFarDopplerMaxAccuracyMeters: 30,
          lockReleaseFarDopplerMinSatellites: 6,
          lockReleaseFarDopplerAccuracyFactor: 3,
        ),
      );
      final back = LocationConfig.fromMap(cfg.toMap());
      expect(back.filter.lockReleaseFarDopplerMaxAccuracyMeters, 30);
      expect(back.filter.lockReleaseFarDopplerMinSatellites, 6);
      expect(back.filter.lockReleaseFarDopplerAccuracyFactor, 3);
      final empty = LocationConfig.fromMap({});
      expect(empty.filter.lockReleaseFarDopplerMaxAccuracyMeters, 20);
      expect(empty.filter.lockReleaseFarDopplerMinSatellites, 4);
    });

    test('stillProbeAfterVehicleMode defaults to periodicRequest and round-trips', () {
      expect(const MotionConfig().stillProbeAfterVehicleMode, 'periodicRequest');
      expect(const MotionConfig().stillProbeSignificantMotionWake, isTrue);
      for (final mode in ['probe', 'alarmClock', 'periodicRequest']) {
        final back = LocationConfig.fromMap(
          LocationConfig(motion: MotionConfig(stillProbeAfterVehicleMode: mode)).toMap(),
        );
        expect(back.motion.stillProbeAfterVehicleMode, mode);
      }
      expect(LocationConfig.fromMap({}).motion.stillProbeAfterVehicleMode, 'periodicRequest');
    });
  });

  group('far-Doppler release needs a GNSS-quality fix', () {
    test('a 70 m accuracy, 0-satellite, 24 m/s network fix does not wake a still lock', () {
      final e = parkedEngine();
      expect(e.motion.isStationaryLocked, isTrue);
      final pin = e.lastOutput!;
      final r = e.process(
        fixAt(
          250,
          east: 70,
          accuracy: 70,
          speed: 23.8,
          speedAccuracy: 1.5,
          usedInFix: 0,
          imuRms: 0.05,
          imuSamples: 20,
        ),
      );
      expect(e.motion.isStationaryLocked, isTrue, reason: '${r.decision} ${r.detail}');
      expect(
        e.motion.state(t0.add(const Duration(seconds: 250)).millisecondsSinceEpoch),
        MotionState.still,
      );
      expect(fromPin(r, pin), lessThan(5), reason: '${r.decision} ${r.detail}');
    });

    test('the same far fix with 0 satellites but good accuracy stays still', () {
      final e = parkedEngine();
      final pin = e.lastOutput!;
      final r = e.process(
        fixAt(
          250,
          east: 70,
          accuracy: 8,
          speed: 23.8,
          speedAccuracy: 1.5,
          usedInFix: 0,
          imuRms: 0.05,
          imuSamples: 20,
        ),
      );
      expect(e.motion.isStationaryLocked, isTrue, reason: '${r.decision} ${r.detail}');
      expect(fromPin(r, pin), lessThan(5));
    });

    test('a far vehicle fix with 12 satellites and 4 m accuracy still publishes at once', () {
      final e = parkedEngine();
      final pin = e.lastOutput!;
      final r = e.process(
        fixAt(
          250,
          east: 80,
          accuracy: 4,
          speed: 6.5,
          speedAccuracy: 1.0,
          usedInFix: 12,
          imuRms: 0.45,
          imuSamples: 20,
        ),
      );
      expect(r.decision, FilterDecision.accepted, reason: '${r.decision} ${r.detail}');
      expect(fromPin(r, pin), greaterThan(50));
    });

    test('an unknown satellite count passes the satellite check', () {
      final e = parkedEngine();
      final pin = e.lastOutput!;
      final r = e.process(
        fixAt(
          250,
          east: 80,
          accuracy: 4,
          speed: 6.5,
          speedAccuracy: 1.0,
          imuRms: 0.45,
          imuSamples: 20,
        ),
      );
      expect(r.decision, FilterDecision.accepted, reason: '${r.decision} ${r.detail}');
      expect(fromPin(r, pin), greaterThan(50));
    });

    test('distance must be at least accuracyFactor x accuracy', () {
      // 45 m away with 19 m accuracy passes 40 m and 2 x 19 = 38 m; with
      // factor 3 it needs 57 m, so the lock holds.
      final strict = parkedEngine(
        config: const FilterConfig(ekfEnabled: false, lockReleaseFarDopplerAccuracyFactor: 3),
      );
      final pin = strict.lastOutput!;
      final r = strict.process(
        fixAt(
          250,
          east: 45,
          accuracy: 19,
          speed: 6.5,
          speedAccuracy: 1.0,
          usedInFix: 10,
          imuRms: 0.05,
          imuSamples: 20,
        ),
      );
      expect(strict.motion.isStationaryLocked, isTrue, reason: '${r.decision} ${r.detail}');
      expect(fromPin(r, pin), lessThan(5));
    });

    test('accuracy and satellite checks can be switched off', () {
      final e = parkedEngine(
        config: const FilterConfig(
          ekfEnabled: false,
          lockReleaseFarDopplerMaxAccuracyMeters: 0,
          lockReleaseFarDopplerMinSatellites: 0,
          lockReleaseFarDopplerAccuracyFactor: 0,
        ),
      );
      final r = e.process(
        fixAt(
          250,
          east: 80,
          accuracy: 30,
          speed: 6.5,
          speedAccuracy: 1.0,
          usedInFix: 0,
          imuRms: 0.45,
          imuSamples: 20,
        ),
      );
      expect(e.motion.isStationaryLocked, isFalse, reason: '${r.decision} ${r.detail}');
    });
  });

  group('LowPowerDecision.afterVehicle', () {
    test('true only in low power with an after-vehicle probe interval', () {
      expect(
        const LowPowerDecision(
          lowPower: true,
          probeBackoff: false,
          reason: 'still',
          probeIntervalMs: 120000,
        ).afterVehicle,
        isTrue,
      );
      expect(
        const LowPowerDecision(lowPower: true, probeBackoff: true, reason: 'still').afterVehicle,
        isFalse,
      );
      expect(
        const LowPowerDecision(lowPower: false, probeBackoff: false, reason: 'moving').afterVehicle,
        isFalse,
      );
    });
  });
}

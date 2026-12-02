// 0.13.4: odometer hold while Doppler says still, and a far usable Doppler
// departure that is above typical indoor still-probe wander.
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

LocationFilterEngine parkedEngine() {
  final e = LocationFilterEngine(
    config: const FilterConfig(ekfEnabled: false),
    motionConfig: const MotionConfig(handJitterEnabled: false, startupStillEnabled: false),
    indoor: const IndoorConfig(enabled: false),
  );
  for (var i = 0; i < 200; i++) {
    final ts = t0.add(Duration(seconds: i)).millisecondsSinceEpoch;
    if (i >= 2) e.motion.onActivity('still', ts: ts, confidence: 90);
    e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
  }
  return e;
}

void main() {
  test('odometer still-hold and far-Doppler options default and round-trip', () {
    const d = FilterConfig();
    expect(d.odometerHoldWhenDopplerStill, isTrue);
    expect(d.odometerVehicleNeedsSpeedOrImu, isTrue);
    expect(d.lockReleaseFarDopplerMeters, 40);
    expect(d.imuOnlyWakeConfirmOnUsableDoppler, isTrue);
    const cfg = LocationConfig(
      filter: FilterConfig(
        odometerHoldWhenDopplerStill: false,
        odometerVehicleNeedsSpeedOrImu: false,
        lockReleaseFarDopplerMeters: 80,
        imuOnlyWakeConfirmOnUsableDoppler: false,
      ),
    );
    final back = LocationConfig.fromMap(cfg.toMap());
    expect(back.filter.odometerHoldWhenDopplerStill, isFalse);
    expect(back.filter.odometerVehicleNeedsSpeedOrImu, isFalse);
    expect(back.filter.lockReleaseFarDopplerMeters, 80);
    expect(back.filter.imuOnlyWakeConfirmOnUsableDoppler, isFalse);
    expect(LocationConfig.fromMap({}).filter.odometerHoldWhenDopplerStill, isTrue);
  });

  test('usable Doppler at 0 m/s does not credit an 80 m GNSS snap while parked', () {
    final e = LocationFilterEngine(
      config: const FilterConfig(ekfEnabled: false, pinPublishedWhileLocked: false),
      motionConfig: const MotionConfig(handJitterEnabled: false, startupStillEnabled: false),
      indoor: const IndoorConfig(enabled: false),
    );
    // Stay in moving (no still lock) with stale vehicle activity, like after a stop.
    for (var i = 0; i < 20; i++) {
      final ts = t0.add(Duration(seconds: i)).millisecondsSinceEpoch;
      e.motion.onActivity('vehicle', ts: ts, confidence: 90);
      e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.6, imuSamples: 20));
    }
    final before = e.odometer;
    e.process(
      fixAt(21, east: 80, speed: 0, speedAccuracy: 0.3, imuRms: 1.3, imuSamples: 20, accuracy: 8),
    );
    expect(
      e.odometer,
      closeTo(before, 0.05),
      reason: 'speed 0 must not credit a parked snap, even with vehicle AR',
    );
  });

  test('a 0 m/s hop with poor speedAccuracy is still not odometered', () {
    final e = LocationFilterEngine(
      config: const FilterConfig(ekfEnabled: false, pinPublishedWhileLocked: false),
      motionConfig: const MotionConfig(handJitterEnabled: false, startupStillEnabled: false),
      indoor: const IndoorConfig(enabled: false),
    );
    for (var i = 0; i < 12; i++) {
      final ts = t0.add(Duration(seconds: i)).millisecondsSinceEpoch;
      e.motion.onActivity('vehicle', ts: ts, confidence: 90);
      e.process(fixAt(i, speed: 0, speedAccuracy: 3.0, imuRms: 1.2, imuSamples: 20));
    }
    final before = e.odometer;
    e.process(
      fixAt(13, east: 80, speed: 0, speedAccuracy: 3.0, imuRms: 1.3, imuSamples: 20, accuracy: 8),
    );
    expect(e.odometer, closeTo(before, 0.05));
  });

  test('pending zigzag is not committed when usable Doppler says still', () {
    final e = LocationFilterEngine(
      config: const FilterConfig(ekfEnabled: false, pinPublishedWhileLocked: false),
      motionConfig: const MotionConfig(handJitterEnabled: false, startupStillEnabled: false),
      indoor: const IndoorConfig(enabled: false),
    );
    for (var i = 0; i < 5; i++) {
      final ts = t0.add(Duration(seconds: i)).millisecondsSinceEpoch;
      e.motion.onActivity('vehicle', ts: ts, confidence: 90);
      e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.4, imuSamples: 20));
    }
    final before = e.odometer;
    // Oscillate ~9 m east/west so net could cross the 8 m commit threshold.
    for (var i = 0; i < 12; i++) {
      e.process(
        fixAt(
          5 + i,
          east: i.isEven ? 9 : 1,
          speed: 0,
          speedAccuracy: 0.3,
          imuRms: 0.4,
          imuSamples: 20,
        ),
      );
    }
    expect(e.odometer, closeTo(before, 0.05));
  });

  test('walking is still odometered when Doppler speed is near zero', () {
    final e = LocationFilterEngine(
      config: const FilterConfig(ekfEnabled: false, pinPublishedWhileLocked: false),
      motionConfig: const MotionConfig(handJitterEnabled: false, startupStillEnabled: false),
      indoor: const IndoorConfig(enabled: false),
    );
    for (var i = 0; i < 8; i++) {
      e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 2.5, imuSamples: 20));
    }
    for (var i = 0; i < 16; i++) {
      final t = 8 + i;
      final ts = t0.add(Duration(seconds: t)).millisecondsSinceEpoch;
      e.motion.onActivity('walking', ts: ts, confidence: 90);
      e.process(
        fixAt(t, east: i * 2.0, speed: 0.3, speedAccuracy: 0.3, imuRms: 2.5, imuSamples: 20),
      );
    }
    expect(e.odometer, greaterThan(5), reason: 'real walking must not be dropped: ${e.odometer}');
  });

  test('vehicle activity alone does not credit wander when speed is missing and IMU is quiet', () {
    final e = LocationFilterEngine(
      config: const FilterConfig(ekfEnabled: false, pinPublishedWhileLocked: false),
      motionConfig: const MotionConfig(handJitterEnabled: false, startupStillEnabled: false),
      indoor: const IndoorConfig(enabled: false),
    );
    for (var i = 0; i < 8; i++) {
      final ts = t0.add(Duration(seconds: i)).millisecondsSinceEpoch;
      e.motion.onActivity('vehicle', ts: ts, confidence: 90);
      e.process(fixAt(i, east: i * 2.0, imuRms: 0.2, imuSamples: 20));
    }
    expect(e.odometer, closeTo(0, 0.05), reason: 'stale vehicle AR is not evidence: ${e.odometer}');
  });

  test('a 80 m usable Doppler departure after a long still publishes on the first fix', () {
    final e = parkedEngine();
    expect(e.motion.isStationaryLocked, isTrue);
    final pin = e.lastOutput!;
    // A long GNSS gap, then one good vehicle fix far from the pin.
    final last = e.process(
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
    expect(last.decision, FilterDecision.accepted, reason: '${last.decision} ${last.detail}');
    expect(
      haversineMeters(last.emitted!.latitude, last.emitted!.longitude, pin.latitude, pin.longitude),
      greaterThan(50),
    );
  });

  test('a 20 m / 2.3 m/s still-probe-like fix after a gap stays pinned', () {
    final e = parkedEngine();
    expect(e.motion.isStationaryLocked, isTrue);
    final pin = e.lastOutput!;
    final last = e.process(
      fixAt(
        250,
        east: 20,
        accuracy: 4,
        speed: 2.3,
        speedAccuracy: 1.5,
        imuRms: 0.42,
        imuSamples: 20,
      ),
    );
    expect(
      last.decision,
      anyOf(FilterDecision.pinned, FilterDecision.pinnedRelease),
      reason: '${last.decision} ${last.detail}',
    );
    expect(
      haversineMeters(last.emitted!.latitude, last.emitted!.longitude, pin.latitude, pin.longitude),
      lessThan(5),
    );
  });
}

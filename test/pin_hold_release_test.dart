// 0.13.4: release paths that make pinPublishedWhileLocked safe to enable.
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

const _pin = FilterConfig(
  pinPublishedWhileLocked: true,
  ekfEnabled: false,
  lockReleaseVehicleFastWake: false,
);

LocationFilterEngine locked({FilterConfig config = _pin}) {
  final e = LocationFilterEngine(
    config: config,
    motionConfig: const MotionConfig(handJitterEnabled: false, startupStillEnabled: false),
    indoor: const IndoorConfig(enabled: false),
  );
  for (var i = 0; i < 200; i++) {
    e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
  }
  expect(e.motion.isStationaryLocked, isTrue);
  return e;
}

void main() {
  test('pin-hold release options default and round-trip', () {
    const d = FilterConfig();
    expect(d.pinDistanceReleaseEnabled, isTrue);
    expect(d.pinDistanceReleaseMeters, 25);
    expect(d.pinDistanceReleaseAccuracyFactor, 2.0);
    expect(d.pinDistanceReleaseMinFixes, 3);
    expect(d.pinMaxHoldMs, 20000);
    expect(d.pinImuReleaseEnabled, isTrue);
    expect(d.pinImuReleaseMinFixes, 3);
    const cfg = LocationConfig(
      filter: FilterConfig(
        pinPublishedWhileLocked: true,
        pinMaxHoldMs: 15000,
        pinDistanceReleaseMeters: 30,
      ),
    );
    final back = LocationConfig.fromMap(cfg.toMap());
    expect(back.filter.pinPublishedWhileLocked, isTrue);
    expect(back.filter.pinMaxHoldMs, 15000);
    expect(back.filter.pinDistanceReleaseMeters, 30);
    expect(LocationConfig.fromMap({}).filter.pinMaxHoldMs, 20000);
  });

  test('distance release: 3 consecutive fixes > 25 m from the pin leave the pin', () {
    final e = locked(
      config: const FilterConfig(
        pinPublishedWhileLocked: true,
        ekfEnabled: false,
        lockReleaseVehicleFastWake: false,
        pinImuReleaseEnabled: false,
        pinMaxHoldMs: 0,
      ),
    );
    final pin = e.lastOutput!;
    e.process(fixAt(200, speed: 0, speedAccuracy: 0.3, imuRms: 2.2, imuSamples: 20));
    FilterResult? last;
    for (var k = 1; k <= 3; k++) {
      last = e.process(
        fixAt(
          200 + k * 5,
          east: 40,
          accuracy: 5,
          speed: 0,
          speedAccuracy: 0.3,
          imuRms: 0.05,
          imuSamples: 20,
        ),
      );
    }
    expect(last!.decision, FilterDecision.accepted, reason: '${last.decision} ${last.detail}');
    expect(
      haversineMeters(last.emitted!.latitude, last.emitted!.longitude, pin.latitude, pin.longitude),
      greaterThan(30),
    );
  });

  test('distance release: two far fixes are not enough', () {
    final e = locked(
      config: const FilterConfig(
        pinPublishedWhileLocked: true,
        ekfEnabled: false,
        lockReleaseVehicleFastWake: false,
        pinImuReleaseEnabled: false,
        pinMaxHoldMs: 0,
      ),
    );
    final pin = e.lastOutput!;
    e.process(fixAt(200, speed: 0, speedAccuracy: 0.3, imuRms: 2.2, imuSamples: 20));
    FilterResult? last;
    for (var k = 1; k <= 2; k++) {
      last = e.process(
        fixAt(
          200 + k * 5,
          east: 40,
          accuracy: 5,
          speed: 0,
          speedAccuracy: 0.3,
          imuRms: 0.05,
          imuSamples: 20,
        ),
      );
    }
    expect(
      last!.decision,
      anyOf(FilterDecision.pinned, FilterDecision.pinnedRelease),
      reason: '${last.decision} ${last.detail}',
    );
    expect(
      haversineMeters(last.emitted!.latitude, last.emitted!.longitude, pin.latitude, pin.longitude),
      lessThan(5),
    );
  });

  test('max-hold release: staying far from the pin for 20 s releases', () {
    final e = locked(
      config: const FilterConfig(
        pinPublishedWhileLocked: true,
        ekfEnabled: false,
        lockReleaseVehicleFastWake: false,
        pinDistanceReleaseEnabled: false,
        pinImuReleaseEnabled: false,
        pinMaxHoldMs: 20000,
      ),
    );
    final pin = e.lastOutput!;
    e.process(fixAt(200, speed: 0, speedAccuracy: 0.3, imuRms: 2.2, imuSamples: 20));
    // First far fix starts the clock; a second one 20 s later releases.
    final early = e.process(
      fixAt(205, east: 40, accuracy: 5, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20),
    );
    expect(
      early.decision,
      anyOf(FilterDecision.pinned, FilterDecision.pinnedRelease),
      reason: '${early.decision} ${early.detail}',
    );
    final late = e.process(
      fixAt(226, east: 40, accuracy: 5, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20),
    );
    expect(late.decision, FilterDecision.accepted, reason: '${late.decision} ${late.detail}');
    expect(
      haversineMeters(late.emitted!.latitude, late.emitted!.longitude, pin.latitude, pin.longitude),
      greaterThan(30),
    );
  });

  test('IMU-sustained release: motion + displacement from the pin is enough', () {
    final e = locked(
      config: const FilterConfig(
        pinPublishedWhileLocked: true,
        ekfEnabled: false,
        lockReleaseVehicleFastWake: false,
        pinDistanceReleaseEnabled: false,
        pinMaxHoldMs: 0,
      ),
    );
    final pin = e.lastOutput!;
    e.process(fixAt(200, speed: 0, speedAccuracy: 0.3, imuRms: 2.2, imuSamples: 20));
    FilterResult? last;
    for (var k = 1; k <= 3; k++) {
      last = e.process(
        // 20 m is beyond the 15 m near radius but inside the 25 m distance radius.
        fixAt(
          200 + k,
          east: 20,
          accuracy: 5,
          speed: 0,
          speedAccuracy: 0.3,
          imuRms: 0.8,
          imuSamples: 20,
        ),
      );
    }
    expect(last!.decision, FilterDecision.accepted, reason: '${last.decision} ${last.detail}');
    expect(
      haversineMeters(last.emitted!.latitude, last.emitted!.longitude, pin.latitude, pin.longitude),
      greaterThan(15),
    );
  });

  test('IMU-sustained does not fire with a quiet IMU at the same 20 m offset', () {
    final e = locked(
      config: const FilterConfig(
        pinPublishedWhileLocked: true,
        ekfEnabled: false,
        lockReleaseVehicleFastWake: false,
        pinDistanceReleaseEnabled: false,
        pinMaxHoldMs: 0,
      ),
    );
    final pin = e.lastOutput!;
    e.process(fixAt(200, speed: 0, speedAccuracy: 0.3, imuRms: 2.2, imuSamples: 20));
    FilterResult? last;
    for (var k = 1; k <= 3; k++) {
      last = e.process(
        fixAt(
          200 + k,
          east: 20,
          accuracy: 5,
          speed: 0,
          speedAccuracy: 0.3,
          imuRms: 0.05,
          imuSamples: 20,
        ),
      );
    }
    expect(
      last!.decision,
      anyOf(FilterDecision.pinned, FilterDecision.pinnedRelease),
      reason: '${last.decision} ${last.detail}',
    );
    expect(
      haversineMeters(last.emitted!.latitude, last.emitted!.longitude, pin.latitude, pin.longitude),
      lessThan(5),
    );
  });
}

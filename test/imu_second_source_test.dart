// 0.13.4: after a long still, an IMU-only wake must not publish a jump larger
// than the near radius until activity recognition or Doppler confirms.
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

LocationFilterEngine locked({FilterConfig config = const FilterConfig(ekfEnabled: false)}) {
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

/// IMU wake at the pin, then a 40 m fix 20 s later (2 m/s, not a speed jump).
FilterResult snap40(
  LocationFilterEngine e, {
  required int t0s,
  double? speed,
  double? speedAccuracy,
}) {
  e.process(fixAt(t0s, speed: 0, speedAccuracy: 0.3, imuRms: 2.2, imuSamples: 20));
  return e.process(
    fixAt(
      t0s + 20,
      east: 40,
      accuracy: 5,
      speed: speed ?? 0,
      speedAccuracy: speedAccuracy ?? 0.3,
      imuRms: 0.8,
      imuSamples: 20,
    ),
  );
}

void main() {
  test('defaults are 3 min / 10 s and they round-trip', () {
    const d = FilterConfig();
    expect(d.imuOnlyWakeSecondSourceEnabled, isTrue);
    expect(d.imuOnlyWakeMinStillMs, 180000);
    expect(d.imuOnlyWakeConfirmMs, 10000);
    const cfg = LocationConfig(
      filter: FilterConfig(imuOnlyWakeSecondSourceEnabled: false, imuOnlyWakeConfirmMs: 5000),
    );
    final back = LocationConfig.fromMap(cfg.toMap());
    expect(back.filter.imuOnlyWakeSecondSourceEnabled, isFalse);
    expect(back.filter.imuOnlyWakeConfirmMs, 5000);
    expect(LocationConfig.fromMap({}).filter.imuOnlyWakeMinStillMs, 180000);
  });

  test('IMU-only snap after a 3 min still does not publish a far jump', () {
    final e = locked();
    final pin = e.lastOutput!;
    final last = snap40(e, t0s: 200);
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

  test('the same snap is published when activity confirms within 10 s', () {
    // Pin-while-locked would still hold a single far fix; this test is the
    // second-source rule only.
    final e = locked(config: const FilterConfig(ekfEnabled: false, pinPublishedWhileLocked: false));
    final pin = e.lastOutput!;
    final wakeTs = t0.add(const Duration(seconds: 200)).millisecondsSinceEpoch;
    e.motion.onActivity('walking', ts: wakeTs, confidence: 90);
    final last = snap40(e, t0s: 200);
    expect(last.decision, FilterDecision.accepted, reason: '${last.decision} ${last.detail}');
    expect(
      haversineMeters(last.emitted!.latitude, last.emitted!.longitude, pin.latitude, pin.longitude),
      greaterThan(30),
    );
  });

  test('the same snap is published when Doppler confirms within 10 s', () {
    final e = locked();
    final pin = e.lastOutput!;
    // Consecutive usable Doppler samples during the 20 s gap so gnssMoving is set.
    e.process(fixAt(200, speed: 0, speedAccuracy: 0.3, imuRms: 2.2, imuSamples: 20));
    for (var k = 1; k <= 5; k++) {
      e.process(
        fixAt(
          200 + k,
          east: 2,
          accuracy: 5,
          speed: 4,
          speedAccuracy: 0.3,
          imuRms: 0.8,
          imuSamples: 20,
        ),
      );
    }
    final last = e.process(
      fixAt(220, east: 40, accuracy: 5, speed: 4, speedAccuracy: 0.3, imuRms: 0.8, imuSamples: 20),
    );
    expect(last.decision, FilterDecision.accepted, reason: '${last.decision} ${last.detail}');
    expect(
      haversineMeters(last.emitted!.latitude, last.emitted!.longitude, pin.latitude, pin.longitude),
      greaterThan(30),
    );
  });

  test('IMU-only snap after a short still is published (rule does not apply)', () {
    final e = LocationFilterEngine(
      config: const FilterConfig(ekfEnabled: false, pinPublishedWhileLocked: false),
      motionConfig: const MotionConfig(
        handJitterEnabled: false,
        startupStillEnabled: true,
        stopTimeoutMs: 180000,
      ),
      indoor: const IndoorConfig(enabled: false),
    );
    for (var i = 0; i < 20; i++) {
      final ts = t0.add(Duration(seconds: i)).millisecondsSinceEpoch;
      e.motion.onActivity('still', ts: ts, confidence: 100);
      e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
    }
    expect(e.motion.isStationaryLocked, isTrue);
    expect(
      e.motion.stillForMs(t0.add(const Duration(seconds: 19)).millisecondsSinceEpoch),
      lessThan(180000),
    );
    final pin = e.lastOutput!;
    final last = snap40(e, t0s: 20);
    expect(last.decision, FilterDecision.accepted, reason: '${last.decision} ${last.detail}');
    expect(
      haversineMeters(last.emitted!.latitude, last.emitted!.longitude, pin.latitude, pin.longitude),
      greaterThan(30),
    );
  });

  test('option false restores IMU-only publish after a long still', () {
    final e = locked(
      config: const FilterConfig(
        ekfEnabled: false,
        imuOnlyWakeSecondSourceEnabled: false,
        pinPublishedWhileLocked: false,
      ),
    );
    final pin = e.lastOutput!;
    final last = snap40(e, t0s: 200);
    expect(last.decision, FilterDecision.accepted, reason: '${last.decision} ${last.detail}');
    expect(
      haversineMeters(last.emitted!.latitude, last.emitted!.longitude, pin.latitude, pin.longitude),
      greaterThan(30),
    );
  });
}

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

void main() {
  test('start-in-still: AR still + IMU still enters still long before stopTimeout', () {
    final e = LocationFilterEngine();
    for (var i = 0; i < 8; i++) {
      final ts = t0.add(Duration(seconds: i)).millisecondsSinceEpoch;
      if (i >= 2) {
        e.motion.onActivity('still', ts: ts, confidence: 100);
      }
      e.process(fixAt(i, east: i * 2.0, accuracy: 8, imuRms: 0.05, imuSamples: 20));
    }
    final ts = t0.add(const Duration(seconds: 8)).millisecondsSinceEpoch;
    expect(e.motion.state(ts), MotionState.still);
    expect(e.motion.startupStillActive, isTrue);
    expect(e.motion.isStationaryLocked, isTrue);
    // The trail must not keep publishing every 2 m step once still is on.
    final pin = e.lastOutput!;
    e.motion.onActivity(
      'still',
      ts: t0.add(const Duration(seconds: 9)).millisecondsSinceEpoch,
      confidence: 100,
    );
    final r = e.process(fixAt(20, east: 80, accuracy: 8, imuRms: 0.05, imuSamples: 20));
    expect(r.decision, FilterDecision.pinned);
    expect(
      haversineMeters(r.emitted!.latitude, r.emitted!.longitude, pin.latitude, pin.longitude),
      lessThan(5),
    );
  });

  test('startup mid-drive: moving activity or high IMU does not start in still', () {
    final e = LocationFilterEngine();
    for (var i = 0; i < 10; i++) {
      final ts = t0.add(Duration(seconds: i)).millisecondsSinceEpoch;
      e.motion.onActivity('in_vehicle', ts: ts, confidence: 90);
      e.process(
        fixAt(
          i,
          east: i * 8.0,
          accuracy: 5,
          speed: 8,
          speedAccuracy: 0.4,
          imuRms: 0.8,
          imuSamples: 20,
        ),
      );
    }
    expect(e.motion.startupStillActive, isFalse);
    expect(e.motion.state(), MotionState.moving);
    expect(e.lastOutput, isNotNull);
    expect(
      haversineMeters(e.lastOutput!.latitude, e.lastOutput!.longitude, baseLat, baseLng),
      greaterThan(40),
    );
  });

  test('IMU bump plus a 79 m GNSS snap stays pinned and does not credit odometer', () {
    final e = LocationFilterEngine();
    for (var i = 0; i < 200; i++) {
      e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
    }
    expect(e.motion.state(), MotionState.still);
    final odo = e.odometer;
    final pin = e.lastOutput!;
    final r = e.process(
      fixAt(
        201,
        east: 79,
        accuracy: 17.3,
        speed: 0,
        speedAccuracy: 0.5,
        imuRms: 2.3,
        imuSamples: 20,
      ),
    );
    expect(r.decision, anyOf(FilterDecision.pinned, FilterDecision.pinnedRelease));
    expect(
      haversineMeters(r.emitted!.latitude, r.emitted!.longitude, pin.latitude, pin.longitude),
      lessThan(5),
    );
    expect(e.odometer, closeTo(odo, 0.01));
  });

  test('a consistent walking trail after an IMU wake passes the release gate', () {
    final e = LocationFilterEngine();
    for (var i = 0; i < 200; i++) {
      e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
    }
    expect(e.motion.state(), MotionState.still);
    FilterResult? last;
    for (var k = 0; k < 8; k++) {
      last = e.process(
        fixAt(
          200 + k,
          east: k * 2.0,
          accuracy: 5,
          speed: 1.6,
          speedAccuracy: 0.3,
          imuRms: 0.8,
          imuSamples: 20,
        ),
      );
    }
    expect(e.motion.state(), MotionState.moving);
    expect(last!.decision, FilterDecision.accepted);
    expect(
      haversineMeters(last.emitted!.latitude, last.emitted!.longitude, baseLat, baseLng),
      greaterThan(8),
    );
  });

  test('AR silence after a confident still does not arm the geofence on the first cycle', () {
    final e = LocationFilterEngine();
    e.motion.onActivity('still', ts: t0.millisecondsSinceEpoch, confidence: 100);
    for (var i = 0; i < 200; i++) {
      final ts = t0.add(Duration(seconds: i)).millisecondsSinceEpoch;
      if (i == 0) e.motion.onActivity('still', ts: ts, confidence: 100);
      e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
    }
    // Last AR event at t=0, now t=200s: one 180 s cycle, not yet dead.
    final t200 = t0.add(const Duration(seconds: 200)).millisecondsSinceEpoch;
    expect(e.motion.activityDeadAt(t200), isFalse);
    expect(e.motion.geofenceFallbackAllowed(t200), isFalse);
    final t400 = t0.add(const Duration(seconds: 400)).millisecondsSinceEpoch;
    expect(e.motion.activityDeadAt(t400), isTrue);
    expect(e.motion.geofenceFallbackAllowed(t400), isTrue);
  });

  test('still-probe interval doubles while backoff is active and resets when it is not', () {
    const c = MotionConfig();
    expect(c.stillProbeIntervalMs, 120000);
    expect(c.stillProbeMaxIntervalMs, 900000);
    expect(c.activityWatchdogMs, 180000);
    var interval = nextStillProbeIntervalMs(config: c, backoffActive: true, currentMs: 0);
    expect(interval, 240000);
    interval = nextStillProbeIntervalMs(config: c, backoffActive: true, currentMs: interval);
    expect(interval, 480000);
    interval = nextStillProbeIntervalMs(config: c, backoffActive: true, currentMs: interval);
    expect(interval, 900000);
    interval = nextStillProbeIntervalMs(config: c, backoffActive: true, currentMs: interval);
    expect(interval, 900000);
    expect(nextStillProbeIntervalMs(config: c, backoffActive: false, currentMs: 900000), 120000);
    expect(
      nextStillProbeIntervalMs(
        config: const MotionConfig(stillProbeIntervalMs: 0),
        backoffActive: true,
      ),
      0,
    );
  });

  test('0.13.0 options round-trip through the config map and keep documented defaults', () {
    const cfg = LocationConfig(
      filter: FilterConfig(
        lockReleaseMinFixes: 4,
        lockReleaseMinDistanceMeters: 20,
        initialFixMaxAccuracyMeters: 80,
        initialFixTimeoutMs: 20000,
      ),
      motion: MotionConfig(
        startupHoldTimeoutMs: 10000,
        activityWatchdogMs: 120000,
        stillProbeMaxIntervalMs: 600000,
      ),
    );
    final back = LocationConfig.fromMap(cfg.toMap());
    expect(back.filter.lockReleaseMinFixes, 4);
    expect(back.filter.lockReleaseMinDistanceMeters, 20);
    expect(back.filter.initialFixMaxAccuracyMeters, 80);
    expect(back.filter.initialFixTimeoutMs, 20000);
    expect(back.motion.startupHoldTimeoutMs, 10000);
    expect(back.motion.activityWatchdogMs, 120000);
    expect(back.motion.stillProbeMaxIntervalMs, 600000);
    expect(const FilterConfig().lockReleaseGateEnabled, isTrue);
    expect(const FilterConfig().lockReleaseMinDistanceMeters, 15);
    expect(const FilterConfig().lockReleaseAccuracyFactor, 1.0);
    expect(const FilterConfig().lockReleaseMinFixes, 3);
    expect(const FilterConfig().odometerSkipLockReleaseHop, isTrue);
    expect(const FilterConfig().initialFixEnabled, isTrue);
    expect(const FilterConfig().initialFixMaxAccuracyMeters, 100);
    expect(const FilterConfig().initialFixTimeoutMs, 30000);
    expect(const FilterConfig().initialFixRefineAccuracyMeters, 30);
    expect(const MotionConfig().startupStillEnabled, isTrue);
    expect(const MotionConfig().startupStillMinConfidence, 80);
    expect(const MotionConfig().startupStillMinImuWindows, 2);
    expect(const MotionConfig().startupStillConfirmMs, 3000);
    expect(const MotionConfig().startupHoldEnabled, isTrue);
    expect(const MotionConfig().startupHoldTimeoutMs, 15000);
    expect(const MotionConfig().activityWatchdogMs, 180000);
    expect(const MotionConfig().activityWatchdogBackoffEnabled, isTrue);
    expect(const MotionConfig().activityWatchdogMaxMs, 900000);
    expect(const MotionConfig().activitySilenceDoesNotArmGeofence, isTrue);
    expect(const MotionConfig().activityDeadAfterSilentCycles, 2);
    expect(const MotionConfig().activityKeepaliveMinConfidence, 80);
    expect(const MotionConfig().stillProbeBackoffEnabled, isTrue);
    expect(const MotionConfig().stillProbeMaxIntervalMs, 900000);
    expect(const MotionConfig().stillProbeIntervalMs, 120000);
    expect(const FilterConfig().pinPublishedWhileLocked, isTrue);
  });

  test('pinPublishedWhileLocked: a 10 m snap after a false wake stays at the pin', () {
    final e = LocationFilterEngine(config: const FilterConfig(pinPublishedWhileLocked: true));
    for (var i = 0; i < 200; i++) {
      e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
    }
    expect(e.motion.isStationaryLocked, isTrue);
    final pin = e.lastOutput!;
    final odo = e.odometer;
    // IMU bump unlocks; then several raw fixes sit ~10 m east (a GNSS snap, not a trail).
    e.process(fixAt(200, east: 0, speed: 0, speedAccuracy: 0.3, imuRms: 2.2, imuSamples: 20));
    FilterResult? last;
    for (var k = 1; k <= 5; k++) {
      last = e.process(
        fixAt(
          200 + k,
          east: 10,
          accuracy: 8,
          speed: 0,
          speedAccuracy: 0.3,
          imuRms: 0.05,
          imuSamples: 20,
        ),
      );
    }
    expect(last!.decision, anyOf(FilterDecision.pinned, FilterDecision.pinnedRelease));
    expect(
      haversineMeters(last.emitted!.latitude, last.emitted!.longitude, pin.latitude, pin.longitude),
      lessThan(1),
    );
    expect(e.odometer, closeTo(odo, 0.01));
  });

  test('pinPublishedWhileLocked false: the same 10 m snap is published', () {
    final e = LocationFilterEngine(
      config: const FilterConfig(pinPublishedWhileLocked: false, ekfEnabled: false),
      motionConfig: const MotionConfig(startupStillEnabled: false, handJitterEnabled: false),
      indoor: const IndoorConfig(enabled: false),
    );
    for (var i = 0; i < 200; i++) {
      e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
    }
    expect(e.motion.isStationaryLocked, isTrue);
    final pin = e.lastOutput!;
    final r = e.process(
      fixAt(200, east: 10, accuracy: 8, speed: 0, speedAccuracy: 0.3, imuRms: 2.2, imuSamples: 20),
    );
    expect(r.emitted, isNotNull, reason: '${r.decision} ${r.detail}');
    expect(
      haversineMeters(r.emitted!.latitude, r.emitted!.longitude, pin.latitude, pin.longitude),
      greaterThan(8),
      reason:
          '${r.decision} ${r.detail} d='
          '${haversineMeters(r.emitted!.latitude, r.emitted!.longitude, pin.latitude, pin.longitude)}',
    );
  });

  test('pinPublishedWhileLocked: a walking trail still leaves the pin', () {
    final e = LocationFilterEngine(config: const FilterConfig(pinPublishedWhileLocked: true));
    for (var i = 0; i < 200; i++) {
      e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
    }
    final pin = e.lastOutput!;
    FilterResult? last;
    for (var k = 0; k < 8; k++) {
      last = e.process(
        fixAt(
          200 + k,
          east: k * 2.0,
          accuracy: 5,
          speed: 1.6,
          speedAccuracy: 0.3,
          imuRms: 0.8,
          imuSamples: 20,
        ),
      );
    }
    expect(last!.decision, FilterDecision.accepted);
    expect(
      haversineMeters(last.emitted!.latitude, last.emitted!.longitude, pin.latitude, pin.longitude),
      greaterThan(8),
    );
  });

  test('pinPublishedWhileLocked round-trips and defaults to true', () {
    expect(const FilterConfig().pinPublishedWhileLocked, isTrue);
    const cfg = LocationConfig(filter: FilterConfig(pinPublishedWhileLocked: true));
    expect(LocationConfig.fromMap(cfg.toMap()).filter.pinPublishedWhileLocked, isTrue);
    expect(LocationConfig.fromMap({}).filter.pinPublishedWhileLocked, isTrue);
  });
}

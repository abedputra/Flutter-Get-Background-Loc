import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

void main() {
  test('a 50 m Start fix is published as initialCoarse and does not move the odometer', () {
    final e = LocationFilterEngine();
    final r = e.process(fixAt(2, accuracy: 50, imuRms: 0.05, imuSamples: 20));
    expect(r.decision, FilterDecision.initialCoarse);
    expect(r.output, isNotNull);
    expect(r.output!.quality, FixQuality.coarse);
    expect(r.output!.filterDecision, 'initialCoarse');
    expect(e.odometer, 0);
    expect(r.output!.odometer, 0);
  });

  test('a later tighter fix refines the pin without odometer or motion', () {
    final e = LocationFilterEngine();
    e.motion.onActivity('still', ts: t0.millisecondsSinceEpoch, confidence: 100);
    FilterResult? refined;
    for (var i = 0; i < 8; i++) {
      final ts = t0.add(Duration(seconds: i)).millisecondsSinceEpoch;
      e.motion.onActivity('still', ts: ts, confidence: 100);
      final r = e.process(
        fixAt(i, east: 3, accuracy: i < 4 ? 55 : 8, imuRms: 0.05, imuSamples: 20),
      );
      if (r.decision == FilterDecision.initialRefine) refined = r;
    }
    expect(e.motion.state(), MotionState.still);
    expect(refined, isNotNull, reason: 'a later 8 m fix must refine the 55 m Start pin');
    expect(refined!.output, isNotNull);
    expect(refined.output!.filterDecision, 'initialRefine');
    expect(e.odometer, 0);
    expect(e.motion.state(), MotionState.still);
    // Later still raws stay on the refined pin.
    final pin = e.lastOutput!;
    final held = e.process(fixAt(20, east: 80, accuracy: 8, imuRms: 0.05, imuSamples: 20));
    expect(held.decision, FilterDecision.pinned);
    expect(
      haversineMeters(held.emitted!.latitude, held.emitted!.longitude, pin.latitude, pin.longitude),
      lessThan(5),
    );
    expect(e.odometer, 0);
  });

  test('initialFixEnabled false keeps rejecting a 50 m Start fix', () {
    final e = LocationFilterEngine(config: const FilterConfig(initialFixEnabled: false));
    final r = e.process(fixAt(2, accuracy: 50, imuRms: 0.05, imuSamples: 20));
    expect(r.decision, FilterDecision.rejectedAccuracyNoHdop);
    expect(r.output, isNull);
    expect(e.lastOutput, isNull);
  });

  test('a 150 m Start fix is still rejected (above initialFixMaxAccuracyMeters)', () {
    final e = LocationFilterEngine();
    final r = e.process(fixAt(2, accuracy: 150, imuRms: 0.05, imuSamples: 20));
    expect(r.decision, FilterDecision.rejectedAccuracyNoHdop);
    expect(e.lastOutput, isNull);
  });

  test('a coarse Start fix after initialFixTimeoutMs is not published', () {
    final e = LocationFilterEngine();
    // Start the window with a too-coarse sample.
    final first = e.process(fixAt(0, accuracy: 200, imuRms: 0.05, imuSamples: 20));
    expect(first.decision, FilterDecision.rejectedAccuracyNoHdop);
    final late = e.process(fixAt(40, accuracy: 50, imuRms: 0.05, imuSamples: 20));
    expect(late.decision, FilterDecision.rejectedAccuracyNoHdop);
    expect(e.lastOutput, isNull);
  });

  test('coarse initial fix then a real walk releases the lock and follows', () {
    final e = LocationFilterEngine();
    for (var i = 0; i < 8; i++) {
      final ts = t0.add(Duration(seconds: i)).millisecondsSinceEpoch;
      e.motion.onActivity('still', ts: ts, confidence: 100);
      e.process(fixAt(i, accuracy: i < 3 ? 60 : 8, imuRms: 0.05, imuSamples: 20));
    }
    expect(e.motion.state(), MotionState.still);
    expect(e.odometer, 0);
    FilterResult? last;
    for (var k = 0; k < 16; k++) {
      last = e.process(
        fixAt(
          20 + k,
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
      greaterThan(20),
    );
    expect(e.odometer, greaterThan(0));
  });

  test('coarse initial fix then a real mid-drive trail follows and counts after the first hop', () {
    final e = LocationFilterEngine();
    final coarse = e.process(
      fixAt(0, accuracy: 55, speed: 8, speedAccuracy: 0.4, imuRms: 0.8, imuSamples: 20),
    );
    expect(coarse.decision, FilterDecision.initialCoarse);
    e.motion.onActivity('in_vehicle', ts: t0.millisecondsSinceEpoch, confidence: 90);
    FilterResult? last;
    for (var i = 1; i < 12; i++) {
      final ts = t0.add(Duration(seconds: i)).millisecondsSinceEpoch;
      e.motion.onActivity('in_vehicle', ts: ts, confidence: 90);
      last = e.process(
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
    expect(last!.decision, FilterDecision.accepted);
    expect(
      haversineMeters(e.lastOutput!.latitude, e.lastOutput!.longitude, baseLat, baseLng),
      greaterThan(40),
    );
    // The hop from the provisional pin to the first quality fix is skipped;
    // the rest of the trail is real travel.
    expect(e.odometer, greaterThan(20));
    expect(e.odometer, lessThan(8.0 * 11 + 5));
  });
}

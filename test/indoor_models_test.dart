import 'dart:async';

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'test_utils.dart';

/// Records what the background isolate talks to native.
class SpyPlatform extends FlutterGetBackgroundLocPlatform with MockPlatformInterfaceMixin {
  SpyPlatform(this.ready);
  final Map<String, dynamic> ready;
  final controller = StreamController<Map<dynamic, dynamic>>.broadcast();
  final published = <Map<String, dynamic>>[];
  final priorities = <String>[];

  @override
  Stream<Map<dynamic, dynamic>> get events => controller.stream;
  @override
  Future<Map<dynamic, dynamic>> backgroundReady() async => ready;
  @override
  Future<void> publish(Map<String, dynamic> event) async => published.add(event);
  @override
  Future<bool> setLocationPriority(
    String priority,
    int intervalMs, {
    double minDistanceMeters = 0,
    String? iosAccuracy,
    bool? stillProbeBackoffActive,
    int? stillProbeIntervalMs,
    bool? stillProbeAfterVehicle,
  }) async {
    priorities.add('$priority/$intervalMs');
    priorityArgs.add((minDistanceMeters, iosAccuracy));
    return true;
  }

  final priorityArgs = <(double, String?)>[];
  int flushedLocations = 0;

  @override
  Future<bool> flushLocations() async {
    flushedLocations++;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

int ms(num s) => fixAt(s).timestamp.millisecondsSinceEpoch;

void main() {
  group('4. mock heuristic vs honest indoor users', () {
    late MockHeuristics h;
    setUp(() => h = MockHeuristics());

    LocationFix still(num s, {double east = 0, double acc = 8, bool indoor = false}) =>
        fixWith(s, east: east, accuracy: acc, imu: imuStill, indoorLikely: indoor);

    test('indoor drift 25 m with a still phone: no score, reported as indoorDrift', () {
      h.evaluate(still(0, indoor: true));
      final f = h.evaluate(still(5, east: 25, indoor: true));
      expect(f.mockScore, 0);
      expect(f.mockSuspected, isFalse);
      expect(f.mockReasons, ['indoorDrift']);
    });

    test('jump < 3x accuracy is drift even outdoors-looking', () {
      h.evaluate(still(0, acc: 12));
      final f = h.evaluate(still(5, east: 30, acc: 12)); // 30 < 3*12, > 10 + margin(17)
      expect(f.mockReasons, ['indoorDrift']);
      expect(f.mockScore, 0);
    });

    test('big jump (>= 3x accuracy) with a still phone and clean sky is still flagged', () {
      h.evaluate(still(0, acc: 3));
      final f = h.evaluate(still(5, east: 60, acc: 3));
      expect(f.mockReasons, contains('imuStationaryButMoved'));
      expect(f.mockScore, closeTo(0.6, 1e-9));
    });

    test('indoorLikely does not excuse a huge jump (> indoorDriftMaxMeters)', () {
      h.evaluate(still(0, acc: 8, indoor: true));
      final f = h.evaluate(still(5, east: 400, acc: 8, indoor: true));
      expect(f.mockReasons, contains('imuStationaryButMoved'));
    });
  });

  group('5. indoor likelihood', () {
    final scorer = IndoorScorer();

    LocationFix base({double? acc = 5}) => fixAt(0, accuracy: acc ?? 5);

    test('clear sky is not indoor', () {
      final f = scorer.assess(base().copyWith(indoorReasons: const []));
      expect(f.indoorLikely, isFalse);
      expect(f.indoorScore, 0);
    });

    test('each cue contributes; weak cues alone stay below the threshold', () {
      final low = LocationFix(
        latitude: 0,
        longitude: 0,
        timestamp: t0,
        accuracy: 25,
        usedInFix: 6,
        cn0: 22,
      );
      final r = scorer.assess(low);
      expect(r.indoorReasons, containsAll(['highAccuracy', 'lowCn0']));
      expect(r.indoorScore, closeTo(1 - 0.7 * 0.65, 1e-9));
      expect(r.indoorLikely, isTrue); // 0.545
      final imuOnly = scorer.assess(base(), imuStill: true);
      expect(imuOnly.indoorReasons, ['imuStill']);
      expect(imuOnly.indoorLikely, isFalse);
    });

    test('satellites used < 4, many visible few used, non-GPS provider', () {
      final f = LocationFix(
        latitude: 0,
        longitude: 0,
        timestamp: t0,
        accuracy: 12,
        usedInFix: 2,
        satellites: 14,
        provider: 'network',
      );
      final r = scorer.assess(f);
      expect(
        r.indoorReasons,
        containsAll(['fewSatellites', 'manyVisibleFewUsed', 'nonGpsProvider']),
      );
      expect(r.indoorLikely, isTrue);
    });

    test('very high accuracy alone (iOS, no satellite data) is indoor-likely', () {
      final r = scorer.assess(
        LocationFix(latitude: 0, longitude: 0, timestamp: t0, accuracy: 65, platform: 'ios'),
      );
      expect(r.indoorReasons, ['veryHighAccuracy']);
      expect(r.indoorLikely, isTrue);
      expect(r.indoorScore, closeTo(0.5, 1e-9));
    });

    test('quality + indoor fields reach the payload', () {
      final engine = LocationFilterEngine();
      for (var i = 0; i < 6; i++) {
        engine.process(scorer.assess(fixAt(i, accuracy: 5)));
      }
      final out = engine.process(scorer.assess(fixAt(6, accuracy: 30))).output!;
      final payload = LocationPayloadBuilder.build(out);
      expect(payload['quality'], 'coarse');
      expect(payload['indoorLikely'], isA<bool>());
      expect(payload.containsKey('indoorScore'), isTrue);
      expect(payload['ageMs'], 0);
      expect(payload['motionState'], isNotNull);
    });
  });

  group('6. motion state machine', () {
    const cfg = MotionConfig(stopTimeoutMs: 120000);

    test('IMU still for stopTimeout -> still; motion evidence -> moving again', () {
      final m = MotionTracker(cfg);
      expect(m.state(), MotionState.unknown);
      for (var i = 0; i < 100; i++) {
        m.onFix(fixWith(i, imu: imuStill));
      }
      expect(m.state(), MotionState.moving); // 99 s < 120 s
      for (var i = 100; i < 130; i++) {
        m.onFix(fixWith(i, imu: imuStill));
      }
      expect(m.state(), MotionState.still);
      expect(m.stillForMs(ms(129)), 129000);
      m.onFix(fixWith(130, imu: imuMoving));
      expect(m.state(), MotionState.moving);
      expect(m.imuStill, isFalse);
    });

    test('hysteresis: tremor between still and motion thresholds keeps the window', () {
      final m = MotionTracker(cfg);
      m.onFix(fixWith(0, imu: imuStill));
      m.onFix(fixWith(1, imu: (0.25, 20)));
      expect(m.imuStill, isTrue);
      m.onFix(fixWith(2, imu: (0.5, 20)));
      expect(m.imuStill, isTrue); // a single weak fix is not sustained motion (0.9.0)
      m.onFix(fixWith(3, imu: (0.5, 20)));
      expect(m.imuStill, isFalse);
    });

    test('activity recognition: walking blocks stillness, STILL starts the window', () {
      final m = MotionTracker(cfg);
      m.onActivity('walking', ts: ms(0));
      expect(m.activity, 'walking');
      m.onFix(fixWith(10, imu: imuStill)); // IMU still, but activity says walking
      expect(m.imuStill, isFalse);
      expect(m.hasRecentMotion(ms(10)), isTrue);
      m.onActivity('still', ts: ms(20));
      expect(m.imuStill, isTrue);
      expect(m.hasRecentMotion(ms(30), withinMs: 5000), isFalse);
      expect(m.state(ms(150)), MotionState.still);
      m.onActivity('still', entering: false, ts: ms(160)); // STILL exit starts the delay
      expect(m.state(ms(160)), MotionState.still);
      expect(m.state(ms(160 + const MotionConfig().motionTriggerDelayMs)), MotionState.moving);
    });

    test('works from activity events alone (no IMU)', () {
      final m = MotionTracker(const MotionConfig(stopTimeoutMs: 60000));
      m.onActivity('still', ts: ms(0));
      expect(m.state(ms(30)), MotionState.moving);
      expect(m.state(ms(61)), MotionState.still);
    });

    test('MotionUpdate / Heartbeat parse', () {
      final u = MotionUpdate.fromMap({'state': 'still', 'activity': 'still', 'stillForMs': 1000});
      expect(u.state, MotionState.still);
      final hb = Heartbeat.fromMap({
        'timestamp': 1000,
        'ageMs': 5000,
        'quality': 'held',
        'motionState': 'moving',
        'anchored': true,
        'rejectedSinceLast': 3,
      });
      expect(hb.quality, FixQuality.held);
      expect(hb.anchored, isTrue);
      expect(hb.rejectedSinceLast, 3);
    });
  });

  group('6b. pipeline: upload policy, heartbeat, rejected fixes', () {
    LocationPipeline pipeline(IndoorConfig indoor, List<String> bodies) => LocationPipeline(
      config: LocationConfig(
        indoor: indoor,
        send: const SendConfig(url: 'https://x.test', intervalMs: 0),
      ),
      poster: (u, h, b, t) async {
        bodies.add(b);
        return 200;
      },
    );

    Future<void> run(LocationPipeline p, {required double indoorAcc}) async {
      for (var i = 0; i < 8; i++) {
        p.process(fixAt(i, accuracy: 5));
      }
      p.process(fixAt(10, accuracy: indoorAcc)); // coarse (30) or rejected (80)
      await Future<void>.delayed(Duration.zero);
    }

    test('coarse uploaded by default, held not uploaded by default', () async {
      final bodies = <String>[];
      final p = pipeline(const IndoorConfig(), bodies);
      await run(p, indoorAcc: 30);
      expect(bodies.last, contains('"quality":"coarse"'));
      final n = bodies.length;
      p.process(fixAt(12, accuracy: 80));
      p.process(fixAt(14, accuracy: 80));
      await Future<void>.delayed(Duration.zero);
      expect(bodies.length, n); // held not uploaded
      expect(p.lastEmitted!.quality, FixQuality.held);
    });

    test('uploadCoarse=false skips coarse; uploadHeld=true uploads held rate-limited', () async {
      final bodies = <String>[];
      final p = pipeline(
        const IndoorConfig(uploadCoarse: false, uploadHeld: true, heldUploadIntervalMs: 5000),
        bodies,
      );
      await run(p, indoorAcc: 30);
      expect(bodies.any((b) => b.contains('"coarse"')), isFalse);
      final n = bodies.length;
      p.process(fixAt(12, accuracy: 80)); // first held: uploaded
      p.process(fixAt(13, accuracy: 80)); // within 5 s: skipped
      p.process(fixAt(20, accuracy: 80)); // 8 s later: uploaded
      await Future<void>.delayed(Duration.zero);
      expect(bodies.length, n + 2);
      expect(bodies.last, contains('"quality":"held"'));
      expect(bodies.last, contains('"ageMs"'));
    });

    test('heartbeat reports last fix, age, quality, motion; counts rejections', () async {
      final p = pipeline(const IndoorConfig(), []);
      await run(p, indoorAcc: 80);
      p.process(fixAt(11, accuracy: 90));
      final now = fixAt(70).timestamp.millisecondsSinceEpoch;
      final hb = p.buildHeartbeat(nowMs: now);
      expect(hb['type'], 'heartbeat');
      expect(hb['quality'], 'held');
      expect(hb['ageMs'], now - fixAt(11).timestamp.millisecondsSinceEpoch);
      expect(hb['rejectedSinceLast'], 2);
      expect(hb['motionState'], isNotNull);
      expect(p.buildHeartbeat(nowMs: now)['rejectedSinceLast'], 0);
    });

    test('heartbeat upload is tagged event=heartbeat', () async {
      final bodies = <String>[];
      final p = pipeline(const IndoorConfig(), bodies);
      await run(p, indoorAcc: 30);
      bodies.clear();
      p.uploadHeartbeat(p.buildHeartbeat());
      await Future<void>.delayed(Duration.zero);
      expect(bodies.single, contains('"event":"heartbeat"'));
    });
  });

  group('6c. background runtime: motion events, heartbeat, balanced priority', () {
    test('motion events feed the state machine and are published; balanced while still', () async {
      final cfg = const LocationConfig(
        motion: MotionConfig(stopTimeoutMs: 1000, balancedWhileStill: true, stillIntervalMs: 7000),
      );
      final fake = SpyPlatform({'config': cfg.toMap()});
      final rt = BackgroundRuntime(platform: fake);
      await rt.start();
      fake.controller.add({
        'type': 'motion',
        'activity': 'still',
        'transition': 'enter',
        'timestamp': fixAt(0).timestamp.millisecondsSinceEpoch,
      });
      await Future<void>.delayed(Duration.zero);
      // fixes carry the clock; IMU still for > stopTimeout
      for (var i = 0; i < 5; i++) {
        fake.controller.add({'type': 'location', 'fix': fixWith(i, imu: imuStill).toMap()});
      }
      await Future<void>.delayed(Duration.zero);
      final motion = fake.published.where((e) => e['type'] == 'motion').toList();
      expect(motion.map((e) => e['state']), contains('still'));
      expect(fake.priorities, contains('balanced/7000'));
      // motion evidence -> high accuracy again
      fake.controller.add({'type': 'location', 'fix': fixWith(6, imu: imuMoving).toMap()});
      await Future<void>.delayed(Duration.zero);
      expect(fake.priorities.last, startsWith('high'));
      expect(fake.published.where((e) => e['type'] == 'motion').last['state'], 'moving');
      await rt.dispose();
    });

    test('processed events carry held fix + reason; heartbeat is published', () async {
      final fake = SpyPlatform({'config': const LocationConfig().toMap()});
      final rt = BackgroundRuntime(platform: fake);
      await rt.start();
      for (var i = 0; i < 8; i++) {
        fake.controller.add({'type': 'location', 'fix': fixAt(i, accuracy: 5).toMap()});
      }
      fake.controller.add({'type': 'location', 'fix': fixAt(10, accuracy: 90).toMap()});
      await Future<void>.delayed(Duration.zero);
      final last = fake.published.where((e) => e['type'] == 'processed').last;
      expect(last['decision'], 'rejectedAccuracyNoHdop');
      expect(last['detail'], contains('hAcc'));
      expect((last['held'] as Map)['quality'], 'held');
      await rt.heartbeatNow();
      expect(fake.published.last['type'], 'heartbeat');
      await rt.dispose();
    });

    test('periodic heartbeat timer', () async {
      final fake = SpyPlatform({'config': const LocationConfig().toMap()});
      final rt = BackgroundRuntime(
        platform: fake,
        heartbeatOverride: const Duration(milliseconds: 20),
      );
      await rt.start();
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(fake.published.where((e) => e['type'] == 'heartbeat').length, greaterThanOrEqualTo(2));
      await rt.dispose();
    });

    test('calibrateFloor command reaches the barometer tracker', () async {
      final fake = SpyPlatform({'config': const LocationConfig().toMap()});
      final rt = BackgroundRuntime(platform: fake);
      await rt.start();
      fake.controller.add({'type': 'command', 'command': 'calibrateFloor', 'floor': 7});
      await Future<void>.delayed(Duration.zero);
      expect(rt.pipeline!.baro.floor, 7);
      await rt.dispose();
    });
  });

  group('7. barometer / floors', () {
    /// Sample 1 Hz: [alt] function of t.
    List<LocationFix> run(
      BarometerTracker b,
      double Function(int t) alt,
      int from,
      int to, {
      (double, int)? imu,
    }) {
      return [for (var t = from; t < to; t++) b.enrich(fixWith(t, baroAltitude: alt(t), imu: imu))];
    }

    test('no barometer: fix returned unchanged, graceful', () {
      final b = BarometerTracker();
      final f = fixAt(0);
      expect(identical(b.enrich(f), f), isTrue);
      expect(b.floorChange, 0);
    });

    test('pressure converted to altitude; first sample is the origin', () {
      expect(BarometerTracker.altitudeFromPressure(1013.25), closeTo(0, 1e-6));
      expect(BarometerTracker.altitudeFromPressure(1000), closeTo(110.9, 0.5));
      final b = BarometerTracker();
      final f = b.enrich(fixWith(0, pressureHpa: 1000));
      expect(f.relativeAltitude, closeTo(0, 1e-9));
      final g = b.enrich(fixWith(1, pressureHpa: 999.64)); // ~ +3 m
      expect(g.relativeAltitude, closeTo(3.0, 0.3));
    });

    test('stairs up one floor then lift down two: floor change +1 then -1, cues', () {
      final b = BarometerTracker(const BarometerConfig(initialFloor: 3));
      var out = run(b, (t) => 0, 0, 10, imu: imuStill);
      expect(out.last.floorChange, 0);
      expect(out.last.floor, 3);
      expect(out.last.verticalMotion, 'none');
      // climb 3 m in 10 s with step vibration (IMU high) = stairs
      out = run(b, (t) => (t - 10) * 0.3, 10, 21, imu: (2.0, 20));
      expect(out.any((f) => f.verticalMotion == 'stairs'), isTrue);
      out = run(b, (t) => 3.0, 21, 30, imu: imuStill);
      expect(out.last.floorChange, 1);
      expect(out.last.floor, 4);
      expect(out.last.relativeAltitude, closeTo(3.0, 1e-6));
      // lift down 6 m at 1.5 m/s with a quiet IMU
      out = run(b, (t) => 3.0 - (t - 30) * 1.5, 30, 35, imu: (0.2, 20));
      expect(out.any((f) => f.verticalMotion == 'lift'), isTrue);
      expect(out.last.verticalSpeed, lessThan(-0.5));
      out = run(b, (t) => -3.0, 35, 50, imu: imuStill);
      expect(out.last.floorChange, -1);
      expect(out.last.floor, 2);
    });

    test('calibration: lobby = floor N', () {
      final b = BarometerTracker();
      run(b, (t) => 0, 0, 8);
      expect(b.floor, isNull);
      b.calibrateFloor(5);
      run(b, (t) => (t - 8) * 0.5, 8, 16, imu: imuStill);
      final out = run(b, (t) => 6.0, 16, 30, imu: imuStill);
      expect(out.last.floorChange, 2);
      expect(out.last.floor, 7);
    });

    test('slow weather drift is not a floor change', () {
      final b = BarometerTracker();
      final out = run(b, (t) => t * 0.002, 0, 600, imu: imuStill);
      expect(out.last.floorChange, 0);
    });

    test('iOS-style relativeAltitude is used directly; disabled -> untouched', () {
      final b = BarometerTracker();
      final f = b.enrich(fixWith(0, relativeAltitude: 0.4));
      expect(f.relativeAltitude, 0);
      final off = BarometerTracker(const BarometerConfig(enabled: false));
      final g = fixWith(0, baroAltitude: 1);
      expect(identical(off.enrich(g), g), isTrue);
    });

    test('pipeline enriches fixes with floors', () {
      final p = LocationPipeline(
        config: const LocationConfig(barometer: BarometerConfig(initialFloor: 1)),
      );
      var f = p.process(fixWith(0, baroAltitude: 100)).raw;
      expect(f.floor, 1);
      f = p.process(fixWith(1, baroAltitude: 100)).raw;
      expect(f.relativeAltitude, 0);
    });
  });

  group('config round trip', () {
    test('new config sections survive toMap/fromMap', () {
      const c = LocationConfig(
        indoor: IndoorConfig(
          coarseMaxAccuracyMeters: 60,
          uploadHeld: true,
          anchorAfterStillMs: 1000,
        ),
        motion: MotionConfig(stopTimeoutMs: 5000, balancedWhileStill: true),
        heartbeat: HeartbeatConfig(intervalMs: 30000, upload: true),
        barometer: BarometerConfig(floorHeightMeters: 3.5, initialFloor: 2),
      );
      final r = LocationConfig.fromMap(c.toMap());
      expect(r.indoor.coarseMaxAccuracyMeters, 60);
      expect(r.indoor.uploadHeld, isTrue);
      expect(r.indoor.anchorAfterStillMs, 1000);
      expect(r.motion.stopTimeoutMs, 5000);
      expect(r.motion.balancedWhileStill, isTrue);
      expect(r.heartbeat.intervalMs, 30000);
      expect(r.heartbeat.upload, isTrue);
      expect(r.barometer.floorHeightMeters, 3.5);
      expect(r.barometer.initialFloor, 2);
      expect(const LocationConfig().filter.maxVerticalAccuracyMeters, isNull);
      expect(const LocationConfig().indoor.coarseMaxAccuracyMeters, 30);
    });

    test('LocationFix new fields round trip', () {
      final f = fixAt(0).copyWith(
        quality: FixQuality.held,
        ageMs: 4000,
        indoorLikely: true,
        indoorScore: 0.7,
        indoorReasons: ['lowCn0'],
        motionState: 'still',
        stationary: true,
        floor: 3,
        floorChange: 1,
        verticalMotion: 'lift',
        relativeAltitude: 3.1,
        pressureHpa: 1001.2,
      );
      final r = LocationFix.fromMap(f.toMap());
      expect(r.quality, FixQuality.held);
      expect(r.ageMs, 4000);
      expect(r.indoorReasons, ['lowCn0']);
      expect(r.stationary, isTrue);
      expect(r.floor, 3);
      expect(r.verticalMotion, 'lift');
      expect(r.pressureHpa, 1001.2);
    });
  });
}

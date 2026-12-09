import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'test_utils.dart';

class SpyPlatform extends FlutterGetBackgroundLocPlatform with MockPlatformInterfaceMixin {
  SpyPlatform(this.ready, {this.net = 'wifi'});
  final Map<String, dynamic> ready;
  String net;
  final controller = StreamController<Map<dynamic, dynamic>>.broadcast();
  final published = <Map<String, dynamic>>[];
  final priorities = <(String, int, double, String?)>[];
  int flushedLocations = 0;
  final taskLog = <String>[];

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
    priorities.add((priority, intervalMs, minDistanceMeters, iosAccuracy));
    return true;
  }

  @override
  Future<bool> flushLocations() async {
    flushedLocations++;
    return true;
  }

  @override
  Future<String> networkType() async => net;
  @override
  Future<int?> beginBackgroundTask() async {
    taskLog.add('begin');
    return 7;
  }

  @override
  Future<void> endBackgroundTask(int id) async => taskLog.add('end$id');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> tick([int ms = 0]) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('1. wake lock defaults', () {
    test('long-lived wake lock is opt-in; short dispatch lock + timeout configured', () {
      const c = LocationConfig();
      expect(c.useWakeLock, isFalse);
      expect(c.power.dispatchWakeLockMs, 10000);
      expect(c.power.wakeLockTimeoutMs, greaterThan(0));
      final r = LocationConfig.fromMap({
        'useWakeLock': true,
        'power': {'dispatchWakeLockMs': 0},
      });
      expect(r.useWakeLock, isTrue);
      expect(r.power.dispatchWakeLockMs, 0);
      expect(LocationConfig.fromMap(const LocationConfig().toMap()).useWakeLock, isFalse);
    });
  });

  group('2/6/7 restart + notification config', () {
    test('RestartConfig / repostOnDismiss round trip', () {
      const c = LocationConfig(
        restart: RestartConfig(useAlarmClock: false, resumeText: 'Lanjut'),
        notification: NotificationConfig(repostOnDismiss: false),
      );
      final r = LocationConfig.fromMap(c.toMap());
      expect(r.restart.useAlarmClock, isFalse);
      expect(r.restart.resumeText, 'Lanjut');
      expect(r.restart.resumeNotification, isTrue);
      expect(r.notification.repostOnDismiss, isFalse);
      expect(const LocationConfig().notification.repostOnDismiss, isTrue);
      expect(const LocationConfig().restart.useAlarmClock, isTrue);
    });
  });

  group('2/3/5/9/10 platform API (MethodChannel)', () {
    const channel = MethodChannel('flutter_get_background_loc/methods');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    setUp(() {
      calls.clear();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'canScheduleExactAlarms':
            return false;
          case 'requestTemporaryFullAccuracy':
            return 'reduced';
          case 'flushQueue':
            return {'accepted': true};
          case 'beginBackgroundTask':
            return 42;
          case 'networkType':
            return 'cellular';
        }
        return true;
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('exact alarm, flush, accuracy and background-task calls reach native', () async {
      final loc = FlutterGetBackgroundLoc();
      expect(await loc.canScheduleExactAlarms(), isFalse);
      expect(await loc.openExactAlarmSettings(), isTrue);
      expect(await loc.flushLocations(), isTrue);
      expect(await loc.flushQueue(), isTrue);
      expect(await loc.requestTemporaryFullAccuracy('Navigation'), 'reduced');
      expect(calls.last.arguments, {'purposeKey': 'Navigation'});
      final p = FlutterGetBackgroundLocPlatform.instance;
      expect(await p.beginBackgroundTask(), 42);
      await p.endBackgroundTask(42);
      expect(calls.last.method, 'endBackgroundTask');
      expect(calls.last.arguments, {'id': 42});
      expect(await p.networkType(), 'cellular');
      await p.setLocationPriority(
        'balanced',
        30000,
        minDistanceMeters: 20,
        iosAccuracy: 'hundredMeters',
      );
      expect(calls.last.arguments, {
        'priority': 'balanced',
        'intervalMs': 30000,
        'minDistanceMeters': 20.0,
        'iosAccuracy': 'hundredMeters',
      });
    });
  });

  group('3. location batching: stale fixes', () {
    test('batched/out-of-order fixes older than the last update are dropped', () {
      final e = LocationFilterEngine();
      for (var i = 0; i < 8; i++) {
        e.process(fixAt(i * 5));
      }
      final r = e.process(fixAt(12)); // older than t=35
      expect(r.decision, FilterDecision.rejectedStale);
      expect(r.output, isNull);
      expect(e.staleCount, 1);
      expect(FilterResult.fromMap(r.toMap()).decision, FilterDecision.rejectedStale);
      // the EKF keeps going forward afterwards
      expect(e.process(fixAt(40)).decision, FilterDecision.accepted);
    });

    test('PowerConfig batching round trip', () {
      const c = PowerConfig(
        maxUpdateDelayFactor: 30,
        maxUpdateDelayCapMs: 60000,
        locationBatching: false,
      );
      final r = PowerConfig.fromMap(c.toMap());
      expect(r.maxUpdateDelayFactor, 30);
      expect(r.maxUpdateDelayCapMs, 60000);
      expect(r.locationBatching, isFalse);
      expect(const PowerConfig().batchWhenSendIntervalMs, 30000);
    });
  });

  group('4. upload batching', () {
    LocationUploader up(
      SendConfig c,
      List<String> bodies, {
      NetworkTypeProvider? net,
      FlushGuard? guard,
      DateTime Function()? clock,
    }) => LocationUploader(
      c,
      poster: (u, h, b, t) async {
        bodies.add(b);
        return 200;
      },
      networkType: net,
      flushGuard: guard,
      clock: clock,
    );

    test('syncThreshold holds back until N fixes, then sends ONE JSON array', () async {
      final bodies = <String>[];
      final u = up(
        const SendConfig(url: 'https://x.test', intervalMs: 0, syncThreshold: 3, recordIds: false),
        bodies,
      );
      expect(await u.enqueue({'n': 1}), isNull);
      expect(await u.enqueue({'n': 2}), isNull);
      expect(bodies, isEmpty);
      expect(u.queueSize, 2);
      final r = await u.enqueue({'n': 3});
      expect(r!.success, isTrue);
      expect(r.sentCount, 3);
      expect(bodies.length, 1);
      expect(jsonDecode(bodies.single), [
        {'n': 1},
        {'n': 2},
        {'n': 3},
      ]);
    });

    test('flush() ignores the threshold (motion change / manual / background refresh)', () async {
      final bodies = <String>[];
      final u = up(
        const SendConfig(url: 'https://x.test', intervalMs: 0, syncThreshold: 10),
        bodies,
      );
      await u.enqueue({'n': 1});
      expect(bodies, isEmpty);
      final r = await u.flush();
      expect(r!.success, isTrue);
      expect(bodies.length, 1);
      // manual send (force) is immediate too
      expect((await u.enqueue({'n': 2}, force: true))!.success, isTrue);
      expect(bodies.length, 2);
    });

    test('maxSyncLatencyMs flushes a partial batch (timer and next enqueue)', () async {
      final bodies = <String>[];
      final u = up(
        const SendConfig(
          url: 'https://x.test',
          intervalMs: 0,
          syncThreshold: 100,
          maxSyncLatencyMs: 60,
        ),
        bodies,
      );
      await u.enqueue({'n': 1});
      expect(bodies, isEmpty);
      await tick(150);
      expect(bodies.length, 1);
      expect(u.queueSize, 0);
      u.dispose();
      // via the clock on the next enqueue
      var now = DateTime(2026, 1, 1);
      final b2 = <String>[];
      final u2 = up(
        const SendConfig(
          url: 'https://x.test',
          intervalMs: 0,
          syncThreshold: 100,
          maxSyncLatencyMs: 60000,
        ),
        b2,
        clock: () => now,
      );
      await u2.enqueue({'n': 1});
      now = now.add(const Duration(seconds: 61));
      final r = await u2.enqueue({'n': 2});
      expect(r!.sentCount, 2);
      u2.dispose();
    });

    test('wifiOnly: nothing is sent on cellular, queue kept, sent once on Wi-Fi', () async {
      final bodies = <String>[];
      var net = 'cellular';
      final u = up(
        const SendConfig(url: 'https://x.test', intervalMs: 0, wifiOnly: true),
        bodies,
        net: () async => net,
      );
      expect(await u.enqueue({'n': 1}), isNull);
      expect(bodies, isEmpty);
      expect(u.queueSize, 1);
      expect(u.networkBlockedCount, 1);
      // a manual request reports why nothing was sent
      final manual = await u.enqueue({'n': 2}, force: true, requestId: 'r1');
      expect(manual!.success, isFalse);
      expect(manual.error, contains('Wi-Fi'));
      expect(manual.requestId, 'r1');
      net = 'wifi';
      await tick(); // cached network type expires only after 10 s; use a fresh uploader below
      u.dispose();
      final u2 = up(
        const SendConfig(url: 'https://x.test', intervalMs: 0, wifiOnly: true),
        bodies,
        net: () async => 'wifi',
      );
      expect((await u2.enqueue({'n': 3}))!.success, isTrue);
    });

    test('disableOnCellular blocks cellular only; "none" blocks everything', () async {
      final bodies = <String>[];
      final cell = up(
        const SendConfig(url: 'https://x.test', intervalMs: 0, disableOnCellular: true),
        bodies,
        net: () async => 'cellular',
      );
      expect(await cell.enqueue({'n': 1}), isNull);
      expect(bodies, isEmpty);
      cell.dispose();
      final eth = up(
        const SendConfig(url: 'https://x.test', intervalMs: 0, disableOnCellular: true),
        bodies,
        net: () async => 'unknown',
      );
      expect((await eth.enqueue({'n': 2}))!.success, isTrue);
      final none = up(
        const SendConfig(url: 'https://x.test', intervalMs: 0, wifiOnly: true),
        <String>[],
        net: () async => 'none',
      );
      expect(await none.enqueue({'n': 3}), isNull);
      none.dispose();
    });

    test('flush guard wraps every flush (iOS beginBackgroundTask)', () async {
      final log = <String>[];
      final bodies = <String>[];
      final u = up(
        const SendConfig(url: 'https://x.test', intervalMs: 0),
        bodies,
        guard: (body) async {
          log.add('begin');
          await body();
          log.add('end');
        },
      );
      await u.enqueue({'n': 1});
      expect(log, ['begin', 'end']);
      expect(bodies.length, 1);
    });

    test('keep-alive: one shared HttpClient reuses the TCP connection', () async {
      HttpOverrides.global = null; // flutter_test stubs HttpClient with 400s
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var connections = 0;
      final ports = <int>{};
      final lengths = <int>[];
      final chunked = <bool>[];
      server.listen((req) async {
        ports.add(req.connectionInfo!.remotePort);
        connections++;
        lengths.add(req.contentLength);
        chunked.add(req.headers.value('transfer-encoding') != null);
        await utf8.decodeStream(req);
        req.response.statusCode = 200;
        await req.response.close();
      });
      final poster = KeepAliveHttpPoster();
      final url = Uri.parse('http://127.0.0.1:${server.port}/');
      for (var i = 0; i < 4; i++) {
        expect(await poster.call(url, const {}, '{}', const Duration(seconds: 5)), 200);
      }
      expect(connections, 4);
      expect(ports.length, 1, reason: 'all requests used the same keep-alive connection');
      expect(poster.created, 1);
      // Content-Length is always set; never `Transfer-Encoding: chunked`.
      expect(lengths, everyElement(2));
      expect(chunked, everyElement(isFalse));
      poster.close();
      // ...and the one-shot poster too.
      expect(await oneShotHttpPoster(url, const {}, '{"a":1}', const Duration(seconds: 5)), 200);
      expect(lengths.last, 7);
      expect(chunked.last, isFalse);
      await server.close(force: true);
    });

    test('SendConfig new fields round trip', () {
      const c = SendConfig(
        url: 'u',
        syncThreshold: 5,
        maxSyncLatencyMs: 9000,
        wifiOnly: true,
        disableOnCellular: true,
        stillOnlyIfMoved: false,
        stillMoveMeters: 40,
        stillHeartbeatMs: 1234,
        keepAlive: false,
      );
      final r = SendConfig.fromMap(c.toMap());
      expect(r.syncThreshold, 5);
      expect(r.maxSyncLatencyMs, 9000);
      expect(r.wifiOnly && r.disableOnCellular, isTrue);
      expect(r.stillOnlyIfMoved, isFalse);
      expect(r.stillMoveMeters, 40);
      expect(r.stillHeartbeatMs, 1234);
      expect(r.keepAlive, isFalse);
    });
  });

  group('4b. while still: enqueue only if moved or heartbeat due', () {
    LocationPipeline pipe(List<String> bodies, {SendConfig? send}) => LocationPipeline(
      config: LocationConfig(
        motion: const MotionConfig(stopTimeoutMs: 20000, stationaryLockEnabled: false),
        send:
            send ??
            const SendConfig(url: 'https://x.test', intervalMs: 0, stillHeartbeatMs: 120000),
      ),
      poster: (u, h, b, t) async {
        bodies.add(b);
        return 200;
      },
    );

    test('still: skipped; moved > 25 m: uploaded; heartbeat due: uploaded', () async {
      final bodies = <String>[];
      final p = pipe(bodies);
      // 40 s of a still phone -> STILL (stopTimeout 20 s)
      for (var i = 0; i < 40; i++) {
        p.process(fixWith(i, imu: imuStill));
      }
      await tick();
      final before = bodies.length;
      expect(before, greaterThan(0));
      expect(p.stillSkipped, greaterThan(0));
      for (var i = 40; i < 70; i++) {
        p.process(fixWith(i, imu: imuStill));
      }
      await tick();
      expect(bodies.length, before, reason: 'no uploads while still and not moved');
      // heartbeat due (120 s after the last queued fix)
      for (var i = 70; i < 200; i += 10) {
        p.process(fixWith(i, imu: imuStill));
      }
      await tick();
      expect(bodies.length, greaterThan(before));
      final afterHeartbeat = bodies.length;
      // real move: IMU motion + displacement
      for (var k = 1; k <= 10; k++) {
        p.process(fixWith(200 + k, east: k * 8.0, imu: imuMoving, speed: 8));
      }
      await tick();
      expect(bodies.length, greaterThan(afterHeartbeat));
    });

    test('stillOnlyIfMoved=false uploads every fix as before', () async {
      final bodies = <String>[];
      final p = pipe(
        bodies,
        send: const SendConfig(url: 'https://x.test', intervalMs: 0, stillOnlyIfMoved: false),
      );
      for (var i = 0; i < 60; i++) {
        p.process(fixWith(i, imu: imuStill));
      }
      await tick();
      expect(p.stillSkipped, 0);
      expect(bodies.length, greaterThan(40));
    });
  });

  group('5. low power when still (runtime)', () {
    test(
      'STILL -> balanced + 30 s + 20 m + iOS hundredMeters, flush; motion -> high, flush',
      () async {
        const cfg = LocationConfig(
          motion: MotionConfig(stopTimeoutMs: 1000, balancedWhileStill: true),
        );
        expect(cfg.motion.stillIntervalMs, 30000);
        expect(cfg.motion.stillMinDistanceMeters, 20);
        expect(cfg.motion.stillIosAccuracy, 'hundredMeters');
        expect(const MotionConfig().balancedWhileStill, isTrue);
        final fake = SpyPlatform({'config': cfg.toMap()});
        final rt = BackgroundRuntime(platform: fake);
        await rt.start();
        for (var i = 0; i < 5; i++) {
          fake.controller.add({'type': 'location', 'fix': fixWith(i, imu: imuStill).toMap()});
        }
        await tick();
        expect(fake.priorities, contains(('balanced', 30000, 20.0, 'hundredMeters')));
        expect(fake.flushedLocations, greaterThanOrEqualTo(1));
        fake.controller.add({'type': 'location', 'fix': fixWith(6, imu: imuMoving).toMap()});
        await tick();
        expect(fake.priorities.last, ('high', 30000, 0.0, null));
        expect(fake.flushedLocations, greaterThanOrEqualTo(2));
        await rt.dispose();
      },
    );

    test(
      'anchored low power: a far blip stays low power; a corroborated wake raises accuracy',
      () async {
        const cfg = LocationConfig(
          // Anchor at 45 s, then lock after the 60 s stop timeout.
          motion: MotionConfig(stopTimeoutMs: 60000, balancedWhileStill: true),
        );
        final fake = SpyPlatform({'config': cfg.toMap()});
        final rt = BackgroundRuntime(platform: fake);
        await rt.start();
        for (var i = 0; i < 70; i++) {
          fake.controller.add({'type': 'location', 'fix': fixWith(i, imu: imuStill).toMap()});
        }
        await tick();
        expect(rt.pipeline!.engine.isAnchored, isTrue);
        expect(fake.priorities.last.$1, 'balanced');
        // One far fix is no longer enough to raise accuracy (leavingAnchor needs N
        // fixes and does not itself end low power). The still probe is the
        // high-accuracy window while still.
        fake.controller.add({
          'type': 'location',
          'fix': fixWith(70, east: 40, imu: imuStill).toMap(),
        });
        await tick();
        expect(fake.priorities.last.$1, 'balanced');
        expect(rt.pipeline!.engine.isAnchored, isTrue);
        // A corroborated IMU wake leaves still and returns to high accuracy.
        fake.controller.add({
          'type': 'location',
          'fix': fixWith(71, east: 40, imu: imuMoving).toMap(),
        });
        await tick();
        expect(rt.pipeline!.motion.state(), MotionState.moving);
        expect(fake.priorities.last.$1, 'high');
        await rt.dispose();
      },
    );

    test('motion change flushes the upload queue immediately', () async {
      final bodies = <String>[];
      final cfg = LocationConfig(
        motion: const MotionConfig(stopTimeoutMs: 5000),
        filter: const FilterConfig(warmUpMinDurationMs: 0, warmUpStableCount: 1),
        send: const SendConfig(url: 'https://x.test', intervalMs: 0, syncThreshold: 1000),
      );
      final fake = SpyPlatform({'config': cfg.toMap()});
      final rt = BackgroundRuntime(
        platform: fake,
        poster: (u, h, b, t) async {
          bodies.add(b);
          return 200;
        },
      );
      await rt.start();
      // Accepted fixes are queued (threshold 1000: not sent yet). Crossing still flushes.
      for (var i = 0; i < 3; i++) {
        fake.controller.add({'type': 'location', 'fix': fixWith(i, imu: imuStill).toMap()});
      }
      await tick();
      for (var i = 5; i < 8; i++) {
        fake.controller.add({'type': 'location', 'fix': fixWith(i, imu: imuStill).toMap()});
      }
      await tick(10);
      // Threshold 1000: nothing uploaded by enqueue itself; the STILL transition flushed it.
      expect(bodies, isNotEmpty);
      await rt.dispose();
    });

    test(
      'flushQueue command uploads and publishes queueFlushed; network type reaches uploader',
      () async {
        final bodies = <String>[];
        final cfg = LocationConfig(
          send: const SendConfig(
            url: 'https://x.test',
            intervalMs: 0,
            syncThreshold: 1000,
            wifiOnly: true,
          ),
        );
        final fake = SpyPlatform({'config': cfg.toMap()}, net: 'cellular');
        final rt = BackgroundRuntime(
          platform: fake,
          poster: (u, h, b, t) async {
            bodies.add(b);
            return 200;
          },
        );
        await rt.start();
        for (var i = 0; i < 10; i++) {
          fake.controller.add({'type': 'location', 'fix': fixAt(i * 2).toMap()});
        }
        await tick();
        fake.controller.add({'type': 'command', 'command': 'flushQueue'});
        await tick(10);
        expect(bodies, isEmpty, reason: 'cellular + wifiOnly');
        expect(fake.published.last['type'], 'queueFlushed');
        expect(fake.published.last['queueSize'], greaterThan(0));
        expect(fake.taskLog, containsAllInOrder(['begin', 'end7'])); // iOS background-task guard
        fake.net = 'wifi';
        await rt.dispose();
      },
    );
  });

  group('10. reduced accuracy (iOS approximate location)', () {
    test('reducedAccuracy fixes are coarse whatever their hAcc', () {
      final e = LocationFilterEngine();
      final r = e.process(fixAt(0, accuracy: 3000).copyWith(reducedAccuracy: true));
      expect(r.decision, FilterDecision.accepted);
      expect(r.output!.quality, FixQuality.coarse);
      final r2 = e.process(fixAt(10, accuracy: 3000).copyWith(reducedAccuracy: true));
      expect(r2.output!.quality, FixQuality.coarse);
      // the same hAcc without the flag is rejected / held
      final strict = LocationFilterEngine().process(fixAt(0, accuracy: 3000));
      expect(strict.output, isNull);
    });

    test('LocationFix round trip keeps reducedAccuracy and altitudeMsl', () {
      final f = fixAt(0)
          .copyWith(reducedAccuracy: true, altitudeMsl: 52.5, altitudeMslAccuracy: 3.0);
      final r = LocationFix.fromMap(f.toMap());
      expect(r.reducedAccuracy, isTrue);
      expect(r.altitudeMsl, 52.5);
      expect(r.altitudeMslAccuracy, 3.0);
      final payload = LocationPayloadBuilder.build(r);
      expect(payload['altitudeMsl'], 52.5);
      expect(payload['reducedAccuracy'], true);
    });

    test('IosConfig: background activity session default + round trip', () {
      expect(const IosConfig().useBackgroundActivitySession, isTrue);
      final r = IosConfig.fromMap(const IosConfig(useBackgroundActivitySession: false).toMap());
      expect(r.useBackgroundActivitySession, isFalse);
    });
  });

  group('2b. health warnings', () {
    test('restartBlocked / exact alarms / reduced accuracy / still-mode silence', () {
      final h = HealthStatus.fromMap({
        'isRunning': true,
        'locationEnabled': true,
        'permission': 'always',
        'backgroundIsolateRunning': true,
        'ignoringBatteryOptimizations': false,
        'canScheduleExactAlarms': false,
        'restartBlocked': 'ACCESS_BACKGROUND_LOCATION not granted',
        'reducedAccuracy': true,
        'lastFixAt': DateTime.now().subtract(const Duration(minutes: 10)).millisecondsSinceEpoch,
        'balancedPriority': true,
      });
      expect(h.restartBlocked, contains('ACCESS_BACKGROUND_LOCATION'));
      expect(h.canScheduleExactAlarms, isFalse);
      expect(h.warnings.any((w) => w.contains('Automatic restart blocked')), isTrue);
      expect(h.warnings.any((w) => w.contains('Exact alarms')), isTrue);
      expect(h.warnings.any((w) => w.contains('approximate')), isTrue);
      // balanced/still mode: a 10 minute silence is expected, not a warning
      expect(h.warnings.any((w) => w.contains('No fix for')), isFalse);
      final moving = HealthStatus.fromMap({
        'isRunning': true,
        'locationEnabled': true,
        'permission': 'always',
        'backgroundIsolateRunning': true,
        'lastFixAt': DateTime.now().subtract(const Duration(minutes: 10)).millisecondsSinceEpoch,
      });
      expect(moving.warnings.any((w) => w.contains('No fix for')), isTrue);
    });
  });
}

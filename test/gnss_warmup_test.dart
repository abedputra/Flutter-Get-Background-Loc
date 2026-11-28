import 'package:flutter/services.dart';
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_get_background_loc/methods');
  const events = EventChannel('flutter_get_background_loc/events');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  Object? warmUpAnswer;
  Duration warmUpDelay = Duration.zero;

  setUpAll(() {
    messenger.setMockStreamHandler(events, MockStreamHandler.inline(onListen: (args, s) {}));
  });

  setUp(() {
    calls.clear();
    warmUpDelay = Duration.zero;
    warmUpAnswer = {
      'success': true,
      'timeToFirstFixMs': 4200,
      'elapsedMs': 5100,
      'accuracyMeters': 6.5,
      'satellitesVisible': 18,
      'satellitesUsed': 11,
      'networkAvailable': true,
      'fixesReceived': 3,
      'trackingWasRunning': false,
      'provider': 'gps',
      'completedAt': 1700000000000,
      'assistance': {
        'attempted': true,
        'accepted': ['force_psds_injection'],
        'rejected': ['force_xtra_injection'],
      },
    };
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'warmUpGnss':
          if (warmUpDelay > Duration.zero) await Future<void>.delayed(warmUpDelay);
          if (warmUpAnswer is PlatformException) throw warmUpAnswer! as PlatformException;
          return warmUpAnswer;
        case 'startService':
        case 'isRunning':
          return true;
        case 'getConfig':
          return null;
      }
      return null;
    });
  });

  group('GnssWarmUpResult', () {
    test('parses a successful native answer', () {
      final r = GnssWarmUpResult.fromMap(warmUpAnswer! as Map);
      expect(r.success, isTrue);
      expect(r.reason, isNull);
      expect(r.timeToFirstFix, const Duration(milliseconds: 4200));
      expect(r.elapsed, const Duration(milliseconds: 5100));
      expect(r.accuracyMeters, 6.5);
      expect(r.satellitesVisible, 18);
      expect(r.satellitesUsed, 11);
      expect(r.networkAvailable, isTrue);
      expect(r.assistance.attempted, isTrue);
      expect(r.assistance.accepted, ['force_psds_injection']);
      expect(r.assistance.rejected, ['force_xtra_injection']);
      expect(r.completedAt, DateTime.fromMillisecondsSinceEpoch(1700000000000));
    });

    test('maps failure reasons and unknown values', () {
      expect(GnssWarmUpFailure.parse('permissionDenied'), GnssWarmUpFailure.permissionDenied);
      expect(GnssWarmUpFailure.parse('somethingNew'), GnssWarmUpFailure.unknown);
      expect(GnssWarmUpFailure.parse(null), isNull);
      final r = GnssWarmUpResult.fromMap({
        'success': false,
        'reason': 'timeout',
        'message': 'No fix',
      });
      expect(r.success, isFalse);
      expect(r.reason, GnssWarmUpFailure.timeout);
      expect(r.timeToFirstFix, isNull);
      expect(r.assistance.attempted, isFalse);
    });

    test('toMap round-trips', () {
      final r = GnssWarmUpResult.fromMap(warmUpAnswer! as Map);
      final again = GnssWarmUpResult.fromMap(r.toMap());
      expect(again.toMap(), r.toMap());
    });
  });

  group('GnssWarmUpConfig', () {
    test('is off by default and round-trips through LocationConfig', () {
      expect(const LocationConfig().warmUp.autoWarmUpBeforeStart, isFalse);
      const cfg = LocationConfig(
        warmUp: GnssWarmUpConfig(
          autoWarmUpBeforeStart: true,
          timeout: Duration(seconds: 90),
          targetAccuracyM: 10,
          requireNetwork: true,
          refreshAssistance: false,
        ),
      );
      final back = LocationConfig.fromMap(cfg.toMap());
      expect(back.warmUp.autoWarmUpBeforeStart, isTrue);
      expect(back.warmUp.timeout, const Duration(seconds: 90));
      expect(back.warmUp.targetAccuracyM, 10);
      expect(back.warmUp.requireNetwork, isTrue);
      expect(back.warmUp.refreshAssistance, isFalse);
    });

    test('survives copyWith and presets', () {
      const cfg = LocationConfig(warmUp: GnssWarmUpConfig(autoWarmUpBeforeStart: true));
      expect(cfg.copyWith(intervalMs: 5000).warmUp.autoWarmUpBeforeStart, isTrue);
      expect(cfg.withPreset(TrackingPreset.powerSaver).warmUp.autoWarmUpBeforeStart, isTrue);
    });

    test('an old config map without warmUp keeps the defaults', () {
      final m = const LocationConfig().toMap()..remove('warmUp');
      expect(LocationConfig.fromMap(m).warmUp.autoWarmUpBeforeStart, isFalse);
    });
  });

  group('FlutterGetBackgroundLoc.warmUpGnss', () {
    test('sends the arguments and returns the parsed result', () async {
      final r = await FlutterGetBackgroundLoc().warmUpGnss(
        timeout: const Duration(seconds: 30),
        targetAccuracyM: 12,
        requireNetwork: true,
        refreshAssistance: false,
      );
      expect(r.success, isTrue);
      final args = calls.singleWhere((c) => c.method == 'warmUpGnss').arguments as Map;
      expect(args['timeoutMs'], 30000);
      expect(args['targetAccuracyM'], 12);
      expect(args['requireNetwork'], true);
      expect(args['refreshAssistance'], false);
    });

    test('uses the built-in defaults', () async {
      await FlutterGetBackgroundLoc().warmUpGnss();
      final args = calls.singleWhere((c) => c.method == 'warmUpGnss').arguments as Map;
      expect(args['timeoutMs'], 60000);
      expect(args['targetAccuracyM'], 25);
      expect(args['requireNetwork'], false);
      expect(args['refreshAssistance'], true);
    });

    test('clamps absurd arguments', () async {
      await FlutterGetBackgroundLoc().warmUpGnss(
        timeout: const Duration(hours: 2),
        targetAccuracyM: -3,
      );
      final args = calls.singleWhere((c) => c.method == 'warmUpGnss').arguments as Map;
      expect(args['timeoutMs'], 600000);
      expect(args['targetAccuracyM'], 25);
    });

    test('reports a native permission error as a result, never as an exception', () async {
      warmUpAnswer = {'success': false, 'reason': 'permissionDenied', 'message': 'no permission'};
      final r = await FlutterGetBackgroundLoc().warmUpGnss();
      expect(r.success, isFalse);
      expect(r.reason, GnssWarmUpFailure.permissionDenied);
    });

    test('turns a PlatformException into an error result', () async {
      warmUpAnswer = PlatformException(code: 'native_error', message: 'boom');
      final r = await FlutterGetBackgroundLoc().warmUpGnss();
      expect(r.success, isFalse);
      expect(r.reason, GnssWarmUpFailure.error);
      expect(r.message, contains('boom'));
    });

    test('a missing native implementation is reported as unsupported', () async {
      messenger.setMockMethodCallHandler(channel, null);
      final r = await FlutterGetBackgroundLoc().warmUpGnss();
      expect(r.success, isFalse);
      expect(r.reason, GnssWarmUpFailure.unsupported);
    });

    test('rejects a second concurrent warm-up', () async {
      warmUpDelay = const Duration(milliseconds: 50);
      final plugin = FlutterGetBackgroundLoc();
      final first = plugin.warmUpGnss();
      final second = await plugin.warmUpGnss();
      expect(second.reason, GnssWarmUpFailure.alreadyRunning);
      expect((await first).success, isTrue);
      expect(calls.where((c) => c.method == 'warmUpGnss'), hasLength(1));
    });
  });

  group('startService auto warm-up', () {
    test('does nothing by default', () async {
      await FlutterGetBackgroundLoc().startService(config: const LocationConfig());
      expect(calls.map((c) => c.method), isNot(contains('warmUpGnss')));
      expect(calls.map((c) => c.method), contains('startService'));
    });

    test('runs before the service when enabled and publishes a status event', () async {
      final plugin = FlutterGetBackgroundLoc();
      final statuses = <Map<dynamic, dynamic>>[];
      final sub = plugin.statusStream.listen(statuses.add);
      await Future<void>.delayed(Duration.zero);
      await plugin.startService(
        config: const LocationConfig(warmUp: GnssWarmUpConfig(autoWarmUpBeforeStart: true)),
      );
      final order = calls
          .map((c) => c.method)
          .where((m) => m == 'warmUpGnss' || m == 'startService')
          .toList();
      expect(order, ['warmUpGnss', 'startService']);
      await Future<void>.delayed(Duration.zero);
      expect(statuses.where((s) => s['status'] == 'gnssWarmUp'), hasLength(1));
      await sub.cancel();
    });

    test('still starts the service when the warm-up fails', () async {
      warmUpAnswer = {'success': false, 'reason': 'timeout'};
      final ok = await FlutterGetBackgroundLoc().startService(
        config: const LocationConfig(warmUp: GnssWarmUpConfig(autoWarmUpBeforeStart: true)),
      );
      expect(ok, isTrue);
      expect(calls.map((c) => c.method), contains('startService'));
    });
  });

  group('HealthStatus GNSS data age', () {
    test('is null / stale without a GNSS fix', () {
      final h = HealthStatus.fromMap({'isRunning': true});
      expect(h.lastGnssFixAt, isNull);
      expect(h.gnssDataAge, isNull);
      expect(h.isGnssDataStale(), isTrue);
    });

    test('reports the age and the staleness threshold', () {
      final ms = DateTime.now().subtract(const Duration(hours: 5)).millisecondsSinceEpoch;
      final old = HealthStatus.fromMap({'lastGnssFixAt': ms});
      expect(old.gnssDataAge!.inHours, 5);
      expect(old.isGnssDataStale(), isTrue);
      expect(old.isGnssDataStale(const Duration(hours: 6)), isFalse);
      final fresh = HealthStatus.fromMap({
        'lastGnssFixAt': DateTime.now()
            .subtract(const Duration(minutes: 10))
            .millisecondsSinceEpoch,
      });
      expect(fresh.isGnssDataStale(), isFalse);
    });

    test('does not add new default warnings', () {
      final h = HealthStatus.fromMap({
        'isRunning': false,
        'locationEnabled': true,
        'permission': 'always',
        'lastGnssFixAt': DateTime.now().subtract(const Duration(days: 3)).millisecondsSinceEpoch,
      });
      expect(h.warnings.where((w) => w.toLowerCase().contains('gnss')), isEmpty);
    });
  });
}

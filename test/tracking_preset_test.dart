import 'dart:async';

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'indoor_models_test.dart' show SpyPlatform;
import 'test_utils.dart';

/// Platform for the public API: records start / update / applyPreset calls.
class ApiPlatform extends FlutterGetBackgroundLocPlatform with MockPlatformInterfaceMixin {
  ApiPlatform({this.running = true, this.stored});
  bool running;
  final Map<String, dynamic>? stored;
  final calls = <String>[];
  Map<String, dynamic>? lastConfig;
  final controller = StreamController<Map<dynamic, dynamic>>.broadcast();

  @override
  Stream<Map<dynamic, dynamic>> get events => controller.stream;
  @override
  Future<bool> startService(Map<String, dynamic> config) async {
    calls.add('startService');
    lastConfig = config;
    return true;
  }

  @override
  Future<bool> updateConfig(Map<String, dynamic> config) async {
    calls.add('updateConfig');
    lastConfig = config;
    return true;
  }

  @override
  Future<bool> applyPreset(Map<String, dynamic> config) async {
    calls.add('applyPreset');
    lastConfig = config;
    return true;
  }

  @override
  Future<Map<dynamic, dynamic>?> getConfig() async => stored;
  @override
  Future<bool> isRunning() async => running;
  @override
  Future<Map<dynamic, dynamic>> healthCheck() async => {
    'isRunning': running,
    'preset': 'powerSaver',
    'priority': 'balanced',
  };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Default platform whose applyPreset is NOT overridden (iOS-like): must fall back to updateConfig.
class NoLivePlatform extends FlutterGetBackgroundLocPlatform with MockPlatformInterfaceMixin {
  final calls = <String>[];
  @override
  Stream<Map<dynamic, dynamic>> get events => const Stream.empty();
  @override
  Future<bool> updateConfig(Map<String, dynamic> config) async {
    calls.add('updateConfig');
    return true;
  }

  @override
  Future<bool> isRunning() async => true;
  @override
  Future<Map<dynamic, dynamic>?> getConfig() async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

int ms(num s) => fixAt(s).timestamp.millisecondsSinceEpoch;

void main() {
  group('tracking presets: profiles (0.10.0)', () {
    test('default config is balanced and equals the balanced preset values', () {
      const d = LocationConfig();
      expect(d.preset, TrackingPreset.balanced);
      final b = LocationConfig.forPreset(TrackingPreset.balanced);
      expect(b.toMap()..remove('preset'), d.toMap()..remove('preset'));
    });

    test('powerSaver: balanced priority, sparse, no GNSS measurements, relaxed gates', () {
      final c = LocationConfig.forPreset(TrackingPreset.powerSaver);
      expect(c.preset, TrackingPreset.powerSaver);
      expect(c.priority, LocationPriority.balanced);
      expect(c.intervalMs, 30000);
      expect(c.distanceFilter, 25);
      expect(c.enableFullTracking, isFalse);
      expect(c.enableGnssMeasurements, isFalse);
      expect(c.accuracyThresholdMeters, 50);
      expect(c.indoor.coarseMaxAccuracyMeters, 100);
      expect(c.motion.balancedWhileStill, isTrue);
      expect(c.motion.stillIntervalMs, 60000);
    });

    test('highAccuracy: high 1 s, everything on, never drops to low power', () {
      final c = LocationConfig.forPreset(TrackingPreset.highAccuracy);
      expect(c.priority, LocationPriority.high);
      expect(c.intervalMs, 1000);
      expect(c.enableFullTracking, isTrue);
      expect(c.enableGnssMeasurements, isTrue);
      expect(c.enableGnssStatus, isTrue);
      expect(c.motion.balancedWhileStill, isFalse);
      expect(c.motion.balancedWhenAnchored, isFalse);
      expect(c.motion.fullTrackingWhileStill, isTrue);
      expect(c.power.locationBatching, isFalse);
    });

    test('explicit overrides win over the preset', () {
      final c = LocationConfig.forPreset(
        TrackingPreset.powerSaver,
        intervalMs: 10000,
        enableGnssMeasurements: true,
        accuracyThresholdMeters: 30,
      );
      expect(c.preset, TrackingPreset.powerSaver);
      expect(c.intervalMs, 10000);
      expect(c.enableGnssMeasurements, isTrue);
      expect(c.accuracyThresholdMeters, 30);
      expect(c.distanceFilter, 25); // untouched preset value
    });

    test('custom applies no preset values, only the overrides', () {
      final c = LocationConfig.forPreset(TrackingPreset.custom, intervalMs: 7000);
      expect(c.preset, TrackingPreset.custom);
      expect(c.intervalMs, 7000);
      expect(c.priority, LocationPriority.high);
      expect(c.distanceFilter, 0);
      // From an existing config, nothing else changes.
      final base = LocationConfig.forPreset(TrackingPreset.powerSaver);
      final custom = base.withPreset(TrackingPreset.custom, distanceFilter: 5);
      expect(custom.preset, TrackingPreset.custom);
      expect(custom.priority, LocationPriority.balanced);
      expect(custom.intervalMs, 30000);
      expect(custom.distanceFilter, 5);
    });

    test('a preset keeps non-tuning settings (send, notification)', () {
      final base = LocationConfig(
        send: const SendConfig(url: 'https://example.test/loc'),
        notification: const NotificationConfig(title: 'Trip'),
      );
      final c = base.withPreset(TrackingPreset.highAccuracy);
      expect(c.send?.url, 'https://example.test/loc');
      expect(c.notification.title, 'Trip');
    });

    test('toMap / fromMap round trip keeps preset, priority and GNSS measurements', () {
      for (final p in TrackingPreset.values) {
        final c = LocationConfig.forPreset(p, intervalMs: 4321);
        final r = LocationConfig.fromMap(c.toMap());
        expect(r.preset, p);
        expect(r.priority, c.priority);
        expect(r.enableGnssMeasurements, c.enableGnssMeasurements);
        expect(r.intervalMs, 4321);
        expect(r.indoor.coarseMaxAccuracyMeters, c.indoor.coarseMaxAccuracyMeters);
      }
      expect(
        LocationConfig.fromMap({'preset': 'nonsense', 'priority': 'x'}).preset,
        TrackingPreset.balanced,
      );
      expect(LocationConfig.fromMap({}).priority, LocationPriority.high);
    });

    test(
      'power saver is strictly sparser than balanced, which is no denser than high accuracy',
      () {
        final ps = LocationConfig.forPreset(TrackingPreset.powerSaver);
        final ba = LocationConfig.forPreset(TrackingPreset.balanced);
        final ha = LocationConfig.forPreset(TrackingPreset.highAccuracy);
        expect(ps.intervalMs, greaterThan(ba.intervalMs));
        expect(ba.intervalMs, ha.intervalMs);
        expect(ps.accuracyThresholdMeters, greaterThan(ba.accuracyThresholdMeters));
      },
    );

    test('labels', () {
      expect(TrackingPreset.powerSaver.label, 'Power saver');
      expect(TrackingPreset.balanced.label, 'Balanced');
      expect(TrackingPreset.highAccuracy.label, 'High accuracy');
      expect(TrackingPreset.parse('highAccuracy'), TrackingPreset.highAccuracy);
    });
  });

  group('tracking presets: reporting', () {
    test(
      'every processed fix carries the preset; the payload has it; payload.quality=false drops it',
      () {
        final p = LocationPipeline();
        p.configure(LocationConfig.forPreset(TrackingPreset.powerSaver));
        FilterResult? r;
        for (var i = 0; i < 12; i++) {
          r = p.process(fixAt(i, accuracy: 5));
        }
        expect(r!.output!.preset, 'powerSaver');
        final payload = p.buildPayload(r.output!);
        expect(payload['preset'], 'powerSaver');
        expect(LocationFix.fromMap(payload).preset, 'powerSaver');
        p.configure(
          LocationConfig(
            preset: TrackingPreset.highAccuracy,
            send: const SendConfig(url: 'https://x.test', payload: PayloadConfig(quality: false)),
          ),
        );
        final q = p.process(fixAt(13, accuracy: 5));
        expect(p.buildPayload(q.output ?? q.emitted ?? p.lastRaw!).containsKey('preset'), isFalse);
      },
    );

    test('heartbeat reports the preset', () {
      final p = LocationPipeline();
      p.configure(LocationConfig.forPreset(TrackingPreset.highAccuracy));
      expect(p.buildHeartbeat()['preset'], 'highAccuracy');
    });

    test('HealthStatus parses preset / priority (balanced / high when absent)', () {
      final h = HealthStatus.fromMap({
        'preset': 'powerSaver',
        'priority': 'balanced',
        'enableGnssMeasurements': false,
      });
      expect(h.preset, TrackingPreset.powerSaver);
      expect(h.priority, LocationPriority.balanced);
      expect(h.gnssMeasurementsEnabled, isFalse);
      final d = HealthStatus.fromMap({});
      expect(d.preset, TrackingPreset.balanced);
      expect(d.priority, LocationPriority.high);
    });

    test('no "no fix" warning for the sparse balanced base priority', () {
      final h = HealthStatus.fromMap({'isRunning': true, 'priority': 'balanced', 'lastFixAt': 1});
      expect(h.warnings, isNot(contains(const HealthWarningTexts().noFix)));
      final control = HealthStatus.fromMap({'isRunning': true, 'priority': 'high', 'lastFixAt': 1});
      expect(control.warnings, contains(const HealthWarningTexts().noFix));
    });
  });

  group('tracking presets: runtime switch', () {
    tearDown(() => FlutterGetBackgroundLocPlatform.instance = SpyPlatform({}));

    test('setPreset re-applies in place (applyPreset), keeps the rest of the config', () async {
      final stored = const LocationConfig(notification: NotificationConfig(title: 'Keep me'))
          .toMap();
      final fake = ApiPlatform(stored: stored);
      FlutterGetBackgroundLocPlatform.instance = fake;
      final api = FlutterGetBackgroundLoc();
      expect(await api.setPreset(TrackingPreset.powerSaver), isTrue);
      expect(fake.calls, ['applyPreset']);
      expect(fake.lastConfig!['preset'], 'powerSaver');
      expect(fake.lastConfig!['priority'], 'balanced');
      expect(fake.lastConfig!['intervalMs'], 30000);
      expect((fake.lastConfig!['notification'] as Map)['title'], 'Keep me');
      expect(api.preset, TrackingPreset.powerSaver);
      await api.setPreset(TrackingPreset.highAccuracy, intervalMs: 2000);
      expect(fake.lastConfig!['preset'], 'highAccuracy');
      expect(fake.lastConfig!['intervalMs'], 2000);
      expect(fake.lastConfig!['priority'], 'high');
      expect(fake.calls, [
        'applyPreset',
        'applyPreset',
      ]); // never startService / updateConfig (restart)
    });

    test('setPreset before the service runs only prepares the config', () async {
      final fake = ApiPlatform(running: false);
      FlutterGetBackgroundLocPlatform.instance = fake;
      final api = FlutterGetBackgroundLoc();
      expect(await api.setPreset(TrackingPreset.powerSaver), isFalse);
      expect(fake.calls, isEmpty);
      await api.startService(config: api.config!);
      expect(fake.lastConfig!['preset'], 'powerSaver');
    });

    test('platforms without an in-place path fall back to updateConfig', () async {
      final fake = NoLivePlatform();
      FlutterGetBackgroundLocPlatform.instance = fake;
      expect(await FlutterGetBackgroundLoc().setPreset(TrackingPreset.balanced), isTrue);
      expect(fake.calls, ['updateConfig']);
    });

    test('healthCheck exposes the native preset', () async {
      FlutterGetBackgroundLocPlatform.instance = ApiPlatform();
      final h = await FlutterGetBackgroundLoc().healthCheck();
      expect(h.preset, TrackingPreset.powerSaver);
    });

    test('background runtime: a config event with another preset re-evaluates low power', () async {
      // Still, balanced preset: low power. Switching to high accuracy (never low power) goes back to high.
      final cfg = LocationConfig.forPreset(TrackingPreset.balanced);
      final fake = SpyPlatform({'config': cfg.toMap()});
      final rt = BackgroundRuntime(platform: fake);
      await rt.start();
      fake.controller.add({
        'type': 'motion',
        'activity': 'still',
        'transition': 'enter',
        'timestamp': ms(0),
      });
      // Anchored low power starts 90 s after the anchor (anchoredLowPowerDelayMs).
      for (var i = 1; i < 140; i++) {
        fake.controller.add({
          'type': 'location',
          'fix': fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20).toMap(),
        });
      }
      await Future<void>.delayed(Duration.zero);
      expect(fake.priorities, contains('balanced/30000'));
      fake.controller.add({
        'type': 'config',
        'config': LocationConfig.forPreset(TrackingPreset.highAccuracy).toMap(),
      });
      await Future<void>.delayed(Duration.zero);
      expect(fake.priorities.last, startsWith('high'));
      expect(rt.pipeline!.config.preset, TrackingPreset.highAccuracy);
      await rt.dispose();
    });
  });
}

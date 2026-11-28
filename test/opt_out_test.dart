import 'dart:async';

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'test_utils.dart';

class _Platform extends FlutterGetBackgroundLocPlatform with MockPlatformInterfaceMixin {
  _Platform(this.ready);
  final Map<String, dynamic> ready;
  final controller = StreamController<Map<dynamic, dynamic>>.broadcast();
  final published = <Map<String, dynamic>>[];
  @override
  Stream<Map<dynamic, dynamic>> get events => controller.stream;
  @override
  Future<Map<dynamic, dynamic>> backgroundReady() async => ready;
  @override
  Future<void> publish(Map<String, dynamic> event) async => published.add(event);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Every feature has a flag; a disabled feature must neither run nor emit.
void main() {
  group('defaults: everything on, round trips', () {
    test('LocationConfig switches', () {
      const d = LocationConfig();
      expect([
        d.enableImu,
        d.enableGnssStatus,
        d.readWifiState,
        d.readBattery,
      ], everyElement(isTrue));
      const off = LocationConfig(
        enableGnssStatus: false,
        readWifiState: false,
        readBattery: false,
        enableImu: false,
      );
      final r = LocationConfig.fromMap(off.toMap());
      expect([
        r.enableImu,
        r.enableGnssStatus,
        r.readWifiState,
        r.readBattery,
      ], everyElement(isFalse));
    });

    test('PayloadConfig round trip, all groups on by default', () {
      expect(const PayloadConfig().toMap().values, everyElement(isTrue));
      const p = PayloadConfig(gnss: false, mock: false, indoor: false);
      final r = PayloadConfig.fromMap(p.toMap());
      expect([r.gnss, r.mock, r.indoor, r.speed], [false, false, false, true]);
      final cfg = LocationConfig(
        send: SendConfig(url: 'https://x.test', payload: p),
      );
      expect(LocationConfig.fromMap(cfg.toMap()).send!.payload.gnss, isFalse);
    });
  });

  group('payload groups', () {
    final fix = LocationFix(
      latitude: 1,
      longitude: 2,
      timestamp: t0,
      accuracy: 4,
      speed: 3,
      speedAccuracy: 0.5,
      bearing: 90,
      altitude: 10,
      usedInFix: 12,
      satellites: 30,
      cn0: 30,
      imuRms: .1,
      imuSamples: 9,
      batteryLevel: 50,
      wifiOn: true,
      indoorScore: .6,
      indoorLikely: true,
      motionState: 'moving',
      pressureHpa: 1000,
      quality: FixQuality.good,
    );

    test('default payload has every group', () {
      final p = LocationPayloadBuilder.build(fix);
      for (final k in [
        'speed',
        'speedKmh',
        'bearing',
        'altitude',
        'usedInFix',
        'imuRms',
        'batteryLevel',
        'wifiOn',
        'indoorScore',
        'motionState',
        'pressureHpa',
        'quality',
        'isMock',
        'mockScore',
      ]) {
        expect(p.containsKey(k), isTrue, reason: k);
      }
    });

    test('a disabled group is absent, lat/lng/accuracy/timestamps always stay', () {
      final p = LocationPayloadBuilder.build(
        fix,
        fields: const PayloadConfig(
          speed: false,
          bearing: false,
          altitude: false,
          gnss: false,
          imu: false,
          mock: false,
          indoor: false,
          motion: false,
          barometer: false,
          device: false,
          quality: false,
        ),
        extraFields: const {'driverId': 'D-1'},
      );
      expect(p.keys.toSet(), {
        'latitude',
        'longitude',
        'accuracy',
        'timestamp',
        'timestampMs',
        'driverId',
      });
    });
  });

  group('disabled features emit nothing', () {
    test('indoor.enabled=false: no score, no reasons, never indoorLikely', () {
      final s = IndoorScorer(const IndoorConfig(enabled: false));
      final f = s.assess(
        LocationFix(
          latitude: 0,
          longitude: 0,
          timestamp: t0,
          accuracy: 80,
          usedInFix: 1,
          cn0: 10,
          satellites: 40,
        ),
        imuStill: true,
      );
      expect(f.indoorLikely, isFalse);
      expect(f.indoorScore, 0);
      expect(f.indoorReasons, isEmpty);
    });

    test('mock.enabled=false: heuristics add nothing even for an IMU/GNSS mismatch', () {
      final h = MockHeuristics(const MockConfig(enabled: false));
      h.evaluate(fixAt(0, accuracy: 3, imuRms: 0.02, imuSamples: 20));
      final f = h.evaluate(fixAt(1, east: 5000, accuracy: 3, imuRms: 0.02, imuSamples: 20));
      expect(f.mockReasons, isEmpty);
      expect(f.mockScore, 0);
      expect(f.mockSuspected, isFalse);
    });

    test('barometer.enabled=false: fix returned untouched', () {
      final t = BarometerTracker(const BarometerConfig(enabled: false));
      final f = fixAt(0).copyWith();
      expect(identical(t.enrich(f), f), isTrue);
    });

    test('heartbeat.enabled=false publishes no heartbeat (control: enabled does)', () async {
      Future<List<Map<String, dynamic>>> run(bool enabled) async {
        final cfg = LocationConfig(heartbeat: HeartbeatConfig(enabled: enabled, intervalMs: 1000));
        final fake = _Platform({'config': cfg.toMap()});
        final rt = BackgroundRuntime(platform: fake);
        await rt.start();
        await Future<void>.delayed(const Duration(milliseconds: 1300));
        await rt.dispose();
        return fake.published;
      }

      expect((await run(false)).where((e) => e['type'] == 'heartbeat'), isEmpty);
      expect((await run(true)).where((e) => e['type'] == 'heartbeat'), isNotEmpty);
    });

    test('no send config => no uploader, buildPayload still works', () {
      final p = LocationPipeline(config: const LocationConfig());
      expect(p.uploader, isNull);
      expect(p.buildPayload(fixAt(0)), isNotEmpty);
    });
  });
}

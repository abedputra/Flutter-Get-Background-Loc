import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('LocationFix fromMap/toMap roundtrip', () {
    final map = {
      'latitude': 48.8584,
      'longitude': 2.2945,
      'timestamp': 1795000000000,
      'accuracy': 4.5,
      'speed': 10,
      'bearing': 90.0,
      'isMock': true,
      'mockReasons': ['isMock'],
      'satellites': 30,
      'usedInFix': 18,
      'cn0': 32.1,
      'hdop': 0.9,
      'batteryLevel': 77,
      'mockScore': 0.6,
      'imuRms': 0.02,
      'imuSamples': 40,
      'isCharging': false,
      'provider': 'fused',
    };
    final fix = LocationFix.fromMap(map);
    expect(fix.speed, 10.0);
    expect(fix.speedKmh, closeTo(36, 1e-9));
    expect(fix.isMock, isTrue);
    expect(fix.mockSuspected, isTrue);
    expect(fix.usedInFix, 18);
    expect(fix.mockScore, 0.6);
    expect(fix.imuSamples, 40);
    final back = LocationFix.fromMap(fix.toMap());
    expect(back.toMap(), fix.toMap());
  });

  test('toJson uses ISO timestamp, speedKmh and drops nulls', () {
    final fix = LocationFix(
      latitude: 1,
      longitude: 2,
      timestamp: DateTime.utc(2026, 1, 1),
      speed: 5,
    );
    final json = fix.toJson();
    expect(json['timestamp'], '2026-01-01T00:00:00.000Z');
    expect(json['timestampMs'], DateTime.utc(2026, 1, 1).millisecondsSinceEpoch);
    expect(json['speedKmh'], 18.0);
    expect(json.containsKey('hdop'), isFalse);
  });

  test('payload builder merges extra fields', () {
    final fix = LocationFix(latitude: 1, longitude: 2, timestamp: DateTime.utc(2026));
    final p = LocationPayloadBuilder.build(fix, extraFields: {'driverId': 'D-01'});
    expect(p['driverId'], 'D-01');
    expect(p['mockReasons'], isEmpty);
    expect(p['latitude'], 1);
  });

  test('LocationConfig serializes and restores', () {
    const cfg = LocationConfig(
      intervalMs: 2000,
      accuracyThresholdMeters: 10,
      providerMode: ProviderMode.gps,
      filter: FilterConfig(maxHdop: 3),
      notification: NotificationConfig(title: 'T'),
      send: SendConfig(
        url: 'https://x.test/loc',
        headers: {'Authorization': 'Bearer t'},
        extraFields: {'id': 1},
        mode: SendMode.none,
      ),
      mock: MockConfig(minDisplacementMeters: 12),
      ios: IosConfig(geofenceRadiusMeters: 300),
    );
    final back = LocationConfig.fromMap(cfg.toMap());
    expect(back.intervalMs, 2000);
    expect(back.providerMode, ProviderMode.gps);
    expect(back.filter.maxHdop, 3);
    expect(back.notification.title, 'T');
    expect(back.send!.url, 'https://x.test/loc');
    expect(back.send!.headers['Authorization'], 'Bearer t');
    expect(back.send!.mode, SendMode.none);
    expect(back.mock.minDisplacementMeters, 12);
    expect(back.ios.geofenceRadiusMeters, 300);
    expect(SendMode.parse('native'), SendMode.dart); // legacy value
    expect(back.toMap(), cfg.toMap());
  });

  test('HealthStatus warnings', () {
    final h = HealthStatus.fromMap({
      'isRunning': true,
      'locationEnabled': true,
      'permission': 'whileInUse',
      'ignoringBatteryOptimizations': false,
      'notificationPermission': true,
      'backgroundIsolateRunning': true,
    });
    expect(h.permission, LocationPermissionStatus.whileInUse);
    expect(h.warnings.length, 2);
  });
}

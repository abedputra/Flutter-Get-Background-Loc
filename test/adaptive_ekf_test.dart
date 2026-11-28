import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_get_background_loc/src/filter/matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

void main() {
  group('AdaptiveKinematicEkf', () {
    test('first measurement initializes state [px,py,vx,vy]', () {
      final ekf = AdaptiveKinematicEkf();
      final s = ekf.process(
        latitude: baseLat,
        longitude: baseLng,
        accuracy: 5,
        timestampMs: 0,
        speed: 10,
        bearing: 90,
      );
      expect(s.reinitialized, isTrue);
      expect(s.accuracy, closeTo(5, 0.01));
      expect(ekf.state[2], closeTo(10, 1e-9)); // vx (east)
      expect(ekf.state[3], closeTo(0, 1e-9)); // vy (north)
    });

    test('smooths stationary noise (error < 50 % of raw)', () {
      final ekf = AdaptiveKinematicEkf();
      final noise = Noise(42);
      var rawErr = 0.0, filtErr = 0.0;
      for (var i = 0; i < 120; i++) {
        final (lat, lng) = offset(baseLat, baseLng, noise.gaussian(4), noise.gaussian(4));
        final s = ekf.process(
          latitude: lat,
          longitude: lng,
          accuracy: 5,
          timestampMs: i * 1000,
          speed: 0.1,
        );
        if (i >= 20) {
          rawErr += haversineMeters(baseLat, baseLng, lat, lng);
          filtErr += haversineMeters(baseLat, baseLng, s.latitude, s.longitude);
        }
      }
      expect(filtErr, lessThan(rawErr * 0.5));
    });

    test('tracks constant velocity with Doppler speed + course (iOS/Android)', () {
      final ekf = AdaptiveKinematicEkf();
      final noise = Noise(7);
      late EkfStep s;
      for (var i = 0; i < 60; i++) {
        final (lat, lng) = offset(
          baseLat,
          baseLng,
          10.0 * i + noise.gaussian(3),
          noise.gaussian(3),
        );
        s = ekf.process(
          latitude: lat,
          longitude: lng,
          accuracy: 4,
          timestampMs: i * 1000,
          speed: 10,
          speedAccuracy: 0.5,
          bearing: 90,
          bearingAccuracy: 3,
        );
      }
      final (tLat, tLng) = offset(baseLat, baseLng, 590, 0);
      expect(haversineMeters(tLat, tLng, s.latitude, s.longitude), lessThan(4));
      expect(s.speed, closeTo(10, 0.5));
      expect(s.bearing, closeTo(90, 3));
    });

    test('speed-only measurement (no course) uses non-linear |v| update', () {
      final ekf = AdaptiveKinematicEkf();
      late EkfStep s;
      for (var i = 0; i < 40; i++) {
        final (lat, lng) = offset(baseLat, baseLng, 0, 8.0 * i);
        s = ekf.process(
          latitude: lat,
          longitude: lng,
          accuracy: 4,
          timestampMs: i * 1000,
          speed: 8,
        );
      }
      expect(s.speed, closeTo(8, 0.5));
      expect(s.bearing, closeTo(0, 5));
    });

    test('R_k adapts to hAccuracy: poor fix moves estimate less', () {
      EkfStep run(double acc) {
        final ekf = AdaptiveKinematicEkf();
        for (var i = 0; i < 10; i++) {
          ekf.process(
            latitude: baseLat,
            longitude: baseLng,
            accuracy: 3,
            timestampMs: i * 1000,
            speed: 0,
          );
        }
        final (lat, lng) = offset(baseLat, baseLng, 6, 0);
        return ekf.process(
          latitude: lat,
          longitude: lng,
          accuracy: acc,
          timestampMs: 10000,
          speed: 0,
        );
      }

      final good = run(3), poor = run(14);
      final dGood = haversineMeters(baseLat, baseLng, good.latitude, good.longitude);
      final dPoor = haversineMeters(baseLat, baseLng, poor.latitude, poor.longitude);
      expect(poor.accepted, isTrue);
      expect(dPoor, lessThan(dGood));
    });

    test('adaptive Q grows during manoeuvres and shrinks when steady', () {
      final ekf = AdaptiveKinematicEkf(initialAccelStd: 1.5);
      var t = 0;
      var east = 0.0;
      for (var i = 0; i < 30; i++, t += 1000) {
        east += 10;
        final (lat, lng) = offset(baseLat, baseLng, east, 0);
        ekf.process(
          latitude: lat,
          longitude: lng,
          accuracy: 3,
          timestampMs: t,
          speed: 10,
          bearing: 90,
        );
      }
      final steady = ekf.accelStd;
      expect(steady, lessThan(1.5));
      var v = 10.0;
      for (var i = 0; i < 6; i++, t += 1000) {
        v += 5; // hard acceleration
        east += v;
        final (lat, lng) = offset(baseLat, baseLng, east, 0);
        ekf.process(
          latitude: lat,
          longitude: lng,
          accuracy: 3,
          timestampMs: t,
          speed: v,
          bearing: 90,
        );
      }
      expect(ekf.accelStd, greaterThan(steady * 2));
    });

    test('rejects a multipath jump via Mahalanobis gate', () {
      final ekf = AdaptiveKinematicEkf();
      for (var i = 0; i < 10; i++) {
        ekf.process(
          latitude: baseLat,
          longitude: baseLng,
          accuracy: 4,
          timestampMs: i * 1000,
          speed: 0,
        );
      }
      final (lat, lng) = offset(baseLat, baseLng, 80, 40);
      final s = ekf.process(
        latitude: lat,
        longitude: lng,
        accuracy: 4,
        timestampMs: 10000,
        speed: 0,
      );
      expect(s.accepted, isFalse);
      expect(s.positionMahalanobis, greaterThan(13.8));
      expect(haversineMeters(baseLat, baseLng, s.latitude, s.longitude), lessThan(3));
    });

    test('re-initializes after too many consecutive rejections', () {
      final ekf = AdaptiveKinematicEkf(maxConsecutiveRejections: 3);
      for (var i = 0; i < 10; i++) {
        ekf.process(
          latitude: baseLat,
          longitude: baseLng,
          accuracy: 4,
          timestampMs: i * 1000,
          speed: 0,
        );
      }
      final (lat, lng) = offset(baseLat, baseLng, 500, 0);
      late EkfStep s;
      for (var i = 10; i < 14; i++) {
        s = ekf.process(
          latitude: lat,
          longitude: lng,
          accuracy: 4,
          timestampMs: i * 1000,
          speed: 0,
        );
      }
      expect(s.accepted, isTrue);
      expect(s.reinitialized, isTrue);
    });

    test('re-anchors far from origin without losing precision', () {
      final ekf = AdaptiveKinematicEkf(mahalanobisGate: 1e9);
      late EkfStep s;
      double lat = baseLat, lng = baseLng;
      for (var i = 0; i < 150; i++) {
        (lat, lng) = offset(baseLat, baseLng, 0, 200.0 * i);
        s = ekf.process(
          latitude: lat,
          longitude: lng,
          accuracy: 3,
          timestampMs: i * 1000,
          speed: 200,
          bearing: 0,
        );
      }
      expect(haversineMeters(lat, lng, s.latitude, s.longitude), lessThan(5));
    });
  });

  test('matrix inverse', () {
    final Mat m = [
      [4.0, 1.0, 0.0, 0.0],
      [1.0, 3.0, 0.0, 0.0],
      [0.0, 0.0, 2.0, 0.5],
      [0.0, 0.0, 0.5, 1.0],
    ];
    final p = matMul(m, inverse(m)!);
    for (var i = 0; i < 4; i++) {
      for (var j = 0; j < 4; j++) {
        expect(p[i][j], closeTo(i == j ? 1 : 0, 1e-9));
      }
    }
    expect(
      inverse([
        [1.0, 2.0],
        [2.0, 4.0],
      ]),
      isNull,
    );
  });

  test('haversine & bearing helpers', () {
    final (lat, lng) = offset(baseLat, baseLng, 0, 1000);
    expect(haversineMeters(baseLat, baseLng, lat, lng), closeTo(1000, 0.5));
    expect(bearingDegrees(baseLat, baseLng, lat, lng), closeTo(0, 0.01));
  });
}

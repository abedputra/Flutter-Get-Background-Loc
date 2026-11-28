import 'dart:math' as math;

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';

const baseLat = 48.8584; // Eiffel Tower (public landmark, sample value)
const baseLng = 2.2945;
final t0 = DateTime.utc(2026, 11, 27, 5);

/// Offset a coordinate by east/north meters.
(double, double) offset(double lat, double lng, double east, double north) {
  const r = 6371008.8;
  return (
    lat + north / r * 180 / math.pi,
    lng + east / (r * math.cos(lat * math.pi / 180)) * 180 / math.pi,
  );
}

LocationFix fixAt(
  num second, {
  double east = 0,
  double north = 0,
  double accuracy = 5,
  double? verticalAccuracy,
  double? speed,
  double? speedAccuracy,
  double? bearing,
  double? hdop,
  int? usedInFix,
  bool isMock = false,
  List<String> mockReasons = const [],
  double? imuRms,
  int? imuSamples,
}) {
  final (lat, lng) = offset(baseLat, baseLng, east, north);
  return LocationFix(
    latitude: lat,
    longitude: lng,
    timestamp: t0.add(Duration(milliseconds: (second * 1000).round())),
    accuracy: accuracy,
    verticalAccuracy: verticalAccuracy,
    speed: speed,
    speedAccuracy: speedAccuracy ?? (speed == null ? null : 0.5),
    bearing: bearing,
    hdop: hdop,
    usedInFix: usedInFix,
    isMock: isMock,
    mockReasons: mockReasons,
    imuRms: imuRms,
    imuSamples: imuSamples,
  );
}

/// Deterministic pseudo-random gaussian noise.
class Noise {
  Noise(int seed) : _r = math.Random(seed);
  final math.Random _r;
  double gaussian(double std) {
    final u1 = math.max(_r.nextDouble(), 1e-12), u2 = _r.nextDouble();
    return std * math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2);
  }
}

/// IMU window helper: still phone / moving phone.
const imuStill = (0.05, 20);
const imuMoving = (2.0, 20);

LocationFix fixWith(
  num second, {
  double east = 0,
  double north = 0,
  double accuracy = 5,
  (double, int)? imu,
  bool indoorLikely = false,
  double? verticalAccuracy,
  double? speed,
  double? bearing,
  double? pressureHpa,
  double? baroAltitude,
  double? relativeAltitude,
}) {
  final f = fixAt(
    second,
    east: east,
    north: north,
    accuracy: accuracy,
    verticalAccuracy: verticalAccuracy,
    speed: speed,
    bearing: bearing,
    imuRms: imu?.$1,
    imuSamples: imu?.$2,
  );
  return f.copyWith(
    indoorLikely: indoorLikely,
    pressureHpa: pressureHpa,
    baroAltitude: baroAltitude,
    relativeAltitude: relativeAltitude,
  );
}

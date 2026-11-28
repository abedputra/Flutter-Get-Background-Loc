import 'dart:math' as math;

/// Mean Earth radius in meters (IUGG).
const double earthRadiusMeters = 6371008.8;

/// Degrees to radians.
double degToRad(double deg) => deg * math.pi / 180.0;

/// Radians to degrees.
double radToDeg(double rad) => rad * 180.0 / math.pi;

/// Great-circle distance between two WGS84 coordinates, in meters.
double haversineMeters(double lat1, double lng1, double lat2, double lng2) {
  final dLat = degToRad(lat2 - lat1);
  final dLng = degToRad(lng2 - lng1);
  final a =
      math.pow(math.sin(dLat / 2), 2) +
      math.cos(degToRad(lat1)) * math.cos(degToRad(lat2)) * math.pow(math.sin(dLng / 2), 2);
  return 2 * earthRadiusMeters * math.asin(math.min(1.0, math.sqrt(a)));
}

/// Initial bearing from point 1 to point 2 in degrees (0..360, 0 = north).
double bearingDegrees(double lat1, double lng1, double lat2, double lng2) {
  final p1 = degToRad(lat1);
  final p2 = degToRad(lat2);
  final dl = degToRad(lng2 - lng1);
  final y = math.sin(dl) * math.cos(p2);
  final x = math.cos(p1) * math.sin(p2) - math.sin(p1) * math.cos(p2) * math.cos(dl);
  return (radToDeg(math.atan2(y, x)) + 360.0) % 360.0;
}

/// Local tangent-plane (east/north, meters) projection around an origin.
///
/// Equirectangular approximation; accurate to centimeters within a few km of
/// the origin, which is all the Kalman filter needs (it re-anchors itself).
class LocalProjection {
  /// Creates a LocalProjection.
  LocalProjection(this.originLat, this.originLng) : _cosLat = math.cos(degToRad(originLat));

  /// Latitude of the local frame's origin (degrees).
  final double originLat;

  /// Longitude of the local frame's origin (degrees).
  final double originLng;
  final double _cosLat;

  /// Converts a geographic position to local east / north metres.
  (double east, double north) toLocal(double lat, double lng) => (
    degToRad(lng - originLng) * earthRadiusMeters * _cosLat,
    degToRad(lat - originLat) * earthRadiusMeters,
  );

  /// Converts local east / north metres back to a geographic position.
  (double lat, double lng) toGeo(double east, double north) => (
    originLat + radToDeg(north / earthRadiusMeters),
    originLng + radToDeg(east / (earthRadiusMeters * _cosLat)),
  );
}

/// One position handed to a [RoadSnapper].
class SnapInput {
  /// Creates a SnapInput.
  const SnapInput({
    required this.latitude,
    required this.longitude,
    required this.timestampMs,
    this.accuracy,
    this.bearing,
  });

  /// Latitude in degrees.
  final double latitude;

  /// Longitude in degrees.
  final double longitude;

  /// Timestamp of the fix in epoch milliseconds.
  final int timestampMs;

  /// Horizontal accuracy (m) of the filtered fix.
  final double? accuracy;

  /// Course in degrees (0 = north) when known.
  final double? bearing;
}

/// A position on the road network.
class SnapPoint {
  /// Creates a SnapPoint.
  const SnapPoint({required this.latitude, required this.longitude, this.confidence});

  /// Snapped latitude in degrees.
  final double latitude;

  /// Snapped longitude in degrees.
  final double longitude;

  /// 0..1 (null = the service gave none).
  final double? confidence;
}

/// Pluggable map-matching ("snap to road") service. The package ships **no**
/// implementation and no network code for it; `example/` contains an OSRM one.
///
/// It only runs in drive mode, on a sliding window of 5..10 recent fixes
/// (oldest first), at most once per `DriveConfig.snapIntervalMs`.
///
/// Contract:
///  * return exactly one entry per input, in the same order;
///  * `null` for a point the service could not match;
///  * throwing (or taking longer than `DriveConfig.snapTimeoutMs`) is allowed:
///    the affected fixes are simply delivered unsnapped;
///  * raw/filtered coordinates are never replaced - snapped coordinates are
///    added as `snappedLatitude`, `snappedLongitude`, `snapConfidence`.
///
/// Objects cannot cross isolates, so a snapper is created inside the background
/// isolate through `LocationConfig.backgroundEntrypoint` +
/// `runFlutterGetBackgroundLoc(roadSnapper: ...)`.
abstract class RoadSnapper {
  /// Snaps a window of fixes to the road network; returns one entry per input (null = no match).
  Future<List<SnapPoint?>> snap(List<SnapInput> window);
}

import 'indoor_state.dart';

double? _d(Object? v) => v is num ? v.toDouble() : null;
int? _i(Object? v) => v is num ? v.toInt() : null;
bool? _b(Object? v) => v is bool ? v : null;

/// How trustworthy an emitted (filtered) fix is.
enum FixQuality {
  /// Passes the strict gates (accuracy, speed, EKF) and does not look indoor.
  good,

  /// Passed the gates but looks indoor / has weak vertical accuracy / accuracy
  /// is above the "degraded" threshold.
  degraded,

  /// Accuracy above the strict gate but below the coarse limit (default 50 m):
  /// fused by the EKF with R taken from hAcc.
  coarse,

  /// No acceptable new fix: the last good filtered position, aged. [LocationFix.ageMs]
  /// is its age and the accuracy grows with the age.
  held;

  /// Parses a quality name; null or unknown values give null.
  static FixQuality? parse(Object? v) {
    for (final q in FixQuality.values) {
      if (q.name == v) return q;
    }
    return null;
  }
}

/// A single location fix with quality and anti-spoofing metadata.
///
/// Native code produces *raw* fixes; the background Dart isolate enriches them
/// with the mock heuristics and produces the *filtered* fix (`filtered: true`).
class LocationFix {
  /// Creates a fix. Only the position and the timestamp are required.
  const LocationFix({
    required this.latitude,
    required this.longitude,
    required this.timestamp,
    this.altitude,
    this.accuracy,
    this.verticalAccuracy,
    this.speed,
    this.speedAccuracy,
    this.bearing,
    this.bearingAccuracy,
    this.provider,
    this.platform,
    this.isMock = false,
    this.mockSuspected = false,
    this.mockScore = 0,
    this.mockReasons = const [],
    this.developerOptionsEnabled,
    this.satellites,
    this.usedInFix,
    this.cn0,
    this.hdop,
    this.cn0Top4,
    this.validMeasurements,
    this.measurementCn0,
    this.pseudorangeRateUncertainty,
    this.fullTracking,
    this.imuRms,
    this.imuSamples,
    this.batteryLevel,
    this.isCharging,
    this.filtered = false,
    this.rawLatitude,
    this.rawLongitude,
    this.rawAccuracy,
    this.quality,
    this.ageMs,
    this.indoorScore = 0,
    this.indoorLikely = false,
    this.indoorState,
    this.preset,
    this.indoorReasons = const [],
    this.motionState,
    this.activity,
    this.stationary = false,
    this.pressureHpa,
    this.baroAltitude,
    this.relativeAltitude,
    this.floorChange,
    this.floor,
    this.driveMode = false,
    this.snappedLatitude,
    this.snappedLongitude,
    this.snapConfidence,
    this.verticalMotion,
    this.verticalSpeed,
    this.altitudeMsl,
    this.altitudeMslAccuracy,
    this.reducedAccuracy = false,
    this.wifiOn,
    this.activityConfidence,
    this.distanceToAnchor,
    this.leavingAnchor = false,
    this.filterDecision,
    this.odometer,
    this.wakeSource,
  });

  /// Latitude in degrees (WGS 84).
  final double latitude;

  /// Longitude in degrees (WGS 84).
  final double longitude;

  /// When the fix was taken.
  final DateTime timestamp;

  /// Altitude above the WGS84 ellipsoid (m).
  final double? altitude;

  /// Horizontal accuracy radius, 68 % (m).
  final double? accuracy;

  /// Vertical accuracy in metres (68 %), null when unknown.
  final double? verticalAccuracy;

  /// Speed in m/s (GNSS Doppler on Android, CLLocation.speed on iOS).
  final double? speed;

  /// Speed accuracy in m/s, null when unknown.
  final double? speedAccuracy;

  /// Course over ground, degrees clockwise from true north.
  final double? bearing;

  /// Bearing accuracy in degrees, null when unknown.
  final double? bearingAccuracy;

  /// `fused`, `gps`, `ios` ...
  final String? provider;

  /// `android` or `ios`.
  final String? platform;

  /// Hard OS flag (Location.isMock / isFromMockProvider / isSimulatedBySoftware).
  final bool isMock;

  /// [isMock] (OS flag) OR a strong heuristic verdict: [mockScore] >= the threshold
  /// with at least `MockConfig.minIndependentSignals` independent signals.
  /// Use [mockByOsFlag] / [mockByHeuristics] to tell the two apart.
  final bool mockSuspected;

  /// The OS itself flagged this fix as mock (hard evidence).
  bool get mockByOsFlag =>
      isMock ||
      mockReasons.any(
        const {
          'isMock',
          'fromMockProvider',
          'isSimulatedBySoftware',
          'extrasMockLocation',
        }.contains,
      );

  /// Suspected only by the heuristic layers (no OS flag): softer evidence.
  bool get mockByHeuristics => mockSuspected && !mockByOsFlag;

  /// 0..1 combined score of all anti-spoofing layers.
  final double mockScore;

  /// Which layers fired, e.g. `isMock`, `imuStationaryButMoved`, `teleport`.
  final List<String> mockReasons;

  /// Android: developer options are enabled (an input of the mock-location score).
  final bool? developerOptionsEnabled;

  /// Satellites visible / used in fix (Android only).
  final int? satellites;

  /// Android: number of satellites used in this fix.
  final int? usedInFix;

  /// Average CN0 (dB-Hz) of satellites used in the fix.
  final double? cn0;

  /// Horizontal dilution of precision (Android, null when < 4 satellites).
  final double? hdop;

  /// Android: mean C/N0 (dB-Hz) of the strongest (up to) four used satellites.
  ///
  /// More robust than [cn0] for judging the sky view, because the plain mean is
  /// dragged down by many weak low-elevation satellites even under a clear sky.
  final double? cn0Top4;

  /// Raw GNSS measurements passing the TOW-decoded + code-lock gate.
  final int? validMeasurements;

  /// Android: mean C/N0 (dB-Hz) of the valid GNSS measurements.
  final double? measurementCn0;

  /// Mean pseudorange-rate (Doppler) uncertainty of gated measurements (m/s).
  final double? pseudorangeRateUncertainty;

  /// Android: GNSS full tracking (no duty cycling) was active for this fix.
  final bool? fullTracking;

  /// RMS of linear acceleration (m/s²) since the previous fix, and sample count.
  final double? imuRms;

  /// Number of IMU samples in the window attached to this fix.
  final int? imuSamples;

  /// Battery level in percent when the fix was taken.
  final int? batteryLevel;

  /// The device was charging when the fix was taken.
  final bool? isCharging;

  /// True when this fix is the output of the filter engine.
  final bool filtered;

  /// Latitude of the raw fix this filtered fix was computed from.
  final double? rawLatitude;

  /// Longitude of the raw fix this filtered fix was computed from.
  final double? rawLongitude;

  /// Accuracy (m) of the raw fix this filtered fix was computed from.
  final double? rawAccuracy;

  /// Quality of an emitted fix (null on raw fixes). See [FixQuality].
  final FixQuality? quality;

  /// Age (ms) of the position for `quality == held`; 0/null otherwise.
  final int? ageMs;

  /// 0..1 "probably indoors / high-rise canyon" score and why.
  final double indoorScore;

  /// The indoor score says the fix is probably indoors.
  ///
  /// With `IndoorConfig.robust` enabled this is `indoorState == IndoorState.indoor`.
  final bool indoorLikely;

  /// Tri-state answer of the robust indoor detector; null while
  /// `IndoorConfig.robust.enabled` is false (the default).
  final IndoorState? indoorState;

  /// Tracking preset active when this fix was produced (`powerSaver`, `balanced`, `highAccuracy`, `custom`).
  final String? preset;

  /// Reasons that raised the indoor score (for example `lowCn0`, `imuStill`).
  final List<String> indoorReasons;

  /// `unknown` / `moving` / `still` (stop-timeout state machine) and the last
  /// OS activity (`still`, `walking`, `running`, `vehicle`, `bicycle`, ...).
  final String? motionState;

  /// Motion activity at the time of the fix (`still`, `walking`, `vehicle`, ...).
  final String? activity;

  /// True while the stationary anchor is frozen (phone lying still).
  final bool stationary;

  /// Barometer (null when the phone has no pressure sensor): mean pressure
  /// (hPa), standard-atmosphere altitude (Android), OS relative altitude (iOS).
  final double? pressureHpa;

  /// Barometric altitude in metres, null without a barometer.
  final double? baroAltitude;

  /// Altitude change in metres since the barometer reference.
  final double? relativeAltitude;

  /// Estimated floors climbed since tracking started (+ up / - down) and the
  /// calibrated floor number (null until calibrated).
  final int? floorChange;

  /// Floor number (needs `calibrateFloor`), null otherwise.
  final int? floor;

  /// True while the drive-mode detector says the device is in a vehicle
  /// (`drive.enabled`). The vehicle motion model is only used while true.
  final bool driveMode;

  /// Road-snapped position (only with a `RoadSnapper`, only in drive mode).
  /// [latitude]/[longitude] always stay the raw/filtered coordinates.
  final double? snappedLatitude;

  /// Longitude after road snapping, null without a `RoadSnapper`.
  final double? snappedLongitude;

  /// 0..1 confidence reported by the `RoadSnapper` (null = unknown).
  final double? snapConfidence;

  /// `none` / `lift` / `stairs` / `vertical` (unknown carrier) and vertical speed (m/s).
  final String? verticalMotion;

  /// Vertical speed in m/s from the barometer, null when unknown.
  final double? verticalSpeed;

  /// Altitude above mean sea level (Android 14+ `Location.getMslAltitudeMeters`)
  /// and its accuracy; null on older versions / iOS.
  final double? altitudeMsl;

  /// Accuracy of [altitudeMsl] in metres (Android 14+).
  final double? altitudeMslAccuracy;

  /// iOS: the user granted only *approximate* location (reduced accuracy). Such
  /// fixes are always treated as `quality = coarse`.
  final bool reducedAccuracy;

  /// Android: the Wi-Fi radio was on when the fix was taken (it does not have
  /// to be connected - the fused provider scans for access points). `null` = unknown / iOS.
  final bool? wifiOn;

  /// OS activity-recognition confidence (0-100), when the platform reports it.
  final int? activityConfidence;

  /// Distance (m) from the current stationary anchor to this raw fix; null when not anchored.
  final double? distanceToAnchor;

  /// True when the filter considers the device to be leaving the stationary anchor
  /// (enough consecutive fixes outside the exit radius).
  final bool leavingAnchor;

  /// Filter decision name for this fix (`accepted`, `pinned`, `rejectedSpeedJump`, ...).
  final String? filterDecision;

  /// Cumulative distance (m) of published fixes whose accuracy was at or below
  /// [FilterConfig.odometerAccuracyThresholdMeters].
  final double? odometer;

  /// What woke the device out of the stationary lock for the current moving
  /// period: `imu`, `doppler`, `activity`, `displacement` or `geofence`. null
  /// while still / locked or before the first wake.
  final String? wakeSource;

  /// Speed in km/h, null when unknown.
  double? get speedKmh => speed == null ? null : speed! * 3.6;

  /// Builds a fix from a native / background map.
  factory LocationFix.fromMap(Map<dynamic, dynamic> map) {
    final ts = map['timestamp'];
    return LocationFix(
      latitude: _d(map['latitude']) ?? 0,
      longitude: _d(map['longitude']) ?? 0,
      timestamp: ts is num
          ? DateTime.fromMillisecondsSinceEpoch(ts.toInt(), isUtc: true)
          : ts is String
          ? DateTime.parse(ts).toUtc()
          : DateTime.now().toUtc(),
      altitude: _d(map['altitude']),
      accuracy: _d(map['accuracy']),
      verticalAccuracy: _d(map['verticalAccuracy']),
      speed: _d(map['speed']),
      speedAccuracy: _d(map['speedAccuracy']),
      bearing: _d(map['bearing']),
      bearingAccuracy: _d(map['bearingAccuracy']),
      provider: map['provider'] as String?,
      platform: map['platform'] as String?,
      isMock: _b(map['isMock']) ?? false,
      mockSuspected: _b(map['mockSuspected']) ?? (_b(map['isMock']) ?? false),
      mockScore: _d(map['mockScore']) ?? 0,
      mockReasons: (map['mockReasons'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      developerOptionsEnabled: _b(map['developerOptionsEnabled']),
      satellites: _i(map['satellites']),
      usedInFix: _i(map['usedInFix']),
      cn0: _d(map['cn0']),
      hdop: _d(map['hdop']),
      cn0Top4: _d(map['cn0Top4']),
      validMeasurements: _i(map['validMeasurements']),
      measurementCn0: _d(map['measurementCn0']),
      pseudorangeRateUncertainty: _d(map['pseudorangeRateUncertainty']),
      fullTracking: _b(map['fullTracking']),
      imuRms: _d(map['imuRms']),
      imuSamples: _i(map['imuSamples']),
      batteryLevel: _i(map['batteryLevel']),
      isCharging: _b(map['isCharging']),
      filtered: _b(map['filtered']) ?? false,
      rawLatitude: _d(map['rawLatitude']),
      rawLongitude: _d(map['rawLongitude']),
      rawAccuracy: _d(map['rawAccuracy']),
      quality: FixQuality.parse(map['quality']),
      ageMs: _i(map['ageMs']),
      indoorScore: _d(map['indoorScore']) ?? 0,
      indoorLikely: _b(map['indoorLikely']) ?? false,
      indoorState: IndoorState.parse(map['indoorState']),
      preset: map['preset'] as String?,
      indoorReasons: (map['indoorReasons'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      motionState: map['motionState'] as String?,
      activity: map['activity'] as String?,
      stationary: _b(map['stationary']) ?? false,
      pressureHpa: _d(map['pressureHpa']),
      baroAltitude: _d(map['baroAltitude']),
      relativeAltitude: _d(map['relativeAltitude']),
      floorChange: _i(map['floorChange']),
      driveMode: _b(map['driveMode']) ?? false,
      snappedLatitude: _d(map['snappedLatitude']),
      snappedLongitude: _d(map['snappedLongitude']),
      snapConfidence: _d(map['snapConfidence']),
      floor: _i(map['floor']),
      verticalMotion: map['verticalMotion'] as String?,
      verticalSpeed: _d(map['verticalSpeed']),
      altitudeMsl: _d(map['altitudeMsl']),
      altitudeMslAccuracy: _d(map['altitudeMslAccuracy']),
      reducedAccuracy: map['reducedAccuracy'] as bool? ?? false,
      wifiOn: map['wifiOn'] as bool?,
      activityConfidence: _i(map['activityConfidence']),
      distanceToAnchor: _d(map['distanceToAnchor']),
      leavingAnchor: _b(map['leavingAnchor']) ?? false,
      filterDecision: map['filterDecision'] as String?,
      odometer: _d(map['odometer']),
      wakeSource: map['wakeSource'] as String?,
    );
  }

  /// Map used over platform channels (timestamp as epoch ms).
  Map<String, dynamic> toMap() => {
    'latitude': latitude,
    'longitude': longitude,
    'timestamp': timestamp.millisecondsSinceEpoch,
    'altitude': altitude,
    'accuracy': accuracy,
    'verticalAccuracy': verticalAccuracy,
    'speed': speed,
    'speedAccuracy': speedAccuracy,
    'bearing': bearing,
    'bearingAccuracy': bearingAccuracy,
    'provider': provider,
    'platform': platform,
    'isMock': isMock,
    'mockSuspected': mockSuspected,
    'mockScore': mockScore,
    'mockReasons': mockReasons,
    'developerOptionsEnabled': developerOptionsEnabled,
    'satellites': satellites,
    'usedInFix': usedInFix,
    'cn0': cn0,
    'hdop': hdop,
    'cn0Top4': cn0Top4,
    'validMeasurements': validMeasurements,
    'measurementCn0': measurementCn0,
    'pseudorangeRateUncertainty': pseudorangeRateUncertainty,
    'fullTracking': fullTracking,
    'imuRms': imuRms,
    'imuSamples': imuSamples,
    'batteryLevel': batteryLevel,
    'isCharging': isCharging,
    'filtered': filtered,
    'rawLatitude': rawLatitude,
    'rawLongitude': rawLongitude,
    'rawAccuracy': rawAccuracy,
    'quality': quality?.name,
    'ageMs': ageMs,
    'indoorScore': indoorScore,
    'indoorLikely': indoorLikely,
    'indoorState': indoorState?.name,
    'preset': preset,
    'indoorReasons': indoorReasons,
    'motionState': motionState,
    'activity': activity,
    'stationary': stationary,
    'pressureHpa': pressureHpa,
    'baroAltitude': baroAltitude,
    'relativeAltitude': relativeAltitude,
    'floorChange': floorChange,
    'driveMode': driveMode,
    'snappedLatitude': snappedLatitude,
    'snappedLongitude': snappedLongitude,
    'snapConfidence': snapConfidence,
    'floor': floor,
    'verticalMotion': verticalMotion,
    'verticalSpeed': verticalSpeed,
    'altitudeMsl': altitudeMsl,
    'altitudeMslAccuracy': altitudeMslAccuracy,
    'reducedAccuracy': reducedAccuracy,
    'wifiOn': wifiOn,
    'activityConfidence': activityConfidence,
    'distanceToAnchor': distanceToAnchor,
    'leavingAnchor': leavingAnchor,
    'filterDecision': filterDecision,
    'odometer': odometer,
    'wakeSource': wakeSource,
  };

  /// JSON body sent to a server (nulls removed, ISO timestamp, km/h).
  Map<String, dynamic> toJson() {
    final m = toMap();
    m['timestampMs'] = timestamp.millisecondsSinceEpoch;
    m['timestamp'] = timestamp.toUtc().toIso8601String();
    m['speedKmh'] = speedKmh;
    m['mockReasons'] = mockReasons;
    m.removeWhere((_, v) => v == null);
    return m;
  }

  /// A copy with the given fields replaced.
  LocationFix copyWith({
    DateTime? timestamp,
    double? latitude,
    double? longitude,
    double? accuracy,
    double? speed,
    double? bearing,
    bool? isMock,
    bool? mockSuspected,
    double? mockScore,
    List<String>? mockReasons,
    bool? filtered,
    double? rawLatitude,
    double? rawLongitude,
    double? rawAccuracy,
    FixQuality? quality,
    int? ageMs,
    double? indoorScore,
    bool? indoorLikely,
    IndoorState? indoorState,
    String? preset,
    List<String>? indoorReasons,
    String? motionState,
    String? activity,
    bool? stationary,
    double? pressureHpa,
    double? baroAltitude,
    double? relativeAltitude,
    int? floorChange,
    int? floor,
    bool? driveMode,
    double? snappedLatitude,
    double? snappedLongitude,
    double? snapConfidence,
    String? verticalMotion,
    double? verticalSpeed,
    double? altitudeMsl,
    double? altitudeMslAccuracy,
    bool? reducedAccuracy,
    bool? wifiOn,
    int? activityConfidence,
    double? distanceToAnchor,
    bool? leavingAnchor,
    String? filterDecision,
    double? odometer,
    String? wakeSource,
  }) => LocationFix(
    latitude: latitude ?? this.latitude,
    longitude: longitude ?? this.longitude,
    timestamp: timestamp ?? this.timestamp,
    altitude: altitude,
    accuracy: accuracy ?? this.accuracy,
    verticalAccuracy: verticalAccuracy,
    speed: speed ?? this.speed,
    speedAccuracy: speedAccuracy,
    bearing: bearing ?? this.bearing,
    bearingAccuracy: bearingAccuracy,
    provider: provider,
    platform: platform,
    isMock: isMock ?? this.isMock,
    mockSuspected: mockSuspected ?? this.mockSuspected,
    mockScore: mockScore ?? this.mockScore,
    mockReasons: mockReasons ?? this.mockReasons,
    developerOptionsEnabled: developerOptionsEnabled,
    satellites: satellites,
    usedInFix: usedInFix,
    cn0: cn0,
    hdop: hdop,
    cn0Top4: cn0Top4,
    validMeasurements: validMeasurements,
    measurementCn0: measurementCn0,
    pseudorangeRateUncertainty: pseudorangeRateUncertainty,
    fullTracking: fullTracking,
    imuRms: imuRms,
    imuSamples: imuSamples,
    batteryLevel: batteryLevel,
    isCharging: isCharging,
    filtered: filtered ?? this.filtered,
    rawLatitude: rawLatitude ?? this.rawLatitude,
    rawLongitude: rawLongitude ?? this.rawLongitude,
    rawAccuracy: rawAccuracy ?? this.rawAccuracy,
    quality: quality ?? this.quality,
    ageMs: ageMs ?? this.ageMs,
    indoorScore: indoorScore ?? this.indoorScore,
    indoorLikely: indoorLikely ?? this.indoorLikely,
    indoorState: indoorState ?? this.indoorState,
    preset: preset ?? this.preset,
    indoorReasons: indoorReasons ?? this.indoorReasons,
    motionState: motionState ?? this.motionState,
    activity: activity ?? this.activity,
    stationary: stationary ?? this.stationary,
    pressureHpa: pressureHpa ?? this.pressureHpa,
    baroAltitude: baroAltitude ?? this.baroAltitude,
    relativeAltitude: relativeAltitude ?? this.relativeAltitude,
    floorChange: floorChange ?? this.floorChange,
    driveMode: driveMode ?? this.driveMode,
    snappedLatitude: snappedLatitude ?? this.snappedLatitude,
    snappedLongitude: snappedLongitude ?? this.snappedLongitude,
    snapConfidence: snapConfidence ?? this.snapConfidence,
    floor: floor ?? this.floor,
    verticalMotion: verticalMotion ?? this.verticalMotion,
    verticalSpeed: verticalSpeed ?? this.verticalSpeed,
    altitudeMsl: altitudeMsl ?? this.altitudeMsl,
    altitudeMslAccuracy: altitudeMslAccuracy ?? this.altitudeMslAccuracy,
    reducedAccuracy: reducedAccuracy ?? this.reducedAccuracy,
    wifiOn: wifiOn ?? this.wifiOn,
    activityConfidence: activityConfidence ?? this.activityConfidence,
    distanceToAnchor: distanceToAnchor ?? this.distanceToAnchor,
    leavingAnchor: leavingAnchor ?? this.leavingAnchor,
    filterDecision: filterDecision ?? this.filterDecision,
    odometer: odometer ?? this.odometer,
    wakeSource: wakeSource ?? this.wakeSource,
  );

  @override
  String toString() =>
      'LocationFix($latitude, $longitude ±${accuracy?.toStringAsFixed(1)}m, '
      '${speedKmh?.toStringAsFixed(1)} km/h, mock=$isMock/${mockScore.toStringAsFixed(2)}, '
      'filtered=$filtered, quality=${quality?.name})';
}

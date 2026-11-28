import 'indoor_state.dart';
import 'tracking_preset.dart';

/// Location permission level.
enum LocationPermissionStatus {
  /// No permission (can be asked again).
  denied,

  /// The user denied for good: only the system settings can change it.
  deniedForever,

  /// Foreground ("while in use") only.
  whileInUse,

  /// Background ("all the time").
  always,

  /// The platform did not report a permission state.
  unknown;

  /// Parses a permission name; null or unknown values give [unknown].
  static LocationPermissionStatus parse(Object? v) => LocationPermissionStatus.values.firstWhere(
    (e) => e.name == v,
    orElse: () => LocationPermissionStatus.unknown,
  );

  /// true for [whileInUse] and [always].
  bool get isGranted => this == whileInUse || this == always;
}

/// Snapshot of the background engine's health.
class HealthStatus {
  /// Wraps the raw native health map.
  HealthStatus(this.raw);

  /// Builds a status from a native health map.
  factory HealthStatus.fromMap(Map<dynamic, dynamic> m) =>
      HealthStatus(m.map((k, v) => MapEntry(k.toString(), v)));

  /// The raw native health map (keys can differ per platform).
  final Map<String, dynamic> raw;

  /// The native tracking service is running.
  bool get isRunning => raw['isRunning'] == true;

  /// The device-wide location switch is on.
  bool get locationEnabled => raw['locationEnabled'] == true;

  /// The current location permission level.
  LocationPermissionStatus get permission => LocationPermissionStatus.parse(raw['permission']);

  /// Notification permission (Android 13+); null when unknown.
  bool? get notificationPermission => raw['notificationPermission'] as bool?;

  /// Android: the app is exempt from battery optimisation; null when unknown.
  bool? get ignoringBatteryOptimizations => raw['ignoringBatteryOptimizations'] as bool?;

  /// The OS power-saving mode is on; null when unknown.
  bool? get powerSaveMode => raw['powerSaveMode'] as bool?;

  /// Android: the long-lived wake lock is held.
  bool? get wakeLockHeld => raw['wakeLockHeld'] as bool?;

  /// The headless background Dart isolate is running and attached.
  bool get backgroundIsolateRunning => raw['backgroundIsolateRunning'] == true;

  /// Drive-mode detector state (false when `drive.enabled` is false).
  bool get driveMode => raw['driveMode'] == true;

  /// The IMU (accelerometer / gyroscope) is sampled.
  bool? get imuActive => raw['imuActive'] as bool?;

  /// Android: full-tracking GNSS measurements are active (Android 12+).
  bool? get fullTrackingActive => raw['fullTrackingActive'] as bool?;

  /// Name of the active location provider (`fused`, `gps`, `ios`).
  String? get provider => raw['provider'] as String?;

  /// Android: state of the GNSS measurement callback (`ready`, `disabled`, `notSupported`, ...).
  String? get measurementsStatus => raw['measurementsStatus'] as String?;

  /// Number of raw fixes received since the service started.
  int get fixCount => (raw['fixCount'] as num?)?.toInt() ?? 0;

  /// Number of records waiting in the offline upload queue.
  int get queueSize => (raw['queueSize'] as num?)?.toInt() ?? 0;

  /// When the service started; null when it is not running.
  DateTime? get startedAt => _ts(raw['startedAt']);

  /// When the last raw fix arrived; null if none yet.
  DateTime? get lastFixAt => _ts(raw['lastFixAt']);

  /// When the last upload attempt finished; null if none yet.
  DateTime? get lastSendAt => _ts(raw['lastSendAt']);

  /// HTTP status code of the last upload attempt, null when none or no response.
  int? get lastSendStatus => (raw['lastSendStatus'] as num?)?.toInt();

  /// Error text of the last failed upload attempt, null when it succeeded.
  String? get lastSendError => raw['lastSendError'] as String?;

  /// Device manufacturer as reported by the platform.
  String? get manufacturer => raw['manufacturer'] as String?;

  /// Android 12+: exact alarms allowed (needed for the swipe-away restart).
  bool? get canScheduleExactAlarms => raw['canScheduleExactAlarms'] as bool?;

  /// Why the last automatic restart was blocked (null = not blocked).
  String? get restartBlocked => raw['restartBlocked'] as String?;

  /// `wifi` / `ethernet` / `cellular` / `none` / `unknown` (iOS health only).
  String? get networkType => raw['networkType'] as String?;

  /// Native is in the low-power STILL mode (sparse fixes are expected).
  bool get balancedPriority => raw['balancedPriority'] == true;

  /// Active tracking preset (`TrackingPreset`), `balanced` when the platform does not report one.
  TrackingPreset get preset => TrackingPreset.parse(raw['preset']);

  /// Fused priority while moving (`high` / `balanced`), see `LocationConfig.priority`.
  LocationPriority get priority => LocationPriority.parse(raw['priority']);

  /// false when the preset / config turned the GNSS measurement listener off.
  bool get gnssMeasurementsEnabled => raw['enableGnssMeasurements'] != false;

  /// iOS: the user only granted approximate location.
  bool get reducedAccuracy => raw['reducedAccuracy'] == true;

  /// Android: why the service could not be started from the current state (null = ok).
  String? get startBlocked => raw['startBlocked'] as String?;

  /// Android: Wi-Fi radio on (needn't be connected; fused location scans for access points).
  bool? get wifiEnabled => raw['wifiEnabled'] as bool?;

  /// Android: Wi-Fi scanning possible (radio on, or "Wi-Fi scanning" always available).
  bool? get wifiScanAvailable => raw['wifiScanAvailable'] as bool?;

  /// Indoor score (0 open sky .. 1 obstructed) of the latest filtered fix, or null when
  /// `IndoorConfig.robust` is disabled or no fix was produced yet in this app session.
  double? get indoorScore => (raw['indoorScore'] as num?)?.toDouble();

  /// Tri-state indoor detector result of the latest filtered fix; null while
  /// `IndoorConfig.robust` is disabled or before the first fix (see [IndoorState]).
  IndoorState? get indoorState => IndoorState.parse(raw['indoorState']);

  /// When the last **real GNSS fix** was obtained (a `gps` provider fix, or a fused fix while the
  /// receiver reported satellites used in the fix). Unlike [lastFixAt] it is persisted across
  /// service restarts and also updated by `FlutterGetBackgroundLoc.warmUpGnss`. Null if the device
  /// never produced one for this app (or the platform does not report it). iOS reports the time of
  /// the last fix with a horizontal accuracy of 50 m or better, as CoreLocation does not expose the
  /// source of a fix.
  DateTime? get lastGnssFixAt => _ts(raw['lastGnssFixAt']);

  /// Time since [lastGnssFixAt] (null if there was none). GNSS ephemeris data is only valid for
  /// about 2-4 hours, so an age above that means the next cold start may take much longer. Use
  /// [isGnssDataStale] for a ready-made check.
  Duration? get gnssDataAge {
    final at = lastGnssFixAt;
    if (at == null) return null;
    final age = DateTime.now().difference(at);
    return age.isNegative ? Duration.zero : age;
  }

  /// true when there was no GNSS fix yet or the last one is older than [threshold] (default 4 h),
  /// so a warning like "GPS data may be stale" makes sense before going offline.
  bool isGnssDataStale([Duration threshold = const Duration(hours: 4)]) {
    final age = gnssDataAge;
    return age == null || age > threshold;
  }

  /// Seconds since the last fix, null if none yet.
  int? get secondsSinceLastFix =>
      lastFixAt == null ? null : DateTime.now().difference(lastFixAt!).inSeconds;

  /// Human readable warnings (English). Use [warningsWith] to translate or reword them.
  List<String> get warnings => warningsWith(const HealthWarningTexts());

  /// Warnings rendered with your own [texts] (localisation, tone of voice).
  List<String> warningsWith(HealthWarningTexts texts) {
    final w = <String>[];
    if (!locationEnabled) w.add(texts.locationOff);
    if (permission != LocationPermissionStatus.always) w.add(texts.permissionNotAlways);
    if (notificationPermission == false) w.add(texts.notificationDenied);
    if (ignoringBatteryOptimizations == false) w.add(texts.batteryOptimised);
    if (powerSaveMode == true) w.add(texts.powerSave);
    if (startBlocked != null) w.add(texts.startBlocked.replaceAll('{reason}', startBlocked!));
    if (restartBlocked != null) w.add(texts.restartBlocked.replaceAll('{reason}', restartBlocked!));
    if (canScheduleExactAlarms == false && ignoringBatteryOptimizations == false) {
      w.add(texts.exactAlarms);
    }
    if (wifiScanAvailable == false) w.add(texts.wifiOff);
    if (reducedAccuracy) w.add(texts.reducedAccuracy);
    if (isRunning &&
        !balancedPriority &&
        priority != LocationPriority.balanced &&
        (secondsSinceLastFix ?? 0) > 60) {
      w.add(texts.noFix);
    }
    if (isRunning && !backgroundIsolateRunning) w.add(texts.isolateStopped);
    if (notificationIconResolved == false) {
      w.add(texts.iconMissing.replaceAll('{name}', '${raw['notificationIconName']}'));
    }
    return w;
  }

  /// Android: the configured small icon resource was found (null = none configured / iOS).
  bool? get notificationIconResolved => raw['notificationIconResolved'] as bool?;

  /// Android: the configured large icon resource was found (null = none configured / iOS).
  bool? get notificationLargeIconResolved => raw['notificationLargeIconResolved'] as bool?;

  static DateTime? _ts(Object? v) =>
      v is num && v > 0 ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;

  @override
  String toString() => 'HealthStatus($raw)';
}

/// Result of one HTTP send attempt (always produced by the background isolate).
class SendResult {
  /// Creates a send result.
  const SendResult({
    required this.success,
    this.statusCode,
    this.error,
    this.queueSize = 0,
    this.sentCount = 0,
    this.droppedCount = 0,
    this.requestId,
    this.lastSendAt,
  });

  /// Builds a result from the map published by the background isolate.
  factory SendResult.fromMap(Map<dynamic, dynamic> m) => SendResult(
    success: m['success'] == true,
    statusCode: (m['statusCode'] as num?)?.toInt(),
    error: m['error'] as String?,
    queueSize: (m['queueSize'] as num?)?.toInt() ?? 0,
    sentCount: (m['sentCount'] as num?)?.toInt() ?? 0,
    droppedCount: (m['droppedCount'] as num?)?.toInt() ?? 0,
    requestId: m['requestId'] as String?,
    lastSendAt: m['lastSendAt'] is num
        ? DateTime.fromMillisecondsSinceEpoch((m['lastSendAt'] as num).toInt())
        : null,
  );

  /// The request succeeded (2xx) or the batch was accepted.
  final bool success;

  /// HTTP status code, null when there was no response.
  final int? statusCode;

  /// Error description when [success] is false.
  final String? error;

  /// Items still waiting in the offline queue.
  final int queueSize;

  /// Records sent by this attempt.
  final int sentCount;

  /// Records the server permanently rejected (4xx) and that were discarded.
  final int droppedCount;

  /// Correlates a manual [FlutterGetBackgroundLoc.sendLocation] call.
  final String? requestId;

  /// When the attempt finished.
  final DateTime? lastSendAt;

  /// A JSON-friendly map (the format of the `sendResult` event).
  Map<String, dynamic> toMap() => {
    'type': 'sendResult',
    'success': success,
    'statusCode': statusCode,
    'error': error,
    'queueSize': queueSize,
    'sentCount': sentCount,
    'droppedCount': droppedCount,
    'requestId': requestId,
    'lastSendAt': lastSendAt?.millisecondsSinceEpoch,
  };

  @override
  String toString() =>
      'SendResult(success=$success, code=$statusCode, queue=$queueSize, error=$error)';
}

/// Texts of [HealthStatus.warnings]. Replace them to localise your diagnostics screen.
/// `{reason}` / `{name}` are substituted where present.
class HealthWarningTexts {
  /// Creates the texts; every argument replaces one default.
  const HealthWarningTexts({
    this.locationOff = 'Location services (GPS) are off',
    this.permissionNotAlways = 'Location permission is not "Allow all the time"',
    this.notificationDenied = 'Notification permission denied',
    this.batteryOptimised = 'App is still subject to battery optimisation',
    this.powerSave = 'Power-saving mode is on',
    this.startBlocked = 'Start blocked: {reason}',
    this.restartBlocked = 'Automatic restart blocked: {reason}',
    this.exactAlarms = 'Exact alarms not allowed and battery optimisation is on: restart after a swipe-away may fail',
    this.wifiOff = 'Wi-Fi is off: indoor accuracy drops. Turn Wi-Fi on (it does not need to be connected) or enable "Wi-Fi scanning"',
    this.reducedAccuracy = 'Only approximate location (reduced accuracy)',
    this.noFix = 'No fix for > 60 s',
    this.isolateStopped = 'Background Dart isolate is not running',
    this.iconMissing = 'Notification icon "{name}" was not found: the default icon is used',
  });

  /// Location services are switched off.
  final String locationOff;

  /// Permission is not "Allow all the time".
  final String permissionNotAlways;

  /// Notification permission is denied.
  final String notificationDenied;

  /// The app is still subject to battery optimisation.
  final String batteryOptimised;

  /// The OS power-saving mode is on.
  final String powerSave;

  /// Start is blocked; `{reason}` is substituted.
  final String startBlocked;

  /// Automatic restart is blocked; `{reason}` is substituted.
  final String restartBlocked;

  /// Exact alarms are not allowed (restart after a swipe-away may fail).
  final String exactAlarms;

  /// Wi-Fi is off, so indoor accuracy drops.
  final String wifiOff;

  /// Only approximate location was granted (iOS).
  final String reducedAccuracy;

  /// No fix for more than 60 seconds.
  final String noFix;

  /// The background Dart isolate is not running.
  final String isolateStopped;

  /// The configured notification icon was not found; `{name}` is substituted.
  final String iconMissing;
}

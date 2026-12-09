import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'method_channel_flutter_get_background_loc.dart';

/// Platform interface. Native implementations talk over
/// `flutter_get_background_loc/methods` and `flutter_get_background_loc/events`.
abstract class FlutterGetBackgroundLocPlatform extends PlatformInterface {
  /// Creates the platform interface. Implementations extend this class.
  FlutterGetBackgroundLocPlatform() : super(token: _token);

  static final Object _token = Object();
  static FlutterGetBackgroundLocPlatform _instance = MethodChannelFlutterGetBackgroundLoc();

  /// The active platform implementation (the method-channel one by default).
  static FlutterGetBackgroundLocPlatform get instance => _instance;

  /// Replaces the platform implementation (for tests or alternative platforms).
  static set instance(FlutterGetBackgroundLocPlatform instance) {
    PlatformInterface.verifyToken(instance, _token);
    _instance = instance;
  }

  /// Events from native, maps with a `type` key. UI isolate receives
  /// `processed`, `sendResult`, `status`, `error`; the background isolate
  /// receives `location` (raw), `config`, `command`.
  Stream<Map<dynamic, dynamic>> get events;

  /// Starts the native service with the serialized `LocationConfig`.
  Future<bool> startService(Map<String, dynamic> config);

  /// Stops the native service.
  Future<bool> stopService();

  /// Applies a new serialized config to the running service (restarts it where needed).
  Future<bool> updateConfig(Map<String, dynamic> config);

  /// Apply a tracking preset / config to the running service **in place** (no service restart).
  /// Platforms without an in-place path fall back to [updateConfig].
  Future<bool> applyPreset(Map<String, dynamic> config) => updateConfig(config);

  /// Run a short GNSS warm-up session (see `FlutterGetBackgroundLoc.warmUpGnss`). Returns the
  /// result map (`success`, `reason`, ...). Platforms without support report `unsupported`.
  Future<Map<dynamic, dynamic>> warmUpGnss(Map<String, dynamic> args) async => const {
    'success': false,
    'reason': 'unsupported',
    'message': 'GNSS warm-up is not supported here',
  };

  /// Replace the notification settings without restarting tracking.
  Future<bool> updateNotification(Map<String, dynamic> notification) async => false;

  /// Override the notification title / text until cleared (`clear: true`).
  Future<bool> setNotificationText(Map<String, dynamic> args) async => false;

  /// iOS: which `Info.plist` usage-description keys the host app declares.
  /// Android: empty map.
  Future<Map<dynamic, dynamic>> usageDescriptions() async => const {};

  /// The stored config as a map, null when none was saved yet.
  Future<Map<dynamic, dynamic>?> getConfig();

  /// Whether the native service is running.
  Future<bool> isRunning();

  /// Native health snapshot (see `HealthStatus`).
  Future<Map<dynamic, dynamic>> healthCheck();

  /// The last raw fix known by native, null if none.
  Future<Map<dynamic, dynamic>?> getLastFix();

  /// The location permission as a `LocationPermissionStatus` name.
  Future<String> checkPermission();

  /// Requests the foreground location permission and returns the resulting status name.
  Future<String> requestPermission();

  /// Requests the background ("all the time") permission and returns the status name.
  Future<String> requestBackgroundPermission();

  /// Requests the notification permission (Android 13+); true when granted.
  Future<bool> requestNotificationPermission();

  /// Whether the app is exempt from battery optimisation (Android; true on iOS).
  Future<bool> isIgnoringBatteryOptimizations();

  /// Shows the system dialog to exempt the app from battery optimisation (Android).
  Future<bool> requestIgnoreBatteryOptimizations();

  /// Standard Android battery-optimization exemption (iOS: always true).
  /// Native channel names: `isBatteryOptimizationIgnored` /
  /// `requestDisableBatteryOptimization` (legacy aliases still accepted).
  Future<bool> openAppSettings();

  /// Opens the system location settings page.
  Future<bool> openLocationSettings();

  // ---- OEM battery killers (Android; iOS = no-op) ----

  /// `Build.MANUFACTURER` lower-cased ("apple" on iOS).
  Future<String> getManufacturer();

  /// True on vendors with an extra autostart / background manager.
  Future<bool> needsOemAutostart();

  /// Opens the vendor autostart page. Returns `{result: vendor|fallback|none,
  /// manufacturer, family, component}`.
  Future<Map<dynamic, dynamic>> openOemAutostartSettings();

  /// Persisted "user confirmed they configured autostart" flag (native
  /// SharedPreferences) – vendors do not expose the real state.
  Future<bool> isOemGuideConfirmed();

  /// Persists whether the user confirmed the OEM autostart setup.
  Future<bool> setOemGuideConfirmed(bool confirmed);

  // ---- motion / activity recognition ----

  /// Android 10+ ACTIVITY_RECOGNITION runtime permission / iOS motion permission.
  /// Returns true when granted (always true on Android < 10).
  Future<bool> checkActivityRecognitionPermission();

  /// Requests the activity-recognition / motion permission; true when granted.
  Future<bool> requestActivityRecognitionPermission();

  /// Background isolate -> native: `priority` is `high` or `balanced`
  /// (Android fused priority / iOS desiredAccuracy); [intervalMs] applies to
  /// the balanced mode (0 = keep configured interval).
  ///
  /// [minDistanceMeters] is the Android `setMinUpdateDistanceMeters` / iOS
  /// `distanceFilter` for the mode; [iosAccuracy] the iOS `desiredAccuracy`
  /// name (`hundredMeters`, `nearestTenMeters`, ...).
  ///
  /// [stillProbeAfterVehicle] is true while low power runs inside
  /// `MotionConfig.stillProbeAfterVehicleWindowMs`; Android then applies
  /// `MotionConfig.stillProbeAfterVehicleMode`. iOS ignores it.
  Future<bool> setLocationPriority(
    String priority,
    int intervalMs, {
    double minDistanceMeters = 0,
    String? iosAccuracy,
    bool? stillProbeBackoffActive,
    int? stillProbeIntervalMs,
    bool? stillProbeAfterVehicle,
  });

  /// iOS: set `CLLocationManager.activityType` (`automotiveNavigation`, `fitness`,
  /// ...) at runtime (drive mode). Android: no-op (true).
  Future<bool> setActivityType(String activityType) async => true;

  /// Android: `FusedLocationProviderClient.flushLocations()` - deliver fixes the
  /// OS is still batching. iOS: no-op (true).
  Future<bool> flushLocations() async => false;

  /// Network transport used for uploads: `wifi`, `ethernet`, `cellular`,
  /// `none` or `unknown`.
  Future<String> networkType() async => 'unknown';

  /// iOS: wrap work in `beginBackgroundTask`/`endBackgroundTask`. Returns the
  /// task id (null when not applicable).
  Future<int?> beginBackgroundTask() async => null;

  /// Ends a background task started with [beginBackgroundTask] (iOS; no-op elsewhere).
  Future<void> endBackgroundTask(int id) async {}

  /// Android 12+: exact alarms (restart after the app was swiped away).
  Future<bool> canScheduleExactAlarms() async => true;

  /// Opens the exact-alarm settings page (Android 12+); false elsewhere.
  Future<bool> openExactAlarmSettings() async => false;

  /// iOS 14+: `requestTemporaryFullAccuracyAuthorization(withPurposeKey:)`.
  /// Returns `full` or `reduced` (Android: `full`).
  Future<String> requestTemporaryFullAccuracy(String purposeKey) async => 'full';

  /// UI -> background isolate: upload the queue now (ignores thresholds).
  Future<bool> flushQueue() async => false;

  /// UI -> background isolate: name the floor you stand on right now.
  Future<bool> calibrateFloor(int floor);

  /// UI -> background isolate command relay. Returns `{accepted: bool}`.
  Future<Map<dynamic, dynamic>> sendNow(Map<String, dynamic> args);

  /// Deletes the persistent upload queue.
  Future<bool> clearQueue();

  /// Background isolate handshake: marks this engine as the background
  /// consumer of raw fixes. Returns `{config, storageDir}`.
  Future<Map<dynamic, dynamic>> backgroundReady();

  /// Background isolate -> UI isolate(s).
  Future<void> publish(Map<String, dynamic> event);

  /// Android Play Integrity (standard request). Returns the token to verify
  /// on your server.
  Future<String> requestIntegrityToken(int cloudProjectNumber, String? requestHash);
}

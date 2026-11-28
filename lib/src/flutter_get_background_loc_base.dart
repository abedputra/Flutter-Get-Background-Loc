import 'dart:async';

import 'filter/location_filter_engine.dart';
import 'models/gnss_warmup.dart';
import 'models/location_config.dart';
import 'models/tracking_preset.dart';
import 'models/location_fix.dart';
import 'models/motion_models.dart';
import 'models/notification_config.dart';
import 'models/status_models.dart';
import 'oem/oem_models.dart';
import 'permission/permission_flow.dart';
import 'platform/flutter_get_background_loc_platform.dart';
import 'sender/payload_builder.dart';

/// UI-side entry point (singleton).
///
/// Architecture (single ownership):
/// native service -> RAW fixes -> **background Dart isolate** (mock heuristics,
/// gating, adaptive EKF, the only HTTP uploader) -> processed fixes and send
/// results -> this UI API. The UI isolate never filters or uploads, so nothing
/// is ever posted twice and everything keeps working with the UI closed.
///
/// ```dart
/// final bgLocation = FlutterGetBackgroundLoc();
/// await bgLocation.ensurePermissions();
/// await bgLocation.startService(
///   config: LocationConfig(send: SendConfig(url: 'https://example.com/loc')),
/// );
/// bgLocation.positionStream.listen(print);
/// ```
class FlutterGetBackgroundLoc {
  /// The shared instance (the class is a singleton).
  factory FlutterGetBackgroundLoc() => _instance;
  FlutterGetBackgroundLoc._();
  static final FlutterGetBackgroundLoc _instance = FlutterGetBackgroundLoc._();

  FlutterGetBackgroundLocPlatform get _platform => FlutterGetBackgroundLocPlatform.instance;

  final _rawController = StreamController<LocationFix>.broadcast();
  final _positionController = StreamController<LocationFix>.broadcast();
  final _filterController = StreamController<FilterResult>.broadcast();
  final _sendController = StreamController<SendResult>.broadcast();
  final _statusController = StreamController<Map<dynamic, dynamic>>.broadcast();
  final _rejectedController = StreamController<RejectedFix>.broadcast();
  final _motionController = StreamController<MotionUpdate>.broadcast();
  final _heartbeatController = StreamController<Heartbeat>.broadcast();
  final _snappedController = StreamController<List<LocationFix>>.broadcast();
  bool _driveMode = false;

  StreamSubscription<Map<dynamic, dynamic>>? _subscription;
  LocationConfig? _config;
  LocationFix? _lastRaw;
  LocationFix? _lastFiltered;
  int _requestSeq = 0;

  /// The config of the last [startService] / [updateConfig] / [setPreset] call (or the one restored from native).
  LocationConfig? get config => _config;

  /// The latest raw fix received from the background isolate (before filtering), null until one arrives.
  LocationFix? get lastRawFix => _lastRaw;

  /// The latest filtered fix received from the background isolate, null until one arrives.
  LocationFix? get lastFilteredFix => _lastFiltered;

  /// Clean, filtered positions (published by the background isolate).
  Stream<LocationFix> get positionStream {
    _ensureListening();
    return _positionController.stream;
  }

  /// Alias of [positionStream].
  Stream<LocationFix> get locationStream => positionStream;

  /// Every raw fix (enriched with mock score/reasons) before filtering.
  Stream<LocationFix> get rawLocationStream {
    _ensureListening();
    return _rawController.stream;
  }

  /// Filter decisions (accepted / warmingUp / rejectedAccuracyNoHdop ...).
  Stream<FilterResult> get filterResultStream {
    _ensureListening();
    return _filterController.stream;
  }

  /// Every raw fix the filter rejected, with the [FilterDecision] and a reason
  /// string (e.g. `hAcc 32.0 m > 15.0 m`). Warm-up fixes are not included.
  /// While rejected, [positionStream] still carries a `held` fix (if enabled).
  Stream<RejectedFix> get rejectedFixStream {
    _ensureListening();
    return _rejectedController.stream;
  }

  /// Motion state machine updates (`still` after the stop timeout, `moving`,
  /// OS activity: walking / vehicle / ...).
  Stream<MotionUpdate> get motionStream {
    _ensureListening();
    return _motionController.stream;
  }

  /// Fixes that received a road-snapped position (`snappedLatitude`,
  /// `snappedLongitude`, `snapConfidence`) from the plugged-in `RoadSnapper`.
  /// Empty unless `LocationConfig.backgroundEntrypoint` runs a snapper in drive mode.
  Stream<List<LocationFix>> get snappedFixStream {
    _ensureListening();
    return _snappedController.stream;
  }

  /// Last known drive-mode state (also in [healthCheck] and [motionStream]).
  bool get driveMode => _driveMode;

  /// Heartbeat of the background isolate (default every 60 s): last fix, age,
  /// quality, motion state.
  Stream<Heartbeat> get heartbeatStream {
    _ensureListening();
    return _heartbeatController.stream;
  }

  /// HTTP results of the background uploader.
  Stream<SendResult> get sendResultStream {
    _ensureListening();
    return _sendController.stream;
  }

  /// Status / error events from native.
  Stream<Map<dynamic, dynamic>> get statusStream {
    _ensureListening();
    return _statusController.stream;
  }

  void _ensureListening() {
    if (_subscription != null) return;
    _subscription = _platform.events.listen(
      _onEvent,
      onError: (Object e) => _statusController.add({'type': 'error', 'message': e.toString()}),
    );
    unawaited(_restoreConfig());
  }

  Future<void> _restoreConfig() async {
    if (_config != null) return;
    try {
      final m = await _platform.getConfig();
      if (m != null && _config == null) _config = LocationConfig.fromMap(m);
    } catch (_) {
      // no native side (tests)
    }
  }

  void _onEvent(Map<dynamic, dynamic> event) {
    switch (event['type']) {
      case 'processed':
        final r = FilterResult.fromMap(event);
        _lastRaw = r.raw;
        _rawController.add(r.raw);
        _filterController.add(r);
        final out = r.output;
        if (out != null) {
          _lastFiltered = out;
          _positionController.add(out);
        } else if (r.held != null && (_config?.indoor.emitHeld ?? true)) {
          _positionController.add(r.held!);
        }
        if (r.rejected) _rejectedController.add(RejectedFix.fromResult(r));
      case 'motion':
        final mu = MotionUpdate.fromMap(event);
        _driveMode = mu.driveMode;
        _motionController.add(mu);
      case 'heartbeat':
        final hb = Heartbeat.fromMap(event);
        _driveMode = hb.driveMode;
        _heartbeatController.add(hb);
      case 'snapped':
        final list = event['fixes'];
        if (list is List) {
          _snappedController.add([
            for (final f in list)
              if (f is Map) LocationFix.fromMap(f),
          ]);
        }
      case 'sendResult':
        _sendController.add(SendResult.fromMap(event));
      default:
        _statusController.add(event);
    }
  }

  /// Start the native service + background isolate.
  ///
  /// When `config.warmUp.autoWarmUpBeforeStart` is true (default **false**) a [warmUpGnss] session
  /// runs first (up to `config.warmUp.timeout`); its outcome is published on [statusStream] as a
  /// `gnssWarmUp` event and the service starts regardless of the outcome.
  Future<bool> startService({LocationConfig config = const LocationConfig()}) async {
    _config = config;
    _ensureListening();
    if (config.warmUp.autoWarmUpBeforeStart) {
      final r = await warmUpGnss();
      _statusController.add({
        'type': 'status',
        'status': 'gnssWarmUp',
        'message': r.success ? 'ok' : (r.reason?.name ?? 'failed'),
        'result': r.toMap(),
      });
    }
    return _platform.startService(config.toMap());
  }

  bool _warmUpRunning = false;

  /// Optional, opt-in GNSS warm-up: runs a short GPS session so the receiver downloads / refreshes
  /// ephemeris and gets a position fix **before** the device goes offline (forest, flight, remote
  /// areas). The next cold start is then much faster. It works without the tracking service and
  /// does not interfere with it when it is running (a separate, short listener is used).
  ///
  /// Never throws: inspect [GnssWarmUpResult.success] and [GnssWarmUpResult.reason]. Requires the
  /// location permission (see [ensurePermissions]); a missing permission is reported as
  /// [GnssWarmUpFailure.permissionDenied] and no dialog is shown. Keep the device outdoors with a
  /// clear sky for a meaningful result.
  ///
  /// Parameters default to `config.warmUp` of the last config, then to the built-in defaults
  /// (60 s, 25 m, no network requirement, assistance refresh on):
  ///  * [timeout] - give up after this long.
  ///  * [targetAccuracyM] - success once a fix is this accurate (metres).
  ///  * [requireNetwork] - fail with [GnssWarmUpFailure.networkUnavailable] when offline.
  ///  * [refreshAssistance] - Android: best-effort request that the OS refreshes assistance data
  ///    first (`force_time_injection`, `force_psds_injection`, `force_xtra_injection`). The OS may
  ///    ignore it; nothing guarantees that data is downloaded. iOS manages assistance data itself.
  Future<GnssWarmUpResult> warmUpGnss({
    Duration? timeout,
    double? targetAccuracyM,
    bool? requireNetwork,
    bool? refreshAssistance,
  }) async {
    if (_warmUpRunning) {
      return GnssWarmUpResult.failure(
        GnssWarmUpFailure.alreadyRunning,
        'A GNSS warm-up is already running',
      );
    }
    _warmUpRunning = true;
    try {
      await _restoreConfig();
      final d = _config?.warmUp ?? const GnssWarmUpConfig();
      var t = timeout ?? d.timeout;
      if (t < const Duration(seconds: 1)) t = d.timeout;
      if (t > const Duration(minutes: 10)) t = const Duration(minutes: 10);
      var acc = targetAccuracyM ?? d.targetAccuracyM;
      if (!(acc > 0)) acc = d.targetAccuracyM;
      final map = await _platform
          .warmUpGnss({
            'timeoutMs': t.inMilliseconds,
            'targetAccuracyM': acc,
            'requireNetwork': requireNetwork ?? d.requireNetwork,
            'refreshAssistance': refreshAssistance ?? d.refreshAssistance,
          })
          .timeout(t + const Duration(seconds: 15));
      if (map.isEmpty) {
        return GnssWarmUpResult.failure(
          GnssWarmUpFailure.error,
          'Empty answer from the native side',
        );
      }
      return GnssWarmUpResult.fromMap(map);
    } on TimeoutException {
      return GnssWarmUpResult.failure(
        GnssWarmUpFailure.timeout,
        'The native side did not answer in time',
      );
    } on Exception catch (e) {
      return GnssWarmUpResult.failure(GnssWarmUpFailure.error, '$e');
    } finally {
      _warmUpRunning = false;
    }
  }

  /// Stops the native service and the background isolate. Returns true when the stop was requested.
  Future<bool> stopService() => _platform.stopService();

  /// Change configuration of a running service (forwarded to the background
  /// isolate).
  Future<bool> updateConfig(LocationConfig config) async {
    _config = config;
    return _platform.updateConfig(config.toMap());
  }

  /// Switch the tracking preset of the running service **without restarting it** (Android: the
  /// location request, GNSS measurement listener and sensors are re-applied in place; iOS falls back
  /// to [updateConfig]). The rest of the current config (notification, send, ...) is kept; the named
  /// arguments override single preset values. `TrackingPreset.custom` applies only the overrides.
  /// The background filter re-warms for a few fixes after a switch.
  ///
  /// Before [startService] this only prepares the config (returns false).
  Future<bool> setPreset(
    TrackingPreset preset, {
    int? intervalMs,
    int? fastestIntervalMs,
    double? distanceFilter,
    bool? enableFullTracking,
    bool? enableGnssMeasurements,
    double? accuracyThresholdMeters,
    LocationPriority? priority,
    MotionConfig? motion,
    IndoorConfig? indoor,
    FilterConfig? filter,
    PowerConfig? power,
  }) async {
    await _restoreConfig();
    final next = (_config ?? const LocationConfig()).withPreset(
      preset,
      intervalMs: intervalMs,
      fastestIntervalMs: fastestIntervalMs,
      distanceFilter: distanceFilter,
      enableFullTracking: enableFullTracking,
      enableGnssMeasurements: enableGnssMeasurements,
      accuracyThresholdMeters: accuracyThresholdMeters,
      priority: priority,
      motion: motion,
      indoor: indoor,
      filter: filter,
      power: power,
    );
    _config = next;
    if (!await _platform.isRunning()) return false;
    return _platform.applyPreset(next.toMap());
  }

  /// The tracking preset of the current config (`balanced` until one is set).
  TrackingPreset get preset => _config?.preset ?? TrackingPreset.balanced;

  /// Replace the foreground-service notification (text, icon, colour, buttons,
  /// templates, ...) **without** restarting tracking. Android: applied at once
  /// and persisted for automatic restarts; iOS: stored only (no notification).
  /// Channel importance is frozen by Android after creation: change
  /// [NotificationConfig.channelId] to apply a new one.
  Future<bool> updateNotification(NotificationConfig notification) =>
      _platform.updateNotification(notification.toMap());

  /// Show your own [title] / [text] in the notification until
  /// [clearNotificationText] is called (e.g. "Trip 12 - 3.2 km"). While a text
  /// override is active the live fix details are not shown. Not persisted.
  Future<bool> setNotificationText({String? title, String? text}) =>
      _platform.setNotificationText({'title': title, 'text': text, 'clear': false});

  /// Return to the configured / live notification text.
  Future<bool> clearNotificationText() =>
      _platform.setNotificationText({'title': null, 'text': null, 'clear': true});

  /// Whether the native tracking service is running right now.
  Future<bool> isRunning() => _platform.isRunning();

  /// A snapshot of the engine's health: permissions, power state, last fix, queue, warnings (see [HealthStatus]).
  Future<HealthStatus> healthCheck() async {
    final m = await _platform.healthCheck();
    final last = _lastFiltered;
    return HealthStatus.fromMap({
      ...m,
      'driveMode': _driveMode,
      if (last?.indoorState != null) 'indoorScore': last!.indoorScore,
      if (last?.indoorState != null) 'indoorState': last!.indoorState!.name,
    });
  }

  /// Last raw fix known by native (survives the UI being closed).
  Future<LocationFix?> getLastKnownFix() async {
    final m = await _platform.getLastFix();
    return m == null ? null : LocationFix.fromMap(m);
  }

  // ---------------------------------------------------------------- permissions

  /// The current location permission level without showing a dialog.
  Future<LocationPermissionStatus> checkPermission() async =>
      LocationPermissionStatus.parse(await _platform.checkPermission());

  /// Shows the system location permission dialog (foreground) and returns the resulting level.
  Future<LocationPermissionStatus> requestPermission() async =>
      LocationPermissionStatus.parse(await _platform.requestPermission());

  /// "All the time" permission. Call after [requestPermission] was granted.
  Future<LocationPermissionStatus> requestBackgroundPermission() async =>
      LocationPermissionStatus.parse(await _platform.requestBackgroundPermission());

  /// Android 13+: asks for the notification permission (the foreground-service notification needs it). iOS: true.
  Future<bool> requestNotificationPermission() => _platform.requestNotificationPermission();

  /// Android: whether the app is exempt from battery optimisation (iOS: always true).
  Future<bool> isIgnoringBatteryOptimizations() => _platform.isIgnoringBatteryOptimizations();

  /// Android: shows the system "ignore battery optimisation" dialog (iOS: true).
  Future<bool> requestIgnoreBatteryOptimizations() => _platform.requestIgnoreBatteryOptimizations();
  // ---- activity recognition / floor calibration ----

  /// Android 10+: ACTIVITY_RECOGNITION runtime permission; iOS: motion permission
  /// (NSMotionUsageDescription). Without it the IMU alone drives the motion state.
  Future<bool> checkActivityRecognitionPermission() =>
      _platform.checkActivityRecognitionPermission();

  /// Android 10+: asks for the activity-recognition permission; iOS: asks for motion access.
  Future<bool> requestActivityRecognitionPermission() =>
      _platform.requestActivityRecognitionPermission();

  /// Tell the barometer which floor you are standing on right now (e.g. lobby =
  /// 3). Following fixes carry `floor = 3 + floors climbed`.
  Future<bool> calibrateFloor(int floor) => _platform.calibrateFloor(floor);

  // ---- Android 12+ restart / batching / iOS accuracy ----

  /// Android 12+: whether the app may schedule exact alarms (used with
  /// `setAlarmClock` to restart the service after a swipe-away). Android < 12
  /// and iOS: true.
  Future<bool> canScheduleExactAlarms() => _platform.canScheduleExactAlarms();

  /// Opens the "Alarms & reminders" special-access screen (Android 12+).
  Future<bool> openExactAlarmSettings() => _platform.openExactAlarmSettings();

  /// Android: deliver the fixes the OS is still batching (`flushLocations`).
  /// Called automatically on stop, motion change and when the UI opens.
  Future<bool> flushLocations() => _platform.flushLocations();

  /// Upload the persistent queue now, ignoring `syncThreshold` /
  /// `maxSyncLatencyMs` (still respects `wifiOnly` / `disableOnCellular`).
  Future<bool> flushQueue() => _platform.flushQueue();

  /// iOS 14+: ask for one-time precise location. [purposeKey] must exist in
  /// `NSLocationTemporaryUsageDescriptionDictionary`. Returns `full` or `reduced`.
  Future<String> requestTemporaryFullAccuracy(String purposeKey) =>
      _platform.requestTemporaryFullAccuracy(purposeKey);

  // ---- OEM battery killers (see OemBackgroundHelper) ----

  /// `PowerManager.isIgnoringBatteryOptimizations` (iOS: true).
  Future<bool> isBatteryOptimizationIgnored() => _platform.isIgnoringBatteryOptimizations();

  /// Shows the system "ignore battery optimization" dialog. Returns true if
  /// already exempt or the screen was launched (does not wait for the answer).
  Future<bool> requestDisableBatteryOptimization() => _platform.requestIgnoreBatteryOptimizations();

  /// The device manufacturer, lower-cased (`xiaomi`, `samsung`, ...; `apple` on iOS).
  Future<String> getManufacturer() => _platform.getManufacturer();

  /// True on vendors with an extra autostart / battery manager (Xiaomi, Oppo, Vivo, ...).
  Future<bool> needsOemAutostart() => _platform.needsOemAutostart();

  /// Opens the vendor autostart page (or app details as fallback).
  Future<OemSettingsResult> openOemAutostartSettings() async =>
      OemSettingsResult.fromMap(await _platform.openOemAutostartSettings());

  /// Opens the system settings page of this app.
  Future<bool> openAppSettings() => _platform.openAppSettings();

  /// Opens the system location settings page.
  Future<bool> openLocationSettings() => _platform.openLocationSettings();

  /// One snapshot of everything that decides whether tracking can work, for
  /// building your own permission UI (see [LocationPermissionFlow] for a
  /// ready-made, fully customisable flow).
  Future<LocationPermissionState> permissionState() async {
    final results = await Future.wait<Object?>([
      checkPermission(),
      _platform.healthCheck(),
      _platform.isIgnoringBatteryOptimizations(),
      _platform.checkActivityRecognitionPermission(),
    ]);
    final status = results[0] as LocationPermissionStatus;
    final health = HealthStatus.fromMap(results[1] as Map<dynamic, dynamic>);
    return LocationPermissionState(
      location: status,
      locationServicesEnabled: health.locationEnabled,
      notificationsEnabled: health.notificationPermission,
      batteryOptimizationIgnored: results[2] as bool,
      activityRecognitionGranted: results[3] as bool,
      preciseLocation: !health.reducedAccuracy,
    );
  }

  /// iOS: reports which location-related `Info.plist` usage strings are
  /// missing from the host app (a missing key crashes or silently disables the
  /// permission prompt). Android: always complete. See [IosUsageDescriptions].
  Future<IosUsageDescriptionReport> checkIosUsageDescriptions() async =>
      IosUsageDescriptionReport.fromMap(await _platform.usageDescriptions());

  /// Convenience: foreground -> notification -> background -> battery.
  Future<LocationPermissionStatus> ensurePermissions({
    bool background = true,
    bool notification = true,
    bool batteryOptimization = true,
  }) async {
    var status = await checkPermission();
    if (!status.isGranted) status = await requestPermission();
    if (!status.isGranted) return status;
    if (notification) await requestNotificationPermission();
    if (background && status != LocationPermissionStatus.always) {
      status = await requestBackgroundPermission();
    }
    if (batteryOptimization && !await isIgnoringBatteryOptimizations()) {
      await requestIgnoreBatteryOptimizations();
    }
    return status;
  }

  // -------------------------------------------------------------------- sending

  /// The JSON body the background uploader would send for [fix].
  Map<String, dynamic> buildPayload(
    LocationFix fix, {
    Map<String, dynamic> extraFields = const {},
  }) => LocationPayloadBuilder.build(
    fix,
    fields: _config?.send?.payload ?? const PayloadConfig(),
    extraFields: {...?_config?.send?.extraFields, ...extraFields},
  );

  /// Ask the background isolate to send now (default: its latest filtered
  /// fix). Goes through the same persistent queue as automatic uploads; the
  /// UI isolate itself never performs HTTP.
  Future<SendResult> sendLocation({
    LocationFix? fix,
    Map<String, dynamic> extraFields = const {},
    Duration timeout = const Duration(seconds: 30),
  }) async {
    _ensureListening();
    final requestId = 'ui-${DateTime.now().microsecondsSinceEpoch}-${_requestSeq++}';
    final answer = _sendController.stream
        .firstWhere((r) => r.requestId == requestId)
        .timeout(
          timeout,
          onTimeout: () => SendResult(success: false, error: 'timeout', requestId: requestId),
        );
    final ack = await _platform.sendNow({
      'requestId': requestId,
      'extraFields': extraFields,
      'fix': fix?.toMap(),
    });
    if (ack['accepted'] != true) {
      unawaited(answer.catchError((_) => SendResult(success: false, requestId: requestId)));
      return SendResult(
        success: false,
        error: ack['error'] as String? ?? 'Background isolate is not running',
        requestId: requestId,
      );
    }
    return answer;
  }

  /// Deletes everything in the persistent upload queue.
  Future<bool> clearQueue() => _platform.clearQueue();

  // ------------------------------------------------------------------ integrity

  /// Android only: Play Integrity API *standard* request. Returns the
  /// integrity token; decode and verify the verdict **on your server**
  /// (Google Play Console / `decodeIntegrityToken`), never on the device.
  /// [requestHash] should bind the token to your request (e.g. a SHA-256 of
  /// the payload). Throws a PlatformException on iOS.
  Future<String> requestIntegrityToken({required int cloudProjectNumber, String? requestHash}) =>
      _platform.requestIntegrityToken(cloudProjectNumber, requestHash);
}

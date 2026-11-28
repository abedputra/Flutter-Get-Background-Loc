# API summary

## Full usage example

Call the permission flow from a widget (it needs a `BuildContext`) **before** `startService`.
The flow shows in-app dialogs, then the system prompts: location → "Allow all the time" →
notifications → activity recognition. If the permission was permanently denied, it offers to
open the app settings. `ensurePermissions()` is a headless alternative (system prompts only, no
in-app dialogs) and does not replace the flow.

```dart
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';

final bgLocation = FlutterGetBackgroundLoc();

// 1. Permissions (from a State / widget that has a BuildContext)
final perm = await LocationPermissionFlow.run(context, appName: 'My App');
if (!perm.completed) {
  // The user cancelled, or location is not "Allow all the time" yet.
  return;
}

// 2. Start the service (native + background Dart isolate)
await bgLocation.startService(
  config: LocationConfig(
    intervalMs: 1000,
    enableFullTracking: true,        // no GNSS duty cycling (Android 12+)
    accuracyThresholdMeters: 15.0,   // hAcc gate when HDOP is available
    notification: const NotificationConfig(
      title: 'Tracking active',
      text: 'Location is sent to the server',
    ),
    send: const SendConfig(
      url: 'https://api.example.com/v1/locations',
      headers: {'Authorization': 'Bearer <token>'},
      extraFields: {'driverId': 'D-01'},
      intervalMs: 10000,             // send every 10 s
      mode: SendMode.dart,           // default; handled by the background isolate
    ),
  ),
);

// 3. Listen to the cleaned position (processed by the background isolate)
bgLocation.positionStream.listen((fix) {
  print('Position: ${fix.latitude}, ${fix.longitude} ±${fix.accuracy} m');
  print('Speed: ${fix.speedKmh} km/h, quality ${fix.quality?.name}');
  print('Mock: OS flag ${fix.mockByOsFlag}, heuristic score ${fix.mockScore}, ${fix.mockReasons}');
  print('Indoor: ${fix.indoorLikely} (${fix.indoorReasons})');
  print('Satellites: ${fix.usedInFix}/${fix.satellites}, HDOP ${fix.hdop}, C/N0 ${fix.cn0}');
});

// Raw data and filter rejection reasons
bgLocation.rawLocationStream.listen((raw) {});
bgLocation.filterResultStream.listen((r) => print(r.decision)); // rejectedSpeedJump, ...

// 4. Send manually now: relayed to the background isolate (one upload path)
final result = await bgLocation.sendLocation(extraFields: {'event': 'checkpoint'});

// 5. Health check
final health = await bgLocation.healthCheck();
print(health.backgroundIsolateRunning);
print(health.warnings);

// 6. Stop
await bgLocation.stopService();
```

When the app is opened again while the service is still running, just listen to `positionStream`
again; the UI reconnects and the background isolate keeps running.

## Public API


| API | Description |
|---|---|
| `startService({config})` / `stopService()` / `updateConfig(config)` | Control the service (+ background isolate) |
| `setPreset(TrackingPreset, {overrides})` / `LocationConfig.forPreset(...)` / `preset` | Battery / accuracy presets, switched live without a restart |
| `warmUpGnss({timeout, targetAccuracyM, requireNetwork, refreshAssistance})` | Optional GNSS warm-up before going offline (`GnssWarmUpResult`) |
| `LocationConfig.warmUp` (`GnssWarmUpConfig`) | Optional `autoWarmUpBeforeStart` (default off) |
| `HealthStatus.lastGnssFixAt` / `gnssDataAge` / `isGnssDataStale()` | Age of the last real GNSS fix (warn when stale, e.g. > 4 h) |
| `isRunning()` / `healthCheck()` | Status & diagnostics (`backgroundIsolateRunning`, `imuActive`, …) |
| `positionStream` (`locationStream`) | Filtered fixes (from the background isolate) |
| `rawLocationStream` / `filterResultStream` | Raw data + mock score & filter decisions |
| `sendResultStream` / `statusStream` | Send results & native events |
| `sendLocation({fix, extraFields, timeout})` / `buildPayload(fix)` | Manual send (relay) & payload |
| `clearQueue()` | Empty the persistent queue |
| `requestIntegrityToken({cloudProjectNumber, requestHash})` | Play Integrity token (Android) |
| `checkPermission()` / `requestPermission()` / `requestBackgroundPermission()` | Location permission |
| `requestNotificationPermission()` / `ensurePermissions()` | Other permissions |
| `isBatteryOptimizationIgnored()` / `requestDisableBatteryOptimization()` | Battery-optimisation exemption (old aliases remain) |
| `getManufacturer()` / `needsOemAutostart()` / `openOemAutostartSettings()` | OEM helpers (Android) |
| `OemBackgroundHelper.ensureBackgroundPermission(context, …)` | Battery permission + vendor guide dialog (+ `resetGuide()`) |
| `snappedFixStream` / `driveMode` | Road-snapped fixes (needs a `RoadSnapper`), last known drive-mode state |
| `runFlutterGetBackgroundLoc({roadSnapper})` | Call from your own background entry point (`backgroundEntrypoint`) |
| `rejectedFixStream` / `motionStream` / `heartbeatStream` | Rejected fixes + reason, motion state (`still`/`moving`), heartbeat |
| `checkActivityRecognitionPermission()` / `requestActivityRecognitionPermission()` | Activity recognition / Motion & Fitness permission |
| `calibrateFloor(floor)` | Calibrate the floor number (barometer reference) |
| `BackgroundLocationDisclosure.requestWithDisclosure(context, …)` | Play disclosure → location → background permission |
| `LocationPermissionFlow.run(context, texts:, promptBuilder:, skip:)` | Customisable full permission flow |
| `permissionState()` / `checkIosUsageDescriptions()` | Granular permission snapshot / iOS `Info.plist` check |
| `updateNotification(config)` / `setNotificationText(...)` / `clearNotificationText()` | Change the notification while tracking |
| `canScheduleExactAlarms()` / `openExactAlarmSettings()` | Exact alarms (Android 12+ restart) |
| `flushLocations()` / `flushQueue()` | Deliver the OS batch / upload the queue now |
| `requestTemporaryFullAccuracy(purposeKey)` | iOS: temporary precise accuracy (`full`/`reduced`) |
| `FlutterGetBackgroundLocPlugin.registerBackgroundRefresh(identifier:)` (Swift) | Optional: BGAppRefreshTask queue retry |
| `openAppSettings()` / `openLocationSettings()` / `getLastKnownFix()` | Utilities |
| `FlutterGetBackgroundLocPlugin.restoreOnLaunch()` (Swift) | Resume tracking on iOS relaunch |

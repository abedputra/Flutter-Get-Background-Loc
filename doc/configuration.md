# Features & configuration


Every feature can be switched on or off from `LocationConfig`; a disabled feature **starts nothing**
(no sensor listener, no timer, no field in the output). Defaults are chosen to be safe for
production; everything not marked "off" is on.

| Feature | Flag | Default | Platform | Disabled means |
|---|---|---|---|---|
| Background tracking service | `startService` / `stopService` | – | Android, iOS | – |
| Automatic upload | `send` (`null` = off), `send.mode: SendMode.none` | **off** (`send == null`) | both | no uploader, no queue, no HTTP |
| Upload payload groups | `send.payload: PayloadConfig(speed, bearing, altitude, gnss, imu, mock, indoor, motion, barometer, device, quality, snap)` | all `true` | both | those keys are not in the JSON |
| Upload queue limits / retry | `send.maxQueueSize`, `retryBaseMs`, `retryMaxMs`, `timeoutMs` | 5000 / 5 s / 5 min / 15 s | both | – |
| Wi-Fi-only / no-cellular upload | `send.wifiOnly`, `send.disableOnCellular` | `false` | both | queue grows until allowed |
| Upload batching | `send.syncThreshold`, `send.maxSyncLatencyMs`, `send.batchSize` | 1 / 0 / 1 | both | one record per request |
| Still-gating of uploads | `send.stillOnlyIfMoved`, `stillMoveMeters`, `stillHeartbeatMs` | `true` / 25 m / 5 min | both | every fix is uploaded |
| Keep-alive HTTP client | `send.keepAlive` | `true` | both | one connection per request |
| Record ids (dedup/order) | `send.recordIds` | `true` | both | no `uuid` / `seq` |
| GNSS status (satellites, C/N0, HDOP, Doppler) | `enableGnssStatus` | `true` | Android | no GNSS listener; fields stay `null`, gating uses accuracy |
| Full GNSS tracking | `enableFullTracking` | `true` | Android 12+ | chipset may duty-cycle |
| IMU (accelerometer RMS) | `enableImu` | `true` | both | no sensor; IMU mock check and `imuStill` are inactive |
| Mock-location info | `mock.enabled` (and `mock.*` thresholds) | `true` | both | no OS-flag read, no heuristics, no `mock*` info |
| Indoor detection | `indoor.enabled` | `true` | both | no score/reasons, old strict gating |
| Indoor score + state (0.11.0) | `indoor.robust.enabled` | `false` | both | legacy `indoorLikely` only, no `indoorState` |
| Activity recognition | `motion.enableActivityRecognition` | `true` | both | not registered; IMU/speed drive the state machine |
| Low-power while still | `motion.balancedWhileStill`, `motion.stillIntervalMs`, `motion.stillMinDistanceMeters` | `true` / 30 s / 20 m | both | priority never changes |
| Low-power silence probe (0.11.0) | `motion.stillProbeIntervalMs` (0 = off), `motion.stillProbeDurationMs` | 120 s / 20 s | Android | low power ends only on motion evidence or the provider watchdog |
| Leave the parked anchor on an outward trail (0.11.0) | `indoor.anchorTrailExitEnabled` (+ `anchorTrailMinFixes`, `anchorTrailMinStepMeters`, `anchorTrailFarStepMeters`, `anchorTrailMaxAccuracyMeters`) | `true` (3 / 2 m / 50 m / 20 m) | both | the anchor is left only on IMU / activity / Doppler motion |
| Barometer / floors | `barometer.enabled` | `true` | both | no sensor, altitude/floor fields `null` |
| Wi-Fi radio state | `readWifiState` | `true` | Android | `wifiOn` never read (`null`) |
| Battery level | `readBattery` | `true` | both | never read (`null`) |
| Heartbeat | `heartbeat.enabled`, `heartbeat.upload` | `true` / `false` | both | no timer, no event |
| Short dispatch wake lock | `power.dispatchWakeLockMs` (0 = off) | 10 s | Android | no wake lock |
| Long wake lock | `useWakeLock` | `false` | Android | – |
| Location batching | `power.locationBatching` | `true` | Android | fixes delivered one by one |
| Restart after swipe | `restartOnTaskRemoved` | `true` | Android | service ends with the task |
| Keep-alive restart alarm | `restart.keepAliveMs` (0 = off) | 15 min | Android | no alarm armed |
| Alarm-clock style restart | `restart.useAlarmClock` | `true` | Android | `setExactAndAllowWhileIdle` instead |
| Resume notification | `restart.resumeNotification` | `true` | Android | restart failure is silent |
| Start on boot | `startOnBoot` | `false` | Android | – |
| Re-post dismissed notification | `notification.repostOnDismiss` | `true` | Android | – |
| Notification look & buttons | `notification.*` (icons, colour, importance, templates, tap action, `actions`) | built-in look | Android | built-in look; see [Customization](customization.md#customization) |
| iOS significant changes / geofence | `ios.useSignificantChanges`, `ios.useRegionMonitoring` | `true` | iOS | no relaunch after force-quit |
| iOS background activity session | `ios.useBackgroundActivitySession` | `true` | iOS 17+ | – |
| iOS activity type | `ios.activityType` | `otherNavigation` | iOS | – |
| Drive-mode detection | `drive.enabled` (+ `drive.useActivity`, thresholds) | `true` | both | no detector; `driveMode` stays `false`; nothing below applies |
| Vehicle EKF model (drive mode only) | `drive.vehicleModel` | `true` | both | drive mode is reported, the normal EKF model is used |
| iOS activity type while driving | `ios.driveActivityType` (`null` = never switch) | `automotiveNavigation` | iOS | `ios.activityType` is never changed |
| Drive elasticity (speed-proportional upload distance) | `filter.driveElasticity` | `true` | both | every fix is uploaded in drive mode |
| Road snapping | a `RoadSnapper` via `backgroundEntrypoint` | **off** (no snapper) | both | no map-matching code, no network, no `snapped*` keys |
| Snapped keys in the payload | `send.payload.snap` | `true` | both | `snappedLatitude/Longitude/snapConfidence` not uploaded |
| Play Integrity token | `requestIntegrityToken()` (on demand) | not called | Android | nothing runs |
| OEM autostart guide | `OemBackgroundHelper.ensureBackgroundPermission()` (on demand) | not called | Android | – |

```dart
LocationConfig(
  // A minimal, battery-friendly configuration: no sensors besides the location source.
  enableImu: false,
  enableGnssStatus: false,
  readWifiState: false,
  readBattery: false,
  mock: MockConfig(enabled: false),
  indoor: IndoorConfig(enabled: false),
  motion: MotionConfig(enableActivityRecognition: false),
  barometer: BarometerConfig(enabled: false),
  heartbeat: HeartbeatConfig(enabled: false),
  restart: RestartConfig(keepAliveMs: 0),
  send: SendConfig(
    url: 'https://api.example.com/v1/locations',
    payload: PayloadConfig(gnss: false, imu: false, mock: false, indoor: false, barometer: false),
  ),
)
```

Switches that disable a *sensor* are listed in the first column group; `PayloadConfig` only shapes the
uploaded JSON (the in-app streams still carry every field the platform produced). If you disable
`motion.enableActivityRecognition` and do not need the permission, remove it from your app manifest
(see [Removing permissions you do not use](platform-setup.md#removing-permissions-you-do-not-use)).

## Send modes

| Mode | Description |
|---|---|
| `SendMode.dart` (default) | The background Dart isolate filters and uploads. Works with the UI closed (Android: while the service lives; iOS: while tracking / after relaunch). Persistent queue. |
| `SendMode.none` | No automatic upload; `sendLocation()` can still be used. |

`SendMode.native` (0.1.x) was **removed**; the old value `'native'` is read as `dart`.

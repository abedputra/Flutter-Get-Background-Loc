# Presets, motion & power

## Tracking presets

One switch for the battery / accuracy trade-off. Pick a preset when you build the config, or change it
while the service runs (no restart):

```dart
// at start
await FlutterGetBackgroundLoc().startService(
  config: LocationConfig.forPreset(TrackingPreset.powerSaver, base: myConfig),
);

// later, live: the fused request, the GNSS measurement listener and the sensors are re-applied in place
await FlutterGetBackgroundLoc().setPreset(TrackingPreset.highAccuracy);

// a preset plus individual overrides (or `TrackingPreset.custom` = only your values)
await FlutterGetBackgroundLoc().setPreset(TrackingPreset.balanced, intervalMs: 2000, distanceFilter: 3);
```

The active preset is reported in `healthCheck()` (`HealthStatus.preset`), in the `presetChanged` status event,
in every heartbeat and in every fix (`LocationFix.preset`, payload group `quality`).

| Preset | Priority / rate | GNSS measurements | Still / anchored | Expected accuracy | Battery |
|---|---|---|---|---|---|
| `powerSaver` | balanced power, 30 s / 25 m, batching | off | sparse (60 s / 50 m) | ~20-50 m | lowest |
| `balanced` (default) | high, 1 s while moving | on while moving, paused while still | balanced priority, 30 s / 20 m | ~3-15 m (10-30 m indoors) | medium |
| `highAccuracy` | high, 1 s, full tracking, no batching | always on | never drops to low power | best the receiver can give | highest |
| `custom` | your values | your values | your values | - | - |

**The values are indicative.** They come from one mid-range Android test phone (short per-preset runs, see
[Benchmarks](benchmarks.md)) and from the preset design, not from a long per-preset battery study. They depend
on the device, the sky view, the network and the battery gauge; measure on your own hardware with the preset you
plan to ship.

## Power, batching & restart

Findings from studying `geolocator`, `location`, `background_locator_2`, `flutter_foreground_task`,
`flutter_background_service` and Transistorsoft.

### Wake lock
`LocationConfig.useWakeLock` is **off** by default. The service normally takes a **short** wake lock
`acquire(PowerConfig.dispatchWakeLockMs = 10000)` each time a batch of fixes is forwarded to the
background isolate. The long lock is opt-in (`useWakeLock: true`, raw GPS mode) and **always has a
timeout** (`PowerConfig.wakeLockTimeoutMs`, default 10 min; the 60 s watchdog re-acquires it).

### Restart on Android 12+/14
- The manifest declares `SCHEDULE_EXACT_ALARM` (special permission granted by the user in *Alarms &
  reminders*; denied by default on Android 13+). `USE_EXACT_ALARM` is **deliberately not** declared:
  Google Play restricts it to alarm/calendar apps. Explain the use of `SCHEDULE_EXACT_ALARM`
  (restarting tracking after the system stopped it) in Play Console.
- API: `canScheduleExactAlarms()` and `openExactAlarmSettings()`.
- When allowed, restart uses `AlarmManager.setAlarmClock` (Doze-exempt, may start an FGS from the
  receiver; Android shows an alarm icon; disable with `RestartConfig(useAlarmClock: false)` →
  `setExactAndAllowWhileIdle`). Without the permission: `setAndAllowWhileIdle`.
- **Before scheduling**, `ACCESS_BACKGROUND_LOCATION` and (exact alarms allowed **or** battery
  optimisation ignored) are checked. When blocked (or refused by the OS:
  `ForegroundServiceStartNotAllowedException`, `SecurityException`): status **`restartBlocked`** plus a
  **"Tap to resume tracking"** notification (`RestartConfig.resumeTitle/resumeText`) that restarts the
  service when tapped (a notification tap is a user interaction, so starting an FGS is allowed).
  `healthCheck()` includes `restartBlocked` and `canScheduleExactAlarms`.
- **Keep-alive alarm (0.5.3).** On real HyperOS hardware a hard kill (`SIGKILL`, `am crash`, an OEM
  task killer) was *not* recovered by `START_STICKY`. While tracking, `RestartConfig.keepAliveMs`
  (default 15 min, `0` = off) keeps one `setExactAndAllowWhileIdle` alarm armed that the running service
  keeps sliding forward; it only fires after the process died. Cancelled by `stopService()`.

### Location batching (Android)
`PowerConfig.locationBatching` → `setMaxUpdateDelayMillis(interval × maxUpdateDelayFactor)` (factor
10–60, capped by `maxUpdateDelayCapMs`) **while STILL** or when `send.intervalMs ≥ 30 s`. A batch is
sorted by timestamp natively; in Dart, fixes older than the last EKF update are dropped
(`FilterDecision.rejectedStale`). `flushLocations()` is called automatically on stop, on priority /
motion-state changes and when the UI opens (it is also public API). IMU/barometer data is attached
only to the newest fix of a batch.

### Low power while still
While STILL (`MotionConfig`, default `balancedWhileStill: true`): Android *balanced* priority,
interval `stillIntervalMs` (30 s), `setMinUpdateDistanceMeters(stillMinDistanceMeters = 20)` +
batching; iOS `desiredAccuracy = stillIosAccuracy` (`hundredMeters`) and `distanceFilter =
stillMinDistanceMeters`. **Updates are never stopped**, only made sparse (so no fixes arrive while the
phone is parked). Moving: back to high accuracy at `intervalMs` (1 s). The watchdog does not restart the
provider merely because it is silent in this mode.

### Location switched off & notification swiped away (Android)
- `PROVIDERS_CHANGED_ACTION` / `MODE_CHANGED_ACTION`: status `locationDisabled` / `locationEnabled`,
  the watchdog stops restarting while GPS is off, the notification text changes ("Location is off -
  turn on GPS so tracking can continue") and the provider is re-registered when GPS comes back.
- Android 14 allows FGS notifications to be swiped away: `deleteIntent` re-posts the notification
  (`NotificationConfig.repostOnDismiss`, default true) and emits status `notificationDismissed`.

### Background isolate
The entry point does **not** call `DartPluginRegistrant.ensureInitialized()` (since 0.5.1): the isolate
is the *root isolate* of a headless `FlutterEngine`, and Flutter's docs forbid that call there
(release crashes, e.g. flutter_background_service #375/#428). Plugins still register through the
engine: on Android the `FlutterEngine(context)` constructor registers the app's plugins; on iOS
`BackgroundEngine` registers this plugin (other plugins: `setPluginRegistrantCallback`).

### iOS: background task & BGAppRefreshTask
Every queue flush is wrapped in `beginBackgroundTask` / `endBackgroundTask` natively. Optional
`BGAppRefreshTask` that retries the queue:

```xml
<key>BGTaskSchedulerPermittedIdentifiers</key>
<array><string>com.example.app.refresh</string></array>
<!-- UIBackgroundModes already contains: location, fetch -->
```
```swift
// AppDelegate.didFinishLaunchingWithOptions, BEFORE return
FlutterGetBackgroundLocPlugin.registerBackgroundRefresh(identifier: "com.example.app.refresh")
```
iOS decides the timing (usually ≥ 15 minutes, not guaranteed).

### iOS reduced accuracy
`requestTemporaryFullAccuracy('Navigation')` (the key must exist in
`NSLocationTemporaryUsageDescriptionDictionary`) returns `full` / `reduced`. Fixes with *approximate
location* carry `reducedAccuracy: true` and are always `coarse` regardless of hAcc.

### First fix (Android)
`setMaxUpdateAgeMillis(0)` (no cached location for the EKF) and `setWaitForAccurateLocation(true)` on
start; the wait is capped at 30 s / the first fix, then the request is re-registered without waiting.

### MSL altitude & iOS 17
Android 14+: `altitudeMsl` / `altitudeMslAccuracy` (`Location.getMslAltitudeMeters`) on fixes and
payloads. iOS 17+: `IosConfig.useBackgroundActivitySession` (default true) holds a
`CLBackgroundActivitySession` for **While Using** users (created only when started in the foreground).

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

With `balancedWhenAnchored: true` the same low-power mode is also used while the stationary anchor
is held, before the `stopTimeoutMs` still. From 0.13.5 the decision is
`LocationPipeline.lowPowerDecision(ts)` (pure, also logged by the replay tool as the `power` column):

| Setting (0.13.5) | Default | Effect |
|---|---|---|
| `motion.anchoredLowPowerDelayMs` | 90 s | anchored low power starts only once the anchor, or the stillness without motion evidence, is this old (a gap reset that re-forms the anchor mid-stop does not restart the delay; 0 = at once, the earlier behaviour). Short stops (lights, parking lots) keep 1 Hz, so a slow creep is followed. 4 Dec 21:04 WIB: low power came 21 s into a stop, the creep fixes that followed were sparse and rejected, and 80 m was dropped across the next GNSS gap. |
| `motion.highAccuracyOnAnchorExit` | `true` | while anchored (state not still), a raw fix outside the anchor's exit radius returns to high accuracy for `highAccuracyBoostMs`; the fix itself is still judged by the anchor hold, so a lone bad fix costs one boost window and no distance. |
| `motion.highAccuracyOnMovingDoppler` | `true` | in the still / low-power mode, one usable GNSS speed sample ≥ max(`gnssMovingSpeedMps`, `highAccuracyBoostMinSpeedMps`) returns to high accuracy (1 Hz) for `highAccuracyBoostMs`. The motion state does **not** change: leaving still still needs `gnssSpeedMinFixes` samples and the configured wake corroboration, so still = 0 m is unchanged; only the next samples come at 1 Hz instead of every ~14-30 s. 4 Dec 21:39 WIB: the car left at 21:39:34 with 2.2 m/s fixes at the still cadence and the first moving point came 29.7 s later. |
| `motion.highAccuracyBoostMinSpeedMps` | 2.0 m/s | minimum speed for the Doppler boost (indoor still phones reported 1.0-1.3 m/s). |
| `motion.highAccuracyBoostMs` | 30 s | how long a boost holds high accuracy after its last trigger. |

Estimated cost on the recorded days (replayed decisions on the recorded cadence, so approximate;
battery drain itself was not measured): the share of the session in low power stays within one
percentage point on the five drives, drops from 54.6 % to 50.6 % on the 29 Nov 11:01 still session
and from 59.3 % to 46.5 % on the treadmill session (Doppler boost on treadmill speeds). Set
`anchoredLowPowerDelayMs: 0` and the boosts to `false` for the earlier behaviour.

### Stationary lock (0.12.0)

Once the motion state is `still` (no motion evidence for `motion.stopTimeoutMs`, default 3 min) the
last published point is **pinned** (`motion.stationaryLockEnabled`, default `true`). New raw fixes
are not published; they are re-emitted as `FilterDecision.pinned` / `quality = held`. GNSS
displacement is ignored for *leaving* still (it can still reset the stop-timeout window if the state
is not yet `still`, so a drive that started before the timeout does not freeze).

The device leaves still only on corroborated evidence:

- a moving OS activity (`walking`, `running`, `vehicle`, `bicycle`, `onFoot`, …) sustained for
  `motion.motionTriggerDelayMs` (default 3 s). A return to `still` before the delay cancels the wake.
  `0` = no delay. The delay applies only when already still.
- sustained IMU RMS above `imuMotionRms` (`stationaryWakeOnImu`, default `true`);
  From 0.13.4, after a still of at least `filter.imuOnlyWakeMinStillMs` (3 min), an
  IMU-only wake does not publish a jump larger than the lock-release near radius
  until activity recognition or Doppler confirms within `imuOnlyWakeConfirmMs`
  (10 s). Set `filter.imuOnlyWakeSecondSourceEnabled` to `false` to turn this off.
- GNSS Doppler speed at or above `gnssMovingSpeedMps` for `gnssSpeedMinFixes` consecutive fixes,
  typically after a still-probe wake (`stationaryWakeOnDoppler`, default `true`). From 0.13.1:
  - Doppler is ignored for `dopplerWakeIgnoreAfterAcquireMs` (10 s) after a GNSS (re-)acquisition
    (a fix more than `dopplerAcquireGapMs`, 5 s, after the previous one) while locked: the first
    seconds of a still probe often report 1–5 m/s on a phone that is not moving;
  - with `stationaryDopplerWakeRequiresImu` (default `true`) Doppler needs corroboration while
    locked: IMU RMS ≥ `dopplerWakeImuMinRms` (1.5 m/s², above treadmill / desk vibration), a moving
    activity (walking, running, on bicycle, in vehicle — also while it is waiting for
    `motionTriggerDelayMs`), or Doppler moving for `dopplerWakeSustainedMs` (20 s; `0` = off) so a
    smooth vehicle without IMU motion or activity recognition still wakes;
  - the source of the last wake is published as `MotionUpdate.wakeSource` and
    `LocationFix.wakeSource` (`imu`, `doppler`, `activity`, `displacement`, `geofence`).

  From 0.13.4 a Doppler sample is trusted when its speed accuracy is at or
  below `gnssSpeedMaxAccuracyMps` (default **1.5 m/s**, was 1.0) or when
  `speed / speedAccuracy` is at least `gnssSpeedMinRatio` (default 3.0; `0` disables
  the ratio path). A field run had a median speed accuracy of 1.2 m/s, so the 1.0 cap
  ignored most samples. From 0.13.5 that cap applies to *moving* evidence only: a sample
  below `gnssStillSpeedMps` votes still only when its speed accuracy is at most
  `gnssStillSpeedMaxAccuracyMps` (default **1.0 m/s**, no ratio path). On 3 Dec 2026
  `0 m/s ± 1.2-1.4` readings at two real departures kept the lock for 14-20 s; with the
  split cap the replayed lag is 3.6 s and -0.4 s. Set the still cap equal to
  `gnssSpeedMaxAccuracyMps` for the 0.13.4 behaviour.
- a large-radius / geofence-style fallback (`stationaryGeofenceFallbackEnabled`, default `true`;
  `stationaryRadiusMeters` 150 m; `stationaryRadiusMinFixes` 2) **only** when activity recognition is
  disabled, denied, failed, or silent for `activityStartupGraceMs` (60 s) / `activityWatchdogMs`.
  From 0.13.0 a *start-in-still* path (`motion.startupStillEnabled`) enters `still` as soon as
  activity recognition says `still` (confidence ≥ `startupStillMinConfidence`, default 80) and the
  IMU has been still for `startupStillMinImuWindows` (2) windows, without waiting for the 3-minute
  stop timeout. From 0.13.5 this shortcut is start-only (`motion.startupStillStartOnly`, default
  **`true`**): once the trip has shown accepted moving evidence (any GNSS or activity motion, or an
  IMU wake while locked) a stop waits for `stopTimeoutMs` as before 0.13.0. Before that the shortcut
  also fired at mid-trip stops (still 1 s after the car stopped on 3 Dec), which made the
  probe sparse at the next departure. A *startup publish hold* (`startupHoldEnabled`, 15 s) then keeps a wandering trail
  from being published. After a wake, a *lock-release gate* (see the filtering page) must pass
  before a point off the pin is published. A *provisional initial location*
  (`filter.initialFixEnabled`) may still be published quickly at Start from a coarse fix (up to
  100 m) and later refined; that refine hop does not leave still or add to the odometer. Real
  movement still needs a corroborated AR / IMU / Doppler wake plus the release gate.
  Implied speed from the pin must be at least walking pace and at most `filter.maxImpliedSpeedMps`,
  so an indoor teleport cannot take this path.

  The engine reads the lock *before* a fix's IMU / Doppler update, so the wake that fix
  causes still arms the release gate. Before 0.13.5 the background `LocationPipeline`
  updated the motion tracker first (for the indoor scorer), so on a phone a wake could
  skip the gate and the pin-release hop was odometered (8.0 m on a treadmill replay whose
  engine-only replay showed 0 m). From 0.13.5 the pipeline calls
  `LocationFilterEngine.primeFix` before the motion update; no setting is needed.

See also [Filtering](filtering.md#stationary-lock--implied-speed).

### Activity recognition (0.12.0)

Android uses both the Activity Recognition **Transition** API and periodic **activity updates**
(`motion.activityRecognitionIntervalMs`, default 10 s; `0` = transitions only). Transitions report
only a *change* of activity: if the phone is already still when tracking starts and stays still, no
transition is ever delivered, `activity` stays `null`, and the watchdog would keep re-registering.
Updates deliver the current activity with a confidence (0–100) even when nothing changes. Registration
uses an explicit `PendingIntent` (`FLAG_MUTABLE` on Android 12+) and non-exported receivers; permission
checks and failures are logged (`FgblActivity` log tag) and forwarded as `activityStatus` events.
iOS continues to use `CMMotionActivityManager`.

The activity watchdog (`motion.activityWatchdogMs`, default **180 s** since 0.13.0; was 600 s)
re-registers when updates and transitions are both silent. `activityWatchdogBackoffEnabled`
(default `true`) doubles that silent interval up to `activityWatchdogMaxMs` (15 min). If the last
activity was `still` at or above `activityKeepaliveMinConfidence` (80), the first quiet stretch
does **not** mark activity recognition dead and does not arm the geofence fallback until
`activityDeadAfterSilentCycles` (2) silent cycles. A later update clears that dead state.

### Still probe (Android)

While the low-power request is active, `motion.stillProbeIntervalMs` (default 120 s; `0` = off) starts
a short high-accuracy request of `stillProbeDurationMs` (default 20 s). The probe stays **on** by
default. It exists so a drive-away can produce Doppler / accurate fixes when the fused provider is
silent at balanced priority. **The probe cannot declare the device moving by itself** (0.12.0): when
it ends, the request returns to balanced / low power unless a corroborated wake has already left
still. `leavingAnchor` also no longer raises accuracy on its own (`indoor.leavingAnchorMinFixes`,
default 3, is only a diagnostic flag).

From 0.13.0, `motion.stillProbeBackoffEnabled` (default `true`) grows that interval exponentially
up to `stillProbeMaxIntervalMs` (15 min) while the device is stationary-locked, activity recognition
is confidently still, and the IMU is still. The interval resets to 120 s on a corroborated wake,
a moving activity, IMU motion, or a dead AR source. Status events include `intervalMs` and
`nextIntervalMs`.

From 0.13.3 the probe is also armed with `AlarmManager` (the `Handler` callback alone is deferred
while the CPU is in Doze). `setAndAllowWhileIdle` is throttled in Doze — typically no more than
about once every 9 minutes — so a 120 s interval is not guaranteed while the device sleeps.
From 0.13.4, `motion.stillProbeUseExactAlarm` (default `true`) uses
`setExactAndAllowWhileIdle` when `SCHEDULE_EXACT_ALARM` is granted (`AlarmManager.canScheduleExactAlarms`),
and falls back to `setAndAllowWhileIdle` when it is not, or if setting an exact alarm fails.
Set `false` to always use the inexact API. From 0.13.4 that alarm is delivered to a
non-exported `StillProbeReceiver`, not by starting `LocationService` directly:

- if the foreground service is already running, the receiver delivers `ACTION_STILL_PROBE` to it;
- if tracking should still be running (`wasRunning`) but the process has died, the receiver starts
  the foreground service (which always calls `startForeground` before the probe runs);
- if the user has stopped tracking, the receiver does nothing and does not start the service.

This avoids Android 8+ killing a cold-started service that had not reached `startForeground`.
A leftover 0.13.3 service-targeted alarm is cancelled when a new probe is scheduled.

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

## Unreleased

* Docs: the README is now short (install, quick start, presets, links); the details moved to pages
  under [`doc/`](https://github.com/abedputra/Flutter-Get-Background-Loc/tree/main/doc). Installation
  now uses `flutter pub add flutter_get_background_loc`.

## 0.11.1

* **No Material import in the package.** `package:flutter/material.dart` is deprecated since Flutter 3.50
  (pub.dev static analysis reported it as 3 issues). The built-in dialogs of
  `LocationPermissionFlow`, `BackgroundLocationDisclosure` and `OemBackgroundHelper` (`OemGuideDialog`)
  are now built with `package:flutter/widgets.dart` only, so they work the same in apps that use the
  legacy Material library, `material_ui` or `cupertino_ui`, and the package gains no new dependency.
  The look follows the calling context (text style from `DefaultTextStyle`, accent from
  `DefaultSelectionStyle`, which `MaterialApp` sets to the primary color). The existing `builder` /
  `promptBuilder` hooks still let an app show its own dialogs.
* Tests and the example app use `package:material_ui` (dev dependency / example dependency only).
* New test: the disclosure dialog works under a plain `WidgetsApp` without any Material ancestor.
* GitHub Actions: CI (format, analyze, test, publish dry run) and tag-based publishing to pub.dev;
  README "Releasing" section and screenshots.
* Docs: README badges (pub version, pub points, likes, platforms, CI, license, flutter_lints) and a demo
  video at the top (animated preview linking to `doc/videos/demo.mp4` on GitHub).

## 0.11.0

Optional GNSS warm-up ("offline readiness"). Fully opt-in: nothing changes unless you call it.

* **`FlutterGetBackgroundLoc.warmUpGnss({timeout, targetAccuracyM, requireNetwork, refreshAssistance})`**
  runs a short GPS session and returns a **`GnssWarmUpResult`** (`success`, `reason` as
  `GnssWarmUpFailure`, `timeToFirstFix`, `accuracyMeters`, `satellitesVisible` / `satellitesUsed`,
  `networkAvailable`, `assistance`, `fixesReceived`, `trackingWasRunning`, ...). It never throws, needs no
  tracking service and does not interfere with a running one. A missing permission is a clear
  `permissionDenied` / `preciseLocationRequired` result; no dialog is shown.
* **Android**: `GPS_PROVIDER` session + `GnssStatus` callback (satellites, OS time-to-first-fix). Optional
  best-effort assistance refresh via `sendExtraCommand` (`force_time_injection`, `force_psds_injection`,
  legacy `force_xtra_injection`), guarded by try/catch and by the normal permission
  `ACCESS_LOCATION_EXTRA_COMMANDS`, which the **host app** declares (the plugin manifest does not).
  `delete_aiding_data` is never sent. No third-party packages.
* **iOS**: equivalent best effort with its own `CLLocationManager` (`kCLLocationAccuracyBest`) until the
  accuracy target or the timeout. iOS manages assistance data itself.
* **`HealthStatus.lastGnssFixAt`, `gnssDataAge`, `isGnssDataStale([threshold = 4 h])`**: time of the last
  real GNSS fix (persisted; also updated by the warm-up) so apps can warn that data may be stale. Not part
  of `warnings`.
* **`LocationConfig.warmUp`** (`GnssWarmUpConfig`): `autoWarmUpBeforeStart` (default **false**), `timeout`,
  `targetAccuracyM`, `requireNetwork`, `refreshAssistance`. With the flag on, `startService` warms up first
  and publishes a `gnssWarmUp` status event, then starts tracking regardless of the outcome.
* **Optional indoor score and state** (`IndoorConfig.robust`, `RobustIndoorConfig`, default **off**):
  a 0..1 `indoorScore` and a tri-state `IndoorState` (`indoor` / `outdoor` / `unknown`) from the average
  accuracy (10 m -> 0, 40 m -> 1, weight 0.15), the mean C/N0 of all used satellites (32 -> 0, 22 dB-Hz -> 1,
  weight 0.65), the new Android `cn0Top4` (mean of the four strongest used satellites, 35 -> 0, 20 -> 1,
  weight 0.10) and used satellites (8 -> 0, 0 -> 1, weight 0.10);
  a `network` fix floors the score at 0.7; iOS uses accuracy only with its own thresholds. Time-window
  hysteresis (enter indoor >= 0.7 for 12 s, exit < 0.4 for 4 s). The filter uses it as a weight only: indoor +
  still strengthens the anchor, indoor + moving inflates measurement noise and the jump-test margin; no fix
  is dropped because of it. New: `LocationFix.cn0Top4` / `indoorState`, `HealthStatus.indoorScore` /
  `indoorState`, `Heartbeat.indoorState`, `IndoorScorer.reset()`. The legacy `indoorLikely` is unchanged
  while the detector is off.
* **Fix: a drive that starts after the phone was parked could be swallowed by the stationary
  anchor.** With a smooth IMU (phone in a car holder) and no usable Doppler `speedAccuracy`, none of
  the anchor exits fired, so every fix was rejected as "anchored ... no motion exit", the motion state
  stayed `still` and the low-power (balanced, 30 s / 20 m) priority stayed on: the track became a
  straight line from the parking spot to wherever the anchor finally let go. New
  **outward-trail exit** (`IndoorConfig.anchorTrailExitEnabled`, default on): consecutive accurate fixes
  outside the exit radius that each move farther from the anchor (`anchorTrailMinFixes` 3,
  `anchorTrailMinStepMeters` 2 m, or two fixes with an outward step >= `anchorTrailFarStepMeters` 50 m,
  accuracy <= `anchorTrailMaxAccuracyMeters` 20 m) release the anchor and count as motion evidence
  (`MotionTracker.onDisplacement`), which also restores high-accuracy tracking. A static or jittering
  multipath cluster or a slow drift never qualifies. **Moving-trail re-init**: when the EKF rejects a
  steady, plausible, mostly straight run of fixes (for example after a 90-degree turn without Doppler),
  it restarts on the newest fix with the trail's speed and heading instead of holding until a static
  cluster forms. Counters: `trailExitCount`, `trailReinitCount`. **Probe**: while the anchored
  low-power priority is on, a fix outside the anchor's exit radius switches to high accuracy right away
  (`LocationFilterEngine.leavingAnchor`), so a departure is confirmed within seconds instead of one fix
  every 30 s; a multipath blip that returns inside goes back to low power.
* **Android silence probe in low power** (`MotionConfig.stillProbeIntervalMs` = 120 s,
  `stillProbeDurationMs` = 20 s; `0` turns it off): when the balanced request has delivered no fix for the
  interval, the service registers a high-accuracy request for the duration (status event `stillProbe`),
  then returns to balanced unless the filter saw a departure. Fixes a field case where the fused provider
  delivered nothing at balanced priority for 17 minutes of driving, so low power never ended (no fixes
  meant no motion evidence) until the 15-minute provider watchdog.
* Example app rewritten for the current API: presets, start / stop, `positionStream`, `motionStream`,
  `heartbeatStream`, `statusStream`, periodic `healthCheck()`, GNSS warm-up and switches for
  `IndoorConfig.robust`, `anchorTrailExitEnabled` and the still probe (applied with `updateConfig`).
  New `example/README.md`; `minSdk` 24 like the plugin; cleartext HTTP removed from the example manifest.
* Repository tidy-up for GitHub: generated files removed, `.gitignore` / `.pubignore` cover Flutter tool
  output with local paths, README has git-dependency install, the new options in the feature table and a
  License section; the offline replay tool is now `test/replay/replay_field_log_test.dart`.
* README: new section "GNSS warm-up (offline readiness)" with examples and honest caveats (best effort,
  OS dependent, no guarantee that assistance data is downloaded).
* Package layout for pub.dev: `.pubignore` / `.gitignore` exclude logs, releases, APKs, keystores and build
  outputs; `example/` is now a minimal app; `analysis_options.yaml` uses `flutter_lints`; dartdoc added.
* Privacy cleanup of docs and tests: sample coordinates are now a public landmark, no device model or
  building details.

## 0.10.1

* **`LocationPermissionFlow`** also requests activity recognition (Android 10+ `ACTIVITY_RECOGNITION` /
  iOS Motion & Fitness) after the notification step. An in-app prompt is shown when the permission is
  not already granted (`PermissionFlowTexts.activityRecognition`, `PermissionStep.activityRecognition`,
  `run(activityRecognition:)`). Declining that prompt skips the request but does not cancel the flow:
  tracking can start without it.
* README **Quick start** now runs `LocationPermissionFlow.run(context)` before `startService`.

## 0.10.0

Tracking presets: one switch for the battery / accuracy trade-off, changeable while the service runs.

* **`TrackingPreset`** (`powerSaver`, `balanced`, `highAccuracy`, `custom`). Build a config with
  `LocationConfig.forPreset(preset, base:, intervalMs: ...)` / `config.withPreset(...)`: the preset replaces the
  tuning fields (interval, distance filter, priority, GNSS measurements / full tracking, accuracy gates, the
  still / anchored low-power switches, batching) and keeps everything else (notification, send, ...). Named
  arguments override single preset values; `custom` applies no preset values, only the overrides.
  * `powerSaver`: balanced-power priority all the time, 30 s / 25 m, no GNSS measurement listener, no full
    tracking, accuracy gate 50 m (coarse limit 100 m). Roughly 20-50 m fixes.
  * `balanced` (default): exactly the 0.9.0 behaviour.
  * `highAccuracy`: high priority every second, full tracking, GNSS measurements and IMU on, no batching, never
    drops to balanced priority while still or anchored.
* **`FlutterGetBackgroundLoc.setPreset(preset, {overrides})`** switches a running service **without restarting
  it** (Android: new native `applyPreset`: the fused request, the GNSS measurement listener and the sensors are
  re-applied in place; iOS falls back to `updateConfig`). The background filter re-evaluates the low-power
  switch right away. Before `startService` it only prepares the config (returns false).
* **New `LocationConfig` fields**: `preset`, `priority` (`LocationPriority.high` / `balanced`, the priority
  while moving) and `enableGnssMeasurements` (false = the measurement listener is never registered; it keeps
  the receiver tracking at 1 Hz). Also `LocationConfig.copyWith(...)`.
* **The active preset is reported** in `healthCheck()` (`HealthStatus.preset`, `priority`,
  `gnssMeasurementsEnabled`), in the `presetChanged` status event, in every heartbeat and in every fix
  (`LocationFix.preset`, payload group `quality`, opt out with `payload.quality = false`).
* No "no fix" health warning for the sparse balanced base priority of the power saver.
* README: "Tracking presets" with a battery vs accuracy table (indicative values, measured on a Xiaomi device).

## 0.9.0

Hand-held phones no longer look "moving" forever, large-accuracy fixes cannot move the position, an anchor
formed on a drifting position can heal, and the receiver goes to low power as soon as the phone is anchored.
Every new option is opt-out; the notes below name the switch.

* **Sustained motion + hand-jitter agreement** (`MotionConfig`). IMU RMS above `imuMotionRms` counts as motion
  evidence only after `imuMotionMinFixes` (2) consecutive fixes, or at once from `imuStrongMotionRms` (2.0
  m/s^2) up; 1 restores the old single-fix reset. While the OS activity says `still` AND the GNSS Doppler speed
  says still, a hand-held phone (RMS 0.4-1.5) is not motion: the still window may start at RMS <=
  `imuJitterStillRms` (1.0) and motion needs RMS > `imuJitterMotionRms` (1.5) for `imuJitterMinFixes` (5)
  consecutive fixes (`handJitterEnabled`, false = strict thresholds). The agreement ends the moment the
  activity changes or the Doppler speed rises. Field log (hand-held, indoors, 80 min): `MotionState.still`
  0.1 % -> 34 % of the fixes, IMU still window 19 % -> 78 %. New `MotionTracker.handJitterAgreement`.
* **Large hAcc never moves the position.** `IndoorConfig.coarseMaxAccuracyMeters` default 50 -> 30: a fix with
  hAcc above 30 m is rejected (reported with its reason, visible in the logs) and the last filtered fix is
  re-emitted as `held`. Set 50 to get the old reach back.
* **Re-anchor on a persistent cluster** (`IndoorConfig.anchorReanchorEnabled`, `anchorReanchorAfterMs` 120000,
  `anchorReanchorMinFixes` 20, `anchorReanchorMaxAccuracyMeters` 8, `anchorReanchorMaxMeters` 40). The 0.8.0 anchor hold could freeze on a
  drifting position and then ignore the correct fixes for the rest of the stop (field log: 19 minutes, 20 m
  off). Fixes the anchor contradicts (beyond the hold radius or refused by the EKF) are collected; when they
  have persisted for 120 s and >= 70 % of them agree with their own median, the anchor moves there without
  motion evidence, but only within `anchorReanchorMaxMeters` of the old anchor: a bigger jump (the 0.8.0
  persistent-jump protection) still needs motion. A fix the EKF accepts while anchored clears the collection. Counted in `reanchorCount`.
* **Anchored output does not expire.** A rejected fix re-emitted the last filtered fix only up to
  `holdMaxAgeMs` (10 min); a long anchored stop therefore produced no position at all after 10 minutes (seen
  in the replay of 0.8.0). While anchored the held position is kept for as long as the anchor holds.
* **Low power while anchored** (`MotionConfig.balancedWhenAnchored`, default true, needs
  `balancedWhileStill`). Balanced priority + `stillIntervalMs` / `stillMinDistanceMeters` start when the
  anchor is held without recent motion evidence (a few seconds after the fast anchor) instead of only after the
  180 s stop timeout, and high accuracy returns when the anchor is released or motion/activity change is seen.
* **GNSS measurements are paused while low power** (`MotionConfig.fullTrackingWhileStill`, default false).
  A registered GnssMeasurements listener keeps the receiver tracking at 1 Hz even when the location provider
  is OFF (seen with `dumpsys location`: measurements delivered every second after the balanced switch), and
  full tracking also disables duty cycling. The listener is unregistered in low power and registered again
  (with full tracking when `enableFullTracking`) on motion. `fullTrackingWhileStill: true` keeps it.
* Replay tooling: `test/replay/replay_field_log_test.dart` takes `FGBL_REPLAY_FROM` / `FGBL_REPLAY_TO` /
  `FGBL_REPLAY_IGNORE_BOOT` and treats a same-second activity pair as exit + enter.

## 0.8.0

Stationary anchor: no more snapping to a persistent GNSS jump, a faster anchor, and GNSS Doppler speed as a
third still/motion input. Every new option is opt-out and the defaults are safe; setting them off restores
the 0.7.x behaviour.

* **Anchor hold (fix).** In 0.7.x a frozen anchor rejected a far fix by the EKF Mahalanobis gate only. While
  rejecting, the predicted covariance kept growing (about with time cubed), so after ~1-2 minutes the same
  wrong cluster passed the gate and the output snapped to it without any motion (seen in a field log: a 77 m
  snap at `still: true`). Now (a) a fix farther than the exit radius `max(anchorExitMinMeters,
  anchorExitAccuracyFactor x accuracy)` never reaches the EKF while anchored, however long it persists
  (`IndoorConfig.anchorHoldEnabled`, default true; counted in `LocationFilterEngine.anchorHeldCount`), and
  (b) the position 1-sigma is capped while anchored (`anchorMaxPositionStdMeters`, default 2.0 m, 0 = off;
  `AdaptiveKinematicEkf.stationaryMaxPositionStd`). The anchor is left only by motion AND
  `anchorExitConsecutive` consecutive outside fixes, or by the Doppler speed exit below.
* **Fast anchor.** When the IMU window, the OS activity (`still`) and GNSS Doppler speed (< 0.5 m/s with a
  usable `speedAccuracy`) all agree, the anchor engages after `fastAnchorAfterStillMs` (10 s) instead of
  45 s (`fastAnchorEnabled`, `fastAnchorMinFixes` 5, `fastAnchorRequireActivity` true). The 45 s path stays
  as the fallback. A vehicle idling at a red light (activity `vehicle`) never qualifies.
  `fastAnchorRequireActivity: false` lets IMU + GNSS speed decide (no activity-recognition permission).
  Counted in `fastAnchorCount`.
* **GNSS Doppler speed as a third input** (`MotionConfig.gnssSpeedEnabled`, `gnssStillSpeedMps` 0.5,
  `gnssMovingSpeedMps` 1.0, `gnssSpeedMaxAccuracyMps` 1.0, `gnssSpeedMinFixes` 3). Hysteresis (still < 0.5,
  moving >= 1.0, dead band keeps the state), a state flips after 3 consecutive fixes, and a fix without a
  usable `speedAccuracy` is ignored. "Moving" is motion evidence like IMU motion: it ends the still window
  and blocks a new one, so a smooth vehicle (train, car on a motorway) with a quiet IMU no longer reaches
  `MotionState.still` or an anchor. "Still" never forces the still state on its own (it is one vote of the
  fast anchor). New `MotionTracker.onSpeed`, `gnssStill`, `gnssMoving`, `gnssMovingForMs`, `activityStill`,
  `isStillAgreed`.
* **Speed exit.** While anchored, sustained Doppler "moving" releases the anchor at once, even while the
  fixes are still inside the exit radius, so walking, cycling and driving are not sticky
  (`IndoorConfig.anchorSpeedExitEnabled`, default true).
* Vehicle model, drive mode and red-light behaviour are unchanged.
* Offline replay tool: `test/replay/replay_field_log_test.dart` runs a field log (JSON lines) through
  the filter (set `FGBL_REPLAY_LOG`, optional `FGBL_REPLAY_OUT`).
* Tests: `test/anchor_hold_test.dart` (21 cases: persistent 50/80 m jump for 150 s stays put, the 0.7.x
  leak reproduced with the options off, walking exits within 5 fixes by speed and within ~25 s without a
  speed, fast-anchor agreement and fallbacks, red light, smooth vehicle, hysteresis, config round-trip).

## 0.7.1

* **Android notification crash:** an unescaped `}` in the live-text placeholder regex threw
  `PatternSyntaxException` during `NotificationSupport` initialization. `createChannel()` failed with it,
  the fallback notification was posted on a missing channel, and Android killed the app with
  `CannotPostForegroundServiceNotificationException` (then "crashed too many times"). The regex now
  escapes both braces (initialized lazily). The fallback path creates the default channel itself and
  never touches `NotificationSupport`, and it logs the exception class and stack.
* Comment typo: an Indonesian example in `BackgroundDisclosureTexts.footer` docs is now English.
* **Bundled notification icon:** `fgbl_ic_location` is now hard-referenced and listed in `res/raw/keep.xml` so release builds with `shrinkResources` no longer strip it (it was reported missing and the launcher icon was used).

## 0.7.0

Everything user-facing is customisable. All new options are optional and the defaults reproduce 0.6.x.

* **`NotificationConfig`** (Android): `locationDisabledText`, `channelDescription`, `importance`
  (`NotificationImportance`), `visibility`, `color` / `colorized`, `largeIconName`, `subText`, `bigText`,
  `showTimestamp`, `showBadge`, `ongoing`, `liveTextTemplate` / `liveTitleTemplate` (placeholders such as
  `{speedKmh}`, `{accuracy}`, `{lat}`, `{time}`), `mockLabel`, `liveUpdateIntervalMs`, `tapAction`
  (`openApp` / `deepLink` / `none`) + `tapDeepLink`, and up to 3 custom `actions` (`NotificationAction`:
  `stop`, `openApp`, `deepLink`, `event` -> status `notificationAction`). The class moved to
  `models/notification_config.dart` (same public export) and gained `copyWith`.
* **Runtime updates**: `updateNotification(NotificationConfig)` re-posts the notification without
  restarting tracking and persists it for automatic restarts; `setNotificationText` /
  `clearNotificationText` show your own title/text. iOS: no-op.
* **Icons**: names resolve in `drawable` then `mipmap`; a missing resource falls back to the launcher icon,
  emits `error: notificationIconMissing` once and shows in `healthCheck()`
  (`notificationIconResolved`, `notificationLargeIconResolved`) and `HealthStatus.warnings`. New bundled
  monochrome `fgbl_ic_location`. The resume notification now uses the configured icon.
* **Permissions**: `LocationPermissionFlow.run` (rationale, permanently-denied/settings, location switch off,
  Play disclosure, "Allow all the time" hint, notification step) with `PermissionFlowTexts` /
  `PermissionPrompt`, `skip`, `promptBuilder`; granular `permissionState()` (`LocationPermissionState`);
  iOS `checkIosUsageDescriptions()` + `IosUsageDescriptions` (suggested `Info.plist` wording).
* **Texts**: `HealthStatus.warningsWith(HealthWarningTexts)`, `RestartConfig.resumeChannelName`.
* README: new "Customization" section.

## 0.6.0

Drive mode, road-hugging and pluggable road snapping. Everything is opt-in/opt-out; a disabled feature costs nothing.

* **`DriveModeDetector`** (`drive.enabled`, default on, pure logic): enters on OS activity `vehicle` or 20 s above
  15 km/h (both need > 10 km/h), exits after 60 s below 7 km/h (a traffic light never exits), walking activity 30 s,
  still activity 60 s, or motion state `still`. Ignored while mock-flagged. `driveMode` is on `LocationFix`, the
  payload (group `motion`), `MotionUpdate` (+ `driveReason`), `Heartbeat` and `healthCheck()`.
* **Vehicle EKF model** (`drive.vehicleModel`, drive mode only): anisotropic process noise rotated by the heading
  (lateral 0.2x), soft zero-lateral-velocity pseudo-measurement against a lagged heading, more course trust above
  5 m/s with course accuracy < 15 degrees. Skips itself when the course is useless (>= 25 degrees) and during
  turns (covariance re-opened). Walking/still behaviour is bit-for-bit unchanged. Measured: lateral error 2.6 -> 1.3 m
  without course, ~-30 % with a 15 degree course, neutral with a good course.
* **iOS**: new method-channel call `setActivityType`; `IosConfig.driveActivityType` (default
  `automotiveNavigation`, `null` = never switch) is applied on drive-mode enter, `ios.activityType` restored on
  exit. README documents the unmapped-road risk.
* **`FilterConfig.driveElasticity`** (default true): in drive mode uploads are thinned to a speed-proportional
  distance (`drive.elasticSeconds` x speed, 5..60 m, at least every 10 s).
* **`RoadSnapper`** interface (+ `SnapInput`, `SnapPoint`): runs only in drive mode on a 5-10 fix sliding window,
  max one call per 5 s, 8 s timeout, failures deliver the fixes unsnapped. Adds `snappedLatitude`,
  `snappedLongitude`, `snapConfidence` (payload group `snap`) and `snappedFixStream`; raw coordinates are kept.
* **`LocationConfig.backgroundEntrypoint`** + `runFlutterGetBackgroundLoc({roadSnapper})`: your own background entry
  point (Android `DartEntrypoint`, iOS `FlutterEngine.run(withEntrypoint:libraryURI:)`), the only way to plug objects
  into the background isolate.
* `example/`: `OsrmRoadSnapper` (dart:io, `/match/v1/driving`, configurable base URL; the default is the public
  demo server - demo only, rate limited) and a switch in the example UI.
* Tests: `drive_mode_test.dart` (hysteresis incl. traffic light, vehicle model on a straight road and in a turn,
  config round trips, elasticity, `RoadSnapper` contract with a fake, disabled features start nothing, iOS
  activity-type switching).

## 0.5.4

Field-test round on a real Android phone (high floor, next to a window, developer options ON, no mock app).

**Fixes**
* **False mock-GPS detection.** One heuristic layer (`imuStationaryButMoved`, weight 0.6) was enough to pass
  `suspectThreshold`, so GNSS multipath wander on a still phone flagged ~30 % of fixes as mock. Now
  `mockSuspected` needs an **OS mock flag**, or heuristic score >= threshold **and**
  `MockConfig.minIndependentSignals` (default 2) independent layers (IMU-vs-GNSS, teleport, native).
  Developer options never count. IMU drift is also treated as drift when the sky view is poor
  (`indoorScore >= 0.3`). New `LocationFix.mockByOsFlag` / `mockByHeuristics` tell hard and soft evidence apart.
* **Indoor was never detected near a window.** Measured: mean C/N0 22-25 dB-Hz, 14-24 of ~75 satellites used,
  phone still -> score 0.496, just under the 0.5 threshold. Retuned: low C/N0 threshold 25 -> 28 dB-Hz
  (`IndoorConfig.indoorMinCn0`), weights lowCn0 0.35 / manyVisibleFewUsed 0.25 / imuStill 0.15, "many visible, few
  used" ratio 0.3 -> 0.4 (`indoorUsedRatio`), new `veryLowCn0` cue below `indoorVeryLowCn0` (20). The same data now
  scores 0.59; open sky (C/N0 38, 50 % used) stays outdoor. Calibration tests use the measured values.

**Opt-in / opt-out for everything**
* New `LocationConfig.enableGnssStatus`, `readWifiState`, `readBattery`: when `false` the native side does not
  register the GNSS listeners / never reads Wi-Fi or battery (Android) and iOS leaves battery monitoring off.
  `mock.enabled=false` now also skips the native mock check.
* New `SendConfig.payload: PayloadConfig(speed, bearing, altitude, gnss, imu, mock, indoor, motion, barometer,
  device, quality)` chooses which groups of fields are uploaded.
* `indoor.enabled=false` now emits no score/reasons at all.
* README: new "Features & configuration" table listing every feature with its flag, default and platform.
* Tests: `opt_out_test.dart` (disabled features start nothing / emit nothing).

**English only**
* All user-visible defaults are English: notification and resume texts, background-location disclosure, OEM
  autostart guide, health warnings, send errors, the example app. README rewritten in English; comments and
  tests translated.

## 0.5.3

* **Keep-alive restart alarm (`RestartConfig.keepAliveMs`, default 15 min, 0 = off).** On a real Xiaomi/HyperOS phone a
  hard process kill (`SIGKILL` / `am crash` / OEM killer) was **not** recovered by `START_STICKY`: tracking stayed dead
  until the user opened the app. While tracking, the service now keeps a `setExactAndAllowWhileIdle` alarm armed
  `keepAliveMs` ahead and slides it forward from its watchdog, so it only fires after the process died;
  `RestartReceiver` then restarts the service (same eligibility rules/`restartBlocked` handling as other restarts).
  Cancelled on `stop()`/notification Stop. Verified on device: `kill -9` -> service back in ~94 s with a 2 min window.

## 0.5.2

Found on a real device (Xiaomi, HyperOS).

* **Uploader sent every POST with `Transfer-Encoding: chunked`** (dart:io default). Many servers/proxies read a
  chunked body as empty (`Content-Length: 0`, HTTP 400) so records were bisected away and dropped. Both
  `KeepAliveHttpPoster` and `oneShotHttpPoster` now encode the body and set `contentLength` (no chunking).
  `oneShotHttpPoster` / `defaultHttpPoster` are exported. Tests assert length + non-chunked.

## 0.5.1

Fixes from mining the issue trackers of other location packages.

**P0**
* **Removed `DartPluginRegistrant.ensureInitialized()`** from the background entry point (root isolate of a headless
  engine; flutter_background_service #375/#428 saw release crashes). Plugins still register through the engine
  (Android `FlutterEngine(context)`, iOS `BackgroundEngine`).
* **`PersistentQueue`**: every line is `jsonDecode`d on load (must be a JSON object); corrupt / torn lines are
  discarded and counted (`corruptLines`, status `queueCorrupt`); atomic rewrite (temp + rename), flushed appends,
  missing trailing newline repaired, invalid UTF-8 tolerated.
* **4xx bisect**: a rejected batch is split recursively so only the bad record(s) are dropped; transient errors while
  bisecting keep the rest queued. `SendResult.droppedCount`, `LocationUploader.droppedCount`.

**P1**
* **`uuid` (random v4, no packages) + persisted monotonic `seq`** on every payload (`SendConfig.recordIds`, default on;
  retries keep the same ids). README documents server-side dedup/ordering. New `Uuid`, `SequenceCounter`.
* **Android start pre-check**: `LocationService.start()` runs permission / background-start eligibility checks
  (same rules as `RestartScheduler`) and returns the reason instead of starting (`startService` -> `false`, error +
  status `startBlocked`, `healthCheck().startBlocked`); `ForegroundServiceStartNotAllowedException` /
  `SecurityException` -> `startForegroundFailed`. `startForeground()` is the first thing in `onStartCommand`
  (minimal fallback notification), `ConfigStore.load` is memoised and prewarmed off the main thread, later failures
  are reported (`startFailed`).
* **`BackgroundLocationDisclosure`**: Indonesian prominent disclosure (customisable texts / builder) shown before
  the system prompts; README section on the Google Play declaration, demo video, privacy policy, data safety.

**P2**
* `ExactAlarmPermissionReceiver` (`ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED`): re-arms the restart and
  clears `restartBlocked` when granted; status `exactAlarmGranted` / `exactAlarmRevoked`.
* Wi-Fi flags: `healthCheck().wifiEnabled` / `wifiScanAvailable` (+ warning), `LocationFix.wifiOn`, indoor reason
  `wifiOff` (0.10, only with poor accuracy). `ACCESS_WIFI_STATE` added. README: the Wi-Fi radio must be on, not connected.
* README: removing `ACTIVITY_RECOGNITION` with `tools:node="remove"`.
* iOS `didFailWithError`: `kCLErrorDomain` 1 -> `permissionDenied` status + error, 0 -> `locationUnknown` status,
  others -> `locationError` with domain/code.

Example: disclosure flow, `startService` result, start-blocked / Wi-Fi rows.

## 0.5.0

Power, restart and upload robustness (studied: geolocator, location, background_locator_2,
flutter_foreground_task, flutter_background_service, transistorsoft). Already in 0.4.0 and extended
here: balanced priority while still.

**P0**
* **WakeLock.** `useWakeLock` default `false`; a short `acquire(dispatchWakeLockMs = 10 s)` wraps every
  batch dispatch to the isolate; the opt-in long lock always has a timeout (`wakeLockTimeoutMs`) that
  the watchdog re-acquires.
* **Restart on Android 12+/14.** `SCHEDULE_EXACT_ALARM` declared (`USE_EXACT_ALARM` deliberately not -
  Play policy), `canScheduleExactAlarms()` / `openExactAlarmSettings()`, `setAlarmClock` when allowed
  (`RestartConfig.useAlarmClock`), pre-check of `ACCESS_BACKGROUND_LOCATION` and (exact alarms OR battery
  exemption); otherwise status `restartBlocked` + "Tap to resume tracking" notification whose tap
  restarts the service. `SecurityException` / `ForegroundServiceStartNotAllowedException` are caught.
  `healthCheck()` gains `restartBlocked`, `canScheduleExactAlarms`, `balancedPriority`.
* **Location batching.** `setMaxUpdateDelayMillis` (10-60x interval, capped) while still or when the send
  interval >= 30 s; native sorts batches by timestamp; Dart drops fixes older than the last EKF update
  (`FilterDecision.rejectedStale`); `flushLocations()` on stop, priority/motion change and UI open (+ public API).
* **Upload batching.** `SendConfig.syncThreshold`, `maxSyncLatencyMs`, `wifiOnly`, `disableOnCellular`
  (ConnectivityManager / NWPathMonitor), `stillOnlyIfMoved` / `stillMoveMeters` / `stillHeartbeatMs`,
  `keepAlive` (one shared `HttpClient`, `KeepAliveHttpPoster`); flush on motion change and manual send;
  JSON-array requests of up to `max(batchSize, syncThreshold)`; `flushQueue()`.
* **Low power when still.** `MotionConfig`: `balancedWhileStill` now defaults to true, `stillIntervalMs` 30 s,
  `stillMinDistanceMeters` 20 (Android min update distance / iOS distanceFilter), `stillIosAccuracy`
  (`hundredMeters`); updates are never stopped; the stale-fix watchdog no longer fires in this mode.

**P1**
* `PROVIDERS_CHANGED_ACTION` receiver: `locationDisabled` / `locationEnabled` status, watchdog paused,
  notification text updated, provider re-armed.
* Android 14 dismissible notification: `deleteIntent` re-posts it + status `notificationDismissed`
  (`NotificationConfig.repostOnDismiss`).
* `DartPluginRegistrant.ensureInitialized()` in the background entry point.
* iOS: queue flushes wrapped in `beginBackgroundTask`/`endBackgroundTask`; optional `BGAppRefreshTask`
  (`FlutterGetBackgroundLocPlugin.registerBackgroundRefresh(identifier:)`).
* iOS `requestTemporaryFullAccuracy(purposeKey)`; fixes under reduced accuracy carry `reducedAccuracy`
  and are always `quality = coarse`.
* Android first fix: `setMaxUpdateAgeMillis(0)` + `setWaitForAccurateLocation(true)` until the first
  fix (max 30 s).

**P2**
* `altitudeMsl` / `altitudeMslAccuracy` (Android 14+).
* iOS 17 `CLBackgroundActivitySession` (`IosConfig.useBackgroundActivitySession`).

Example app: power/batching/restart card, Wi-Fi-only, sync threshold, still-gating and wake-lock switches,
exact-alarm / flush / full-accuracy buttons, BGAppRefreshTask registered. Indonesian README updated.
Changed defaults: `useWakeLock` false, `MotionConfig.balancedWhileStill` true, `stillIntervalMs` 30 s. Unchanged: `stopWithTask=false`, `START_STICKY`,
`foregroundServiceType=location`, no `QUERY_ALL_PACKAGES`.

## 0.4.0

Indoor / high-rise accuracy (Dart core + Android + iOS, no third-party packages).

* **Degraded output path.** New `FixQuality {good, degraded, coarse, held}` on every `LocationFix`
  and payload. Fixes up to `indoor.coarseMaxAccuracyMeters` (50 m) are accepted as `coarse` (EKF R
  from hAcc); rejected fixes re-emit the last good filtered fix as `held` with `ageMs` and accuracy
  `acc + k*sqrt(age)`. vAcc is no longer a hard gate by default (`maxVerticalAccuracyMeters: null`,
  confidence only via `verticalConfidenceMeters`). Gap resets are skipped while the IMU says still.
  Upload policy: `uploadCoarse` (true), `uploadHeld` (false), `heldUploadIntervalMs`.
* **Stationary anchor.** After `anchorAfterStillMs` of IMU/activity stillness the position freezes at
  the accuracy-weighted mean of recent good fixes (zero velocity, tiny Q); exit needs motion evidence
  and consecutive fixes outside `max(25 m, 2*acc)`.
* **Safer EKF re-init.** Unconditional re-init is gone (when `indoor.enabled`): only agreeing rejected
  fixes, each accuracy <= 15 m, with IMU/activity motion; otherwise hold and inflate P (capped by
  `reinitMaxInflation`).
* **Mock heuristic.** `imuStationaryButMoved` is suppressed when `indoorLikely` or the jump is
  < `driftAccuracyFactor` x accuracy; reported as reason `indoorDrift` (no score).
* **Indoor likelihood.** `IndoorScorer` -> `indoorLikely`, `indoorScore`, `indoorReasons` (sats used,
  CN0, visible-vs-used, accuracy, non-GPS provider, IMU still).
* **Activity recognition from scratch.** Android Activity Recognition Transition API (receiver +
  `ACTIVITY_RECOGNITION` permission helper), iOS `CMMotionActivityManager` (`NSMotionUsageDescription`).
  Stop-timeout state machine (`MotionConfig.stopTimeoutMs`, default 3 min), optional balanced
  priority while still, watchdog re-registration. Public `rejectedFixStream` (`RejectedFix` with
  reason), `motionStream`, `heartbeatStream` (background isolate, default every 60 s, optionally
  uploaded). New methods `checkActivityRecognitionPermission`, `requestActivityRecognitionPermission`.
* **Barometer.** Android `TYPE_PRESSURE` + `SensorManager.getAltitude`, iOS `CMAltimeter`:
  `pressureHpa`, `relativeAltitude`, `floorChange` (~3 m/floor), `floor` with `calibrateFloor(n)`,
  `verticalMotion` (lift/stairs) and `verticalSpeed`. Graceful when the sensor is absent.
* Example app: quality, indoor score/reasons, motion state, floor, rejected-fix log, heartbeat,
  activity permission and floor calibration. Indonesian README updated.
* Unchanged: `stopWithTask=false`, `START_STICKY`, `foregroundServiceType=location`, no
  `QUERY_ALL_PACKAGES`.

## 0.3.0

* OEM battery-killer handling, written from scratch (no third-party packages) on the plugin's own
  MethodChannel: `isBatteryOptimizationIgnored`, `requestDisableBatteryOptimization`,
  `getManufacturer`, `needsOemAutostart`, `openOemAutostartSettings` (returns
  `OemSettingsResult`: vendor page / app-details fallback / none). Legacy
  `isIgnoringBatteryOptimizations` / `requestIgnoreBatteryOptimizations` remain as aliases.
* Native `OemHelper`: per-vendor candidate component lists (Xiaomi, Oppo/Realme incl. ColorOS/oplus,
  Vivo/iQOO, Huawei/Honor, Samsung Device Care, OnePlus, Asus, Letv, HTC, Nokia, Transsion, Meizu),
  `resolveActivity` + try/catch, `ACTION_APPLICATION_DETAILS_SETTINGS` fallback. Plugin manifest
  gains a `<queries>` block for those packages (no `QUERY_ALL_PACKAGES`).
* Dart `OemBackgroundHelper.ensureBackgroundPermission(context, ...)`: standard request (waits for
  the user to return), then a themeable Indonesian guide dialog with vendor-specific steps, custom
  texts/steps/builder, and a natively persisted "user confirmed" flag (`force`/`resetGuide()`).
* iOS: all of the above are no-ops. Example app: "Battery / Autostart" button + auto prompt on Start.
* `stopWithTask=false`, `START_STICKY`, `foregroundServiceType=location` unchanged (verified in the
  merged manifest).

## 0.2.0

* **Breaking:** single-owner pipeline. Native (Kotlin/Swift) only streams raw fixes to a headless
  background Dart isolate (`flutterGetBackgroundLocBackgroundMain`), which owns all filtering and
  HTTP upload. Native filter and native uploaders removed; `SendMode.native` removed (legacy value
  maps to `dart`), `getQueueSize()` removed.
* Kinematic Adaptive EKF (`[px, py, vx, vy]` local ENU, adaptive R/Q, Mahalanobis gating,
  Joseph update, speed-only and zero-velocity updates) replaces the constant-velocity Kalman.
* Null-safe quality gating: HDOP only trusted with >= 4 satellites; otherwise pure accuracy
  fallback. New vertical accuracy (20 m) and speed jump (150 km/h) gates. Default hAcc gate 15 m.
* Fake GPS: IMU-vs-GNSS heuristic (SensorManager / CoreMotion), teleport check, `mockScore` and
  `mockReasons`; Play Integrity standard token request (`requestIntegrityToken`, Android).
* Android: Doppler pseudorange-rate uncertainty metric; health reports background isolate / IMU.
* iOS: dynamic geofence + significant change relaunch after force-quit,
  `FlutterGetBackgroundLocPlugin.restoreOnLaunch()`.
* Persistent JSON-lines upload queue with exponential backoff + jitter in Dart.

## 0.1.0

* Initial release.
* Android: foreground service (type `location`) with persistent notification, partial WakeLock,
  `START_STICKY`, restart after task removal (AlarmManager), optional boot restart, watchdog.
* Fused (high accuracy) provider with raw GPS fallback; GnssStatus satellites / CN0 / HDOP;
  GnssMeasurements with `setFullTracking(true)` (Android 12+) and TOW-decoded + code-lock gating.
* Fake GPS detection (`isMock`, `isFromMockProvider`, heuristics, developer options hint).
* iOS: background location updates, significant-change relaunch, `isSimulatedBySoftware`.
* Dart filter engine: warm-up buffer, HDOP / accuracy / spike gating, constant-velocity Kalman
  filter with Doppler velocity and multipath jump rejection (mirrored natively).
* Native HTTP sender with persistent offline queue and exponential backoff; optional Dart sender.
* Example field console app.

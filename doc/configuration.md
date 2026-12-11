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
| Anchored low-power delay (0.13.5) | `motion.anchoredLowPowerDelayMs` (`0` = at once) | 90 s | both | the balanced priority starts a few seconds into every stop (`balancedWhenAnchored`), so a creep at a light or in a car park arrives as sparse fixes the anchor rejects |
| High accuracy on an anchor-exit fix (0.13.5) | `motion.highAccuracyOnAnchorExit`, `motion.highAccuracyBoostMs` | `true` / 30 s | both | a fix outside the anchor keeps the sparse low-power cadence |
| High accuracy on the first moving Doppler (0.13.5) | `motion.highAccuracyOnMovingDoppler`, `highAccuracyBoostMinSpeedMps`, `highAccuracyBoostMs` | `true` / 2.0 m/s / 30 s | both | from still, the cadence stays at the still interval until the wake is confirmed (4 Dec: first moving point 29.7 s after departure); the motion state rules are the same either way |
| Speed-evidence quality gate (0.13.6) | `motion.speedEvidenceQualityGate`, `speedEvidenceMaxAccuracyMeters`, `speedEvidenceMinSatellites` (0 = off), `speedEvidenceWarmUpMs`, `speedEvidenceWarmUpAfterGapMs`, `speedEvidenceAgreeMps`, `speedEvidenceAgreeRatio`, `speedEvidenceAgreeWindowMs`, `speedEvidenceImuMinRms` | `true` / 20 m / 4 / 5 s / 60 s / 2.0 m/s / 0.35 / 30 s / 0.15 | both | any usable moving GNSS speed boosts GNSS and restarts the after-vehicle window (9 Dec 08:42:42 WIB: a still phone at a probe start reported 4.1 and 13.2 m/s with 31 / 29.5 m accuracy and IMU 0.015; 32 s of boost and a new 30 min window) |
| Low-power silence probe (0.11.0) | `motion.stillProbeIntervalMs` (0 = off), `motion.stillProbeDurationMs` | 120 s / 20 s | Android | the probe stays on by default; it cannot declare moving alone (0.12.0) |
| Stationary lock (0.12.0) | `motion.stationaryLockEnabled` | `true` | both | GNSS can move the published point while still; displacement can leave still |
| Motion-trigger delay (0.12.0) | `motion.motionTriggerDelayMs` | 3 s | both | a moving activity leaves still immediately (no cancel-on-still) |
| Activity-recognition updates (0.12.0) | `motion.activityRecognitionIntervalMs` (0 = transitions only) | 10 s | Android | Transition API only (often silent if already still) |
| Activity startup grace (0.12.0) | `motion.activityStartupGraceMs` | 60 s | both | – |
| Stationary-radius / geofence fallback (0.12.0) | `motion.stationaryGeofenceFallbackEnabled`, `stationaryRadiusMeters`, `stationaryRadiusMinFixes` | `true` / 150 m / 2 | both | only AR / IMU / Doppler can leave still |
| Stationary wake sources (0.12.0) | `motion.stationaryWakeOnActivity`, `stationaryWakeOnImu`, `stationaryWakeOnDoppler` | all `true` | both | that source cannot leave still |
| Implied-speed gate (0.12.0) | `filter.maxImpliedSpeedMps`, `filter.impliedSpeedFromPublishedEnabled` | 60 m/s / `true` | both | only the raw-to-raw `maxSpeedKmh` gate |
| Odometer accuracy threshold (0.12.0) | `filter.odometerAccuracyThresholdMeters` | 20 m | both | every accepted step is counted (`0` also disables the accuracy filter) |
| Start-in-still (0.13.0) | `motion.startupStillEnabled`, `startupStillMinConfidence`, `startupStillMinImuWindows`, `startupStillConfirmMs` | `true` / 80 / 2 / 3 s | both | wait for `stopTimeoutMs` (3 min) before the first still |
| Start-in-still only before the first trip motion (0.13.5) | `motion.startupStillStartOnly` | `true` | both | the start-in-still shortcut can also fire at a mid-trip stop (traffic light, short stop): still ~1 s after stopping instead of after `stopTimeoutMs` |
| Startup publish hold (0.13.0) | `motion.startupHoldEnabled`, `motion.startupHoldTimeoutMs` | `true` / 15 s | both | publish the pre-timeout trail as soon as the filter is warm |
| Lock-release gate (0.13.0) | `filter.lockReleaseGateEnabled`, `lockReleaseMinDistanceMeters`, `lockReleaseAccuracyFactor`, `lockReleaseMinFixes`, `odometerSkipLockReleaseHop` | `true` / 15 m / 1.0 / 3 / `true` | both | the first post-wake fix is published even if it is a far indoor snap |
| Pin published point while locked (0.13.4) | `filter.pinPublishedWhileLocked` | `true` | both | a near-pin fix after a false wake can move the published still path while the odometer stays at 0 |
| Pin distance release (0.13.4) | `filter.pinDistanceReleaseEnabled`, `pinDistanceReleaseMeters`, `pinDistanceReleaseAccuracyFactor`, `pinDistanceReleaseMinFixes` (`0` = off) | `true` / 25 m / 2.0 / 3 | both | without this, a real departure with no Doppler or activity agreement stays on the pin |
| Pin max hold (0.13.4) | `filter.pinMaxHoldMs` (`0` = off) | 20 s | both | a departure whose fixes stay far from the pin but never form a 3-fix streak would be held indefinitely |
| Pin IMU-sustained release (0.13.4) | `filter.pinImuReleaseEnabled`, `pinImuReleaseMinFixes` (`0` = off) | `true` / 3 | both | a walk or drive with IMU motion and a displaced trail would wait for Doppler or activity |
| IMU-only wake, second source (0.13.4) | `filter.imuOnlyWakeSecondSourceEnabled`, `imuOnlyWakeMinStillMs`, `imuOnlyWakeConfirmMs` | `true` / 3 min / 10 s | both | after a long still an IMU bump alone can publish a far GNSS snap |
| IMU-only confirm on one Doppler (0.13.4) | `filter.imuOnlyWakeConfirmOnUsableDoppler` | `true` | both | the second-source wait waits for the 3-fix GNSS moving streak |
| Far Doppler first-fix departure (0.13.4) | `filter.lockReleaseFarDopplerMeters` (`0` = off) | `40` m | both | a departure after a long GNSS gap stays pinned until the trail or 3 far fixes |
| Relocation credit needs motion (0.13.5) | `filter.lockRelocateCreditRequiresMotion`, `lockRelocateCreditMinSpeedMps`, `lockRelocateCreditMotionWindowMs` | `true` / 1.0 m/s / 30 s | both | a relocation counted 323 m while the phone sat indoors (7 Dec 2026 18:32 WIB). `false` = credit every relocation (needs `lockRelocateCreditOdometer`) |
| Far Doppler fix quality (0.13.5) | `filter.lockReleaseFarDopplerMaxAccuracyMeters` (`0` = off), `lockReleaseFarDopplerMinSatellites` (`0` = off; unknown counts pass), `lockReleaseFarDopplerAccuracyFactor` (`0` = off) | 20 m / 4 / 2.0 | both | any fix with a usable fused speed, including a 70 m, 0-satellite network fix at 24 m/s (8 Dec 2026), could wake a still lock |
| Initial coarse fix (0.13.0) | `filter.initialFixEnabled`, `initialFixMaxAccuracyMeters`, `initialFixTimeoutMs`, `initialFixRefineAccuracyMeters` | `true` / 100 m / 30 s / 30 m | both | wait for a fix that already passes the quality gate (hAcc ≤ 15 m, or indoor-coarse ≤ 30 m) |
| Initial coarse only at session start (0.13.4) | `filter.initialFixOnlyAtSessionStart` | `true` | both | a GNSS-gap reset could publish a mid-trip `initialCoarse` pin (a 77 m jump after a 131 s gap) |
| Fast warm-up at session start (0.13.5) | `filter.warmUpFastAccuracyMeters` (`0` = off) | 12 m | both | the first accurate fix waits for the 3-fix / 3 s warm-up (first published point 3 s after the first fix instead of 1 s) |
| Activity watchdog (0.13.0) | `motion.activityWatchdogMs`, `activityWatchdogBackoffEnabled`, `activityWatchdogMaxMs`, `activitySilenceDoesNotArmGeofence`, `activityDeadAfterSilentCycles`, `activityKeepaliveMinConfidence` | 180 s / `true` / 15 min / `true` / 2 / 80 | both | 600 s, no backoff, first silence could arm the geofence |
| Still-probe backoff (0.13.0) | `motion.stillProbeBackoffEnabled`, `motion.stillProbeMaxIntervalMs` | `true` / 15 min | Android | probe every `stillProbeIntervalMs` (120 s) while locked |
| Still-probe exact alarm (0.13.4) | `motion.stillProbeUseExactAlarm` | `true` | Android | inexact `setAndAllowWhileIdle` only (throttled to ~9 min in Doze) |
| Still-probe cap after a drive (0.13.5) | `motion.stillProbeAfterVehicleWindowMs` (0 = off), `stillProbeAfterVehicleIntervalMs`, `stillProbeVehicleSpeedMps` | 30 min / 120 s / 4.0 m/s | Android | the back-off grows the probe to 240–480 s at a traffic or parking stop (7 Dec 13:20–13:27 WIB: ~1 km driven without a fix) |
| Still-probe mode after a drive (0.13.5) | `motion.stillProbeAfterVehicleMode`: `periodicRequest`, `alarmClock` or `probe` | `periodicRequest` | Android (fused provider for `periodicRequest`) | `probe`: balanced request + exact allow-while-idle alarm, which MIUI aligned to a 5-minute grid on 8 Dec 2026. iOS has no still probe |
| After-vehicle backup alarm (0.13.6) | `motion.stillProbeAfterVehicleBackupAlarm`: `exact`, `alarmClock` or `off`; `stillProbeAfterVehicleBackupGraceMs` | `exact` / 15 s | Android (`periodicRequest` mode, needs the exact-alarm permission) | the backup probe alarm is an allow-while-idle alarm at twice the interval; on 8-9 Dec 2026 the periodic request stopped after 15-25 min of screen-off and nothing ran on time. Each low-power fix reports a `lowPowerFix` status (`via=periodicRequest`, `probe:alarm`, `probe:timer`, `probe:significantMotion` or `balanced`). `alarmClock` is an opt-in for ROMs that align exact alarms (such as MIUI); on the 11 Dec 2026 field run on such a phone the `exact` backup fired on the ROM's 5-minute grid |
| Significant-motion probe wake (0.13.5) | `motion.stillProbeSignificantMotionWake`, `stillProbeSignificantMotionMinGapMs` | `true` / 60 s | Android | only the probe timer starts a probe in low power (iOS: no still probe, keys ignored) |
| Doppler re-acquisition guard (0.13.1) | `motion.dopplerWakeIgnoreAfterAcquireMs`, `motion.dopplerAcquireGapMs` | 10 s / 5 s | both | the 1–5 m/s Doppler transient at a still-probe start can wake the lock |
| Doppler wake corroboration (0.13.1) | `motion.stationaryDopplerWakeRequiresImu`, `dopplerWakeImuMinRms`, `dopplerWakeSustainedMs` (0 = off) | `true` / 1.5 m/s² / 20 s | both | Doppler alone (`gnssSpeedMinFixes` fixes) wakes the lock |
| Doppler accuracy (0.13.4) | `motion.gnssSpeedMaxAccuracyMps`, `motion.gnssSpeedMinRatio` (`0` = ratio path off) | 1.5 m/s / 3.0 | both | samples with speed accuracy above 1.0 m/s were ignored (a field median was 1.2 m/s) |
| Doppler accuracy for still votes (0.13.5) | `motion.gnssStillSpeedMaxAccuracyMps` (no ratio path) | 1.0 m/s | both | a `0 m/s ± 1.4` reading votes still, which kept the lock for 14-20 s after real departures (set it equal to `gnssSpeedMaxAccuracyMps` for 0.13.4 behaviour) |
| Release gate on any wake (0.13.1) | `filter.wakeReleaseGateOnAnyWake` | `true` | both | the gate is armed only when the woken fix reaches the pin-release path (an early-rejected fix bypassed it) |
| Odometer motion evidence (0.13.1) | `filter.odometerRequireMotionEvidence`, `odometerMotionEvidenceWindowMs` | `true` / 15 s | both | jitter is odometered whenever a fix is accepted |
| Odometer net displacement (0.13.1) | `filter.odometerMinNetDisplacementMeters` (0 = off), `odometerNetWindowMs` | 8 m / 30 s | both | every accepted step is added |
| Odometer reinit hop (0.13.1) | `filter.odometerSkipReinitHop` | `true` | both | the cluster / speed-jump re-initialisation hop is odometered |
| Odometer Doppler consistency (0.13.1) | `filter.odometerDopplerConsistency` | `true` | both | a hop that Doppler contradicts is odometered in full |
| Odometer hold when Doppler still (0.13.4) | `filter.odometerHoldWhenDopplerStill` | `true` | both | parked GNSS snaps and wander are added while activity still says `vehicle` |
| Odometer vehicle needs speed or IMU (0.13.4) | `filter.odometerVehicleNeedsSpeedOrImu` | `true` | both | stale `vehicle` activity alone credits the odometer |
| EKF gate relief while pulling away (0.13.5) | `filter.ekfGateDopplerRelief`, `ekfGateReliefMinSpeedMps`, `ekfGateReliefMaxSpeedAccuracyMps`, `ekfGateReliefMaxAccuracyMeters`, `ekfGateReliefInflation` | `true` / 3 m/s / 2.5 m/s / 10 m / 4.0 | both | accurate Doppler-consistent fixes are refused while a car accelerates and the published point trails (up to 21 m for ~3 s in a field drive) |
| Odometer across a gap (0.13.2) | `filter.odometerPreserveAcrossGap` | `true` | both | a gap `reset()` zeroes the distance already driven |
| Skip-hop cap (0.13.3) | `filter.odometerSkipHopMaxMeters`, `lockReleaseSkipHopOnlyFromStill` | 40 m / `true` | both | every post-wake hop is discarded (a 96–124 m real hop was lost) |
| Skip-hop pin age (0.13.4) | `filter.odometerSkipHopMaxPinAgeMs` (`0` = motion evidence only, `< 0` = 0.13.3 any hop above the cap) | 30 s | both | a 50–100 m indoor snap after a long park was credited whenever it exceeded the 40 m cap |
| Large-hop confirmation (0.13.4) | `filter.odometerConfirmLargeHop` / `filter.odometerLargeHopConfirmFixes` | `true` / 2 | both | a single bad fix far from the pin, with motion evidence, after a GNSS gap was credited (hundreds of metres) and never undone |
| Hop credit on a moving-Doppler trail (0.13.5) | `filter.odometerHopMotionTrail`, `odometerHopTrailMinFixes`, `odometerHopTrailWindowMs`, `odometerHopTrailMinSpeedMps` | `true` / 1 / 45 s / 2.0 m/s | both | a real hop at a lock release or after sparse fixes is discarded when the Doppler is moving but not "usable" (35-50 m lost per departure) |
| Trail step rule (0.13.5) | `filter.odometerHopTrailStepMaxMs` | 5 s | both | (30 s = earlier rule) a trail fix 6-30 s after the previous raw fix had to match the step speed, so a car that started part-way through a low-power interval was not trail evidence (4 Dec 21:04:55) |
| Odometer gap bridge (0.13.5) | `filter.odometerBridgeGap`, `odometerGapBridgeMaxMs` | `true` / 15 min (from the last raw fix) | both | the straight-line distance across a GNSS gap reset is not credited (179 m lost in a 3 Dec tunnel-like gap) |
| Gap credit (0.13.5) | `filter.odometerGapBridgeAwaitAccurate`, `odometerGapBridgeAwaitMs`, `odometerGapBridgeDopplerEvidence`, `odometerGapBridgeMinSpeedMps`, `odometerGapBridgeConfirmMs` (0 = decide on the first accurate point) | `true` / 60 s / `true` / 2.0 m/s / 30 s | both | a coarse first post-gap point consumes the bridge, and a `moving` state without a trail drops it (7 Dec 13:27 WIB: ~1 km after a stop not credited) |
| Lock relocation (0.13.5) | `filter.lockRelocateEnabled`, `lockRelocateMinFixes`, `lockRelocateMinDistanceMeters`, `lockRelocateAccuracyFactor`, `lockRelocateMaxAccuracyMeters`, `lockRelocateClusterMeters`, `lockRelocateMaxSpanMs`, `lockRelocateMaxSpeedMps` (0 = no teleport guard), `lockRelocateCreditOdometer` | `true` / 3 / 150 m / 10 / 15 m / 50 m / 180 s / 15 m/s / `true` | both | a locked pin moves only on a corroborated wake or the geofence fallback (7 Dec 12:57 WIB: a 300 m walk to the car was pinned for 3 min, then credited as one 316 m hop) |
| Short lock relocation after a gap (0.13.6) | `filter.lockRelocateNearMinDistanceMeters` (0 = off), `lockRelocateNearMaxAccuracyMeters`, `lockRelocateNearMinSatellites`, `lockRelocateNearMinGapMs`, `lockRelocateSpanIntervalFactor` (0 = fixed span), `lockRelocateMaxSpanLimitMs` | 50 m / 8 m / 8 / 60 s / 1.5 / 10 min | both | a walk shorter than 150 m while parked (low power / locked) is never followed (9 Dec 09:17-09:22 WIB: the point stayed ~57 m from where the phone was) |
| Post-gap confirmation (0.13.5) | `filter.postGapConfirmEnabled`, `postGapConfirmMinGapMs`, `postGapConfirmWindowMs`, `postGapConfirmFixes`, `postGapConfirmMinMeters`, `postGapConfirmAccuracyFactor`, `postGapConfirmAgreeMeters`, `postGapConfirmMaxSpeedMps`, `postGapConfirmTrustDoppler`, `postGapConfirmTrustAccuracyMeters` | `true` / 120 s / 120 s / 3 / 50 m / 2 / 30 m / 50 m/s / `true` / 10 m | both | a single poor fix after a long gap becomes the published point (7 Dec 18:31:58 WIB: a 29.5 m fix 331 m from the stop for 39 s) |
| Release from the previous raw (0.13.2) | `filter.lockReleaseFromPreviousRaw`, `lockReleaseMaxAccuracyMeters`, `lockReleasePrevRawMaxAgeMs` | `true` / 25 m / 5 s | both | the trail measures from the pin, so a long park keeps the gate closed |
| Vehicle fast release (0.13.2) | `filter.lockReleaseVehicleFastWake`, `lockReleaseFastSpeedMps`, `lockReleaseFastMinFixes`, `lockReleaseFastSpeedAccFactor`, `lockReleaseFastMaxGapMs` | `true` / 3 m/s / 2 / 2.0 / 3 s | both | released only through the trail (`lockReleaseMinFixes` consistent fixes) |
| Spike agreement (0.13.2) | `filter.spikeAgreeFixes` (0 = off), `spikeAgreeRatio`, `spikeAgreeMaxAccuracyMeters` | 3 / 1.5 / 25 m | both | a smooth accuracy rise is rejected for as long as the median lags |
| Spike rejection cap (0.13.2) | `filter.spikeMaxConsecutiveRejects` (0 = off) | 8 | both | a steadily rising accuracy is rejected indefinitely |
| Leave the parked anchor on an outward trail (0.11.0, strict fallback in 0.12.0) | `indoor.anchorTrailExitEnabled` (+ `anchorTrailMinFixes`, `anchorTrailMinStepMeters`, `anchorTrailFarStepMeters`, `anchorTrailMaxAccuracyMeters`, `anchorTrailScaleMinStep`, `anchorTrailMinStepAccuracyFactor`) | `true` (3 / 2 m / 50 m / 20 m / `true` / 0.5) | both | the anchor is left only on IMU / activity / Doppler motion |
| leavingAnchor consecutive fixes (0.12.0) | `indoor.leavingAnchorMinFixes` | 3 | both | `leavingAnchor` is true on the first fix outside the exit radius |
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
| Sideways noise with a trusted course (0.13.5) | `drive.lateralNoiseFactorWithCourse` (`drive.lateralNoiseFactor` without a course) | `1.0` (`0.2`) | both | with `0.2` for every fix the track stays 8-15 m beside consistent fixes and trails turns |
| Course trust factor (0.13.5) | `drive.courseTrustFactor` | `1.0` (was `0.8`) | both | a trusted course is weighted above its reported accuracy |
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

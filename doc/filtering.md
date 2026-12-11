# Filtering, anchor & indoor

## Filtering & gating

Order per fix (in the background isolate):

1. **Mock heuristics** → `mockScore`, `mockReasons` (optionally dropped with `rejectMock: true`).
2. **Quality gate** (null-safe):
   - Geometry known = `hdop != null` **and** `usedInFix ≥ minSatellitesForHdop` (4): reject when HDOP
     > `maxHdop` (`rejectedHdop`) or hAcc > `accuracyThresholdMeters` (`rejectedAccuracy`).
   - Geometry unknown (iOS, < 4 satellites, or HDOP `null`): **accuracy only**; reject when hAcc is
     missing or > `fallbackAccuracyMeters` (`rejectedAccuracyNoHdop`).
   - vAcc is **not a hard gate by default** (`maxVerticalAccuracyMeters: null`; indoor vAcc is often
     poor). vAcc > `verticalConfidenceMeters` (20 m) only lowers `quality`; set
     `maxVerticalAccuracyMeters` to reject (`rejectedVerticalAccuracy`).
   - hAcc between `accuracyThresholdMeters` (15) and `indoor.coarseMaxAccuracyMeters` (30, 50 before 0.9.0) is
     **accepted as `quality = coarse`** (see [Indoor](#indoor--high-rise)).
   - At Start only, a first fix up to `filter.initialFixMaxAccuracyMeters` (100 m) may still be
     published as `initialCoarse` within `initialFixTimeoutMs` (30 s); see [Stationary lock](#stationary-lock--implied-speed).
3. **Speed jump**: reported speed > `maxSpeedKmh` (150) or implied speed between *raw* fixes (minus the
   accuracy margin) > 150 km/h → `rejectedSpeedJump`. After `maxConsecutiveRejections` in a row the
   reference point is reset (e.g. after a tunnel). **Implied speed from the last published / held
   point** (0.12.0, `filter.maxImpliedSpeedMps` default 60 m/s, no accuracy margin,
   `impliedSpeedFromPublishedEnabled: true`) is applied as well, including after an EKF re-init, so a
   65 m indoor snap in under a second is dropped. `0` disables the published-point gate.
4. **Warm-up** (stable accuracy) and **spike** (accuracy > `spikeFactor` × median). From 0.13.5, at
   session start only, two consecutive fixes at most `warmUpFastAccuracyMeters` (12 m) apart in time by ≤ 3 s
   and within max(acc₁ + acc₂, 5 m) of each other end the warm-up at the second fix (`0` = off). After a
   gap reset the full `warmUpStableCount` / `warmUpMinDurationMs` warm-up still applies.
5. **Kinematic Adaptive EKF**:
   - State `x = [px, py, vx, vy]` in a local ENU plane (metres), constant-velocity model with random
     acceleration; the projection re-anchors automatically when it drifts away.
   - Position measurement `R = hAcc²/2` per axis. Doppler velocity (Android `speed`/`bearing` +
     `speedAccuracy`/`bearingAccuracy`, with a floor from the GnssMeasurement pseudorange-rate
     uncertainty; iOS `speed`/`course` + accuracies) is converted to Cartesian with the polar→Cartesian
     Jacobian. Speed without course → non-linear measurement `h(x) = |v|`. Speed < 0.5 m/s → zero-velocity update.
   - **Adaptive Q**: `accelStd` follows the NIS (normalised innovation squared) and measured Doppler
     acceleration, clamped to `minAccelStd..maxAccelStd`.
   - **Mahalanobis gating** of the position (χ² 2-dof, default 13.8 ≈ 99.9 %) → `rejectedJump`
     (multipath). Re-initialisation after consecutive rejections or a gap > `resetAfterGapMs`.
   - Joseph-form update (covariance stays symmetric positive).

```dart
LocationConfig(
  accuracyThresholdMeters: 15,
  filter: FilterConfig(
    maxHdop: 4.0,
    minSatellitesForHdop: 4,
    fallbackAccuracyMeters: 15,      // used when HDOP is null / < 4 satellites
    maxVerticalAccuracyMeters: null, // null (default) = not a gate; set 20 for a hard gate
    maxSpeedKmh: 150,
    warmUpAccuracyMeters: 15,
    warmUpFastAccuracyMeters: 12, // 0.13.5: publish at the 2nd agreeing fix at session start
    spikeFactor: 3.0,
    initialAccelStd: 1.5,            // m/s², adapted automatically
    minAccelStd: 0.3,
    maxAccelStd: 8.0,
    mahalanobisGate: 13.8,
    rejectMock: false,
  ),
)
```

`FilterResult` carries `ekfAccelStd` and `ekfNis` for diagnostics.

## Indoor / high-rise

Indoors a fused fix is typically 20–60 m. A strict 15 m gate would make the output **go completely
silent**, reset the state after a 60 s gap, re-initialise the EKF onto a multipath cluster, and let
IMU heuristics flag honest users. The indoor path avoids all of that:

| # | Feature | Behaviour |
|---|---|---|
| 1 | **Degraded output path** | hAcc ≤ 15 m → `good`; ≤ `indoor.coarseMaxAccuracyMeters` (30) → `coarse` (EKF R from hAcc, still filtered); worse / rejected by another gate → **`held`**: the last filtered fix is re-emitted with `ageMs` and accuracy `acc + k·√age` (`holdAccuracyGrowth`, max `holdMaxAgeMs` 10 min). A gap > 60 s does **not** reset warm-up / the EKF while the IMU says still. Upload policy: `uploadCoarse` (true), `uploadHeld` (false) + `heldUploadIntervalMs`. |
| 2 | **Stationary anchor** | Still (IMU RMS + activity recognition) for ≥ `anchorAfterStillMs` (45 s) → the position is locked to the accuracy-weighted mean of the last `anchorWindow` good fixes, speed 0, small Q (`stationary: true`). **Fast anchor (0.8.0):** when the IMU window, the OS activity (`still`) and GNSS Doppler speed (< `motion.gnssStillSpeedMps` 0.5 m/s with a usable `speedAccuracy`) all agree, it engages after `fastAnchorAfterStillMs` (10 s); the 45 s path is the fallback. **Anchor hold (0.8.0):** while anchored a fix farther than `max(anchorExitMinMeters, anchorExitAccuracyFactor × accuracy)` (25 m / 2× acc) never reaches the EKF, however long it persists, and the position σ is capped at `anchorMaxPositionStdMeters` (2 m), so a persistent GNSS jump cannot win just because the covariance grew. Leaves only on IMU/activity motion **and** `anchorExitConsecutive` consecutive outside fixes, **or** (`anchorSpeedExitEnabled`) when Doppler speed says moving (≥ `motion.gnssMovingSpeedMps` 1.0 m/s for `gnssSpeedMinFixes` 3 fixes), so walking, cycling and driving are not sticky. |
| 3 | **Safe EKF re-init** | After consecutive rejections, re-init only if the rejected fixes agree with each other (≤ `reinitAgreementMeters`), each has accuracy ≤ `reinitMaxAccuracyMeters` (15) **and** IMU/activity shows motion. Otherwise hold + inflate P (capped by `reinitMaxInflation`). |
| 4 | **No false mock accusations** | Indoor drift is reported as `indoorDrift`, not `imuStationaryButMoved` (see the mock table). |
| 5 | **`indoorLikely` + `quality`** | Score 0..1 (`1−Π(1−w)`, threshold `indoorLikelyThreshold` 0.5). Cues: used satellites < 4 (0.35), mean C/N0 of used satellites < 28 dB-Hz (0.35, plus 0.30 below 20), ≥ 8 visible but < 40 % used (0.25), accuracy > 20 m (0.30) / > 40 m (0.50), non-GPS provider (0.25), IMU still (0.15), Wi-Fi radio off with poor accuracy (0.10). Low C/N0 plus many-visible-few-used is enough on its own. Present on every `LocationFix` and payload. |
| 6 | **Activity recognition** | Android: Activity Recognition **Transition API** plus periodic **activity updates** (`motion.activityRecognitionIntervalMs`, default 10 s) via non-exported manifest receivers, explicit `PendingIntent`s (`FLAG_MUTABLE` on Android 12+) and `ACTIVITY_RECOGNITION`; iOS: `CMMotionActivityManager`. Updates carry a confidence (0–100) and keep working when the device is already still (the Transition API alone would stay silent). A `unknown/moving/still` state machine with `motion.stopTimeoutMs` (default 3 min) and, once still, `motion.motionTriggerDelayMs` (default 3 s) before a moving activity is accepted. Optional `balancedWhileStill`. A watchdog re-registers when *updates and transitions* are both silent (`activityWatchdogMs`). |
| 7 | **Barometer** | Android `TYPE_PRESSURE` + `SensorManager.getAltitude`; iOS `CMAltimeter`. `relativeAltitude`, `floorChange` (≈ `floorHeightMeters` 3 m/floor), `floor` when calibrated (`calibrateFloor(floor)` in the lobby), `verticalMotion` (`lift` / `stairs` / `none`) + `verticalSpeed`. No sensor: fields stay empty, no error. |

Measured on a real phone next to a high-floor window: 14–24 satellites used out of ~75 visible, mean
C/N0 22–25 dB-Hz (open sky is typically 35–45), raw accuracy ~3 m but the position wandered up to
~12 m while the phone lay still. The current thresholds classify that as `indoorLikely = true` while
open-sky data (C/N0 ≥ 35, ≥ 50 % of satellites used) stays `false`.

**Driving away from a parked spot (0.11.0, tightened in 0.12.0).** A phone in a car holder can have a
smooth IMU and no usable Doppler speed, so the motion exits of the stationary anchor may never fire.
The anchor can still be left on an *outward trail* (a strict fallback): `anchorTrailMinFixes` (3)
consecutive fixes outside the exit radius, each farther from the anchor than the previous one by at
least `max(anchorTrailMinStepMeters, accuracy × anchorTrailMinStepAccuracyFactor)` when
`anchorTrailScaleMinStep` is true (defaults 2 m / 0.5), or two fixes with an outward step of at least
`anchorTrailFarStepMeters` (50 m) for sparse low-power fixes, all with accuracy <=
`anchorTrailMaxAccuracyMeters` (20 m), and the path must be mostly straight and at least walking pace.
That trail may reset the stop-timeout window if the device is **not yet** still, but **cannot leave
`still`** once the stationary lock is on (GNSS displacement is not corroboration). A static or
back-and-forth multipath cluster, a 2–4 m indoor creep, or a teleport never qualifies. When the EKF
rejects a steady moving run of fixes (for example after a sharp turn without Doppler), it restarts on
the newest fix with the run's speed and heading. `leavingAnchor` becomes true only after
`leavingAnchorMinFixes` (default 3) consecutive outside fixes; it no longer raises the location
priority by itself. The Android still probe is the high-accuracy window while still, and it returns to
low power unless a corroborated wake has already left still. Turn the trail logic off with
`anchorTrailExitEnabled: false`.

### Stationary lock & implied speed

See [Motion and power](motion-and-power.md#stationary-lock-0120) for the wake rules. The filter also
exposes:

- `FilterDecision.pinned` when a raw fix is received while still and the output is the last published
  point;
- `filter.maxImpliedSpeedMps` (60 m/s) against that published / held point, with no accuracy margin;
- `filter.odometerAccuracyThresholdMeters` (20 m) and `LocationFix.odometer`: distance is added only
  when the current published fix is at least this accurate (the threshold used for “false distance”);
- diagnostic fields `distanceToAnchor`, `leavingAnchor`, `filterDecision`, `activityConfidence` on
  `LocationFix` / `FilterResult`.

From 0.13.0, after a corroborated wake the **lock-release gate**
(`filter.lockReleaseGateEnabled`, default `true`) keeps publishing the pin until a new fix is
within `max(lockReleaseMinDistanceMeters, accuracy × lockReleaseAccuracyFactor)` (15 m / 1.0) of
the pin, or `lockReleaseMinFixes` (3) consecutive consistent walking-or-faster fixes (or Doppler
at walking pace) agree. A geofence-confirmed departure is not re-held. The hop from the pin to
the first released fix is omitted from the odometer when `odometerSkipLockReleaseHop` is true
(the default). Filter decisions `pinnedRelease` and `startupHold` record a held pin after a wake
or during the startup publish hold. From 0.13.5, `relocated` records a locked pin moved onto agreeing
far fixes (`lockRelocateEnabled`) and `postGapHold` a far post-gap fix held while the stop stays
published (`postGapConfirmEnabled`); see the odometer table below.

From 0.13.4, `filter.pinPublishedWhileLocked` (default `true`) keeps the published
latitude/longitude on that pin until the gate passes by a consistent trail, the vehicle
fast path, or one of the pin-hold release paths below. A single fix that is merely near
the pin no longer moves the published point, so a still segment does not accumulate a
path while the odometer stays at 0.

While the published point is pinned, any of the following also releases it, even without
Doppler or activity-recognition agreement:

- **Distance release** (`pinDistanceReleaseEnabled`, default `true`): 
  `pinDistanceReleaseMinFixes` (3) consecutive fixes farther than
  `max(pinDistanceReleaseMeters, accuracy × pinDistanceReleaseAccuracyFactor)` (25 m / 2.0)
  from the pin.
- **Max hold** (`pinMaxHoldMs`, default 20 s, `0` = off): raw fixes stay continuously
  outside that same radius for this long.
- **IMU-sustained** (`pinImuReleaseEnabled`, default `true`):
  `pinImuReleaseMinFixes` (3) consecutive fixes displaced beyond the lock-release near
  radius with IMU RMS at or above `motion.imuMotionRms`.

On the 29 Nov drive replay, a 276 s `pinnedRelease` stretch was a *stop* (GNSS within
6 m of the pin, speed 0, quiet IMU, activity still reporting vehicle). Counting a hold
only when the raw fix is more than 15 m from the pin, the longest hold on real driving
is about 1–2 s. The treadmill still-path is 0 m.

From 0.13.4, after an IMU-only wake that follows a still of at least
`filter.imuOnlyWakeMinStillMs` (default 3 min), a jump larger than the lock-release
near radius is not published until activity recognition or Doppler confirms within
`imuOnlyWakeConfirmMs` (default 10 s). `imuOnlyWakeSecondSourceEnabled` is `true` by
default; set it to `false` to restore the 0.13.3 behaviour.

From 0.13.1, `filter.wakeReleaseGateOnAnyWake` (default `true`) arms the gate — and, with
`odometerSkipLockReleaseHop`, the odometer skip-hop — on the first fix after **any** wake out of the
lock (IMU, Doppler, activity), even when that fix is rejected early (for example an anchored
`rejectedJump`). In 0.13.0 the gate was armed only when the woken fix reached the pin-release code,
so a vibration-triggered IMU wake followed by an indoor snap could add a ~25 m hop. A displacement
wake (validated moving trail) and a geofence wake (already checked) are not re-held. The wake source
is reported as `LocationFix.wakeSource` / `FilterResult.toMap()['wakeSource']`
(`imu`, `doppler`, `activity`, `displacement`, `geofence`; `null` while still), and the
`pinnedRelease` detail names it.

### Odometer (0.13.1)

`LocationFix.odometer` only grows on corroborated travel:

| Rule | Option | Default | Effect |
|---|---|---|---|
| Accuracy | `odometerAccuracyThresholdMeters` | 20 m | a published fix worse than this adds nothing |
| Motion evidence | `odometerRequireMotionEvidence`, `odometerMotionEvidenceWindowMs` | `true`, 15 s | only while the motion state is `moving` and IMU / Doppler / activity / displacement evidence is recent (not blocked while the state is still `unknown`, i.e. no IMU / AR yet) |
| Net displacement | `odometerMinNetDisplacementMeters`, `odometerNetWindowMs` | 8 m, 30 s | distance is committed once the position is ≥ 8 m (straight line) from the last committed point: the full path if that took ≤ 30 s, otherwise only the straight-line distance. Jitter around one spot is never counted; the odometer lags real travel by up to 8 m |
| Re-initialisation hop | `odometerSkipReinitHop` | `true` | the hop of a cluster re-init (after `maxConsecutiveRejections` agreeing rejected fixes) or of the speed-jump re-anchor is not counted; the trail re-init (consistent moving trail) still is |
| Doppler consistency | `odometerDopplerConsistency` | `true` | each step is capped at `(speed + speedAccuracy) × dt + accuracy` of the raw fix when a usable Doppler speed is reported |
| Hold when Doppler still (0.13.4) | `odometerHoldWhenDopplerStill` | `true` | a reported speed below `gnssStillSpeedMps` is not odometered (pedestrian gaits exempt); poor `speedAccuracy` still counts as still |
| Vehicle evidence needs speed or IMU (0.13.4) | `odometerVehicleNeedsSpeedOrImu` | `true` | stale `vehicle` activity alone is not odometer evidence |
| Far Doppler first-fix (0.13.4) | `lockReleaseFarDopplerMeters` | `40` m | one usable Doppler sample at `lockReleaseFastSpeedMps` or faster, this far from the pin, wakes and releases |
| Relocation credit needs motion (0.13.5) | `lockRelocateCreditRequiresMotion`, `lockRelocateCreditMinSpeedMps`, `lockRelocateCreditMotionWindowMs` | `true` / 1.0 m/s / 30 s | the relocation (`FilterDecision.relocated`, `lockRelocateEnabled`) always moves the point; the distance is added to the odometer only when the far episode has a usable Doppler >= 1.0 m/s on an accurate fix (>= `lockReleaseFarDopplerMinSatellites` satellites when known) or IMU / activity motion (a far fix with IMU RMS >= `motion.dopplerWakeImuMinRms`, or a motion event within 30 s). No evidence: `not odometered: no motion evidence` |
| Far Doppler fix quality (0.13.5) | `lockReleaseFarDopplerMaxAccuracyMeters`, `lockReleaseFarDopplerMinSatellites`, `lockReleaseFarDopplerAccuracyFactor` | 20 m / 4 / 2.0 | that sample must come from a fix with accuracy <= 20 m, at least 4 satellites used (when `usedInFix` is reported) and a distance from the pin of at least max(`lockReleaseFarDopplerMeters`, 2 x accuracy). A fused network fix (70 m, 0 satellites) can carry a made-up speed of 24 m/s indoors (8 Dec 2026) |
| Wake / release / initial hops | `odometerSkipLockReleaseHop` | `true` | the first fix after a wake or lock release, and the initial-fix hops, are not counted |
| Skip-hop cap (0.13.3) | `odometerSkipHopMaxMeters` | 40 m | a hop is discarded only when it is at most this (a residual indoor snap). A larger hop is real travel that started before the gate released and is credited. `0` always discards |
| Skip-hop pin age (0.13.4) | `odometerSkipHopMaxPinAgeMs` | 30 s | a hop larger than the cap is credited only with recent motion evidence (IMU / activity / Doppler) or when the last published pin is no older than this. That stops a 50–100 m indoor snap after a long park being counted, while a mid-drive hop (young pin) or a real departure with IMU / activity is still counted. `0` = motion evidence only; a negative value restores 0.13.3 (any hop above the cap is credited) |
| Large-hop confirmation (0.13.4) | `odometerConfirmLargeHop`, `odometerLargeHopConfirmFixes` | `true`, 2 | a hop above `odometerSkipHopMaxMeters` that passes the pin-age / motion-evidence check is held, not added at once. It is added when the next N accepted fixes all stay farther than `max(odometerSkipHopMaxMeters, hop / 2)` from the point before the hop (a real drive during a GNSS gap: credited N fixes later, same total). If a fix comes back within that radius, the hop is dropped (a lone bad far fix). The held distance is exposed as `pendingOdometerMeters`, survives `reset(keepOdometer: true)`, and is cleared by a full reset. `false` = credit at once (earlier 0.13.4 behaviour; together with `odometerSkipHopMaxPinAgeMs < 0` this is the exact 0.13.3 behaviour) |
| Hop credit on a moving-Doppler trail (0.13.5) | `odometerHopMotionTrail`, `odometerHopTrailMinFixes`, `odometerHopTrailWindowMs`, `odometerHopTrailMinSpeedMps` | `true`, 1, 45 s, 2.0 m/s | a hop that the skip-hop cap, the Doppler-still hold, `odometerRequireMotionEvidence` or the Doppler consistency cap would drop is held as a large hop (confirmed by the next fix within max(5 m, hop/2)) when a raw fix in the last 45 s had Doppler ≥ max(2.0 m/s, `gnssMovingSpeedMps`), above its speed accuracy, and a displacement from the previous raw fix that agrees with it (0.4 v to 2.5 v + 2 m/s; for steps over 30 s at least max(2 × accuracy, 15 m) and at most v · dt + 2 × accuracy). Indoor Doppler ghosts (1-2 m/s, or a fast reading with a 9 m jump in 0.6 s) do not form a trail. The 1.5 km lone bad fix stays at 0 m. |
| Trail step rule (0.13.5) | `odometerHopTrailStepMaxMs` | 5 s | a trail fix at most this long after the previous raw fix must have moved at 0.4-2.5× its Doppler speed; after a longer interval it needs a displacement of max(2 × accuracy, 15 m) up to speed × interval + 2 × accuracy (the car may have started part-way through). 30 s = the earlier rule. |
| Gap bridge (0.13.5) | `odometerBridgeGap`, `odometerGapBridgeMaxMs` | `true`, 15 min | with `odometerPreserveAcrossGap`, a gap reset of at most 15 min after the last raw fix keeps the last published point (a pinned stop counts as the stop position however old its publish time); the first output after the reset credits the straight line from it as a large hop (pending confirmation) when it is above max(accuracy, cap / 4), below `maxSpeedKmh` over the gap, the motion state is not still and a moving-Doppler trail exists (around the new fix, or trail fixes the filter did not publish between the last published point and the gap: a creep the anchor held, 4 Dec 21:04-21:06 WIB, 80 m). |
| Gap credit (0.13.5) | `odometerGapBridgeAwaitAccurate`, `odometerGapBridgeAwaitMs`, `odometerGapBridgeDopplerEvidence`, `odometerGapBridgeMinSpeedMps`, `odometerGapBridgeConfirmMs` | `true`, 60 s, `true`, 2.0 m/s, 30 s | a coarse first post-gap point (hAcc above `odometerAccuracyThresholdMeters`) does not consume the bridge: it waits up to 60 s for the first accurate published point. A usable GNSS speed of at least max(2.0 m/s, `gnssMovingSpeedMps`) on that point counts as motion evidence, also while the state is `moving`; a moving-Doppler trail counts only when it starts after the first post-gap fix (a Doppler blip on that often coarse fix is not travel: 29 Nov 11:09 still run). Without evidence yet, the bridge stays pending for 30 s and a later moving fix credits it. 7 Dec drive 2: 6,911 m -> 7,894 m in replay. |
| Lock relocation (0.13.5) | `lockRelocateEnabled`, `lockRelocateMinFixes`, `lockRelocateMinDistanceMeters`, `lockRelocateAccuracyFactor`, `lockRelocateMaxAccuracyMeters`, `lockRelocateClusterMeters`, `lockRelocateMaxSpanMs`, `lockRelocateMaxSpeedMps`, `lockRelocateCreditOdometer` | `true`, 3, 150 m, 10, 15 m, 50 m, 180 s, 15 m/s, `true` | while locked (or held by the release gate / an IMU-only wake), fixes with hAcc ≤ 15 m farther than max(150 m, 10 × hAcc) from the pin form a run; fixes within 50 m of the run's weighted centre and within 180 s are kept. Three of them move the pin, the anchor and the EKF onto the centre (decision `relocated`, motion state unchanged) and, with `lockRelocateCreditOdometer`, credit the straight line at once. Teleport guard: the distance divided by the time from the last fix within 150 m of the pin to the first far fix must be ≤ 15 m/s (29 Nov 08:39 still run: 23 m -> 182 m off the pin in 1 s with 3-5 m accuracy is refused). A worse-accuracy far fix neither counts nor breaks the run. |
| Short lock relocation after a gap (0.13.6) | `lockRelocateNearMinDistanceMeters`, `lockRelocateNearMaxAccuracyMeters`, `lockRelocateNearMinSatellites`, `lockRelocateNearMinGapMs`, `lockRelocateSpanIntervalFactor`, `lockRelocateMaxSpanLimitMs` | 50 m, 8 m, 8, 60 s, 1.5, 10 min | the relocation also follows a move of 50-150 m when the phone was not observed for at least 60 s (no fix with hAcc ≤ `lockRelocateMaxAccuracyMeters`; sparse low-power fixes, a probe gap) and the last accurate fix before that gap was within 50 m of the pin. The far fixes must then have hAcc ≤ 8 m, at least 8 satellites used (when reported) and lie farther than max(50 m, 10 × hAcc); fixes inside that radius or less accurate neither count nor break the run. With continuous 1 Hz observation the 150 m rule applies, so indoor drift that grows slowly is not followed. The run's span is max(`lockRelocateMaxSpanMs`, 1.5 × (`lockRelocateMinFixes` - 1) × the interval between its last two fixes), capped at 10 min, so three fixes at a 120 s cadence can agree. The odometer rule (`lockRelocateCreditRequiresMotion`) is unchanged: a relocation without motion evidence moves the point and adds 0 m. 9 Dec 2026 replay: the published point vs the phone's own accurate fixes, 09:17-09:30 WIB p50 57 m -> 2 m, 10:00-10:21 WIB p50 122 m -> 0.4 m; still days, 7 Dec indoor arrival and 8 Dec home indoor unchanged. `0` = 0.13.5 behaviour. |
| Post-gap confirmation (0.13.5) | `postGapConfirmEnabled`, `postGapConfirmMinGapMs`, `postGapConfirmWindowMs`, `postGapConfirmFixes`, `postGapConfirmMinMeters`, `postGapConfirmAccuracyFactor`, `postGapConfirmAgreeMeters`, `postGapConfirmMaxSpeedMps`, `postGapConfirmTrustDoppler`, `postGapConfirmTrustAccuracyMeters` | `true`, 120 s, 120 s, 3, 50 m, 2, 30 m, 50 m/s, `true`, 10 m | after a raw-fix gap of at least 120 s, a fix farther than max(50 m, 2 × hAcc) from the last published point (the stop) is held (decision `postGapHold`, the stop is re-emitted) until three consecutive such fixes agree (each step ≤ max(30 m, sum of accuracies) or ≤ 50 m/s). One fix with hAcc ≤ 10 m and usable moving Doppler confirms at once (30 Nov 18:25: a car already driving when GNSS returned). A fix near the stop, or 120 s after the gap, ends the check. A confirmation by agreement alone is not odometered unless a moving trail started after the first held fix (the gap bridge still applies after a reset). |
| Skip only from still (0.13.3) | `lockReleaseSkipHopOnlyFromStill` | `true` | a wake that happens while already driving (IMU bump) neither arms the release gate nor discards distance |
| GNSS gap (0.13.2) | `odometerPreserveAcrossGap` | `true` | a `reset()` after a gap longer than `resetAfterGapMs` keeps the distance already driven. The distance travelled *during* the gap is not guessed (the first post-gap fix is a skip-hop), so the odometer can lag reality but never over-counts. An explicit reset still zeroes it |

Replay `test/replay/run_20261129_141602_replay_test.dart` (synthetic Eiffel Tower offsets of a
phone lying on a running treadmill) shows the effect: about 23 m of false odometer during the
12-minute still phase with the 0.13.0-equivalent options, 0 m with the 0.13.1 defaults; the
real walk at the end still wakes and is odometered.

### Release gate and spike gate (0.13.2)

The release gate now measures a step against the **previous raw fix** instead of the pinned point
(`lockReleaseFromPreviousRaw`, default `true`), guarded by `lockReleaseMaxAccuracyMeters` (25 m) and
`lockReleasePrevRawMaxAgeMs` (5 s). Measuring from a pin tens of seconds old made the implied speed
look too low, so the gate held real driving for 3–14 s. A stale reference is not used: the current
fix becomes a **seed** (a seed is not a valid step, so the trail still needs
`lockReleaseMinFixes` valid steps).

A fast vehicle path (`lockReleaseVehicleFastWake`, default `true`) releases after
`lockReleaseFastMinFixes` (2) Doppler fixes at or above `lockReleaseFastSpeedMps` (3 m/s) with
`speed ≥ lockReleaseFastSpeedAccFactor × speedAccuracy` (2.0). A `speedAccuracy` of 0 is treated as
missing, and a missing one always requires the full streak (no one-fix activity shortcut). While the
OS still reports `still` and the IMU is quiet, a **soft veto** applies only when Doppler is weak
(`speedAccuracy` missing, or `speed < 2 × factor × speedAccuracy`), so a real departure is not
delayed by activity recognition that has not caught up yet. A coarse fix (worse than
`lockReleaseMaxAccuracyMeters`) never opens the gate. The trail, its seed and the fast-path streak
are cleared on every path that ends a release attempt (reset, gap, near / fast / trail release and an
invalid implied step).

The spike gate accepts a run of rejected fixes when `spikeAgreeFixes` (3) consecutive fixes agree in
accuracy (`spikeAgreeRatio`, 1.5), move consistently (implied speed between
`gnssMovingSpeedMps` and `maxImpliedSpeedMps`) and stay within `spikeAgreeMaxAccuracyMeters` (25 m).
When accuracy rises steadily and never agrees, `spikeMaxConsecutiveRejects` (8) accepts the next fix
that is within that absolute cap. Both are counted as `accepted`, and the usual quality gate and EKF
still apply afterwards.

Replay `test/replay/run_20261129_160447_replay_test.dart` (synthetic Eiffel Tower offsets of the
outdoor drive) shows the effect: with the 0.13.1-equivalent options the release gate held for
hundreds of seconds and the odometer ended near 11.9 km; with the 0.13.2 defaults the longest hold
was ~1.8 s and the odometer ~16.2 km.

From 0.13.0, a **provisional initial location** (`filter.initialFixEnabled`, default `true`) can be
published at Start when the only available fix is too coarse for the quality gate but at or below
`initialFixMaxAccuracyMeters` (100 m), within `initialFixTimeoutMs` (30 s) of the first processed
sample. The decision is `initialCoarse` and `quality = coarse`; the point is not added to the
odometer. When a later fix is at or below `initialFixRefineAccuracyMeters` (30 m) the pin is
updated as `initialRefine`. That hop is not odometered and does not count as motion, so a parked
phone does not start “moving” when GNSS tightens from 50 m to 10 m. Real movement still leaves the
lock through the usual AR / IMU / Doppler wake and the lock-release gate. Mid-drive starts skip
only the hop from the provisional point to the first quality fix, then the trail is counted as
usual. Set `initialFixEnabled: false` to keep the previous “wait for a strict / indoor-coarse
fix” behaviour. From 0.13.4, `initialFixOnlyAtSessionStart` (default `true`) also blocks a
mid-trip `initialCoarse` after a GNSS-gap `reset(keepOdometer: true)` — that path used to
republish a coarse pin (a 77 m jump after a 131 s gap). An explicit `reset()` starts a new
session and may publish a provisional pin again. Set `false` for the 0.13.3 behaviour.

**Silence probe in low power (Android, 0.11.0).** Some fused providers deliver no fix at all at
balanced priority while the phone is driven away (a field drive had 17 minutes without a fix). Without
fixes there is no motion evidence, so low power could only end on the 15-minute provider watchdog. When
the balanced request has delivered nothing for `MotionConfig.stillProbeIntervalMs` (120 s), the service
registers a high-accuracy request for `stillProbeDurationMs` (20 s). Those fixes go through the filter:
a run away from the parked spot ends low power (outward trail above), otherwise the balanced request
returns when the probe ends. A probe emits the status event `stillProbe`. Worst case while parked with
no balanced fixes: 20 s of GNSS every 2 min. Set `stillProbeIntervalMs: 0` to turn it off.

```dart
LocationConfig(
  motion: MotionConfig(
    stillProbeIntervalMs: 120000, // 0 = off
    stillProbeDurationMs: 20000,
  ),
)
```

**Still / drift tuning (0.8.0).** GNSS Doppler speed (with `speedAccuracy`) is a third still/motion input next to
the IMU and the OS activity. It has hysteresis (still below 0.5 m/s, moving from 1.0 m/s, in between keeps the
state) and needs 3 consecutive fixes; a fix without a `speedAccuracy` of at most 1 m/s is ignored. "Moving" is
motion evidence (it ends the still window, so a smooth train or motorway car with a quiet IMU never anchors).
"Still" never makes the state `still` on its own, it is only one vote of the fast anchor. A vehicle idling at a
red light has activity `vehicle`, so it never takes the fast path; drive mode and the vehicle model are
unchanged. Every part can be switched off:

```dart
LocationConfig(
  indoor: IndoorConfig(
    anchorHoldEnabled: true,            // false = 0.7.x (EKF gate only; a persistent jump can snap after ~1-2 min)
    anchorMaxPositionStdMeters: 2.0,    // 0 = no covariance cap while anchored
    anchorSpeedExitEnabled: true,       // Doppler "moving" releases the anchor at once
    fastAnchorEnabled: true,            // false = always wait anchorAfterStillMs
    fastAnchorAfterStillMs: 10000,
    fastAnchorMinFixes: 5,
    fastAnchorRequireActivity: true,    // false = IMU + GNSS speed decide (no activity permission needed)
  ),
  motion: MotionConfig(
    gnssSpeedEnabled: true,             // false = IMU + activity only
    gnssStillSpeedMps: 0.5, gnssMovingSpeedMps: 1.0,
    gnssSpeedMaxAccuracyMps: 1.5, gnssSpeedMinRatio: 3.0, gnssSpeedMinFixes: 3,
  ),
)
```

Diagnostics: `LocationFilterEngine.anchorHeldCount` (fixes dropped by the hold) and `fastAnchorCount`.
`test/replay/replay_field_log_test.dart` replays a field log (JSON lines, one fix per line) offline through the filter.

**Still / hand-jitter / low power (0.9.0).** A phone in the hand rarely goes below IMU RMS 0.4, so the strict
still thresholds kept the state at `moving` for hours. Now motion needs 2 consecutive fixes above `imuMotionRms`
(or one strong shake), and while the OS activity AND the GNSS Doppler speed say still the relaxed hand-jitter
thresholds apply (RMS <= 1.0 starts the still window, RMS > 1.5 for 5 consecutive fixes ends it). Fixes with hAcc
above `indoor.coarseMaxAccuracyMeters` (now 30 m) never move the position. An anchor that froze on a drifting
position moves to a persistent, agreeing cluster of contradicting fixes after 120 s, if the cluster is within
40 m of the anchor (`anchorReanchor*`; bigger jumps still need motion). While the anchor is held the receiver drops to balanced priority + `stillIntervalMs` and, on
Android, the GNSS measurement listener is unregistered (it keeps the receiver tracking at 1 Hz); both
return on motion. Opt-outs:

```dart
LocationConfig(
  indoor: IndoorConfig(
    coarseMaxAccuracyMeters: 50,        // 0.8.x reach (default 30)
    anchorReanchorEnabled: true,        // false = the anchor only ends by motion / Doppler speed
    anchorReanchorAfterMs: 120000, anchorReanchorMinFixes: 20, anchorReanchorMaxAccuracyMeters: 8, anchorReanchorMaxMeters: 40,
  ),
  motion: MotionConfig(
    imuMotionMinFixes: 2,               // 1 = every single fix above imuMotionRms is motion (0.8.x)
    imuStrongMotionRms: 2.0,
    handJitterEnabled: true,            // false = strict imuStillRms / imuMotionRms always
    imuJitterStillRms: 1.0, imuJitterMotionRms: 1.5, imuJitterMinFixes: 5,
    balancedWhenAnchored: true,         // false = low power only after stopTimeoutMs of stillness
    anchoredLowPowerDelayMs: 90000,     // 0.13.5: anchored low power only after 90 s (0 = at once)
    highAccuracyOnAnchorExit: true,     // 0.13.5: a fix outside the anchor -> 1 Hz for highAccuracyBoostMs
    highAccuracyOnMovingDoppler: true,  // 0.13.5: one moving Doppler (>= 2 m/s) -> 1 Hz, state unchanged
    highAccuracyBoostMinSpeedMps: 2.0, highAccuracyBoostMs: 30000,
    fullTrackingWhileStill: false,      // true = keep the GNSS measurement listener in low power
  ),
)
```

Diagnostics: `LocationFilterEngine.reanchorCount`.

```dart
LocationConfig(
  indoor: IndoorConfig(
    coarseMaxAccuracyMeters: 30,
    holdEnabled: true, holdMaxAgeMs: 600000, holdAccuracyGrowth: 2.0,
    uploadCoarse: true, uploadHeld: false, heldUploadIntervalMs: 30000,
    anchorAfterStillMs: 45000, anchorExitMinMeters: 25,
    indoorMinCn0: 28, indoorVeryLowCn0: 20, indoorUsedRatio: 0.4,
  ),
  motion: MotionConfig(stopTimeoutMs: 180000, balancedWhileStill: false),
  heartbeat: HeartbeatConfig(intervalMs: 60000, upload: false),
  barometer: BarometerConfig(floorHeightMeters: 3.0),
)

final loc = FlutterGetBackgroundLoc();
await loc.requestActivityRecognitionPermission();   // Android 10+ / iOS Motion & Fitness
loc.rejectedFixStream.listen((r) => print('${r.decision.name}: ${r.reason}, held=${r.held}'));
loc.heartbeatStream.listen((h) => print('${h.quality} age ${h.ageMs} ms'));
await loc.calibrateFloor(5);                        // "I am on floor 5" (e.g. in the lobby)
```

`positionStream` also emits `held` fixes (turn off with `indoor.emitHeld: false`). The legacy mode
(`indoor: IndoorConfig(enabled: false)`) restores the 0.3.0 behaviour (unconditional EKF re-init).

### Indoor score and state (opt-in, 0.11.0)

The legacy `indoorLikely` flag above is a boolean built from many weak cues, and it can say "no" in a
house even though the roof clearly weakens the signal, or "yes" next to a window. The optional detector
gives a **score from 0 (open sky) to 1 (obstructed)** and a tri-state **`IndoorState`**
(`indoor` / `outdoor` / `unknown`). It is **off by default**; nothing changes until you enable it:

```dart
LocationConfig(
  indoor: IndoorConfig(robust: RobustIndoorConfig(enabled: true)),
);
// later
final fix = loc.lastFilteredFix;            // fix.indoorState, fix.indoorScore, fix.indoorReasons
final health = await loc.healthCheck();     // health.indoorState, health.indoorScore
```

**Android score** = weighted mean of the cues that have data, each normalized to 0..1:

| Cue | 0 at | 1 at | Weight |
|---|---|---|---|
| Average horizontal accuracy over the last 15 s (`accuracyWindowMs`) | 10 m | 40 m | 0.15 |
| Mean C/N0 of the four strongest used satellites (`LocationFix.cn0Top4`) | 35 dB-Hz | 20 dB-Hz | 0.10 |
| **Mean C/N0 of all used satellites** (`LocationFix.cn0`) | 32 dB-Hz | 22 dB-Hz | **0.65** |
| Satellites used in the fix | 8 | 0 | 0.10 |

* A fix from the **`network` provider** raises the score to at least `networkFloor` (0.7).
* **Why the all-satellite mean carries most of the weight.** With 30+ used satellites a phone indoors
  keeps a few strong ones (the top-4 mean stayed about 35 dB-Hz in a ground-floor house) and a 3 m accuracy
  from Wi-Fi/fused positioning, but the *mean* over all used satellites drops to about 25 dB-Hz because the
  roof and walls weaken most paths. The top-4 mean and the accuracy are kept as secondary cues (they catch
  deep indoor and poor fixes); set `weightCn0Mean: 0` to disable the mean cue. Only fixes with at least one
  used satellite contribute to it.
* A cue without data is skipped (weights renormalize). If less than `minCoverage` (0.6) of the weight has
  data, for example while GNSS measurements are paused because the phone lies still, the last score and
  state are **held for `staleHoldMs` (2 min)** and then become `unknown`. Accuracy alone is never
  enough on Android.
* **iOS** exposes no satellite data: only the average accuracy counts, with separate thresholds
  (`iosAccuracyOutdoorMeters` 15 m -> 0, `iosAccuracyIndoorMeters` 65 m -> 1).
* No Wi-Fi scanning, no light sensor, no magnetometer, no third-party package.

**State with hysteresis (time windows, using the fix timestamps):** `indoor` is entered when the score
stays >= `indoorEnterScore` (0.7) for `indoorEnterMs` (12 s) and left when it stays < `indoorExitScore`
(0.4) for `indoorExitMs` (4 s), then `outdoor`. In between the state is kept (`indoor`) or `unknown`.
At least two fixes must support a change. `indoorLikely` is `indoorState == indoor` while enabled.

**How the filter uses it - as a weight, never to drop data:**

| State | Effect (all factors configurable) |
|---|---|
| indoor + still | stationary anchor hold / exit radius x `stillAnchorFactor` (1.5): a stronger anchor |
| indoor + moving | EKF measurement noise x `movingNoiseFactor` (2.0) and the slack of the implied-speed jump test x `movingJumpMarginFactor` (2.0) |
| outdoor / unknown | unchanged |

**Typical values** (one phone, the defaults): open sky (mean 34-37 dB-Hz, tight accuracy) scores
below 0.15 and is `outdoor`; a ground-floor house (mean about 25, top-4 about 35, 32 satellites, 3 m)
scores about 0.5 and stays `unknown`; deep indoor (mean about 20, few satellites, 35 m+) scores above
0.9 and becomes `indoor` after 12 s.

**Honest limits.** This measures *sky obstruction*, not "inside a building". A single-storey house
with a light roof can legitimately look outdoor-ish, and a modern multi-constellation phone often keeps
25-40 used satellites and 3-5 m accuracy there; the score then lands in the undecided middle (`unknown`)
instead of being forced to `indoor`. That is the honest reading of those signals. Tune `cn0OutdoorDbHz`, `satellitesOutdoor` and the thresholds with your own recordings
(`indoorScore`, `indoorState`, `cn0Top4` are part of every fix and the heartbeat). Low-end phones with
fewer constellations give a different distribution than high-end ones.


## Replay a raw-fixes CSV

`dart run tool/replay_published.dart <fixes.csv> <events.csv> <out.csv>` replays a
raw-fixes CSV (only rows with `kind=raw`). Since 0.13.5 it runs the full
`LocationPipeline` with the Balanced preset by default (indoor scorer, drive mode and its
vehicle model included), which is what runs on a phone; `REPLAY_ENGINE_ONLY=1` feeds the
`LocationFilterEngine` directly (the 0.13.4 behaviour) and `REPLAY_PRESET` picks another
preset. The GNSS course (`heading` / `headingAcc` in `extra`) is fed too. Optional
environment variables `REPLAY_FILTER_JSON`, `REPLAY_MOTION_JSON` and `REPLAY_DRIVE_JSON`
take a JSON object that is merged onto the preset's `FilterConfig` / `MotionConfig` /
`DriveConfig`. See the comment at the top of `tool/replay_published.dart` for the
expected columns. A held large hop is visible on the engine as `pendingOdometerMeters`
until it is confirmed or dropped.

### EKF gate relief while pulling away (0.13.5)

After creeping (parking lot, traffic) the EKF's adaptive process noise is small. When the
car then accelerates, the filter falls a few metres behind and the Mahalanobis gate can
refuse accurate fixes: in one field drive two 2 m fixes were rejected while the car went
from 4 to 8 m/s, and the published point was up to 21 m behind for about 3 s. With
`filter.ekfGateDopplerRelief` (default `true`) a refused fix is tried once more after
inflating the covariance by `ekfGateReliefInflation` (4.0) when all of these hold: not
anchored; the fix and the previous raw fix are within `ekfGateReliefMaxAccuracyMeters`
(10 m) and at most 3 s apart; the fix has a Doppler speed of at least
`ekfGateReliefMinSpeedMps` (3 m/s) with an accuracy within
`ekfGateReliefMaxSpeedAccuracyMps` (2.5 m/s); and the step between the two fixes divided
by the time between them is within the two Doppler speeds +- (3 x speed accuracy + both
accuracies / dt). A multipath jump does not match the Doppler speed and is still rejected.
`LocationFilterEngine.gateReliefCount` counts the relieved fixes.


## Drive mode, road-hugging & road snapping

Added in 0.6.0. All of it is optional and costs no sensor: drive mode only reads the filtered speed, the OS
activity and the motion state that are already there.

```dart
LocationConfig(
  drive: DriveConfig(
    enabled: true,        // false = no detector at all (driveMode stays false)
    vehicleModel: true,   // false = report driveMode only, keep the normal EKF
    useActivity: true,    // false = decide on speed only
  ),
  filter: FilterConfig(driveElasticity: true),
  ios: IosConfig(driveActivityType: 'automotiveNavigation'), // null = never switch
)
```

**Detection (hysteresis).** `driveMode` turns on when the OS activity is `vehicle`, or the filtered speed
stays above 15 km/h for 20 s; both also need the speed above 10 km/h. It turns off when the speed stays below
7 km/h for 60 s (a traffic light shorter than that never exits), when a walking/running activity lasts 30 s at
walking speed, when a `still` activity lasts 60 s at standstill, or when the motion state becomes `still`.
Fixes flagged as mock are ignored (no state change). `driveMode` is on every `LocationFix`, every payload
(group `motion`), `motionStream` (`MotionUpdate.driveMode`, `driveReason`), `Heartbeat.driveMode` and
`healthCheck().driveMode`. Every threshold is a `DriveConfig` field.

**Sideways process noise (0.13.5).** The vehicle model gives the EKF a smaller sideways
process noise than the forward one (`drive.lateralNoiseFactor`, 0.2) so a car does not
drift across the road on noisy fixes. Since 0.13.5 that factor applies only to fixes
without a trusted GNSS course; with a trusted course (course accuracy below
`courseTrustMaxAccuracyDeg`, speed at or above `courseTrustMinSpeedMps`)
`drive.lateralNoiseFactorWithCourse` (default 1.0) is used, and `drive.courseTrustFactor`
is 1.0 (the reported course accuracy as is; was 0.8). In real drives the 0.2 factor kept the
filtered track 8-15 m beside consistent fixes for tens of seconds and under-modelled turns
(their acceleration is sideways). Replays of three drives: time-aligned error p50/p95
2.37/5.08 -> 2.30/4.97 m, 1.42/6.41 -> 1.23/6.03 m and 2.54/7.21 -> 2.37/6.67 m. Without a
course the 0.2 factor stays: an isotropic noise there let the heading drift (synthetic
lateral RMS 1.3 m -> 15.6 m). On white synthetic lateral noise with a good course the
model can now be up to about 6 % above the walking model. Set
`lateralNoiseFactorWithCourse` equal to `lateralNoiseFactor` and `courseTrustFactor` to
0.8 for the 0.13.4 behaviour.

**Vehicle EKF model (road-hugging), drive mode only.** Process noise is anisotropic and rotated by the
heading (lateral noise = 0.2 x longitudinal), a soft zero-lateral-velocity pseudo-measurement keeps the track
on a straight road, and the course gets more trust above 5 m/s when its accuracy is below 15 degrees. The model
steps aside by itself when it cannot know the heading (course accuracy >= 25 degrees) and during turns. The
stationary anchor still handles stops; walking and standing behaviour is unchanged. Measured on the test
scenario (straight road, +-8 m lateral noise, speed 7-17 m/s): lateral RMS error 2.6 m -> 1.3 m when the fix has
no usable course; about -30 % with a poor (15 degree) course; neutral with a good course (the Doppler course
already pins the direction). Do not expect magic on a good-course phone.

**iOS.** While drive mode is on `CLLocationManager.activityType` is switched to
`ios.driveActivityType` and restored to `ios.activityType` on exit. Risk: `automotiveNavigation` lets iOS snap
and pause updates to *known roads*; on unmapped roads (off-road, new estates, private roads, some countries)
updates can become sparse or stop (see transistorsoft/flutter_background_geolocation#1027 and
capacitor-background-geolocation#240). Set `driveActivityType: null` if your drivers use such roads.

**Drive elasticity.** In drive mode a fix is only uploaded after the vehicle moved `speed x
drive.elasticSeconds` metres (clamped to `elasticMinMeters`..`elasticMaxMeters`, default 5..60 m), or after
`elasticMaxIntervalMs` (10 s). It affects uploads (and the snapper input), not `positionStream`.

**Road snapping (`RoadSnapper`).** The package contains the interface only - no network code, no dependency:

```dart
abstract class RoadSnapper {
  /// One entry per input, same order, null = not matched. Throwing is allowed.
  Future<List<SnapPoint?>> snap(List<SnapInput> window);
}
```

It runs only in drive mode, on a sliding window of 5-10 fixes (`drive.snapWindow`), at most once per
`drive.snapIntervalMs` (5 s), and gives up after `drive.snapTimeoutMs` (8 s): then the fixes are uploaded
unsnapped, never dropped. Raw/filtered coordinates are kept; `snappedLatitude`, `snappedLongitude` and
`snapConfidence` are added (payload group `snap`) and the fixes are also published on
`FlutterGetBackgroundLoc().snappedFixStream`. Because objects cannot cross isolates, the snapper is created in
the background isolate through your own entry point:

```dart
@pragma('vm:entry-point')
Future<void> myBackgroundMain() => runFlutterGetBackgroundLoc(roadSnapper: MySnapper());

LocationConfig(
  backgroundEntrypoint: BackgroundEntrypoint(
      library: 'package:my_app/main.dart', function: 'myBackgroundMain'),
)
```

`example/lib/osrm_road_snapper.dart` is an `OsrmRoadSnapper` (dart:io `HttpClient`, `/match/v1/driving`,
configurable base URL). **It defaults to the public demo server `router.project-osrm.org`, which is
rate limited and not meant for production traffic** - run your own OSRM instance for real use. The example and
the field-test app have a "Road snapping" switch.

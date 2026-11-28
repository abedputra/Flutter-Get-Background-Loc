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
3. **Speed jump**: reported speed > `maxSpeedKmh` (150) or implied speed between fixes (minus the
   accuracy margin) > 150 km/h → `rejectedSpeedJump`. After `maxConsecutiveRejections` in a row the
   reference point is reset (e.g. after a tunnel).
4. **Warm-up** (stable accuracy) and **spike** (accuracy > `spikeFactor` × median).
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
| 6 | **Activity recognition** | Android: Activity Recognition **Transition API** (`play-services-location`) via a manifest receiver + `ACTIVITY_RECOGNITION`; iOS: `CMMotionActivityManager`. A `unknown/moving/still` state machine with `motion.stopTimeoutMs` (default 3 min). Optional `balancedWhileStill`. A watchdog re-registers when silent (`activityWatchdogMs`). |
| 7 | **Barometer** | Android `TYPE_PRESSURE` + `SensorManager.getAltitude`; iOS `CMAltimeter`. `relativeAltitude`, `floorChange` (≈ `floorHeightMeters` 3 m/floor), `floor` when calibrated (`calibrateFloor(floor)` in the lobby), `verticalMotion` (`lift` / `stairs` / `none`) + `verticalSpeed`. No sensor: fields stay empty, no error. |

Measured on a real phone next to a high-floor window: 14–24 satellites used out of ~75 visible, mean
C/N0 22–25 dB-Hz (open sky is typically 35–45), raw accuracy ~3 m but the position wandered up to
~12 m while the phone lay still. The current thresholds classify that as `indoorLikely = true` while
open-sky data (C/N0 ≥ 35, ≥ 50 % of satellites used) stays `false`.

**Driving away from a parked spot (0.11.0).** A phone in a car holder can have a smooth IMU and no
usable Doppler speed, so the motion exits of the stationary anchor may never fire. The anchor is also
left on an *outward trail*: `anchorTrailMinFixes` (3) consecutive fixes outside the exit radius, each at
least `anchorTrailMinStepMeters` (2 m) farther from the anchor than the previous one (or two fixes with
an outward step of at least `anchorTrailFarStepMeters`, 50 m, for sparse low-power fixes), all with
accuracy <= `anchorTrailMaxAccuracyMeters` (20 m). That counts as motion, so the low-power priority
ends too. A static or back-and-forth multipath cluster or a slow drift never qualifies. When the EKF
rejects a steady moving run of fixes (for example after a sharp turn without Doppler), it restarts on
the newest fix with the run's speed and heading. While the anchored low-power priority is on, a fix
outside the exit radius switches to high accuracy at once (probe), so the trail is confirmed with dense
fixes; a blip that returns inside goes back to low power. Turn the trail logic off with
`anchorTrailExitEnabled: false`.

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
    gnssSpeedMaxAccuracyMps: 1.0, gnssSpeedMinFixes: 3,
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

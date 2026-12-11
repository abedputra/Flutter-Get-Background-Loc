import 'gnss_warmup.dart';
import 'indoor_state.dart';
import 'notification_config.dart';
import 'tracking_preset.dart';

/// Which native location source to use (Android).
enum ProviderMode {
  /// Fused provider when Google Play Services is available, else raw GPS.
  auto,

  /// Google Play Services FusedLocationProvider (PRIORITY_HIGH_ACCURACY).
  fused,

  /// Raw `LocationManager.GPS_PROVIDER` (pure GNSS, no Wi-Fi/cell help).
  gps,
}

/// Who sends the location to your server.
///
/// Single ownership: uploading only ever happens in the **background Dart
/// isolate** (headless engine started by the native service), never natively
/// and never from the UI isolate, so a fix can't be posted twice.
enum SendMode {
  /// Background Dart isolate uploads filtered (or raw) fixes with a persistent
  /// offline queue + exponential retry. Works while the UI is closed.
  dart,

  /// No automatic sending (manual [FlutterGetBackgroundLoc.sendLocation] only).
  none;

  /// Parses a mode name; unknown values give [SendMode.dart].
  static SendMode parse(Object? v) => v == 'none' ? SendMode.none : SendMode.dart;
}

/// Configuration of the Dart filter engine (gating + adaptive EKF).
class FilterConfig {
  /// Creates a FilterConfig.
  const FilterConfig({
    this.enabled = true,
    this.warmUpAccuracyMeters = 15.0,
    this.warmUpMinDurationMs = 3000,
    this.warmUpStableCount = 3,
    this.warmUpMaxDurationMs = 60000,
    this.warmUpFastAccuracyMeters = 12.0,
    this.maxHdop = 4.0,
    this.minSatellitesForHdop = 4,
    this.fallbackAccuracyMeters = 15.0,
    this.maxVerticalAccuracyMeters,
    this.verticalConfidenceMeters = 20.0,
    this.degradedAccuracyMeters = 10.0,
    this.maxSpeedKmh = 150.0,
    this.spikeFactor = 3.0,
    this.spikeMinMeters = 10.0,
    this.ekfEnabled = true,
    this.initialAccelStd = 1.5,
    this.minAccelStd = 0.3,
    this.maxAccelStd = 8.0,
    this.adaptationRate = 0.2,
    this.mahalanobisGate = 13.8,
    this.maxConsecutiveRejections = 5,
    this.defaultCourseStdDeg = 10.0,
    this.resetAfterGapMs = 60000,
    this.rejectMock = false,
    this.driveElasticity = true,
    this.maxImpliedSpeedMps = 60.0,
    this.odometerAccuracyThresholdMeters = 20.0,
    this.impliedSpeedFromPublishedEnabled = true,
    this.lockReleaseGateEnabled = true,
    this.pinPublishedWhileLocked = true,
    this.pinDistanceReleaseEnabled = true,
    this.pinDistanceReleaseMeters = 25.0,
    this.pinDistanceReleaseAccuracyFactor = 2.0,
    this.pinDistanceReleaseMinFixes = 3,
    this.pinMaxHoldMs = 20000,
    this.pinImuReleaseEnabled = true,
    this.pinImuReleaseMinFixes = 3,
    this.imuOnlyWakeSecondSourceEnabled = true,
    this.imuOnlyWakeMinStillMs = 180000,
    this.imuOnlyWakeConfirmMs = 10000,
    this.lockReleaseMinDistanceMeters = 15.0,
    this.lockReleaseAccuracyFactor = 1.0,
    this.lockReleaseMinFixes = 3,
    this.odometerSkipLockReleaseHop = true,
    this.initialFixEnabled = true,
    this.initialFixMaxAccuracyMeters = 100.0,
    this.initialFixTimeoutMs = 30000,
    this.initialFixRefineAccuracyMeters = 30.0,
    this.initialFixOnlyAtSessionStart = true,
    this.wakeReleaseGateOnAnyWake = true,
    this.odometerRequireMotionEvidence = true,
    this.odometerMotionEvidenceWindowMs = 15000,
    this.odometerMinNetDisplacementMeters = 8.0,
    this.odometerNetWindowMs = 30000,
    this.odometerSkipReinitHop = true,
    this.odometerDopplerConsistency = true,
    this.odometerHoldWhenDopplerStill = true,
    this.odometerVehicleNeedsSpeedOrImu = true,
    this.odometerPreserveAcrossGap = true,
    this.lockReleaseSkipHopOnlyFromStill = true,
    this.odometerSkipHopMaxMeters = 40.0,
    this.odometerSkipHopMaxPinAgeMs = 30000,
    this.odometerConfirmLargeHop = true,
    this.odometerLargeHopConfirmFixes = 2,
    this.odometerHopMotionTrail = true,
    this.odometerHopTrailMinFixes = 1,
    this.odometerHopTrailWindowMs = 45000,
    this.odometerHopTrailMinSpeedMps = 2.0,
    this.odometerHopTrailStepMaxMs = 5000,
    this.odometerBridgeGap = true,
    this.odometerGapBridgeMaxMs = 900000,
    this.ekfGateDopplerRelief = true,
    this.ekfGateReliefMinSpeedMps = 3.0,
    this.ekfGateReliefMaxSpeedAccuracyMps = 2.5,
    this.ekfGateReliefMaxAccuracyMeters = 10.0,
    this.ekfGateReliefInflation = 4.0,
    this.lockReleaseFromPreviousRaw = true,
    this.lockReleaseMaxAccuracyMeters = 25.0,
    this.lockReleasePrevRawMaxAgeMs = 5000,
    this.lockReleaseVehicleFastWake = true,
    this.lockReleaseFastSpeedMps = 3.0,
    this.lockReleaseFastMinFixes = 2,
    this.lockReleaseFastSpeedAccFactor = 2.0,
    this.lockReleaseFastMaxGapMs = 3000,
    this.lockReleaseFarDopplerMeters = 40.0,
    this.lockReleaseFarDopplerMaxAccuracyMeters = 20.0,
    this.lockReleaseFarDopplerMinSatellites = 4,
    this.lockReleaseFarDopplerAccuracyFactor = 2.0,
    this.imuOnlyWakeConfirmOnUsableDoppler = true,
    this.spikeAgreeFixes = 3,
    this.spikeAgreeRatio = 1.5,
    this.spikeAgreeMaxAccuracyMeters = 25.0,
    this.spikeMaxConsecutiveRejects = 8,
    this.lockRelocateEnabled = true,
    this.lockRelocateMinFixes = 3,
    this.lockRelocateMinDistanceMeters = 150.0,
    this.lockRelocateAccuracyFactor = 10.0,
    this.lockRelocateMaxAccuracyMeters = 15.0,
    this.lockRelocateClusterMeters = 50.0,
    this.lockRelocateMaxSpanMs = 180000,
    this.lockRelocateCreditOdometer = true,
    this.lockRelocateCreditRequiresMotion = true,
    this.lockRelocateCreditMinSpeedMps = 1.0,
    this.lockRelocateCreditMotionWindowMs = 30000,
    this.lockRelocateMaxSpeedMps = 15.0,
    this.lockRelocateNearMinDistanceMeters = 50.0,
    this.lockRelocateNearMaxAccuracyMeters = 8.0,
    this.lockRelocateNearMinSatellites = 8,
    this.lockRelocateNearMinGapMs = 60000,
    this.lockRelocateSpanIntervalFactor = 1.5,
    this.lockRelocateMaxSpanLimitMs = 600000,
    this.odometerGapBridgeAwaitAccurate = true,
    this.odometerGapBridgeAwaitMs = 60000,
    this.odometerGapBridgeDopplerEvidence = true,
    this.odometerGapBridgeMinSpeedMps = 2.0,
    this.odometerGapBridgeConfirmMs = 30000,
    this.postGapConfirmEnabled = true,
    this.postGapConfirmMinGapMs = 120000,
    this.postGapConfirmWindowMs = 120000,
    this.postGapConfirmFixes = 3,
    this.postGapConfirmMinMeters = 50.0,
    this.postGapConfirmAccuracyFactor = 2.0,
    this.postGapConfirmAgreeMeters = 30.0,
    this.postGapConfirmMaxSpeedMps = 50.0,
    this.postGapConfirmTrustDoppler = true,
    this.postGapConfirmTrustAccuracyMeters = 10.0,
  });

  /// Master switch of the Dart filter. false passes raw fixes through unchanged.
  final bool enabled;

  /// Warm-up: hold output until accuracy is below this for
  /// [warmUpStableCount] consecutive fixes and [warmUpMinDurationMs] passed.
  final double warmUpAccuracyMeters;

  /// Minimum time (ms) the filter observes before it starts emitting fixes.
  final int warmUpMinDurationMs;

  /// Number of stable fixes needed (together with the minimum duration) to finish the filter warm-up.
  final int warmUpStableCount;

  /// After this long warm-up ends anyway (fixes are still gated).
  final int warmUpMaxDurationMs;

  /// Fast warm-up (0.13.5): two consecutive fixes at or below this accuracy (m)
  /// that agree with each other (distance at most the sum of their accuracies,
  /// at least 5 m, at most 3 s apart) end the warm-up at once, without waiting
  /// for [warmUpStableCount] fixes and [warmUpMinDurationMs]. A lone first fix
  /// is never enough. On the 3 Dec field run the first raw fix was already 4 m
  /// A: 0.1 s); with this rule it comes with the second fix (~1 s). Default
  /// 12 m: on the 4 Dec run (power-saving mode on) the first raw fixes were
  /// 11.0, 11.0 and 10.1 m, so a 10 m limit missed them (first point 4.7 s).
  /// Session start only (not after a gap reset). 0 disables (pre-0.13.5 behaviour).
  final double warmUpFastAccuracyMeters;

  /// HDOP gate, only used when HDOP is known and >= [minSatellitesForHdop]
  /// satellites are used in the fix.
  final double maxHdop;

  /// Fewest satellites used in a fix before its HDOP is trusted for gating.
  final int minSatellitesForHdop;

  /// Null-safe gating: when HDOP is null or satellites < [minSatellitesForHdop]
  /// (always the case on iOS) only the horizontal accuracy is evaluated and the
  /// fix is dropped above this threshold.
  final double fallbackAccuracyMeters;

  /// HARD gate: drop fixes whose vertical accuracy is worse than this.
  /// Default null (off): vAcc is confidence-only, see [verticalConfidenceMeters].
  final double? maxVerticalAccuracyMeters;

  /// Confidence-only: a fix with vAcc above this is emitted as
  /// [FixQuality.degraded] instead of being dropped.
  final double verticalConfidenceMeters;

  /// Accepted fixes with hAcc above this (but below the gate) are `degraded`.
  final double degradedAccuracyMeters;

  /// Abnormal speed gate (reported Doppler speed or implied jump speed).
  final double maxSpeedKmh;

  /// Reject fixes whose accuracy jumps above `median * spikeFactor`.
  final double spikeFactor;

  /// Smallest accuracy value (m) that can count as an accuracy spike.
  final double spikeMinMeters;

  /// Run the Kinematic Adaptive EKF on accepted fixes. false emits the gated raw fixes.
  final bool ekfEnabled;

  /// Adaptive process noise (white acceleration, m/s²): start / min / max.
  final double initialAccelStd;

  /// Lower bound (m/s^2) of the adaptive process-noise acceleration.
  final double minAccelStd;

  /// Upper bound (m/s^2) of the adaptive process-noise acceleration.
  final double maxAccelStd;

  /// 0..1 – how fast Q follows observed dynamics (NIS + Doppler acceleration).
  final double adaptationRate;

  /// Chi-square 2-dof gate on the EKF position innovation (13.8 = 99.9 %).
  final double mahalanobisGate;

  /// After this many consecutive Mahalanobis rejections the filter re-initialises on the new fixes.
  final int maxConsecutiveRejections;

  /// Course noise used when the platform gives no course accuracy.
  final double defaultCourseStdDeg;

  /// Gap after which warm-up and the EKF restart.
  final int resetAfterGapMs;

  /// Drop fixes that are OS-flagged mock or exceed the mock score threshold.
  final bool rejectMock;

  /// In drive mode only (`drive.enabled`): upload a fix only after the vehicle
  /// moved a speed-proportional distance ([DriveConfig.elasticSeconds] x speed,
  /// clamped to [DriveConfig.elasticMinMeters]..[DriveConfig.elasticMaxMeters])
  /// or [DriveConfig.elasticMaxIntervalMs] passed. Cuts upload volume on
  /// highways without thinning slow city driving. false = every fix.
  final bool driveElasticity;

  /// Implied-speed gate against the last *published or held* point (including after an
  /// EKF re-init). A new raw fix whose implied speed from that point exceeds this (m/s)
  /// is rejected. Unlike [maxSpeedKmh] (raw-to-raw, with an accuracy margin), this gate
  /// uses no accuracy margin, so a 65 m snap in under a second is dropped. `0` disables it.
  final double maxImpliedSpeedMps;

  /// Odometer / false-distance: distance is only added when the current published fix
  /// has a horizontal accuracy at or below this (m). `0` disables the accuracy filter
  /// (every accepted step is counted).
  final double odometerAccuracyThresholdMeters;

  /// Apply [maxImpliedSpeedMps] against the last published / held point. false keeps only
  /// the raw-to-raw [maxSpeedKmh] gate.
  final bool impliedSpeedFromPublishedEnabled;

  /// After a corroborated wake leaves still, keep publishing the pin until a
  /// release condition is met (a fix near the pin, [lockReleaseMinFixes]
  /// consistent walking-or-faster fixes, or Doppler at walking pace). Stops a
  /// single indoor GNSS snap being published when the phone is merely picked up.
  final bool lockReleaseGateEnabled;

  /// When true, the published latitude/longitude stay on the lock pin until the
  /// release gate passes by a consistent trail or the vehicle fast path. A
  /// single fix that is merely within [lockReleaseMinDistanceMeters] of the pin
  /// does not move the published point (GNSS jitter after a false wake no
  /// longer walks the still-segment path while the odometer stays at 0).
  /// Default `true`. A near-pin fix does not itself move the published point.
  ///
  /// While this is true, any of the following also releases the pin (even
  /// without Doppler or activity-recognition agreement):
  /// [pinDistanceReleaseEnabled], [pinMaxHoldMs], [pinImuReleaseEnabled].
  final bool pinPublishedWhileLocked;

  /// When [pinPublishedWhileLocked] is true, [pinDistanceReleaseMinFixes]
  /// consecutive fixes farther than
  /// `max(pinDistanceReleaseMeters, accuracy * pinDistanceReleaseAccuracyFactor)`
  /// from the pin release immediately. false turns this path off.
  final bool pinDistanceReleaseEnabled;

  /// Distance (m) used with [pinDistanceReleaseAccuracyFactor] to decide that a
  /// fix has left the pin. Default 25 m.
  final double pinDistanceReleaseMeters;

  /// Accuracy scale for the distance-release radius. Default 2.0, so a 20 m
  /// accuracy sample must be more than 40 m from the pin.
  final double pinDistanceReleaseAccuracyFactor;

  /// Consecutive far fixes needed for a distance release. `0` disables this path.
  final int pinDistanceReleaseMinFixes;

  /// If raw fixes stay continuously outside the distance-release radius for
  /// this long (ms), release even when the consecutive-fix count is not met.
  /// Default 20 s. `0` disables this path.
  final int pinMaxHoldMs;

  /// When [pinPublishedWhileLocked] is true, sustained IMU motion plus fixes
  /// displaced from the pin (beyond the lock-release near radius) is enough
  /// to release. false turns this path off.
  final bool pinImuReleaseEnabled;

  /// Consecutive displaced fixes with IMU RMS at or above
  /// [MotionConfig.imuMotionRms] needed for an IMU release. `0` disables this path.
  final int pinImuReleaseMinFixes;

  /// After an IMU-only wake that follows a still of at least
  /// [imuOnlyWakeMinStillMs], do not publish a jump larger than the lock-release
  /// near radius until activity recognition or Doppler confirms within
  /// [imuOnlyWakeConfirmMs]. false keeps the 0.13.3 behaviour (an IMU trail
  /// alone can publish the jump).
  final bool imuOnlyWakeSecondSourceEnabled;

  /// Minimum still duration (ms) before an IMU-only wake is held for a second
  /// source. `0` applies the rule to every IMU-only wake out of the lock.
  final int imuOnlyWakeMinStillMs;

  /// How long (ms) to wait for activity recognition or Doppler after an IMU-only
  /// wake. If the window elapses with no second source, a jump larger than the
  /// near radius stays pinned. `0` disables the wait (equivalent to turning
  /// [imuOnlyWakeSecondSourceEnabled] off).
  final int imuOnlyWakeConfirmMs;

  /// Minimum distance (m) from the pin that counts as "near" for a lock-release.
  /// The effective radius is `max(this, accuracy * lockReleaseAccuracyFactor)`.
  final double lockReleaseMinDistanceMeters;

  /// Accuracy scale used with [lockReleaseMinDistanceMeters].
  final double lockReleaseAccuracyFactor;

  /// Consecutive consistent good fixes, at walking pace or faster and no faster
  /// than [maxImpliedSpeedMps], needed to leave the pin when the new point is
  /// not already near it.
  final int lockReleaseMinFixes;

  /// Do not add the hop from the pinned point to the first released fix to the
  /// odometer (that hop is often residual indoor GNSS, not real travel).
  final bool odometerSkipLockReleaseHop;

  /// Publish a provisional first location at Start when the only available fix
  /// is too coarse for the normal quality gate (for example indoor hAcc 40–70 m).
  /// The fix is flagged [FilterDecision.initialCoarse] and is not added to the
  /// odometer. false keeps the previous behaviour (wait for a strict / indoor-coarse fix).
  final bool initialFixEnabled;

  /// Maximum horizontal accuracy (m) accepted for a provisional initial fix.
  final double initialFixMaxAccuracyMeters;

  /// How long after the first processed fix a coarse sample may still be used
  /// as the provisional initial location (ms).
  final int initialFixTimeoutMs;

  /// A later fix at or below this accuracy (m) replaces the provisional pin.
  /// That refine hop is not added to the odometer and does not count as motion.
  /// Real AR / IMU / Doppler wakes still leave the lock through the release gate.
  final double initialFixRefineAccuracyMeters;

  /// When true, a provisional [FilterDecision.initialCoarse] pin is only published
  /// at the start of a tracking session. A GNSS-gap `reset(keepOdometer: true)`
  /// must not publish a mid-trip coarse pin (a field run jumped 77 m after a 131 s
  /// gap). An explicit `reset()` starts a new session and may publish one again.
  /// false restores the 0.13.3 behaviour.
  final bool initialFixOnlyAtSessionStart;

  /// Arm the lock-release gate (and, with [odometerSkipLockReleaseHop], skip the
  /// odometer hop) on the first fix after ANY still-to-moving wake (IMU, Doppler,
  /// activity, displacement or geofence), even when that fix is rejected early by
  /// the stationary anchor. false keeps the 0.13.0 behaviour, where the gate was
  /// armed only when the woken fix reached the pin-release code path.
  final bool wakeReleaseGateOnAnyWake;

  /// Only add distance to the odometer while the motion state is `moving` and
  /// there is motion evidence (IMU, Doppler, activity, displacement or geofence)
  /// within [odometerMotionEvidenceWindowMs]. When the motion tracker has no
  /// inputs yet (state `unknown`) the odometer is not blocked.
  final bool odometerRequireMotionEvidence;

  /// Window (ms) of the motion evidence required by [odometerRequireMotionEvidence].
  final int odometerMotionEvidenceWindowMs;

  /// The odometer only commits distance once the published position has moved
  /// at least this far (m, straight line) from the last committed point. Jitter
  /// that oscillates around one spot is never counted. 0 disables the check
  /// (every accepted step is added, as in 0.13.0). The odometer therefore lags
  /// real travel by up to this distance.
  final double odometerMinNetDisplacementMeters;

  /// When the net displacement of [odometerMinNetDisplacementMeters] is reached
  /// within this window (ms), the full path since the last committed point is
  /// added; after a longer time only the straight-line net distance is added and
  /// the stale path is dropped.
  final int odometerNetWindowMs;

  /// Do not add the hop of a filter re-initialisation (cluster reinit after
  /// [maxConsecutiveRejections] agreeing rejected fixes, or the speed-jump
  /// re-anchor) to the odometer. The trail reinit (a consistent moving trail)
  /// is still counted.
  final bool odometerSkipReinitHop;

  /// Cap each odometer step at `(speed + speedAccuracy) * dt + accuracy` of the
  /// raw fix when the platform reports a usable Doppler speed (accuracy at or
  /// below [MotionConfig.gnssSpeedMaxAccuracyMps], or no speed accuracy). A
  /// position hop that Doppler says did not happen is not counted. A min-net
  /// commit is capped by the same limit so net displacement cannot bypass it.
  final bool odometerDopplerConsistency;

  /// When a usable Doppler speed is below [MotionConfig.gnssStillSpeedMps], do
  /// not add distance to the odometer. Stops GNSS wander (and 80 m snaps) being
  /// credited while the phone is parked and the motion state is still `moving`
  /// because activity recognition says `vehicle`. Pedestrian / bicycle
  /// activities are exempt: walking Doppler is often near zero. false keeps
  /// the previous behaviour.
  final bool odometerHoldWhenDopplerStill;

  /// When [odometerRequireMotionEvidence] is true, a vehicle activity alone is
  /// not enough to credit the odometer: IMU must be in motion or Doppler must
  /// say moving. Walking / running / on-foot always count. false keeps the
  /// previous behaviour (any moving activity is evidence).
  final bool odometerVehicleNeedsSpeedOrImu;

  /// Keep the cumulative odometer across a filter `reset()` caused by a GNSS gap
  /// ([resetAfterGapMs]) or a mid-run `configure()`. The distance travelled during
  /// the gap itself is not guessed (the first fix after the gap is a skip-hop), so
  /// the odometer can be slightly lower than reality but never over-counts.
  /// An explicit user reset still zeroes it. false restores the 0.13.1 behaviour
  /// where a gap zeroed the odometer.
  final bool odometerPreserveAcrossGap;

  /// Skip the odometer hop only when the wake really leaves a still lock. A wake
  /// while the phone is already driving (an IMU bump over a speed bump) must not
  /// discard the distance driven since the last fix: a field run lost 252 m of
  /// 5.8 km that way. false restores the 0.13.2 behaviour (any wake skips).
  final bool lockReleaseSkipHopOnlyFromStill;

  /// Largest hop (m) the release / wake skip-hop may discard. A small hop is a
  /// residual indoor snap (the reason the skip exists); a larger one is real travel
  /// that started before the release gate let go, so it is credited. A field drive
  /// lost 123.7 m and 96.3 m that way. 0 = the skip is never capped (always skip).
  final double odometerSkipHopMaxMeters;

  /// A hop larger than [odometerSkipHopMaxMeters] is credited only when there is
  /// recent motion evidence (IMU, activity, Doppler) or the last published pin is
  /// no older than this (ms). That stops a 50–100 m indoor GNSS snap after a long
  /// park from being counted, while a mid-drive hop (young pin) or a real departure
  /// with IMU / activity is still counted. 0 = only motion evidence may credit the
  /// hop. A negative value restores the 0.13.3 behaviour (any hop above the cap
  /// is credited).
  final int odometerSkipHopMaxPinAgeMs;

  /// A hop larger than [odometerSkipHopMaxMeters] that passes the pin-age /
  /// motion-evidence check (typically the first fix after a GNSS gap while
  /// driving) is held back and added only after the next
  /// [odometerLargeHopConfirmFixes] accepted fixes stay away from the point
  /// before the hop (farther than `max(odometerSkipHopMaxMeters, hop / 2)`).
  /// If a later fix comes back near that point, the hop was a bad fix and is
  /// dropped. A real drive during the gap is still credited, about one to two
  /// seconds later. false keeps the previous behaviour (credited at once).
  final bool odometerConfirmLargeHop;

  /// Accepted fixes needed to confirm a held large hop ([odometerConfirmLargeHop]).
  final int odometerLargeHopConfirmFixes;

  /// Motion-trail hop credit (0.13.5). A skip-hop (the first fix after a lock
  /// release or a filter re-initialisation) is normally dropped when it is at
  /// most [odometerSkipHopMaxMeters], and the Doppler-still hold drops it when the
  /// arrival fix reports ~0 m/s. When at least [odometerHopTrailMinFixes] raw
  /// fixes in the last [odometerHopTrailWindowMs] reported a GNSS speed at or
  /// above [odometerHopTrailMinSpeedMps] and above their own speed accuracy
  /// (a real travel trail), the hop is credited instead, still through the
  /// [odometerConfirmLargeHop] hold (confirm radius `hop / 2`, so a fix that
  /// falls back towards the old point drops it). Field cases (3 Dec): a 35 m
  /// release hop after a 5.5-minute stop (11:54) and a 50 m creep at 12:53
  /// (Competitor A logged it at 1 Hz) were never counted. false = pre-0.13.5.
  final bool odometerHopMotionTrail;

  /// Moving-Doppler raw fixes required for [odometerHopMotionTrail] (default 1).
  final int odometerHopTrailMinFixes;

  /// Look-back window (ms) for [odometerHopMotionTrail] (default 45000).
  final int odometerHopTrailWindowMs;

  /// Minimum GNSS speed (m/s) of a trail fix for [odometerHopMotionTrail] and
  /// [odometerBridgeGap] (default 2.0; never below [MotionConfig.gnssMovingSpeedMps]).
  /// A trail fix must also have moved like its speed says since the previous
  /// raw fix (see [odometerHopTrailStepMaxMs]). Indoor runs reported 1.0–1.3 m/s
  /// while the phone lay still, so walking-pace speeds do not count.
  final double odometerHopTrailMinSpeedMps;

  /// Trail step rule (0.13.5, default 5000 ms). When the previous raw fix is at
  /// most this old, a trail fix must have moved at 0.4–2.5× its GNSS speed
  /// (+2 m/s) since it (1 Hz tracking). After a longer (low-power / probe)
  /// interval it needs a clear displacement instead: at least max(2 × accuracy,
  /// 15 m) and at most speed × interval + 2 × accuracy, because the vehicle may
  /// have started part-way through the interval. 4 Dec 21:04:55: a 5.2 m/s fix
  /// 33 m from the previous fix 18 s earlier was a real creep the old 30 s
  /// step-speed rule refused. 30000 = the earlier rule.
  final int odometerHopTrailStepMaxMs;

  /// Gap bridge (0.13.5). After a GNSS gap longer than [resetAfterGapMs] the
  /// filter restarts and, before 0.13.5, the distance across the gap was never
  /// counted. With this on, the straight line from the last published point
  /// before the gap to the first published point after it is credited when the
  /// gap is at most [odometerGapBridgeMaxMs], the implied speed is below
  /// [maxSpeedKmh], and the [odometerHopMotionTrail] evidence holds (moving
  /// Doppler around the new fix, or trail fixes the filter did not publish
  /// between the last published point and the gap, within
  /// [odometerHopTrailWindowMs] of the last raw fix: 4 Dec 21:04–21:06, a creep
  /// held by the anchor at 21:04:55 before a 62 s gap was dropped). It goes through the [odometerConfirmLargeHop]
  /// hold. A straight line under-estimates a curved path, so it never adds more
  /// than the real displacement. false = pre-0.13.5.
  final bool odometerBridgeGap;

  /// Longest raw-fix gap (ms) bridged by [odometerBridgeGap], measured from
  /// the last raw fix before the gap (default 900000 = 15 min). Before the
  /// 0.13.5 gap-credit fix this was measured from the last *published* point
  /// with a 5 min default, so a pinned stop (published once, then held) could
  /// never be bridged: 7 Dec 13:27 WIB, a 6 min 45 s probe gap after a 17 min
  /// stop lost ~1 km. The implied-speed and motion-evidence checks still
  /// apply.
  final int odometerGapBridgeMaxMs;

  /// Doppler-consistent gate relief (0.13.5). When the EKF position gate rejects an
  /// accurate fix while moving, and the step from the previous raw fix matches the
  /// fixes' Doppler speeds, the filter has fallen behind (typically when a car pulls
  /// away after creeping): the covariance is inflated by [ekfGateReliefInflation] and the
  /// fix is tried once more. A multipath jump does not match the Doppler speed and is
  /// still rejected. In a real drive the filter otherwise rejected two 2 m fixes while
  /// accelerating from 4 to 8 m/s and the published point fell up to 21 m behind for
  /// about 3 s. false keeps the 0.13.4 behaviour.
  final bool ekfGateDopplerRelief;

  /// Minimum Doppler speed (m/s) of the fix for [ekfGateDopplerRelief] (vehicles and
  /// bikes; walking and a vibrating still phone never qualify).
  final double ekfGateReliefMinSpeedMps;

  /// Worst speed accuracy (m/s) for [ekfGateDopplerRelief].
  final double ekfGateReliefMaxSpeedAccuracyMps;

  /// Worst horizontal accuracy (m) of the fix and of the previous raw fix for
  /// [ekfGateDopplerRelief].
  final double ekfGateReliefMaxAccuracyMeters;

  /// Covariance inflation factor applied before the retry ([ekfGateDopplerRelief]).
  final double ekfGateReliefInflation;

  /// Measure the lock-release trail from the **previous raw fix** instead of the
  /// pinned point. Without this, the first post-park sample is compared against a
  /// pin tens of seconds old, so the implied speed looks too small and the gate
  /// holds real driving. Guarded by [lockReleaseMaxAccuracyMeters] and
  /// [lockReleasePrevRawMaxAgeMs]; the trail still needs several consistent fixes.
  final bool lockReleaseFromPreviousRaw;

  /// Largest accuracy (m) accepted for the previous raw fix used by the release
  /// trail **and** for a fix released by the vehicle fast path. A coarse fix must
  /// not open the gate on its own.
  final double lockReleaseMaxAccuracyMeters;

  /// A previous raw fix older than this (ms) is not used to measure a release
  /// step; the current fix becomes the trail seed instead (it is not dropped).
  final int lockReleasePrevRawMaxAgeMs;

  /// Release the stationary lock on the fast vehicle path: Doppler speed at or
  /// above [lockReleaseFastSpeedMps] and consistent with its accuracy
  /// (`speed >= lockReleaseFastSpeedAccFactor * speedAccuracy`), for
  /// [lockReleaseFastMinFixes] consecutive fixes. A soft veto applies while the OS
  /// still reports `still` and the IMU is quiet, but only when Doppler is weak
  /// (see the engine) so a real departure is not delayed.
  final bool lockReleaseVehicleFastWake;

  /// Doppler speed (m/s) that counts as vehicle speed on the fast release path.
  final double lockReleaseFastSpeedMps;

  /// Consecutive fast-path fixes needed when the platform reports a speed
  /// accuracy. When `speedAccuracy` is missing (or reported as 0), this is always
  /// required (no faster activity shortcut).
  final int lockReleaseFastMinFixes;

  /// Doppler is accepted when `speed >= factor * speedAccuracy` (≈ factor sigma).
  /// 2.0 accepts speedAccuracy up to half the speed, which covers the common
  /// 1.0–1.5 m/s speed accuracy on Android.
  final double lockReleaseFastSpeedAccFactor;

  /// Reset the fast-path streak when more than this many ms pass between two
  /// qualifying fixes, so a stale streak cannot release a later still.
  final int lockReleaseFastMaxGapMs;

  /// One usable Doppler sample at or above [lockReleaseFastSpeedMps] releases
  /// the pin / lock-release gate (and wakes a still lock) when the fix is at
  /// least this far (m) from the published pin. 0 disables the path. The
  /// default (40 m) is above typical indoor still-probe wander (~27 m on the
  /// 29 Nov treadmill run), so a 2 m/s Doppler transient at 20 m does not
  /// fire. This is how a departure after a long GNSS gap can publish on the
  /// first good fix.
  final double lockReleaseFarDopplerMeters;

  /// The far-Doppler release / wake ([lockReleaseFarDopplerMeters]) only
  /// trusts a fix with horizontal accuracy at or below this (m, default 20).
  /// Indoors the fused provider can report a Wi-Fi / cell fix (70 m, 0 GNSS
  /// satellites) with a made-up speed of 24 m/s (8 Dec 2026 field test); such
  /// a fix must not wake a still phone. 0 disables the check.
  final double lockReleaseFarDopplerMaxAccuracyMeters;

  /// Minimum satellites used in the fix ([LocationFix.usedInFix]) for the
  /// far-Doppler release / wake, when the platform reports it (default 4;
  /// unknown counts pass). 0 disables the check.
  final int lockReleaseFarDopplerMinSatellites;

  /// The far-Doppler release / wake also needs the fix to be at least
  /// this many times its own accuracy from the published pin (default 2.0),
  /// i.e. distance >= max([lockReleaseFarDopplerMeters], factor x accuracy).
  final double lockReleaseFarDopplerAccuracyFactor;

  /// A single usable Doppler sample at or above [MotionConfig.gnssMovingSpeedMps]
  /// confirms the IMU-only second-source wait (no need for the 3-fix
  /// [MotionConfig.gnssSpeedMinFixes] streak). false keeps the 0.13.4
  /// early-review behaviour.
  final bool imuOnlyWakeConfirmOnUsableDoppler;

  /// Accept a run of spike-rejected fixes once this many consecutive fixes agree
  /// in accuracy (and position). 0 disables the escape hatch (0.13.1 behaviour).
  final int spikeAgreeFixes;

  /// Max/min accuracy ratio within the spike buffer for the fixes to count as
  /// agreeing (a smooth accuracy rise rather than a lone spike).
  final double spikeAgreeRatio;

  /// Absolute accuracy (m) an agreeing spike-buffer fix must still satisfy. Stops
  /// a stable indoor 50 m cluster from being accepted just because it agrees.
  final double spikeAgreeMaxAccuracyMeters;

  /// After this many consecutive spike rejections, accept the next fix that is
  /// within [spikeAgreeMaxAccuracyMeters] (handles a steadily rising accuracy that
  /// never agrees within [spikeAgreeRatio]). 0 disables it.
  final int spikeMaxConsecutiveRejects;

  /// Lock relocation (0.13.5, fix E). While the stationary lock (or the
  /// lock-release gate / startup hold) pins the published point, this many
  /// consecutive accurate fixes that agree with each other and lie far from
  /// the pin move the pin onto them: the published point, the anchor and the
  /// EKF jump to the accuracy-weighted centre of the cluster
  /// ([FilterDecision.relocated]). The motion state is not changed. Field case
  /// (7 Dec 12:57–13:00 WIB): the phone was carried ~300 m to a car under a
  /// still lock with silent activity recognition; 21 fixes at 3–13 m accuracy
  /// sat 288–346 m from the pin for three minutes and were all pinned.
  /// false = pre-fix behaviour (only a corroborated wake or the large-radius
  /// geofence fallback can move a locked pin).
  final bool lockRelocateEnabled;

  /// Agreeing far fixes needed by [lockRelocateEnabled] (default 3).
  final int lockRelocateMinFixes;

  /// A fix counts toward [lockRelocateEnabled] only when it is farther than
  /// max(this, [lockRelocateAccuracyFactor] x hAcc) from the pin (default
  /// 150 m). Indoor drift at home with 3 m reported accuracy reached 94–113 m
  /// from the pin on 7 Dec, so the default stays above it.
  final double lockRelocateMinDistanceMeters;

  /// Accuracy factor of the [lockRelocateMinDistanceMeters] radius (default 10).
  final double lockRelocateAccuracyFactor;

  /// Worst horizontal accuracy (m) a fix may have to count toward
  /// [lockRelocateEnabled] (default 15). A worse fix neither counts nor breaks
  /// the run.
  final double lockRelocateMaxAccuracyMeters;

  /// Every fix of the run must lie within this many metres of the run's
  /// weighted centre (default 50).
  final double lockRelocateClusterMeters;

  /// The whole run must fit in this many ms (default 180000). With sparse
  /// fixes the span grows, see [lockRelocateSpanIntervalFactor].
  final int lockRelocateMaxSpanMs;

  /// Short relocation after an unobserved interval (0.13.6). A run whose far
  /// episode began at least [lockRelocateNearMinGapMs] after the previous
  /// accurate fix (the phone was not observed, for example between low-power
  /// fixes or probes), when that previous fix was itself within this distance
  /// of the pin (a cluster already seen drifting away is not a walk), may move
  /// the pin when it lies farther than
  /// max(this, [lockRelocateAccuracyFactor] x hAcc) instead of
  /// [lockRelocateMinDistanceMeters]. Its fixes between this distance and
  /// [lockRelocateMinDistanceMeters] must have accuracy at most
  /// [lockRelocateNearMaxAccuracyMeters] and at least
  /// [lockRelocateNearMinSatellites] satellites (when reported). Continuous
  /// tracking keeps the 150 m rule, because indoor drift grows gradually from
  /// the pin (7 Dec 2026 at home: 3 m fixes up to 113 m away at 1 Hz) while a
  /// walk between sparse fixes shows up as a jump (9 Dec 2026 08:17 and 09:17
  /// WIB: 3 m fixes 60-150 m away after 2-5 min without a fix). Odometer credit
  /// still follows [lockRelocateCreditRequiresMotion]. Default 50 m; 0 = off.
  final double lockRelocateNearMinDistanceMeters;

  /// Worst accuracy (m) of a fix between [lockRelocateNearMinDistanceMeters]
  /// and [lockRelocateMinDistanceMeters] that counts toward a short relocation
  /// (default 8). A worse fix neither counts nor breaks the run.
  final double lockRelocateNearMaxAccuracyMeters;

  /// Satellites used in the fix needed by a short relocation fix, checked only
  /// when the platform reports `usedInFix` (default 8; 0 = off).
  final int lockRelocateNearMinSatellites;

  /// Unobserved time (ms) before the far episode that enables a short
  /// relocation: no fix with accuracy at most [lockRelocateMaxAccuracyMeters]
  /// for at least this long (default 60000).
  final int lockRelocateNearMinGapMs;

  /// Span scaling for sparse fixes: the run may span up to
  /// this x ([lockRelocateMinFixes] - 1) x the interval between its last two
  /// fixes, at least [lockRelocateMaxSpanMs] and at most
  /// [lockRelocateMaxSpanLimitMs] (default 1.5; 0 = fixed span). With fixes
  /// every 110 s three agreeing fixes span about 220 s, more than the fixed
  /// 180 s (9 Dec 2026 08:17-08:21 WIB).
  final double lockRelocateSpanIntervalFactor;

  /// Upper limit (ms) of the scaled span (default 600000).
  final int lockRelocateMaxSpanLimitMs;

  /// Credit the straight line from the old pin to the relocated point to the
  /// odometer at the moment of relocation (default true), so the distance is
  /// counted when the move is seen instead of as one late hop when the lock
  /// finally releases. It skips the large-hop hold: the run already confirmed
  /// the new position.
  final bool lockRelocateCreditOdometer;

  /// With [lockRelocateCreditOdometer], credit the relocation distance only
  /// when the episode shows motion (default true): a usable Doppler speed of at
  /// least [lockRelocateCreditMinSpeedMps] on an accurate far fix (accuracy at
  /// most [lockRelocateMaxAccuracyMeters], enough satellites), or IMU / activity
  /// motion (a far fix with IMU RMS at least [MotionConfig.dopplerWakeImuMinRms],
  /// or a motion / moving-activity event within [lockRelocateCreditMotionWindowMs]).
  /// Without evidence the
  /// point still moves but the odometer does not. 7 Dec 2026 18:32 WIB: three
  /// accurate indoor fixes (speed 0, IMU quiet, activity still) agreed 323 m
  /// from a stale pin and added 323 m while the phone sat at home. false
  /// restores crediting every relocation.
  final bool lockRelocateCreditRequiresMotion;

  /// Doppler speed (m/s) that counts as motion evidence for
  /// [lockRelocateCreditRequiresMotion] (default 1.0, the same as
  /// `MotionConfig.gnssMovingSpeedMps`).
  final double lockRelocateCreditMinSpeedMps;

  /// How recent IMU / activity motion must be (ms, default 30000) to count as
  /// evidence for [lockRelocateCreditRequiresMotion].
  final int lockRelocateCreditMotionWindowMs;

  /// Teleport guard of [lockRelocateEnabled]: the speed implied from the last
  /// fix within [lockRelocateMinDistanceMeters] of the pin to the first far
  /// fix of the episode must be at most this (default 15 m/s). Indoor GNSS can
  /// jump from 23 m to 182 m off the pin in one second and then sit there with
  /// 3–5 m reported accuracy (29 Nov 08:39 still run); a real move under a
  /// silent lock takes minutes (7 Dec: ~306 m in 441 s, 0.7 m/s). 0 disables
  /// the guard.
  final double lockRelocateMaxSpeedMps;

  /// Gap credit (0.13.5). With [odometerBridgeGap] on, a coarse first point
  /// after the gap (hAcc above [odometerAccuracyThresholdMeters]) no longer
  /// consumes the bridge: the bridge waits for the first accurate published
  /// point, for at most [odometerGapBridgeAwaitMs] after the first one. Field
  /// case (7 Dec 13:27:38 WIB): a 17.6 m fix 1,012 m from the stop after a 7 min
  /// gap was published first and the whole move was dropped. false = the
  /// earlier rule (only the first point is considered).
  final bool odometerGapBridgeAwaitAccurate;

  /// Longest wait (ms) for [odometerGapBridgeAwaitAccurate] (default 60000).
  final int odometerGapBridgeAwaitMs;

  /// A usable GNSS speed of at least [odometerGapBridgeMinSpeedMps] on a raw
  /// fix at or after the first accurate post-gap point counts as motion
  /// evidence for the gap bridge, also while the motion state is `moving`
  /// (default true). Without it the bridge needs a moving-Doppler trail
  /// ([odometerHopMotionTrail]) at that point.
  final bool odometerGapBridgeDopplerEvidence;

  /// Minimum speed (m/s) for [odometerGapBridgeDopplerEvidence] (default 2.0,
  /// never below [MotionConfig.gnssMovingSpeedMps]).
  final double odometerGapBridgeMinSpeedMps;

  /// When the first accurate post-gap point has no motion evidence yet, the
  /// bridge stays pending for this many ms (default 30000); a later fix with
  /// moving Doppler or a moving trail then credits it. 0 = decide on the
  /// first accurate point only.
  final int odometerGapBridgeConfirmMs;

  /// Post-gap confirmation (0.13.5, fix G). After a raw-fix gap of at least
  /// [postGapConfirmMinGapMs], a fix farther than max([postGapConfirmMinMeters],
  /// [postGapConfirmAccuracyFactor] x hAcc) from the last published point (the
  /// stop position) is not published until [postGapConfirmFixes] consecutive
  /// such fixes agree (each step at most [postGapConfirmAgreeMeters] or
  /// [postGapConfirmMaxSpeedMps]). Until then the stop position stays the held
  /// point ([FilterDecision.postGapHold]). A fix near the stop ends the check.
  /// Field case (7 Dec 18:31:58 WIB): after a 20 min gap a single 29.5 m fix
  /// 158 m away became the published point and stayed for 39 s. false =
  /// pre-fix behaviour.
  final bool postGapConfirmEnabled;

  /// Raw-fix gap (ms) that starts [postGapConfirmEnabled] (default 120000).
  final int postGapConfirmMinGapMs;

  /// [postGapConfirmEnabled] gives up after this many ms from the first fix
  /// after the gap and publishes normally (default 120000).
  final int postGapConfirmWindowMs;

  /// Agreeing far fixes needed by [postGapConfirmEnabled] (default 3).
  final int postGapConfirmFixes;

  /// Minimum distance (m) from the stop position for [postGapConfirmEnabled]
  /// (default 50).
  final double postGapConfirmMinMeters;

  /// Accuracy factor of [postGapConfirmMinMeters] (default 2).
  final double postGapConfirmAccuracyFactor;

  /// Two consecutive candidate fixes agree when they are at most this far
  /// apart (default 30 m) ...
  final double postGapConfirmAgreeMeters;

  /// ... or when the speed implied between them is at most this (default
  /// 50 m/s), so a car leaving after the gap still confirms.
  final double postGapConfirmMaxSpeedMps;

  /// A post-gap fix with hAcc at most [postGapConfirmTrustAccuracyMeters] and a
  /// usable GNSS speed of at least max(2 m/s, [MotionConfig.gnssMovingSpeedMps])
  /// confirms at once (default true): a car already driving when GNSS returns
  /// (30 Nov 18:25 WIB, 2.9 m fix at 6.6 m/s, 1.5 km from the stop) is not
  /// delayed. The 7 Dec 18:31:58 case (29.5 m fix) does not qualify.
  final bool postGapConfirmTrustDoppler;

  /// Accuracy limit (m) of [postGapConfirmTrustDoppler] (default 10).
  final double postGapConfirmTrustAccuracyMeters;

  /// Serializes this FilterConfig to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {
    'enabled': enabled,
    'warmUpAccuracyMeters': warmUpAccuracyMeters,
    'warmUpMinDurationMs': warmUpMinDurationMs,
    'warmUpStableCount': warmUpStableCount,
    'warmUpMaxDurationMs': warmUpMaxDurationMs,
    'warmUpFastAccuracyMeters': warmUpFastAccuracyMeters,
    'maxHdop': maxHdop,
    'minSatellitesForHdop': minSatellitesForHdop,
    'fallbackAccuracyMeters': fallbackAccuracyMeters,
    'maxVerticalAccuracyMeters': maxVerticalAccuracyMeters,
    'verticalConfidenceMeters': verticalConfidenceMeters,
    'degradedAccuracyMeters': degradedAccuracyMeters,
    'maxSpeedKmh': maxSpeedKmh,
    'spikeFactor': spikeFactor,
    'spikeMinMeters': spikeMinMeters,
    'ekfEnabled': ekfEnabled,
    'initialAccelStd': initialAccelStd,
    'minAccelStd': minAccelStd,
    'maxAccelStd': maxAccelStd,
    'adaptationRate': adaptationRate,
    'mahalanobisGate': mahalanobisGate,
    'maxConsecutiveRejections': maxConsecutiveRejections,
    'defaultCourseStdDeg': defaultCourseStdDeg,
    'resetAfterGapMs': resetAfterGapMs,
    'rejectMock': rejectMock,
    'driveElasticity': driveElasticity,
    'maxImpliedSpeedMps': maxImpliedSpeedMps,
    'odometerAccuracyThresholdMeters': odometerAccuracyThresholdMeters,
    'impliedSpeedFromPublishedEnabled': impliedSpeedFromPublishedEnabled,
    'lockReleaseGateEnabled': lockReleaseGateEnabled,
    'pinPublishedWhileLocked': pinPublishedWhileLocked,
    'pinDistanceReleaseEnabled': pinDistanceReleaseEnabled,
    'pinDistanceReleaseMeters': pinDistanceReleaseMeters,
    'pinDistanceReleaseAccuracyFactor': pinDistanceReleaseAccuracyFactor,
    'pinDistanceReleaseMinFixes': pinDistanceReleaseMinFixes,
    'pinMaxHoldMs': pinMaxHoldMs,
    'pinImuReleaseEnabled': pinImuReleaseEnabled,
    'pinImuReleaseMinFixes': pinImuReleaseMinFixes,
    'imuOnlyWakeSecondSourceEnabled': imuOnlyWakeSecondSourceEnabled,
    'imuOnlyWakeMinStillMs': imuOnlyWakeMinStillMs,
    'imuOnlyWakeConfirmMs': imuOnlyWakeConfirmMs,
    'lockReleaseMinDistanceMeters': lockReleaseMinDistanceMeters,
    'lockReleaseAccuracyFactor': lockReleaseAccuracyFactor,
    'lockReleaseMinFixes': lockReleaseMinFixes,
    'odometerSkipLockReleaseHop': odometerSkipLockReleaseHop,
    'initialFixEnabled': initialFixEnabled,
    'initialFixMaxAccuracyMeters': initialFixMaxAccuracyMeters,
    'initialFixTimeoutMs': initialFixTimeoutMs,
    'initialFixRefineAccuracyMeters': initialFixRefineAccuracyMeters,
    'initialFixOnlyAtSessionStart': initialFixOnlyAtSessionStart,
    'wakeReleaseGateOnAnyWake': wakeReleaseGateOnAnyWake,
    'odometerRequireMotionEvidence': odometerRequireMotionEvidence,
    'odometerMotionEvidenceWindowMs': odometerMotionEvidenceWindowMs,
    'odometerMinNetDisplacementMeters': odometerMinNetDisplacementMeters,
    'odometerNetWindowMs': odometerNetWindowMs,
    'odometerSkipReinitHop': odometerSkipReinitHop,
    'odometerDopplerConsistency': odometerDopplerConsistency,
    'odometerHoldWhenDopplerStill': odometerHoldWhenDopplerStill,
    'odometerVehicleNeedsSpeedOrImu': odometerVehicleNeedsSpeedOrImu,
    'odometerPreserveAcrossGap': odometerPreserveAcrossGap,
    'lockReleaseSkipHopOnlyFromStill': lockReleaseSkipHopOnlyFromStill,
    'odometerSkipHopMaxMeters': odometerSkipHopMaxMeters,
    'odometerSkipHopMaxPinAgeMs': odometerSkipHopMaxPinAgeMs,
    'odometerConfirmLargeHop': odometerConfirmLargeHop,
    'odometerLargeHopConfirmFixes': odometerLargeHopConfirmFixes,
    'odometerHopMotionTrail': odometerHopMotionTrail,
    'odometerHopTrailMinFixes': odometerHopTrailMinFixes,
    'odometerHopTrailWindowMs': odometerHopTrailWindowMs,
    'odometerHopTrailMinSpeedMps': odometerHopTrailMinSpeedMps,
    'odometerHopTrailStepMaxMs': odometerHopTrailStepMaxMs,
    'odometerBridgeGap': odometerBridgeGap,
    'odometerGapBridgeMaxMs': odometerGapBridgeMaxMs,
    'ekfGateDopplerRelief': ekfGateDopplerRelief,
    'ekfGateReliefMinSpeedMps': ekfGateReliefMinSpeedMps,
    'ekfGateReliefMaxSpeedAccuracyMps': ekfGateReliefMaxSpeedAccuracyMps,
    'ekfGateReliefMaxAccuracyMeters': ekfGateReliefMaxAccuracyMeters,
    'ekfGateReliefInflation': ekfGateReliefInflation,
    'lockReleaseFromPreviousRaw': lockReleaseFromPreviousRaw,
    'lockReleaseMaxAccuracyMeters': lockReleaseMaxAccuracyMeters,
    'lockReleasePrevRawMaxAgeMs': lockReleasePrevRawMaxAgeMs,
    'lockReleaseVehicleFastWake': lockReleaseVehicleFastWake,
    'lockReleaseFastSpeedMps': lockReleaseFastSpeedMps,
    'lockReleaseFastMinFixes': lockReleaseFastMinFixes,
    'lockReleaseFastSpeedAccFactor': lockReleaseFastSpeedAccFactor,
    'lockReleaseFastMaxGapMs': lockReleaseFastMaxGapMs,
    'lockReleaseFarDopplerMeters': lockReleaseFarDopplerMeters,
    'lockReleaseFarDopplerMaxAccuracyMeters': lockReleaseFarDopplerMaxAccuracyMeters,
    'lockReleaseFarDopplerMinSatellites': lockReleaseFarDopplerMinSatellites,
    'lockReleaseFarDopplerAccuracyFactor': lockReleaseFarDopplerAccuracyFactor,
    'imuOnlyWakeConfirmOnUsableDoppler': imuOnlyWakeConfirmOnUsableDoppler,
    'spikeAgreeFixes': spikeAgreeFixes,
    'spikeAgreeRatio': spikeAgreeRatio,
    'spikeAgreeMaxAccuracyMeters': spikeAgreeMaxAccuracyMeters,
    'spikeMaxConsecutiveRejects': spikeMaxConsecutiveRejects,
    'lockRelocateEnabled': lockRelocateEnabled,
    'lockRelocateMinFixes': lockRelocateMinFixes,
    'lockRelocateMinDistanceMeters': lockRelocateMinDistanceMeters,
    'lockRelocateAccuracyFactor': lockRelocateAccuracyFactor,
    'lockRelocateMaxAccuracyMeters': lockRelocateMaxAccuracyMeters,
    'lockRelocateClusterMeters': lockRelocateClusterMeters,
    'lockRelocateMaxSpanMs': lockRelocateMaxSpanMs,
    'lockRelocateCreditOdometer': lockRelocateCreditOdometer,
    'lockRelocateCreditRequiresMotion': lockRelocateCreditRequiresMotion,
    'lockRelocateCreditMinSpeedMps': lockRelocateCreditMinSpeedMps,
    'lockRelocateCreditMotionWindowMs': lockRelocateCreditMotionWindowMs,
    'lockRelocateMaxSpeedMps': lockRelocateMaxSpeedMps,
    'lockRelocateNearMinDistanceMeters': lockRelocateNearMinDistanceMeters,
    'lockRelocateNearMaxAccuracyMeters': lockRelocateNearMaxAccuracyMeters,
    'lockRelocateNearMinSatellites': lockRelocateNearMinSatellites,
    'lockRelocateNearMinGapMs': lockRelocateNearMinGapMs,
    'lockRelocateSpanIntervalFactor': lockRelocateSpanIntervalFactor,
    'lockRelocateMaxSpanLimitMs': lockRelocateMaxSpanLimitMs,
    'odometerGapBridgeAwaitAccurate': odometerGapBridgeAwaitAccurate,
    'odometerGapBridgeAwaitMs': odometerGapBridgeAwaitMs,
    'odometerGapBridgeDopplerEvidence': odometerGapBridgeDopplerEvidence,
    'odometerGapBridgeMinSpeedMps': odometerGapBridgeMinSpeedMps,
    'odometerGapBridgeConfirmMs': odometerGapBridgeConfirmMs,
    'postGapConfirmEnabled': postGapConfirmEnabled,
    'postGapConfirmMinGapMs': postGapConfirmMinGapMs,
    'postGapConfirmWindowMs': postGapConfirmWindowMs,
    'postGapConfirmFixes': postGapConfirmFixes,
    'postGapConfirmMinMeters': postGapConfirmMinMeters,
    'postGapConfirmAccuracyFactor': postGapConfirmAccuracyFactor,
    'postGapConfirmAgreeMeters': postGapConfirmAgreeMeters,
    'postGapConfirmMaxSpeedMps': postGapConfirmMaxSpeedMps,
    'postGapConfirmTrustDoppler': postGapConfirmTrustDoppler,
    'postGapConfirmTrustAccuracyMeters': postGapConfirmTrustAccuracyMeters,
  };

  /// Builds a FilterConfig from a map; missing keys keep their defaults.
  factory FilterConfig.fromMap(Map<dynamic, dynamic> m) {
    const d = FilterConfig();
    double dd(String k, double def) => (m[k] as num?)?.toDouble() ?? def;
    int ii(String k, int def) => (m[k] as num?)?.toInt() ?? def;
    return FilterConfig(
      enabled: m['enabled'] as bool? ?? d.enabled,
      warmUpAccuracyMeters: dd('warmUpAccuracyMeters', d.warmUpAccuracyMeters),
      warmUpMinDurationMs: ii('warmUpMinDurationMs', d.warmUpMinDurationMs),
      warmUpStableCount: ii('warmUpStableCount', d.warmUpStableCount),
      warmUpMaxDurationMs: ii('warmUpMaxDurationMs', d.warmUpMaxDurationMs),
      warmUpFastAccuracyMeters: dd('warmUpFastAccuracyMeters', d.warmUpFastAccuracyMeters),
      maxHdop: dd('maxHdop', d.maxHdop),
      minSatellitesForHdop: ii('minSatellitesForHdop', d.minSatellitesForHdop),
      fallbackAccuracyMeters: dd('fallbackAccuracyMeters', d.fallbackAccuracyMeters),
      maxVerticalAccuracyMeters: m.containsKey('maxVerticalAccuracyMeters')
          ? (m['maxVerticalAccuracyMeters'] as num?)?.toDouble()
          : d.maxVerticalAccuracyMeters,
      verticalConfidenceMeters: dd('verticalConfidenceMeters', d.verticalConfidenceMeters),
      degradedAccuracyMeters: dd('degradedAccuracyMeters', d.degradedAccuracyMeters),
      maxSpeedKmh: dd('maxSpeedKmh', d.maxSpeedKmh),
      spikeFactor: dd('spikeFactor', d.spikeFactor),
      spikeMinMeters: dd('spikeMinMeters', d.spikeMinMeters),
      ekfEnabled: m['ekfEnabled'] as bool? ?? d.ekfEnabled,
      initialAccelStd: dd('initialAccelStd', d.initialAccelStd),
      minAccelStd: dd('minAccelStd', d.minAccelStd),
      maxAccelStd: dd('maxAccelStd', d.maxAccelStd),
      adaptationRate: dd('adaptationRate', d.adaptationRate),
      mahalanobisGate: dd('mahalanobisGate', d.mahalanobisGate),
      maxConsecutiveRejections: ii('maxConsecutiveRejections', d.maxConsecutiveRejections),
      defaultCourseStdDeg: dd('defaultCourseStdDeg', d.defaultCourseStdDeg),
      resetAfterGapMs: ii('resetAfterGapMs', d.resetAfterGapMs),
      rejectMock: m['rejectMock'] as bool? ?? d.rejectMock,
      driveElasticity: m['driveElasticity'] as bool? ?? d.driveElasticity,
      maxImpliedSpeedMps: dd('maxImpliedSpeedMps', d.maxImpliedSpeedMps),
      odometerAccuracyThresholdMeters: dd(
        'odometerAccuracyThresholdMeters',
        d.odometerAccuracyThresholdMeters,
      ),
      impliedSpeedFromPublishedEnabled:
          m['impliedSpeedFromPublishedEnabled'] as bool? ?? d.impliedSpeedFromPublishedEnabled,
      lockReleaseGateEnabled: m['lockReleaseGateEnabled'] as bool? ?? d.lockReleaseGateEnabled,
      pinPublishedWhileLocked: m['pinPublishedWhileLocked'] as bool? ?? d.pinPublishedWhileLocked,
      pinDistanceReleaseEnabled:
          m['pinDistanceReleaseEnabled'] as bool? ?? d.pinDistanceReleaseEnabled,
      pinDistanceReleaseMeters: dd('pinDistanceReleaseMeters', d.pinDistanceReleaseMeters),
      pinDistanceReleaseAccuracyFactor: dd(
        'pinDistanceReleaseAccuracyFactor',
        d.pinDistanceReleaseAccuracyFactor,
      ),
      pinDistanceReleaseMinFixes: ii('pinDistanceReleaseMinFixes', d.pinDistanceReleaseMinFixes),
      pinMaxHoldMs: ii('pinMaxHoldMs', d.pinMaxHoldMs),
      pinImuReleaseEnabled: m['pinImuReleaseEnabled'] as bool? ?? d.pinImuReleaseEnabled,
      pinImuReleaseMinFixes: ii('pinImuReleaseMinFixes', d.pinImuReleaseMinFixes),
      imuOnlyWakeSecondSourceEnabled:
          m['imuOnlyWakeSecondSourceEnabled'] as bool? ?? d.imuOnlyWakeSecondSourceEnabled,
      imuOnlyWakeMinStillMs: _ii(m, 'imuOnlyWakeMinStillMs', d.imuOnlyWakeMinStillMs),
      imuOnlyWakeConfirmMs: _ii(m, 'imuOnlyWakeConfirmMs', d.imuOnlyWakeConfirmMs),
      lockReleaseMinDistanceMeters: dd(
        'lockReleaseMinDistanceMeters',
        d.lockReleaseMinDistanceMeters,
      ),
      lockReleaseAccuracyFactor: dd('lockReleaseAccuracyFactor', d.lockReleaseAccuracyFactor),
      lockReleaseMinFixes: ii('lockReleaseMinFixes', d.lockReleaseMinFixes),
      odometerSkipLockReleaseHop:
          m['odometerSkipLockReleaseHop'] as bool? ?? d.odometerSkipLockReleaseHop,
      initialFixEnabled: m['initialFixEnabled'] as bool? ?? d.initialFixEnabled,
      initialFixMaxAccuracyMeters: dd('initialFixMaxAccuracyMeters', d.initialFixMaxAccuracyMeters),
      initialFixTimeoutMs: ii('initialFixTimeoutMs', d.initialFixTimeoutMs),
      initialFixRefineAccuracyMeters: dd(
        'initialFixRefineAccuracyMeters',
        d.initialFixRefineAccuracyMeters,
      ),
      initialFixOnlyAtSessionStart:
          m['initialFixOnlyAtSessionStart'] as bool? ?? d.initialFixOnlyAtSessionStart,
      wakeReleaseGateOnAnyWake:
          m['wakeReleaseGateOnAnyWake'] as bool? ?? d.wakeReleaseGateOnAnyWake,
      odometerRequireMotionEvidence:
          m['odometerRequireMotionEvidence'] as bool? ?? d.odometerRequireMotionEvidence,
      odometerMotionEvidenceWindowMs: ii(
        'odometerMotionEvidenceWindowMs',
        d.odometerMotionEvidenceWindowMs,
      ),
      odometerMinNetDisplacementMeters: dd(
        'odometerMinNetDisplacementMeters',
        d.odometerMinNetDisplacementMeters,
      ),
      odometerNetWindowMs: ii('odometerNetWindowMs', d.odometerNetWindowMs),
      odometerSkipReinitHop: m['odometerSkipReinitHop'] as bool? ?? d.odometerSkipReinitHop,
      odometerDopplerConsistency:
          m['odometerDopplerConsistency'] as bool? ?? d.odometerDopplerConsistency,
      odometerHoldWhenDopplerStill:
          m['odometerHoldWhenDopplerStill'] as bool? ?? d.odometerHoldWhenDopplerStill,
      odometerVehicleNeedsSpeedOrImu:
          m['odometerVehicleNeedsSpeedOrImu'] as bool? ?? d.odometerVehicleNeedsSpeedOrImu,
      odometerPreserveAcrossGap:
          m['odometerPreserveAcrossGap'] as bool? ?? d.odometerPreserveAcrossGap,
      lockReleaseSkipHopOnlyFromStill:
          m['lockReleaseSkipHopOnlyFromStill'] as bool? ?? d.lockReleaseSkipHopOnlyFromStill,
      odometerSkipHopMaxMeters: dd('odometerSkipHopMaxMeters', d.odometerSkipHopMaxMeters),
      odometerSkipHopMaxPinAgeMs: ii('odometerSkipHopMaxPinAgeMs', d.odometerSkipHopMaxPinAgeMs),
      odometerConfirmLargeHop: m['odometerConfirmLargeHop'] as bool? ?? d.odometerConfirmLargeHop,
      odometerLargeHopConfirmFixes: ii(
        'odometerLargeHopConfirmFixes',
        d.odometerLargeHopConfirmFixes,
      ),
      odometerHopMotionTrail: m['odometerHopMotionTrail'] as bool? ?? d.odometerHopMotionTrail,
      odometerHopTrailMinFixes: ii('odometerHopTrailMinFixes', d.odometerHopTrailMinFixes),
      odometerHopTrailWindowMs: ii('odometerHopTrailWindowMs', d.odometerHopTrailWindowMs),
      odometerHopTrailMinSpeedMps: dd('odometerHopTrailMinSpeedMps', d.odometerHopTrailMinSpeedMps),
      odometerHopTrailStepMaxMs: ii('odometerHopTrailStepMaxMs', d.odometerHopTrailStepMaxMs),
      odometerBridgeGap: m['odometerBridgeGap'] as bool? ?? d.odometerBridgeGap,
      odometerGapBridgeMaxMs: ii('odometerGapBridgeMaxMs', d.odometerGapBridgeMaxMs),
      ekfGateDopplerRelief: m['ekfGateDopplerRelief'] as bool? ?? d.ekfGateDopplerRelief,
      ekfGateReliefMinSpeedMps: dd('ekfGateReliefMinSpeedMps', d.ekfGateReliefMinSpeedMps),
      ekfGateReliefMaxSpeedAccuracyMps: dd(
        'ekfGateReliefMaxSpeedAccuracyMps',
        d.ekfGateReliefMaxSpeedAccuracyMps,
      ),
      ekfGateReliefMaxAccuracyMeters: dd(
        'ekfGateReliefMaxAccuracyMeters',
        d.ekfGateReliefMaxAccuracyMeters,
      ),
      ekfGateReliefInflation: dd('ekfGateReliefInflation', d.ekfGateReliefInflation),
      lockReleaseFromPreviousRaw:
          m['lockReleaseFromPreviousRaw'] as bool? ?? d.lockReleaseFromPreviousRaw,
      lockReleaseMaxAccuracyMeters: dd(
        'lockReleaseMaxAccuracyMeters',
        d.lockReleaseMaxAccuracyMeters,
      ),
      lockReleasePrevRawMaxAgeMs: ii('lockReleasePrevRawMaxAgeMs', d.lockReleasePrevRawMaxAgeMs),
      lockReleaseVehicleFastWake:
          m['lockReleaseVehicleFastWake'] as bool? ?? d.lockReleaseVehicleFastWake,
      lockReleaseFastSpeedMps: dd('lockReleaseFastSpeedMps', d.lockReleaseFastSpeedMps),
      lockReleaseFastMinFixes: ii('lockReleaseFastMinFixes', d.lockReleaseFastMinFixes),
      lockReleaseFastSpeedAccFactor: dd(
        'lockReleaseFastSpeedAccFactor',
        d.lockReleaseFastSpeedAccFactor,
      ),
      lockReleaseFastMaxGapMs: ii('lockReleaseFastMaxGapMs', d.lockReleaseFastMaxGapMs),
      lockReleaseFarDopplerMeters: dd('lockReleaseFarDopplerMeters', d.lockReleaseFarDopplerMeters),
      lockReleaseFarDopplerMaxAccuracyMeters: dd(
        'lockReleaseFarDopplerMaxAccuracyMeters',
        d.lockReleaseFarDopplerMaxAccuracyMeters,
      ),
      lockReleaseFarDopplerMinSatellites: ii(
        'lockReleaseFarDopplerMinSatellites',
        d.lockReleaseFarDopplerMinSatellites,
      ),
      lockReleaseFarDopplerAccuracyFactor: dd(
        'lockReleaseFarDopplerAccuracyFactor',
        d.lockReleaseFarDopplerAccuracyFactor,
      ),
      imuOnlyWakeConfirmOnUsableDoppler:
          m['imuOnlyWakeConfirmOnUsableDoppler'] as bool? ?? d.imuOnlyWakeConfirmOnUsableDoppler,
      spikeAgreeFixes: ii('spikeAgreeFixes', d.spikeAgreeFixes),
      spikeAgreeRatio: dd('spikeAgreeRatio', d.spikeAgreeRatio),
      spikeAgreeMaxAccuracyMeters: dd('spikeAgreeMaxAccuracyMeters', d.spikeAgreeMaxAccuracyMeters),
      spikeMaxConsecutiveRejects: ii('spikeMaxConsecutiveRejects', d.spikeMaxConsecutiveRejects),
      lockRelocateEnabled: m['lockRelocateEnabled'] as bool? ?? d.lockRelocateEnabled,
      lockRelocateMinFixes: ii('lockRelocateMinFixes', d.lockRelocateMinFixes),
      lockRelocateMinDistanceMeters: dd(
        'lockRelocateMinDistanceMeters',
        d.lockRelocateMinDistanceMeters,
      ),
      lockRelocateAccuracyFactor: dd('lockRelocateAccuracyFactor', d.lockRelocateAccuracyFactor),
      lockRelocateMaxAccuracyMeters: dd(
        'lockRelocateMaxAccuracyMeters',
        d.lockRelocateMaxAccuracyMeters,
      ),
      lockRelocateClusterMeters: dd('lockRelocateClusterMeters', d.lockRelocateClusterMeters),
      lockRelocateMaxSpanMs: ii('lockRelocateMaxSpanMs', d.lockRelocateMaxSpanMs),
      lockRelocateCreditOdometer:
          m['lockRelocateCreditOdometer'] as bool? ?? d.lockRelocateCreditOdometer,
      lockRelocateCreditRequiresMotion:
          m['lockRelocateCreditRequiresMotion'] as bool? ?? d.lockRelocateCreditRequiresMotion,
      lockRelocateCreditMinSpeedMps: dd(
        'lockRelocateCreditMinSpeedMps',
        d.lockRelocateCreditMinSpeedMps,
      ),
      lockRelocateCreditMotionWindowMs: ii(
        'lockRelocateCreditMotionWindowMs',
        d.lockRelocateCreditMotionWindowMs,
      ),
      lockRelocateMaxSpeedMps: dd('lockRelocateMaxSpeedMps', d.lockRelocateMaxSpeedMps),
      lockRelocateNearMinDistanceMeters: dd(
        'lockRelocateNearMinDistanceMeters',
        d.lockRelocateNearMinDistanceMeters,
      ),
      lockRelocateNearMaxAccuracyMeters: dd(
        'lockRelocateNearMaxAccuracyMeters',
        d.lockRelocateNearMaxAccuracyMeters,
      ),
      lockRelocateNearMinSatellites: ii(
        'lockRelocateNearMinSatellites',
        d.lockRelocateNearMinSatellites,
      ),
      lockRelocateNearMinGapMs: ii('lockRelocateNearMinGapMs', d.lockRelocateNearMinGapMs),
      lockRelocateSpanIntervalFactor: dd(
        'lockRelocateSpanIntervalFactor',
        d.lockRelocateSpanIntervalFactor,
      ),
      lockRelocateMaxSpanLimitMs: ii('lockRelocateMaxSpanLimitMs', d.lockRelocateMaxSpanLimitMs),
      odometerGapBridgeAwaitAccurate:
          m['odometerGapBridgeAwaitAccurate'] as bool? ?? d.odometerGapBridgeAwaitAccurate,
      odometerGapBridgeAwaitMs: ii('odometerGapBridgeAwaitMs', d.odometerGapBridgeAwaitMs),
      odometerGapBridgeDopplerEvidence:
          m['odometerGapBridgeDopplerEvidence'] as bool? ?? d.odometerGapBridgeDopplerEvidence,
      odometerGapBridgeMinSpeedMps: dd(
        'odometerGapBridgeMinSpeedMps',
        d.odometerGapBridgeMinSpeedMps,
      ),
      odometerGapBridgeConfirmMs: ii('odometerGapBridgeConfirmMs', d.odometerGapBridgeConfirmMs),
      postGapConfirmEnabled: m['postGapConfirmEnabled'] as bool? ?? d.postGapConfirmEnabled,
      postGapConfirmMinGapMs: ii('postGapConfirmMinGapMs', d.postGapConfirmMinGapMs),
      postGapConfirmWindowMs: ii('postGapConfirmWindowMs', d.postGapConfirmWindowMs),
      postGapConfirmFixes: ii('postGapConfirmFixes', d.postGapConfirmFixes),
      postGapConfirmMinMeters: dd('postGapConfirmMinMeters', d.postGapConfirmMinMeters),
      postGapConfirmAccuracyFactor: dd(
        'postGapConfirmAccuracyFactor',
        d.postGapConfirmAccuracyFactor,
      ),
      postGapConfirmAgreeMeters: dd('postGapConfirmAgreeMeters', d.postGapConfirmAgreeMeters),
      postGapConfirmMaxSpeedMps: dd('postGapConfirmMaxSpeedMps', d.postGapConfirmMaxSpeedMps),
      postGapConfirmTrustDoppler:
          m['postGapConfirmTrustDoppler'] as bool? ?? d.postGapConfirmTrustDoppler,
      postGapConfirmTrustAccuracyMeters: dd(
        'postGapConfirmTrustAccuracyMeters',
        d.postGapConfirmTrustAccuracyMeters,
      ),
    );
  }
}

/// Multi-layer fake-GPS heuristics (evaluated in Dart).
class MockConfig {
  /// Creates a MockConfig.
  const MockConfig({
    this.enabled = true,
    this.imuStationaryRms = 0.15,
    this.minImuSamples = 5,
    this.minDisplacementMeters = 10.0,
    this.accuracyFactor = 1.0,
    this.teleportSpeedKmh = 300.0,
    this.suspectThreshold = 0.5,
    this.minIndependentSignals = 2,
    this.driftAccuracyFactor = 3.0,
    this.indoorDriftMaxMeters = 100.0,
  });

  /// Master switch of the mock-location heuristics. false skips scoring.
  final bool enabled;

  /// Linear-acceleration RMS (m/s²) below which the phone counts as still.
  final double imuStationaryRms;

  /// Fewest IMU samples in the window before IMU-based mock heuristics apply.
  final int minImuSamples;

  /// IMU vs GNSS: flag when GNSS moves more than this (+ accuracy margin)
  /// while the accelerometer says the phone is lying still.
  final double minDisplacementMeters;

  /// Margin = accuracyFactor * sqrt(acc1² + acc2²).
  final double accuracyFactor;

  /// Implied speed between consecutive fixes above this = teleport.
  final double teleportSpeedKmh;

  /// `mockSuspected = OS mock flag || (mockScore >= suspectThreshold AND at least
  /// [minIndependentSignals] independent heuristic signals fired)`.
  final double suspectThreshold;

  /// Independent heuristic signals (IMU-vs-GNSS, teleport, native suspicion) needed
  /// before heuristics alone may set `mockSuspected`. Developer options never count.
  final int minIndependentSignals;

  /// IMU-still displacement below `driftAccuracyFactor * accuracy` is treated
  /// as normal GNSS drift (reason `indoorDrift`, no score), not as spoofing.
  final double driftAccuracyFactor;

  /// When the fix looks indoor, jumps below this distance are drift too;
  /// larger jumps still count as `imuStationaryButMoved`.
  final double indoorDriftMaxMeters;

  /// Serializes this MockConfig to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {
    'enabled': enabled,
    'imuStationaryRms': imuStationaryRms,
    'minImuSamples': minImuSamples,
    'minDisplacementMeters': minDisplacementMeters,
    'accuracyFactor': accuracyFactor,
    'teleportSpeedKmh': teleportSpeedKmh,
    'suspectThreshold': suspectThreshold,
    'minIndependentSignals': minIndependentSignals,
    'driftAccuracyFactor': driftAccuracyFactor,
    'indoorDriftMaxMeters': indoorDriftMaxMeters,
  };

  /// Builds a MockConfig from a map; missing keys keep their defaults.
  factory MockConfig.fromMap(Map<dynamic, dynamic> m) {
    const d = MockConfig();
    double dd(String k, double def) => (m[k] as num?)?.toDouble() ?? def;
    return MockConfig(
      enabled: m['enabled'] as bool? ?? d.enabled,
      imuStationaryRms: dd('imuStationaryRms', d.imuStationaryRms),
      minImuSamples: (m['minImuSamples'] as num?)?.toInt() ?? d.minImuSamples,
      minDisplacementMeters: dd('minDisplacementMeters', d.minDisplacementMeters),
      accuracyFactor: dd('accuracyFactor', d.accuracyFactor),
      teleportSpeedKmh: dd('teleportSpeedKmh', d.teleportSpeedKmh),
      suspectThreshold: dd('suspectThreshold', d.suspectThreshold),
      minIndependentSignals:
          (m['minIndependentSignals'] as num?)?.toInt() ?? d.minIndependentSignals,
      driftAccuracyFactor: dd('driftAccuracyFactor', d.driftAccuracyFactor),
      indoorDriftMaxMeters: dd('indoorDriftMaxMeters', d.indoorDriftMaxMeters),
    );
  }
}

double _dd(Map<dynamic, dynamic> m, String k, double def) => (m[k] as num?)?.toDouble() ?? def;
int _ii(Map<dynamic, dynamic> m, String k, int def) => (m[k] as num?)?.toInt() ?? def;
bool _bb(Map<dynamic, dynamic> m, String k, bool def) => m[k] as bool? ?? def;

/// Indoor / high-rise behaviour: degraded output path, stationary anchor,
/// safe EKF re-initialisation and the indoor-likelihood score.
class IndoorConfig {
  /// Creates a IndoorConfig.
  const IndoorConfig({
    this.enabled = true,
    this.coarseMaxAccuracyMeters = 30.0,
    this.holdEnabled = true,
    this.holdMaxAgeMs = 600000,
    this.holdAccuracyGrowth = 2.0,
    this.emitHeld = true,
    this.uploadCoarse = true,
    this.uploadHeld = false,
    this.heldUploadIntervalMs = 30000,
    this.anchorEnabled = true,
    this.anchorAfterStillMs = 45000,
    this.anchorMinFixes = 3,
    this.anchorWindow = 8,
    this.anchorExitMinMeters = 25.0,
    this.anchorExitAccuracyFactor = 2.0,
    this.anchorExitConsecutive = 3,
    this.anchorHoldEnabled = true,
    this.anchorMaxPositionStdMeters = 2.0,
    this.anchorSpeedExitEnabled = true,
    this.anchorReanchorEnabled = true,
    this.anchorReanchorAfterMs = 120000,
    this.anchorReanchorMinFixes = 20,
    this.anchorReanchorMaxAccuracyMeters = 8.0,
    this.anchorReanchorMaxMeters = 40.0,
    this.anchorTrailExitEnabled = true,
    this.anchorTrailMinFixes = 3,
    this.anchorTrailMinStepMeters = 2.0,
    this.anchorTrailFarStepMeters = 50.0,
    this.anchorTrailMaxAccuracyMeters = 20.0,
    this.anchorTrailScaleMinStep = true,
    this.anchorTrailMinStepAccuracyFactor = 0.5,
    this.leavingAnchorMinFixes = 3,
    this.fastAnchorEnabled = true,
    this.fastAnchorAfterStillMs = 10000,
    this.fastAnchorMinFixes = 5,
    this.fastAnchorRequireActivity = true,
    this.motionRecentMs = 15000,
    this.reinitMaxAccuracyMeters = 15.0,
    this.reinitAgreementMeters = 15.0,
    this.reinitInflation = 1.5,
    this.reinitMaxInflation = 4.0,
    this.indoorMinCn0 = 28.0,
    this.indoorVeryLowCn0 = 20.0,
    this.indoorUsedRatio = 0.4,
    this.indoorMinSatellites = 4,
    this.indoorHighAccuracyMeters = 20.0,
    this.indoorVeryHighAccuracyMeters = 40.0,
    this.indoorLikelyThreshold = 0.5,
    this.robust = const RobustIndoorConfig(),
  });

  /// Master switch of the degraded / indoor behaviour (false = old strict gating).
  final bool enabled;

  /// Fixes with hAcc above the strict gate but up to this value are fused as
  /// [FixQuality.coarse] instead of dropped. Fixes with a worse hAcc (default above 30 m since
  /// 0.9.0, was 50 m) never move the position: they are only logged / reported as rejected and the
  /// last filtered fix is re-emitted as `held`.
  final double coarseMaxAccuracyMeters;

  /// When a fix is rejected, emit the last good filtered fix as
  /// [FixQuality.held] for up to [holdMaxAgeMs]. Its accuracy is
  /// `acc + holdAccuracyGrowth * sqrt(ageSeconds)`.
  final bool holdEnabled;

  /// Longest time (ms) a held fix is repeated while the signal is bad.
  final int holdMaxAgeMs;

  /// Growth factor (m per square root of seconds held) of the reported accuracy of a held fix.
  final double holdAccuracyGrowth;

  /// Publish held fixes on `positionStream`.
  final bool emitHeld;

  /// Upload policy: coarse fixes are uploaded, held fixes are not by default
  /// (rate limited by [heldUploadIntervalMs] when enabled). The heartbeat
  /// keeps the server informed meanwhile.
  final bool uploadCoarse;

  /// Upload held fixes as well (they are marked `held`).
  final bool uploadHeld;

  /// Minimum interval (ms) between uploads of held fixes.
  final int heldUploadIntervalMs;

  /// Stationary anchor: after [anchorAfterStillMs] of IMU stillness freeze the
  /// position at the accuracy-weighted mean of the last [anchorWindow] fixes.
  /// Leaves the anchor only after IMU/activity motion AND [anchorExitConsecutive]
  /// consecutive fixes farther than `max(anchorExitMinMeters, factor * acc)`.
  final bool anchorEnabled;

  /// Time (ms) the device must be still before the position is anchored.
  final int anchorAfterStillMs;

  /// Fewest fixes needed to compute the anchor position.
  final int anchorMinFixes;

  /// Number of recent fixes averaged to compute the anchor.
  final int anchorWindow;

  /// Smallest distance (m) from the anchor that can release it.
  final double anchorExitMinMeters;

  /// Distance from the anchor, as a multiple of the fix accuracy, that can release it.
  final double anchorExitAccuracyFactor;

  /// Consecutive fixes outside the exit distance needed to release the anchor.
  final int anchorExitConsecutive;

  /// Anchor hold (0.8.0): while anchored, a fix farther than the exit radius
  /// (`max(anchorExitMinMeters, anchorExitAccuracyFactor * accuracy)`) never reaches the
  /// EKF, however long it persists. The anchor is left only by the exit rule above
  /// (motion AND consecutive outside fixes) or by [anchorSpeedExitEnabled]. false = the
  /// 0.7.x behaviour (the EKF gate alone, which opens after ~1-2 minutes because the
  /// covariance keeps growing while fixes are rejected).
  final bool anchorHoldEnabled;

  /// While anchored the position 1-sigma is capped at this value (m), so rejected fixes
  /// cannot inflate the covariance and open the EKF gate over time. 0 = no cap.
  final double anchorMaxPositionStdMeters;

  /// Leave the anchor as soon as GNSS Doppler speed says "moving" (see
  /// [MotionConfig.gnssMovingSpeedMps], hysteresis + consecutive fixes) even if the
  /// fixes are still inside the exit radius, so walking, cycling and driving are not
  /// sticky. Needs [MotionConfig.gnssSpeedEnabled].
  final bool anchorSpeedExitEnabled;

  /// Re-anchor on a persistent cluster (0.9.0): while anchored, far fixes are ignored (see
  /// [anchorHoldEnabled]). If at least [anchorReanchorMinFixes] consecutive far fixes with hAcc
  /// <= [anchorReanchorMaxAccuracyMeters] agree with each other (tight cluster) for
  /// [anchorReanchorAfterMs], the anchor was formed on a drifting position: it moves to the
  /// cluster's weighted mean, without needing motion evidence. false = the anchor only ends by
  /// motion or Doppler speed.
  final bool anchorReanchorEnabled;

  /// Time (ms) of agreeing fixes after which the anchor is moved to the new cluster.
  final int anchorReanchorAfterMs;

  /// Fewest agreeing fixes needed to re-anchor.
  final int anchorReanchorMinFixes;

  /// Worst accuracy (m) of a fix that may take part in a re-anchor.
  final double anchorReanchorMaxAccuracyMeters;

  /// A cluster farther than this from the current anchor is never adopted without motion: that is
  /// a jump (multipath, wrong floor), not a drift correction.
  final double anchorReanchorMaxMeters;

  /// Leave the stationary anchor on a *trail* of fixes moving steadily away from it, even when
  /// neither the IMU, the OS activity nor the GNSS Doppler speed reports motion. A phone in a
  /// car holder often has a smooth IMU and no usable Doppler `speedAccuracy`, so without this
  /// the anchor could swallow a whole drive. A static multipath cluster never qualifies: every
  /// fix of the trail must be farther from the anchor than the previous one.
  final bool anchorTrailExitEnabled;

  /// Consecutive fixes outside the exit radius, each farther from the anchor than the previous
  /// one by at least [anchorTrailMinStepMeters], needed for a trail exit.
  final int anchorTrailMinFixes;

  /// Minimum outward step (m) between two consecutive fixes of a trail.
  final double anchorTrailMinStepMeters;

  /// Two trail fixes are enough when the outward step between them is at least this (m):
  /// sparse low-power fixes (for example every 30 s while driving).
  final double anchorTrailFarStepMeters;

  /// Trail fixes must have a horizontal accuracy at or below this (m).
  final double anchorTrailMaxAccuracyMeters;

  /// When true, the minimum outward trail step is
  /// `max(anchorTrailMinStepMeters, accuracy * anchorTrailMinStepAccuracyFactor)`
  /// so a 2 m creep with a 6 m accuracy cannot build a trail.
  final bool anchorTrailScaleMinStep;

  /// Accuracy factor used when [anchorTrailScaleMinStep] is true.
  final double anchorTrailMinStepAccuracyFactor;

  /// [LocationFilterEngine.leavingAnchor] becomes true only after this many
  /// consecutive fixes outside the exit radius (or this many trail samples).
  /// A single far probe fix no longer raises accuracy by itself.
  final int leavingAnchorMinFixes;

  /// Fast anchor (0.8.0): anchor after [fastAnchorAfterStillMs] (instead of
  /// [anchorAfterStillMs]) when the IMU window, the OS activity (`still`, see
  /// [fastAnchorRequireActivity]) and GNSS Doppler speed (< [MotionConfig.gnssStillSpeedMps]
  /// with a usable `speedAccuracy`) all agree. The [anchorAfterStillMs] path stays as the
  /// fallback. Needs at least [fastAnchorMinFixes] fixes in the anchor window.
  final bool fastAnchorEnabled;

  /// Still time (ms) after which the fast anchor can lock.
  final int fastAnchorAfterStillMs;

  /// Fewest fixes the fast anchor needs.
  final int fastAnchorMinFixes;

  /// true (default): the fast anchor also needs the OS activity to be `still` (a vehicle
  /// idling at a red light never qualifies). false: IMU + GNSS speed agreement is enough
  /// (useful without the activity-recognition permission).
  final bool fastAnchorRequireActivity;

  /// "Recent motion" window used by the anchor exit and the re-init guard.
  final int motionRecentMs;

  /// EKF re-initialisation guard: only when [FilterConfig.maxConsecutiveRejections]
  /// rejected fixes agree within [reinitAgreementMeters], each has
  /// hAcc <= [reinitMaxAccuracyMeters] and motion was seen; otherwise the
  /// filter holds and inflates P by [reinitInflation] per rejection.
  final double reinitMaxAccuracyMeters;

  /// Fixes closer than this (m) to each other count as agreeing when the filter re-initialises.
  final double reinitAgreementMeters;

  /// Covariance inflation factor applied after a guarded re-initialisation.
  final double reinitInflation;

  /// Cap of the accumulated inflation so a persistent jump can never be
  /// accepted just because P grew.
  final double reinitMaxInflation;

  /// Indoor likelihood cues.
  /// Mean C/N0 of the used satellites below this (dB-Hz) is a "low signal" cue.
  /// Open sky is typically 33-45; behind glass / inside a building 20-28.
  final double indoorMinCn0;

  /// Below this mean C/N0 the signal is "very low" (an extra, stronger cue).
  final double indoorVeryLowCn0;

  /// "Many visible, few used": at least 8 visible and used / visible below this ratio.
  final double indoorUsedRatio;

  /// Fewer used satellites than this raises the indoor score.
  final int indoorMinSatellites;

  /// Horizontal accuracy (m) above which the indoor score rises.
  final double indoorHighAccuracyMeters;

  /// Horizontal accuracy (m) above which the indoor score rises strongly.
  final double indoorVeryHighAccuracyMeters;

  /// Indoor score (0-1) at or above which `indoorLikely` is true.
  final double indoorLikelyThreshold;

  /// Optional tri-state indoor detector with smoothing and hysteresis. Disabled by
  /// default, in which case the cues above and `indoorLikely` behave exactly as before.
  final RobustIndoorConfig robust;

  /// Serializes this IndoorConfig to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {
    'enabled': enabled,
    'coarseMaxAccuracyMeters': coarseMaxAccuracyMeters,
    'holdEnabled': holdEnabled,
    'holdMaxAgeMs': holdMaxAgeMs,
    'holdAccuracyGrowth': holdAccuracyGrowth,
    'emitHeld': emitHeld,
    'uploadCoarse': uploadCoarse,
    'uploadHeld': uploadHeld,
    'heldUploadIntervalMs': heldUploadIntervalMs,
    'anchorEnabled': anchorEnabled,
    'anchorAfterStillMs': anchorAfterStillMs,
    'anchorMinFixes': anchorMinFixes,
    'anchorWindow': anchorWindow,
    'anchorExitMinMeters': anchorExitMinMeters,
    'anchorExitAccuracyFactor': anchorExitAccuracyFactor,
    'anchorExitConsecutive': anchorExitConsecutive,
    'anchorHoldEnabled': anchorHoldEnabled,
    'anchorMaxPositionStdMeters': anchorMaxPositionStdMeters,
    'anchorSpeedExitEnabled': anchorSpeedExitEnabled,
    'anchorReanchorEnabled': anchorReanchorEnabled,
    'anchorReanchorAfterMs': anchorReanchorAfterMs,
    'anchorReanchorMinFixes': anchorReanchorMinFixes,
    'anchorReanchorMaxAccuracyMeters': anchorReanchorMaxAccuracyMeters,
    'anchorReanchorMaxMeters': anchorReanchorMaxMeters,
    'anchorTrailExitEnabled': anchorTrailExitEnabled,
    'anchorTrailMinFixes': anchorTrailMinFixes,
    'anchorTrailMinStepMeters': anchorTrailMinStepMeters,
    'anchorTrailFarStepMeters': anchorTrailFarStepMeters,
    'anchorTrailMaxAccuracyMeters': anchorTrailMaxAccuracyMeters,
    'anchorTrailScaleMinStep': anchorTrailScaleMinStep,
    'anchorTrailMinStepAccuracyFactor': anchorTrailMinStepAccuracyFactor,
    'leavingAnchorMinFixes': leavingAnchorMinFixes,
    'fastAnchorEnabled': fastAnchorEnabled,
    'fastAnchorAfterStillMs': fastAnchorAfterStillMs,
    'fastAnchorMinFixes': fastAnchorMinFixes,
    'fastAnchorRequireActivity': fastAnchorRequireActivity,
    'motionRecentMs': motionRecentMs,
    'reinitMaxAccuracyMeters': reinitMaxAccuracyMeters,
    'reinitAgreementMeters': reinitAgreementMeters,
    'reinitInflation': reinitInflation,
    'reinitMaxInflation': reinitMaxInflation,
    'indoorMinCn0': indoorMinCn0,
    'indoorVeryLowCn0': indoorVeryLowCn0,
    'indoorUsedRatio': indoorUsedRatio,
    'indoorMinSatellites': indoorMinSatellites,
    'indoorHighAccuracyMeters': indoorHighAccuracyMeters,
    'indoorVeryHighAccuracyMeters': indoorVeryHighAccuracyMeters,
    'indoorLikelyThreshold': indoorLikelyThreshold,
    'robust': robust.toMap(),
  };

  /// Builds a IndoorConfig from a map; missing keys keep their defaults.
  factory IndoorConfig.fromMap(Map<dynamic, dynamic> m) {
    const d = IndoorConfig();
    return IndoorConfig(
      enabled: _bb(m, 'enabled', d.enabled),
      coarseMaxAccuracyMeters: _dd(m, 'coarseMaxAccuracyMeters', d.coarseMaxAccuracyMeters),
      holdEnabled: _bb(m, 'holdEnabled', d.holdEnabled),
      holdMaxAgeMs: _ii(m, 'holdMaxAgeMs', d.holdMaxAgeMs),
      holdAccuracyGrowth: _dd(m, 'holdAccuracyGrowth', d.holdAccuracyGrowth),
      emitHeld: _bb(m, 'emitHeld', d.emitHeld),
      uploadCoarse: _bb(m, 'uploadCoarse', d.uploadCoarse),
      uploadHeld: _bb(m, 'uploadHeld', d.uploadHeld),
      heldUploadIntervalMs: _ii(m, 'heldUploadIntervalMs', d.heldUploadIntervalMs),
      anchorEnabled: _bb(m, 'anchorEnabled', d.anchorEnabled),
      anchorAfterStillMs: _ii(m, 'anchorAfterStillMs', d.anchorAfterStillMs),
      anchorMinFixes: _ii(m, 'anchorMinFixes', d.anchorMinFixes),
      anchorWindow: _ii(m, 'anchorWindow', d.anchorWindow),
      anchorExitMinMeters: _dd(m, 'anchorExitMinMeters', d.anchorExitMinMeters),
      anchorExitAccuracyFactor: _dd(m, 'anchorExitAccuracyFactor', d.anchorExitAccuracyFactor),
      anchorExitConsecutive: _ii(m, 'anchorExitConsecutive', d.anchorExitConsecutive),
      anchorHoldEnabled: _bb(m, 'anchorHoldEnabled', d.anchorHoldEnabled),
      anchorMaxPositionStdMeters: _dd(
        m,
        'anchorMaxPositionStdMeters',
        d.anchorMaxPositionStdMeters,
      ),
      anchorSpeedExitEnabled: _bb(m, 'anchorSpeedExitEnabled', d.anchorSpeedExitEnabled),
      anchorReanchorEnabled: _bb(m, 'anchorReanchorEnabled', d.anchorReanchorEnabled),
      anchorReanchorAfterMs: _ii(m, 'anchorReanchorAfterMs', d.anchorReanchorAfterMs),
      anchorReanchorMinFixes: _ii(m, 'anchorReanchorMinFixes', d.anchorReanchorMinFixes),
      anchorReanchorMaxAccuracyMeters: _dd(
        m,
        'anchorReanchorMaxAccuracyMeters',
        d.anchorReanchorMaxAccuracyMeters,
      ),
      anchorReanchorMaxMeters: _dd(m, 'anchorReanchorMaxMeters', d.anchorReanchorMaxMeters),
      anchorTrailExitEnabled: _bb(m, 'anchorTrailExitEnabled', d.anchorTrailExitEnabled),
      anchorTrailMinFixes: _ii(m, 'anchorTrailMinFixes', d.anchorTrailMinFixes),
      anchorTrailMinStepMeters: _dd(m, 'anchorTrailMinStepMeters', d.anchorTrailMinStepMeters),
      anchorTrailFarStepMeters: _dd(m, 'anchorTrailFarStepMeters', d.anchorTrailFarStepMeters),
      anchorTrailMaxAccuracyMeters: _dd(
        m,
        'anchorTrailMaxAccuracyMeters',
        d.anchorTrailMaxAccuracyMeters,
      ),
      anchorTrailScaleMinStep: _bb(m, 'anchorTrailScaleMinStep', d.anchorTrailScaleMinStep),
      anchorTrailMinStepAccuracyFactor: _dd(
        m,
        'anchorTrailMinStepAccuracyFactor',
        d.anchorTrailMinStepAccuracyFactor,
      ),
      leavingAnchorMinFixes: _ii(m, 'leavingAnchorMinFixes', d.leavingAnchorMinFixes),
      fastAnchorEnabled: _bb(m, 'fastAnchorEnabled', d.fastAnchorEnabled),
      fastAnchorAfterStillMs: _ii(m, 'fastAnchorAfterStillMs', d.fastAnchorAfterStillMs),
      fastAnchorMinFixes: _ii(m, 'fastAnchorMinFixes', d.fastAnchorMinFixes),
      fastAnchorRequireActivity: _bb(m, 'fastAnchorRequireActivity', d.fastAnchorRequireActivity),
      motionRecentMs: _ii(m, 'motionRecentMs', d.motionRecentMs),
      reinitMaxAccuracyMeters: _dd(m, 'reinitMaxAccuracyMeters', d.reinitMaxAccuracyMeters),
      reinitAgreementMeters: _dd(m, 'reinitAgreementMeters', d.reinitAgreementMeters),
      reinitInflation: _dd(m, 'reinitInflation', d.reinitInflation),
      reinitMaxInflation: _dd(m, 'reinitMaxInflation', d.reinitMaxInflation),
      indoorMinCn0: _dd(m, 'indoorMinCn0', d.indoorMinCn0),
      indoorVeryLowCn0: _dd(m, 'indoorVeryLowCn0', d.indoorVeryLowCn0),
      indoorUsedRatio: _dd(m, 'indoorUsedRatio', d.indoorUsedRatio),
      indoorMinSatellites: _ii(m, 'indoorMinSatellites', d.indoorMinSatellites),
      indoorHighAccuracyMeters: _dd(m, 'indoorHighAccuracyMeters', d.indoorHighAccuracyMeters),
      indoorVeryHighAccuracyMeters: _dd(
        m,
        'indoorVeryHighAccuracyMeters',
        d.indoorVeryHighAccuracyMeters,
      ),
      indoorLikelyThreshold: _dd(m, 'indoorLikelyThreshold', d.indoorLikelyThreshold),
      robust: RobustIndoorConfig.fromMap(m['robust']),
    );
  }
}

/// Optional indoor score and state detector (`IndoorConfig.robust`).
///
/// Produces an indoor score from 0 (clearly open sky) to 1 (clearly obstructed) and a
/// tri-state [IndoorState] (`indoor`, `outdoor`, `unknown`) with time-window hysteresis.
/// Opt-in: [enabled] defaults to false and nothing changes for existing users.
///
/// **Android score** = weighted mean of the available cues, each normalized to 0..1:
///
/// | cue | 0 at | 1 at | weight |
/// |---|---|---|---|
/// | average horizontal accuracy of the recent fixes | [accuracyOutdoorMeters] (10 m) | [accuracyIndoorMeters] (40 m) | [weightAccuracy] (0.15) |
/// | mean C/N0 of the four strongest used satellites (`cn0Top4`) | [cn0OutdoorDbHz] (35 dB-Hz) | [cn0IndoorDbHz] (20 dB-Hz) | [weightCn0] (0.10) |
/// | mean C/N0 of all used satellites (`cn0`) | [cn0MeanOutdoorDbHz] (32 dB-Hz) | [cn0MeanIndoorDbHz] (22 dB-Hz) | [weightCn0Mean] (0.65) |
/// | satellites used in the fix | [satellitesOutdoor] (8) | 0 | [weightSatellites] (0.10) |
///
/// A cue without data is skipped and the remaining weights are renormalized. When less
/// than [minCoverage] of the total weight has data (for example while GNSS measurements
/// are paused because the phone lies still) the score and state are held for up to
/// [staleHoldMs] and then fall back to `unknown`. A `network` provider fix raises the
/// score to at least [networkFloor] (0.7).
///
/// **iOS score**: iOS exposes no satellite data, so only the average horizontal accuracy
/// counts, with its own thresholds ([iosAccuracyOutdoorMeters], [iosAccuracyIndoorMeters]).
///
/// **State**: `indoor` is entered when the score stays at or above [indoorEnterScore] for
/// [indoorEnterMs]; it is left when the score stays below [indoorExitScore] for
/// [indoorExitMs] (then `outdoor`). Outside `indoor`, a score that stays below
/// [indoorExitScore] for [indoorExitMs] is `outdoor`; anything in between is `unknown`.
///
/// The filter uses the state only as a weight, never to drop data: indoor + still tightens
/// the stationary anchor ([stillAnchorFactor]); indoor + moving inflates the GNSS
/// measurement noise ([movingNoiseFactor]) and the implied-speed jump margin
/// ([movingJumpMarginFactor]). Outdoor and unknown behave as usual.
///
/// Honesty note: a single-storey house with a light roof, or a spot near a large window,
/// often keeps near open-sky signals, so the score stays low and the state `unknown` or
/// `outdoor`. The detector measures sky obstruction, not "inside a building".
class RobustIndoorConfig {
  /// Creates a RobustIndoorConfig. Everything is opt-in; [enabled] defaults to false.
  const RobustIndoorConfig({
    this.enabled = false,
    this.accuracyOutdoorMeters = 10.0,
    this.accuracyIndoorMeters = 40.0,
    this.cn0OutdoorDbHz = 35.0,
    this.cn0IndoorDbHz = 20.0,
    this.satellitesOutdoor = 8,
    this.cn0MeanOutdoorDbHz = 32.0,
    this.cn0MeanIndoorDbHz = 22.0,
    this.weightAccuracy = 0.15,
    this.weightCn0 = 0.10,
    this.weightCn0Mean = 0.65,
    this.weightSatellites = 0.10,
    this.networkFloor = 0.7,
    this.accuracyWindowMs = 15000,
    this.minCoverage = 0.6,
    this.staleHoldMs = 120000,
    this.iosAccuracyOutdoorMeters = 15.0,
    this.iosAccuracyIndoorMeters = 65.0,
    this.indoorEnterScore = 0.7,
    this.indoorEnterMs = 12000,
    this.indoorExitScore = 0.4,
    this.indoorExitMs = 4000,
    this.stillAnchorFactor = 1.5,
    this.movingNoiseFactor = 2.0,
    this.movingJumpMarginFactor = 2.0,
  });

  /// Builds a RobustIndoorConfig from a map; missing keys keep their defaults.
  factory RobustIndoorConfig.fromMap(Object? map) {
    if (map is! Map) return const RobustIndoorConfig();
    const d = RobustIndoorConfig();
    return RobustIndoorConfig(
      enabled: _bb(map, 'enabled', d.enabled),
      accuracyOutdoorMeters: _dd(map, 'accuracyOutdoorMeters', d.accuracyOutdoorMeters),
      accuracyIndoorMeters: _dd(map, 'accuracyIndoorMeters', d.accuracyIndoorMeters),
      cn0OutdoorDbHz: _dd(map, 'cn0OutdoorDbHz', d.cn0OutdoorDbHz),
      cn0IndoorDbHz: _dd(map, 'cn0IndoorDbHz', d.cn0IndoorDbHz),
      satellitesOutdoor: _ii(map, 'satellitesOutdoor', d.satellitesOutdoor),
      cn0MeanOutdoorDbHz: _dd(map, 'cn0MeanOutdoorDbHz', d.cn0MeanOutdoorDbHz),
      cn0MeanIndoorDbHz: _dd(map, 'cn0MeanIndoorDbHz', d.cn0MeanIndoorDbHz),
      weightAccuracy: _dd(map, 'weightAccuracy', d.weightAccuracy),
      weightCn0: _dd(map, 'weightCn0', d.weightCn0),
      weightCn0Mean: _dd(map, 'weightCn0Mean', d.weightCn0Mean),
      weightSatellites: _dd(map, 'weightSatellites', d.weightSatellites),
      networkFloor: _dd(map, 'networkFloor', d.networkFloor),
      accuracyWindowMs: _ii(map, 'accuracyWindowMs', d.accuracyWindowMs),
      minCoverage: _dd(map, 'minCoverage', d.minCoverage),
      staleHoldMs: _ii(map, 'staleHoldMs', d.staleHoldMs),
      iosAccuracyOutdoorMeters: _dd(map, 'iosAccuracyOutdoorMeters', d.iosAccuracyOutdoorMeters),
      iosAccuracyIndoorMeters: _dd(map, 'iosAccuracyIndoorMeters', d.iosAccuracyIndoorMeters),
      indoorEnterScore: _dd(map, 'indoorEnterScore', d.indoorEnterScore),
      indoorEnterMs: _ii(map, 'indoorEnterMs', d.indoorEnterMs),
      indoorExitScore: _dd(map, 'indoorExitScore', d.indoorExitScore),
      indoorExitMs: _ii(map, 'indoorExitMs', d.indoorExitMs),
      stillAnchorFactor: _dd(map, 'stillAnchorFactor', d.stillAnchorFactor),
      movingNoiseFactor: _dd(map, 'movingNoiseFactor', d.movingNoiseFactor),
      movingJumpMarginFactor: _dd(map, 'movingJumpMarginFactor', d.movingJumpMarginFactor),
    );
  }

  /// Master switch. When false, no `indoorState` is produced and the legacy score is used.
  final bool enabled;

  /// Average accuracy (m) at or below which the Android accuracy cue is 0.
  final double accuracyOutdoorMeters;

  /// Average accuracy (m) at or above which the Android accuracy cue is 1.
  final double accuracyIndoorMeters;

  /// Top-4 mean C/N0 (dB-Hz) at or above which the C/N0 cue is 0.
  final double cn0OutdoorDbHz;

  /// Top-4 mean C/N0 (dB-Hz) at or below which the C/N0 cue is 1.
  final double cn0IndoorDbHz;

  /// Used satellites at or above which the satellite cue is 0 (zero used satellites is 1).
  final int satellitesOutdoor;

  /// Mean C/N0 (dB-Hz) of all used satellites at or above which the mean-C/N0 cue is 0.
  final double cn0MeanOutdoorDbHz;

  /// Mean C/N0 (dB-Hz) of all used satellites at or below which the mean-C/N0 cue is 1.
  final double cn0MeanIndoorDbHz;

  /// Weight of the accuracy cue (Android).
  final double weightAccuracy;

  /// Weight of the top-4 C/N0 cue (Android).
  final double weightCn0;

  /// Weight of the mean C/N0 cue (Android). Set to 0 to disable it.
  ///
  /// The mean over *all* used satellites also counts the weak low-elevation ones, so it
  /// reacts to roof / wall attenuation much more than the top-4 mean does, which stays high
  /// as long as a few satellites have a clear path.
  final double weightCn0Mean;

  /// Weight of the used-satellites cue (Android).
  final double weightSatellites;

  /// Minimum score for a fix from the `network` provider (0 disables the floor).
  final double networkFloor;

  /// Time window (ms) over which the horizontal accuracy is averaged; the newest fix is always used.
  final int accuracyWindowMs;

  /// Minimum share (0..1) of the total cue weights that must have data to update the score.
  final double minCoverage;

  /// How long (ms) the last score and state are held while the data is insufficient.
  final int staleHoldMs;

  /// iOS: average accuracy (m) at or below which the score is 0.
  final double iosAccuracyOutdoorMeters;

  /// iOS: average accuracy (m) at or above which the score is 1.
  final double iosAccuracyIndoorMeters;

  /// Score at or above which an `indoor` decision starts counting.
  final double indoorEnterScore;

  /// How long (ms) the score must stay at or above [indoorEnterScore] to enter `indoor`.
  final int indoorEnterMs;

  /// Score below which the state starts leaving `indoor` (and `outdoor` starts counting).
  final double indoorExitScore;

  /// How long (ms) the score must stay below [indoorExitScore] to leave `indoor` / enter `outdoor`.
  final int indoorExitMs;

  /// Indoor + still: factor applied to the stationary anchor hold radius (1 = unchanged).
  final double stillAnchorFactor;

  /// Indoor + moving: factor applied to the GNSS accuracy fed to the EKF as measurement noise.
  final double movingNoiseFactor;

  /// Indoor + moving: factor applied to the margin of the implied-speed jump test.
  final double movingJumpMarginFactor;

  /// Serializes this RobustIndoorConfig to a JSON-friendly map.
  Map<String, dynamic> toMap() => {
    'enabled': enabled,
    'accuracyOutdoorMeters': accuracyOutdoorMeters,
    'accuracyIndoorMeters': accuracyIndoorMeters,
    'cn0OutdoorDbHz': cn0OutdoorDbHz,
    'cn0IndoorDbHz': cn0IndoorDbHz,
    'satellitesOutdoor': satellitesOutdoor,
    'cn0MeanOutdoorDbHz': cn0MeanOutdoorDbHz,
    'cn0MeanIndoorDbHz': cn0MeanIndoorDbHz,
    'weightAccuracy': weightAccuracy,
    'weightCn0': weightCn0,
    'weightCn0Mean': weightCn0Mean,
    'weightSatellites': weightSatellites,
    'networkFloor': networkFloor,
    'accuracyWindowMs': accuracyWindowMs,
    'minCoverage': minCoverage,
    'staleHoldMs': staleHoldMs,
    'iosAccuracyOutdoorMeters': iosAccuracyOutdoorMeters,
    'iosAccuracyIndoorMeters': iosAccuracyIndoorMeters,
    'indoorEnterScore': indoorEnterScore,
    'indoorEnterMs': indoorEnterMs,
    'indoorExitScore': indoorExitScore,
    'indoorExitMs': indoorExitMs,
    'stillAnchorFactor': stillAnchorFactor,
    'movingNoiseFactor': movingNoiseFactor,
    'movingJumpMarginFactor': movingJumpMarginFactor,
  };
}

/// Motion state machine (IMU + OS activity recognition).
class MotionConfig {
  /// Creates a MotionConfig.
  const MotionConfig({
    this.enableActivityRecognition = true,
    this.stopTimeoutMs = 180000,
    this.imuStillRms = 0.15,
    this.imuMotionRms = 0.35,
    this.minImuSamples = 5,
    this.balancedWhileStill = true,
    this.stillIntervalMs = 30000,
    this.stillMinDistanceMeters = 20,
    this.stillProbeIntervalMs = 120000,
    this.stillProbeDurationMs = 20000,
    this.stillIosAccuracy = 'hundredMeters',
    this.activityWatchdogMs = 180000,
    this.gnssSpeedEnabled = true,
    this.gnssStillSpeedMps = 0.5,
    this.gnssMovingSpeedMps = 1.0,
    this.gnssSpeedMaxAccuracyMps = 1.5,
    this.gnssStillSpeedMaxAccuracyMps = 1.0,
    this.gnssSpeedMinRatio = 3.0,
    this.gnssSpeedMinFixes = 3,
    this.imuMotionMinFixes = 2,
    this.imuStrongMotionRms = 2.0,
    this.handJitterEnabled = true,
    this.imuJitterStillRms = 1.0,
    this.imuJitterMotionRms = 1.5,
    this.imuJitterMinFixes = 5,
    this.balancedWhenAnchored = true,
    this.fullTrackingWhileStill = false,
    this.stationaryLockEnabled = true,
    this.motionTriggerDelayMs = 3000,
    this.activityRecognitionIntervalMs = 10000,
    this.activityStartupGraceMs = 60000,
    this.stationaryRadiusMeters = 150.0,
    this.stationaryGeofenceFallbackEnabled = true,
    this.stationaryRadiusMinFixes = 2,
    this.stationaryWakeOnActivity = true,
    this.stationaryWakeOnImu = true,
    this.stationaryWakeOnDoppler = true,
    this.startupStillEnabled = true,
    this.startupStillStartOnly = true,
    this.startupStillMinConfidence = 80,
    this.startupStillMinImuWindows = 2,
    this.startupStillConfirmMs = 3000,
    this.startupHoldEnabled = true,
    this.startupHoldTimeoutMs = 15000,
    this.activityWatchdogBackoffEnabled = true,
    this.activityWatchdogMaxMs = 900000,
    this.activitySilenceDoesNotArmGeofence = true,
    this.activityDeadAfterSilentCycles = 2,
    this.activityKeepaliveMinConfidence = 80,
    this.stillProbeBackoffEnabled = true,
    this.stillProbeMaxIntervalMs = 900000,
    this.anchoredLowPowerDelayMs = 90000,
    this.highAccuracyOnAnchorExit = true,
    this.highAccuracyOnMovingDoppler = true,
    this.highAccuracyBoostMinSpeedMps = 2.0,
    this.highAccuracyBoostMs = 30000,
    this.stillProbeUseExactAlarm = true,
    this.dopplerWakeIgnoreAfterAcquireMs = 10000,
    this.dopplerAcquireGapMs = 5000,
    this.stationaryDopplerWakeRequiresImu = true,
    this.dopplerWakeImuMinRms = 1.5,
    this.dopplerWakeSustainedMs = 20000,
    this.stillProbeAfterVehicleWindowMs = 1800000,
    this.stillProbeAfterVehicleIntervalMs = 120000,
    this.stillProbeAfterVehicleMode = 'periodicRequest',
    this.stillProbeVehicleSpeedMps = 4.0,
    this.stillProbeSignificantMotionWake = true,
    this.stillProbeSignificantMotionMinGapMs = 60000,
    this.speedEvidenceQualityGate = true,
    this.speedEvidenceMaxAccuracyMeters = 20.0,
    this.speedEvidenceMinSatellites = 4,
    this.speedEvidenceWarmUpMs = 5000,
    this.speedEvidenceWarmUpAfterGapMs = 60000,
    this.speedEvidenceAgreeMps = 2.0,
    this.speedEvidenceAgreeRatio = 0.35,
    this.speedEvidenceAgreeWindowMs = 30000,
    this.speedEvidenceImuMinRms = 0.15,
    this.stillProbeAfterVehicleBackupAlarm = 'exact',
    this.stillProbeAfterVehicleBackupGraceMs = 15000,
  });

  /// Android Activity Recognition Transition API (needs the ACTIVITY_RECOGNITION
  /// runtime permission) / iOS CMMotionActivityManager (NSMotionUsageDescription).
  /// Without permission the IMU alone drives the state machine.
  final bool enableActivityRecognition;

  /// STILL state is entered after this long without motion evidence.
  final int stopTimeoutMs;

  /// IMU RMS (m/s²): at/below = still, above [imuMotionRms] = motion (hysteresis).
  final double imuStillRms;

  /// IMU RMS acceleration above which the device counts as moving.
  final double imuMotionRms;

  /// Fewest IMU samples in a window before it is used.
  final int minImuSamples;

  /// While STILL ask native to use balanced-power priority and
  /// [stillIntervalMs]; high accuracy returns on the first motion evidence.
  final bool balancedWhileStill;

  /// Android balanced interval while STILL (30-60 s recommended).
  final int stillIntervalMs;

  /// Android `setMinUpdateDistanceMeters` (10-25 m) and iOS `distanceFilter`
  /// while STILL. Updates are never stopped, only made sparse.
  final double stillMinDistanceMeters;

  /// Android: while the balanced (low-power) request is active and no fix
  /// has arrived for this long, register a short high-accuracy probe
  /// ([stillProbeDurationMs]). Some fused providers deliver nothing at
  /// balanced priority while the device is driven away, and without fixes
  /// there is no motion evidence to leave low power. The probe fixes reach
  /// the filter: a run away from the parked spot switches back to high
  /// accuracy, otherwise the balanced request returns when the probe ends.
  /// `0` disables the probe. Minimum 10 s when enabled.
  final int stillProbeIntervalMs;

  /// Android: length of one high-accuracy probe (5-120 s).
  final int stillProbeDurationMs;

  /// iOS `desiredAccuracy` while STILL: `bestForNavigation`, `best`,
  /// `nearestTenMeters`, `hundredMeters` (default), `kilometer`.
  final String stillIosAccuracy;

  /// Native watchdog: re-register activity updates if silent this long.
  final int activityWatchdogMs;

  /// GNSS Doppler speed as a third still/motion input (0.8.0), next to the IMU and the
  /// OS activity. A fix counts only when it has a `speedAccuracy` of at most
  /// [gnssSpeedMaxAccuracyMps]. Hysteresis: below [gnssStillSpeedMps] = "still",
  /// at/above [gnssMovingSpeedMps] = "moving", in between = keep the last state; a state
  /// flips after [gnssSpeedMinFixes] consecutive fixes. "Moving" is motion evidence (it
  /// ends the still window, like IMU motion). "Still" never forces the still state on its
  /// own: it only counts as one vote of the fast anchor (see
  /// [IndoorConfig.fastAnchorEnabled]). false = IMU + activity only (0.7.x).
  final bool gnssSpeedEnabled;

  /// Doppler speed (m/s) below which the device counts as still.
  final double gnssStillSpeedMps;

  /// Doppler speed (m/s) above which the device counts as moving.
  final double gnssMovingSpeedMps;

  /// Worst speed accuracy (m/s) at which a Doppler speed is trusted as
  /// **motion** evidence (at or above [gnssMovingSpeedMps], and the filter's
  /// Doppler checks). Default 1.5 (was 1.0 up to 0.13.3). A field run had a
  /// median speed accuracy of 1.2 m/s, so the 1.0 cap ignored most Doppler samples.
  /// A **still** vote uses the stricter [gnssStillSpeedMaxAccuracyMps].
  final double gnssSpeedMaxAccuracyMps;

  /// Worst speed accuracy (m/s) at which a Doppler speed below
  /// [gnssStillSpeedMps] counts as a **still** vote (default 1.0, 0.13.5).
  /// Stricter than [gnssSpeedMaxAccuracyMps] because a still vote helps engage
  /// the stationary lock: with a single 1.5 cap (0.13.4) a `0 m/s ± 1.4` reading at a
  /// traffic stop locked the tracker, and the next `3.8 ± 1.6 m/s` departure
  /// fix did not count as moving. [gnssSpeedMinRatio] does not apply to still
  /// votes. Set it equal to [gnssSpeedMaxAccuracyMps] for 0.13.4 behaviour.
  final double gnssStillSpeedMaxAccuracyMps;

  /// A Doppler sample whose accuracy is worse than [gnssSpeedMaxAccuracyMps] is
  /// still trusted when `speed / speedAccuracy` is at least this (default 3.0).
  /// `0` disables the ratio path.
  final double gnssSpeedMinRatio;

  /// Consecutive fixes needed to confirm a Doppler still / moving verdict.
  final int gnssSpeedMinFixes;

  /// Sustained-motion rule (0.9.0): IMU RMS above [imuMotionRms] counts as motion evidence only
  /// after this many consecutive fixes, unless it reaches [imuStrongMotionRms] (one fix is
  /// enough then). 1 = old behaviour (every single fix above the threshold resets the still
  /// countdown).
  final int imuMotionMinFixes;

  /// IMU RMS acceleration that proves motion even against a still activity state.
  final double imuStrongMotionRms;

  /// Hand-jitter agreement mode (0.9.0): while the OS activity says `still` AND the GNSS Doppler
  /// speed says still, a phone held in the hand (IMU RMS 0.4-1.5 m/s^2) is not "moving". The still
  /// window may then start at RMS <= [imuJitterStillRms], and motion needs RMS above
  /// [imuJitterMotionRms] for [imuJitterMinFixes] consecutive fixes. Leaving the agreement (the
  /// activity changes, Doppler speed rises) restores the strict thresholds at once.
  /// false = always use [imuStillRms] / [imuMotionRms].
  final bool handJitterEnabled;

  /// IMU RMS at or below which hand jitter still counts as still.
  final double imuJitterStillRms;

  /// IMU RMS above which sustained jitter counts as motion.
  final double imuJitterMotionRms;

  /// Consecutive fixes of sustained jitter needed to call it motion.
  final int imuJitterMinFixes;

  /// Also use the balanced-power priority / [stillIntervalMs] while the stationary anchor is
  /// held (a few seconds after the fast anchor), not only after the [stopTimeoutMs] of
  /// stillness. High accuracy returns when the anchor is released or motion is seen.
  /// Needs [balancedWhileStill].
  final bool balancedWhenAnchored;

  /// Android: keep the GNSS measurement listener (full tracking: no duty cycling, high drain; any
  /// registered listener keeps the receiver tracking at 1 Hz) while in the balanced/still mode.
  /// false (default) = unregister it while still and register it again (full tracking when
  /// `enableFullTracking`) on motion.
  final bool fullTrackingWhileStill;

  /// While the motion state is [MotionState.still], pin the last published point and
  /// do not emit new positions. GNSS displacement alone cannot leave still; a corroborated
  /// wake is required (see the wake flags and [stationaryRadiusMeters]).
  final bool stationaryLockEnabled;

  /// A moving OS activity leaves still only after it has been sustained for this long
  /// (ms). A return to `still` before the delay cancels the wake. `0` = immediate
  /// (no delay). Applies only when already still; a moving activity while not still
  /// still clears the stop-timeout window at once.
  final int motionTriggerDelayMs;

  /// Android: interval (ms) of Activity Recognition *updates* (the current detected
  /// activity, not only transitions). The Transition API alone never fires if the
  /// device was already still when tracking started. `0` disables updates and keeps
  /// transitions only. Minimum 3 s when enabled.
  final int activityRecognitionIntervalMs;

  /// When activity recognition is enabled but no activity event has arrived for this
  /// long after tracking started, the activity source is treated as unavailable and
  /// the [stationaryRadiusMeters] fallback may apply.
  final int activityStartupGraceMs;

  /// Geofence-style fallback (metres from the pinned point) used to leave still only
  /// when activity recognition is unavailable or silent. Implied speed from the pin
  /// must stay at or below [FilterConfig.maxImpliedSpeedMps] and at least walking
  /// pace. The still probe never uses this path by itself.
  final double stationaryRadiusMeters;

  /// Master switch of the large-radius fallback. false = only AR / IMU / Doppler can
  /// leave still.
  final bool stationaryGeofenceFallbackEnabled;

  /// Consecutive accurate fixes beyond [stationaryRadiusMeters] needed to take the
  /// geofence fallback.
  final int stationaryRadiusMinFixes;

  /// Leave still on a sustained moving OS activity (after [motionTriggerDelayMs]).
  final bool stationaryWakeOnActivity;

  /// Leave still on sustained IMU RMS above the motion threshold.
  final bool stationaryWakeOnImu;

  /// Leave still on GNSS Doppler speed at or above walking pace for
  /// [gnssSpeedMinFixes] consecutive fixes (typically after a still-probe wake).
  final bool stationaryWakeOnDoppler;

  /// At tracking start, enter [MotionState.still] (and pin) as soon as the OS
  /// activity is `still` at or above [startupStillMinConfidence] and IMU RMS
  /// has been at or below [imuStillRms] for [startupStillMinImuWindows] windows
  /// inside [startupStillConfirmMs]. Does not change [stopTimeoutMs] for a
  /// moving → still transition during a trip (see [startupStillStartOnly]).
  final bool startupStillEnabled;

  /// Start-in-still ([startupStillEnabled]) applies only until the first trip
  /// motion of the session: a moving OS activity, GNSS Doppler moving, GNSS
  /// displacement, a geofence exit, or any wake out of the stationary lock.
  /// IMU motion alone (picking up the phone to press Start) does not end it.
  /// Default true (0.13.5). Up to 0.13.4 the shortcut could also fire at a
  /// traffic stop mid-trip: the tracker went still about 1–5 s after stopping
  /// instead of after [stopTimeoutMs], dropped to balanced priority and missed
  /// the departure by one slow fix interval. false = old behaviour.
  final bool startupStillStartOnly;

  /// Minimum activity-recognition confidence (0–100) required for a start-in-still
  /// decision and for treating a quiet AR source as "still, not dead".
  final int startupStillMinConfidence;

  /// Consecutive still IMU windows required, together with a still activity,
  /// before start-in-still fires.
  final int startupStillMinImuWindows;

  /// Time window (ms) in which the still IMU windows and the still activity
  /// must appear together to confirm start-in-still.
  final int startupStillConfirmMs;

  /// After tracking starts, do not publish a wandering trail until still is
  /// confirmed, motion is corroborated, or [startupHoldTimeoutMs] elapses.
  /// Armed only once IMU or activity has reported still (GNSS-only sessions
  /// are unchanged). At most the first good fix is published, then held.
  final bool startupHoldEnabled;

  /// Maximum duration (ms) of the startup publish hold.
  final int startupHoldTimeoutMs;

  /// When the activity watchdog re-registers after a silence, grow the silent
  /// interval (×2 each time) up to [activityWatchdogMaxMs] so a broken source
  /// is not re-registered every [activityWatchdogMs] forever.
  final bool activityWatchdogBackoffEnabled;

  /// Cap (ms) of the activity-watchdog silent interval when backoff is on.
  /// Default 15 minutes.
  final int activityWatchdogMaxMs;

  /// If the last activity was `still` at or above [activityKeepaliveMinConfidence],
  /// a single quiet watchdog period re-registers but does **not** mark activity
  /// recognition dead (and does not arm the geofence fallback) until
  /// [activityDeadAfterSilentCycles] silent cycles have elapsed.
  final bool activitySilenceDoesNotArmGeofence;

  /// Silent watchdog cycles required, when [activitySilenceDoesNotArmGeofence]
  /// applies, before activity recognition is treated as dead.
  final int activityDeadAfterSilentCycles;

  /// Minimum confidence (0–100) of the last `still` activity for
  /// [activitySilenceDoesNotArmGeofence] and for still-probe backoff agreement.
  final int activityKeepaliveMinConfidence;

  /// While stationary-locked, activity is confidently still and the IMU is
  /// still, grow the Android still-probe interval exponentially up to
  /// [stillProbeMaxIntervalMs]. Reset to [stillProbeIntervalMs] on a
  /// corroborated wake, a moving activity, IMU motion, or a dead AR source.
  /// Ignored when [stillProbeIntervalMs] is 0 (probes off).
  final bool stillProbeBackoffEnabled;

  /// Cap (ms) of the still-probe interval when backoff is on. Default 15 minutes.
  final int stillProbeMaxIntervalMs;

  /// Anchor low-power delay (0.13.5, default 90000 ms). [balancedWhenAnchored]
  /// switches to the balanced priority only once the stationary anchor (set a
  /// few seconds into a stop) or the stillness without motion evidence is this
  /// old (a GNSS-gap reset that re-forms the anchor mid-stop does not restart it). Traffic-light
  /// and parking-lot stops shorter than this keep 1 Hz high accuracy, so a slow
  /// creep is tracked. 4 Dec 21:04: low power came 21 s into a stop while the
  /// state was still moving; the creep fixes that followed were sparse and
  /// rejected, and 80 m was lost across the gap. 0 = immediately (pre-0.13.5).
  final int anchoredLowPowerDelayMs;

  /// High accuracy on an anchor-exit fix (0.13.5, default true). While the
  /// anchor is held and the state is not still, a raw fix outside the anchor's
  /// exit radius returns the priority to high accuracy for
  /// [highAccuracyBoostMs], so the next fixes come at 1 Hz and can confirm (or
  /// refute) the move. The fix itself is still rejected by the anchor hold
  /// unless the usual exit rules agree; a lone bad fix costs one boost window.
  final bool highAccuracyOnAnchorExit;

  /// High accuracy on the first moving Doppler (0.13.5, default true). In the
  /// still / low-power mode, one usable GNSS speed sample at or above
  /// max([gnssMovingSpeedMps], [highAccuracyBoostMinSpeedMps]) returns the
  /// priority to high accuracy (1 Hz) for [highAccuracyBoostMs]. It does not
  /// change the motion state: leaving still still needs [gnssSpeedMinFixes]
  /// samples (and the IMU when [stationaryDopplerWakeRequiresImu]), so the
  /// still = 0 m guarantees are unchanged; only the cadence goes up so those
  /// samples arrive within seconds. 4 Dec 21:39: the car left at 21:39:34 with
  /// 2.2 m/s fixes at the 14 s still cadence; the first moving point came 29.7 s
  /// after departure (Competitor A: at once).
  final bool highAccuracyOnMovingDoppler;

  /// Minimum GNSS speed (m/s) for [highAccuracyOnMovingDoppler] (default 2.0,
  /// never below [gnssMovingSpeedMps]). Indoor still phones reported
  /// 1.0–1.3 m/s, so walking-pace noise does not raise the priority.
  final double highAccuracyBoostMinSpeedMps;

  /// How long (ms) [highAccuracyOnAnchorExit] / [highAccuracyOnMovingDoppler]
  /// hold high accuracy after their last trigger (default 30000).
  final int highAccuracyBoostMs;

  /// Android: when true and `SCHEDULE_EXACT_ALARM` is granted, the still-probe
  /// alarm uses `AlarmManager.setExactAndAllowWhileIdle` so it can fire closer
  /// to [stillProbeIntervalMs] in Doze. Otherwise (or when this is false) it
  /// uses `setAndAllowWhileIdle`, which is throttled in Doze — typically no
  /// more than about once every 9 minutes. A failure to set an exact alarm
  /// falls back automatically. iOS ignores this.
  final bool stillProbeUseExactAlarm;

  /// While stationary-locked, ignore GNSS Doppler speed for this long (ms) after
  /// GNSS (re-)acquisition, for example at the start of a still probe. The first
  /// seconds after a cold / warm acquisition often report 1–5 m/s on a phone that
  /// is not moving. 0 disables.
  final int dopplerWakeIgnoreAfterAcquireMs;

  /// Still-probe cap after a drive (0.13.5, fix F). For this many ms after the
  /// last vehicle evidence (a usable GNSS speed of at least
  /// [stillProbeVehicleSpeedMps] or a `vehicle` activity), the still-probe
  /// back-off ([stillProbeBackoffEnabled]) is suspended and the probe interval
  /// is at most [stillProbeAfterVehicleIntervalMs]. A car parked at a light
  /// or in traffic often moves on without any activity event; with back-off
  /// at 240–480 s it travelled ~1 km without a fix on 7 Dec (13:20–13:27
  /// WIB). Default 1800000 (30 min). 0 disables. Android only (iOS has no
  /// still probe).
  final int stillProbeAfterVehicleWindowMs;

  /// Longest still-probe interval (ms) inside [stillProbeAfterVehicleWindowMs]
  /// (default 120000; the effective value is min(this, [stillProbeIntervalMs])
  /// and at least 10000).
  final int stillProbeAfterVehicleIntervalMs;

  /// Android: how the still probe runs inside [stillProbeAfterVehicleWindowMs].
  ///
  /// * `periodicRequest` (default): while low power is on, the balanced
  ///   request is replaced by a high-accuracy fused request with interval
  ///   [stillProbeAfterVehicleIntervalMs] (min interval the same, no
  ///   batching). Google Play services schedules the GNSS fixes for the
  ///   foreground service, so the app's own alarms (which Doze defers and
  ///   some ROMs align to a 5-minute grid; seen on MIUI on 8 Dec 2026) are
  ///   not needed. The alarm probe stays armed at twice the interval as a
  ///   fallback.
  /// * `alarmClock`: keep the balanced request and arm the probe alarm with
  ///   `AlarmManager.setAlarmClock` (never deferred or aligned, needs the exact
  ///   alarm permission; Android shows an alarm icon / "next alarm" while it is
  ///   set).
  /// * `probe`: 0.13.4 behaviour (balanced request, exact allow-while-idle
  ///   alarm + timer probes).
  ///
  /// Outside the window, and on iOS (no still probe), this has no effect.
  final String stillProbeAfterVehicleMode;

  /// GNSS speed (m/s) that counts as vehicle evidence for
  /// [stillProbeAfterVehicleWindowMs] (default 4.0, above brisk walking).
  final double stillProbeVehicleSpeedMps;

  /// Android: while the balanced (low-power) request is active, arm the
  /// one-shot `TYPE_SIGNIFICANT_MOTION` wake-up sensor. When it fires (walking,
  /// cycling or riding in a car) a high-accuracy still probe starts at once
  /// instead of waiting for the probe timer, and the sensor is re-armed. Uses
  /// the sensor hub, no permission; devices without the sensor keep the timer
  /// only. Default true. The sensor reacts to steps, not to a car pulling
  /// away: on 8 Dec 2026 it never fired while the phone stayed in a parked car
  /// that then drove off, so it helps when the user walks away, not for a
  /// seated drive-off (that is what [stillProbeAfterVehicleMode] covers). iOS ignores this (no still probe; CoreLocation and
  /// CMMotionActivity keep running in low power).
  final bool stillProbeSignificantMotionWake;

  /// Minimum time (ms) between two probes started by
  /// [stillProbeSignificantMotionWake] (default 60000).
  final int stillProbeSignificantMotionMinGapMs;

  /// Quality gate for GNSS speed used as evidence outside the motion state
  /// (0.13.6): the moving-Doppler high-accuracy boost
  /// ([highAccuracyOnMovingDoppler]) and the vehicle evidence of
  /// [stillProbeAfterVehicleWindowMs] ([stillProbeVehicleSpeedMps]). A usable
  /// speed sample counts only when its fix has accuracy at most
  /// [speedEvidenceMaxAccuracyMeters], at least [speedEvidenceMinSatellites]
  /// satellites (when reported), and either the fix's IMU RMS is at least
  /// [speedEvidenceImuMinRms] or the previous sample agrees
  /// ([speedEvidenceAgreeMps], [speedEvidenceAgreeRatio],
  /// [speedEvidenceAgreeWindowMs]) outside the GNSS warm-up
  /// ([speedEvidenceWarmUpMs]). 9 Dec 2026 08:42:42-44 WIB, a still phone at
  /// the start of a probe reported 4.1 and 13.2 m/s with 31 / 29.5 m accuracy
  /// and IMU 0.015: it boosted GNSS for 32 s and restarted the 30 min
  /// after-vehicle window. The motion state rules are unchanged. Default true;
  /// false = 0.13.5 behaviour.
  final bool speedEvidenceQualityGate;

  /// Worst fix accuracy (m) for [speedEvidenceQualityGate] (default 20; 0 =
  /// off; an unknown accuracy is not checked).
  final double speedEvidenceMaxAccuracyMeters;

  /// Satellites used in the fix for [speedEvidenceQualityGate], checked only
  /// when the platform reports `usedInFix` (default 4; 0 = off).
  final int speedEvidenceMinSatellites;

  /// Speed samples within this many ms of the first fix after a silence of at
  /// least [speedEvidenceWarmUpAfterGapMs] (GNSS start, for example a still
  /// probe) count for [speedEvidenceQualityGate] only when the IMU is not quiet
  /// (>= [speedEvidenceImuMinRms]); a quiet phone's warm-up samples neither
  /// count nor seed the two-sample agreement (default 5000; 0 = off). A real
  /// drive-off moves the phone, so its first fix after a probe gap still boosts.
  final int speedEvidenceWarmUpMs;

  /// Silence (ms) before a fix that starts the [speedEvidenceWarmUpMs] window
  /// (default 60000). Shorter gaps (sparse low-power fixes every 10-30 s) do
  /// not restart it, so a car pulling away at that cadence still boosts (4 Dec
  /// 2026 21:39:34 WIB, 2.2 m/s at a 14 s cadence).
  final int speedEvidenceWarmUpAfterGapMs;

  /// Two consecutive samples agree when they differ by at most
  /// max(this, [speedEvidenceAgreeRatio] x the larger one) m/s (default 2.0).
  final double speedEvidenceAgreeMps;

  /// Relative tolerance of [speedEvidenceAgreeMps] (default 0.35).
  final double speedEvidenceAgreeRatio;

  /// The previous sample must be at most this old (ms) to agree (default
  /// 30000).
  final int speedEvidenceAgreeWindowMs;

  /// IMU RMS (m/s²) on the same fix that confirms a single sample without
  /// agreement (default 0.15, the still threshold [imuStillRms]).
  final double speedEvidenceImuMinRms;

  /// Android, [stillProbeAfterVehicleMode] `periodicRequest`: alarm that backs
  /// the periodic request when the fused provider stops delivering (on 8 and
  /// 9 Dec 2026 it delivered every 120 s for only 15-25 min after the screen
  /// went off). `exact` (default) arms `setExactAndAllowWhileIdle`,
  /// `alarmClock` arms `setAlarmClock` (not deferred or aligned by the ROM;
  /// Android shows the next-alarm indicator), both at
  /// [stillProbeAfterVehicleIntervalMs] + [stillProbeAfterVehicleBackupGraceMs]
  /// after the last fix, and need the exact-alarm permission
  /// (`SCHEDULE_EXACT_ALARM`, declared by the plugin; on Android 14+ the user
  /// may have to allow "Alarms & reminders"). Without the permission, or
  /// with `off`, the 0.13.5 fallback applies (allow-while-idle alarm at twice
  /// the interval). Each low-power fix reports how it arrived in a
  /// `lowPowerFix` status (`via=periodicRequest`, `via=probe:alarm`, ...).
  /// iOS ignores this. Needs a field test: a replay cannot show it.
  final String stillProbeAfterVehicleBackupAlarm;

  /// Grace (ms) added to the interval before the backup alarm starts a probe
  /// (default 15000).
  final int stillProbeAfterVehicleBackupGraceMs;

  /// A fix arriving more than this long (ms) after the previous one counts as a
  /// GNSS (re-)acquisition for [dopplerWakeIgnoreAfterAcquireMs].
  final int dopplerAcquireGapMs;

  /// While stationary-locked, a Doppler wake needs corroboration: IMU RMS at or
  /// above [dopplerWakeImuMinRms], a moving activity (walking / running /
  /// on bicycle / in vehicle), or Doppler that has stayed at moving speed for
  /// [dopplerWakeSustainedMs] (a smooth vehicle with low IMU). false keeps the
  /// 0.13.0 behaviour (Doppler alone wakes, gated by [stationaryWakeOnDoppler]).
  final bool stationaryDopplerWakeRequiresImu;

  /// IMU RMS (m/s²) that corroborates a Doppler wake. Default equals
  /// [imuJitterMotionRms] so treadmill / desk vibration does not qualify.
  final double dopplerWakeImuMinRms;

  /// Doppler moving for at least this long (ms) wakes the lock without IMU or
  /// activity corroboration. 0 disables this path.
  final int dopplerWakeSustainedMs;

  /// Whether [speed] with [speedAccuracy] is trusted as GNSS Doppler evidence.
  /// true when accuracy is at or below [gnssSpeedMaxAccuracyMps], or when
  /// [gnssSpeedMinRatio] is positive and `speed / speedAccuracy` meets it.
  /// A missing speed or a missing / negative accuracy is not usable here
  /// (callers that treat a missing accuracy as "open" do that themselves).
  bool isUsableDopplerSpeed(double? speed, double? speedAccuracy) {
    if (speed == null || speed < 0 || speedAccuracy == null || speedAccuracy < 0) {
      return false;
    }
    if (speedAccuracy <= gnssSpeedMaxAccuracyMps) return true;
    return gnssSpeedMinRatio > 0 && speedAccuracy > 0 && speed / speedAccuracy >= gnssSpeedMinRatio;
  }

  /// Whether [speed] with [speedAccuracy] counts as a GNSS **still** vote:
  /// below [gnssStillSpeedMps] with accuracy at or below
  /// [gnssStillSpeedMaxAccuracyMps] (no ratio path). Missing values are not usable.
  bool isUsableDopplerStillSpeed(double? speed, double? speedAccuracy) {
    if (speed == null || speed < 0 || speedAccuracy == null || speedAccuracy < 0) {
      return false;
    }
    return speed < gnssStillSpeedMps && speedAccuracy <= gnssStillSpeedMaxAccuracyMps;
  }

  /// Serializes this MotionConfig to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {
    'enableActivityRecognition': enableActivityRecognition,
    'stopTimeoutMs': stopTimeoutMs,
    'imuStillRms': imuStillRms,
    'imuMotionRms': imuMotionRms,
    'minImuSamples': minImuSamples,
    'balancedWhileStill': balancedWhileStill,
    'stillIntervalMs': stillIntervalMs,
    'stillMinDistanceMeters': stillMinDistanceMeters,
    'stillProbeIntervalMs': stillProbeIntervalMs,
    'stillProbeDurationMs': stillProbeDurationMs,
    'stillIosAccuracy': stillIosAccuracy,
    'activityWatchdogMs': activityWatchdogMs,
    'gnssSpeedEnabled': gnssSpeedEnabled,
    'gnssStillSpeedMps': gnssStillSpeedMps,
    'gnssMovingSpeedMps': gnssMovingSpeedMps,
    'gnssSpeedMaxAccuracyMps': gnssSpeedMaxAccuracyMps,
    'gnssStillSpeedMaxAccuracyMps': gnssStillSpeedMaxAccuracyMps,
    'gnssSpeedMinRatio': gnssSpeedMinRatio,
    'gnssSpeedMinFixes': gnssSpeedMinFixes,
    'imuMotionMinFixes': imuMotionMinFixes,
    'imuStrongMotionRms': imuStrongMotionRms,
    'handJitterEnabled': handJitterEnabled,
    'imuJitterStillRms': imuJitterStillRms,
    'imuJitterMotionRms': imuJitterMotionRms,
    'imuJitterMinFixes': imuJitterMinFixes,
    'balancedWhenAnchored': balancedWhenAnchored,
    'fullTrackingWhileStill': fullTrackingWhileStill,
    'stationaryLockEnabled': stationaryLockEnabled,
    'motionTriggerDelayMs': motionTriggerDelayMs,
    'activityRecognitionIntervalMs': activityRecognitionIntervalMs,
    'activityStartupGraceMs': activityStartupGraceMs,
    'stationaryRadiusMeters': stationaryRadiusMeters,
    'stationaryGeofenceFallbackEnabled': stationaryGeofenceFallbackEnabled,
    'stationaryRadiusMinFixes': stationaryRadiusMinFixes,
    'stationaryWakeOnActivity': stationaryWakeOnActivity,
    'stationaryWakeOnImu': stationaryWakeOnImu,
    'stationaryWakeOnDoppler': stationaryWakeOnDoppler,
    'startupStillEnabled': startupStillEnabled,
    'startupStillStartOnly': startupStillStartOnly,
    'startupStillMinConfidence': startupStillMinConfidence,
    'startupStillMinImuWindows': startupStillMinImuWindows,
    'startupStillConfirmMs': startupStillConfirmMs,
    'startupHoldEnabled': startupHoldEnabled,
    'startupHoldTimeoutMs': startupHoldTimeoutMs,
    'activityWatchdogBackoffEnabled': activityWatchdogBackoffEnabled,
    'activityWatchdogMaxMs': activityWatchdogMaxMs,
    'activitySilenceDoesNotArmGeofence': activitySilenceDoesNotArmGeofence,
    'activityDeadAfterSilentCycles': activityDeadAfterSilentCycles,
    'activityKeepaliveMinConfidence': activityKeepaliveMinConfidence,
    'stillProbeBackoffEnabled': stillProbeBackoffEnabled,
    'stillProbeMaxIntervalMs': stillProbeMaxIntervalMs,
    'anchoredLowPowerDelayMs': anchoredLowPowerDelayMs,
    'highAccuracyOnAnchorExit': highAccuracyOnAnchorExit,
    'highAccuracyOnMovingDoppler': highAccuracyOnMovingDoppler,
    'highAccuracyBoostMinSpeedMps': highAccuracyBoostMinSpeedMps,
    'highAccuracyBoostMs': highAccuracyBoostMs,
    'stillProbeUseExactAlarm': stillProbeUseExactAlarm,
    'dopplerWakeIgnoreAfterAcquireMs': dopplerWakeIgnoreAfterAcquireMs,
    'dopplerAcquireGapMs': dopplerAcquireGapMs,
    'stationaryDopplerWakeRequiresImu': stationaryDopplerWakeRequiresImu,
    'dopplerWakeImuMinRms': dopplerWakeImuMinRms,
    'dopplerWakeSustainedMs': dopplerWakeSustainedMs,
    'stillProbeAfterVehicleWindowMs': stillProbeAfterVehicleWindowMs,
    'stillProbeAfterVehicleIntervalMs': stillProbeAfterVehicleIntervalMs,
    'stillProbeAfterVehicleMode': stillProbeAfterVehicleMode,
    'stillProbeVehicleSpeedMps': stillProbeVehicleSpeedMps,
    'stillProbeSignificantMotionWake': stillProbeSignificantMotionWake,
    'stillProbeSignificantMotionMinGapMs': stillProbeSignificantMotionMinGapMs,
    'speedEvidenceQualityGate': speedEvidenceQualityGate,
    'speedEvidenceMaxAccuracyMeters': speedEvidenceMaxAccuracyMeters,
    'speedEvidenceMinSatellites': speedEvidenceMinSatellites,
    'speedEvidenceWarmUpMs': speedEvidenceWarmUpMs,
    'speedEvidenceWarmUpAfterGapMs': speedEvidenceWarmUpAfterGapMs,
    'speedEvidenceAgreeMps': speedEvidenceAgreeMps,
    'speedEvidenceAgreeRatio': speedEvidenceAgreeRatio,
    'speedEvidenceAgreeWindowMs': speedEvidenceAgreeWindowMs,
    'speedEvidenceImuMinRms': speedEvidenceImuMinRms,
    'stillProbeAfterVehicleBackupAlarm': stillProbeAfterVehicleBackupAlarm,
    'stillProbeAfterVehicleBackupGraceMs': stillProbeAfterVehicleBackupGraceMs,
  };

  /// Builds a MotionConfig from a map; missing keys keep their defaults.
  factory MotionConfig.fromMap(Map<dynamic, dynamic> m) {
    const d = MotionConfig();
    return MotionConfig(
      enableActivityRecognition: _bb(m, 'enableActivityRecognition', d.enableActivityRecognition),
      stopTimeoutMs: _ii(m, 'stopTimeoutMs', d.stopTimeoutMs),
      imuStillRms: _dd(m, 'imuStillRms', d.imuStillRms),
      imuMotionRms: _dd(m, 'imuMotionRms', d.imuMotionRms),
      minImuSamples: _ii(m, 'minImuSamples', d.minImuSamples),
      balancedWhileStill: _bb(m, 'balancedWhileStill', d.balancedWhileStill),
      stillIntervalMs: _ii(m, 'stillIntervalMs', d.stillIntervalMs),
      stillMinDistanceMeters: _dd(m, 'stillMinDistanceMeters', d.stillMinDistanceMeters),
      stillProbeIntervalMs: _ii(m, 'stillProbeIntervalMs', d.stillProbeIntervalMs),
      stillProbeDurationMs: _ii(m, 'stillProbeDurationMs', d.stillProbeDurationMs),
      stillIosAccuracy: m['stillIosAccuracy'] as String? ?? d.stillIosAccuracy,
      activityWatchdogMs: _ii(m, 'activityWatchdogMs', d.activityWatchdogMs),
      gnssSpeedEnabled: _bb(m, 'gnssSpeedEnabled', d.gnssSpeedEnabled),
      gnssStillSpeedMps: _dd(m, 'gnssStillSpeedMps', d.gnssStillSpeedMps),
      gnssMovingSpeedMps: _dd(m, 'gnssMovingSpeedMps', d.gnssMovingSpeedMps),
      gnssSpeedMaxAccuracyMps: _dd(m, 'gnssSpeedMaxAccuracyMps', d.gnssSpeedMaxAccuracyMps),
      gnssStillSpeedMaxAccuracyMps: _dd(
        m,
        'gnssStillSpeedMaxAccuracyMps',
        d.gnssStillSpeedMaxAccuracyMps,
      ),
      gnssSpeedMinRatio: _dd(m, 'gnssSpeedMinRatio', d.gnssSpeedMinRatio),
      gnssSpeedMinFixes: _ii(m, 'gnssSpeedMinFixes', d.gnssSpeedMinFixes),
      imuMotionMinFixes: _ii(m, 'imuMotionMinFixes', d.imuMotionMinFixes),
      imuStrongMotionRms: _dd(m, 'imuStrongMotionRms', d.imuStrongMotionRms),
      handJitterEnabled: _bb(m, 'handJitterEnabled', d.handJitterEnabled),
      imuJitterStillRms: _dd(m, 'imuJitterStillRms', d.imuJitterStillRms),
      imuJitterMotionRms: _dd(m, 'imuJitterMotionRms', d.imuJitterMotionRms),
      imuJitterMinFixes: _ii(m, 'imuJitterMinFixes', d.imuJitterMinFixes),
      balancedWhenAnchored: _bb(m, 'balancedWhenAnchored', d.balancedWhenAnchored),
      fullTrackingWhileStill: _bb(m, 'fullTrackingWhileStill', d.fullTrackingWhileStill),
      stationaryLockEnabled: _bb(m, 'stationaryLockEnabled', d.stationaryLockEnabled),
      motionTriggerDelayMs: _ii(m, 'motionTriggerDelayMs', d.motionTriggerDelayMs),
      activityRecognitionIntervalMs: _ii(
        m,
        'activityRecognitionIntervalMs',
        d.activityRecognitionIntervalMs,
      ),
      activityStartupGraceMs: _ii(m, 'activityStartupGraceMs', d.activityStartupGraceMs),
      stationaryRadiusMeters: _dd(m, 'stationaryRadiusMeters', d.stationaryRadiusMeters),
      stationaryGeofenceFallbackEnabled: _bb(
        m,
        'stationaryGeofenceFallbackEnabled',
        d.stationaryGeofenceFallbackEnabled,
      ),
      stationaryRadiusMinFixes: _ii(m, 'stationaryRadiusMinFixes', d.stationaryRadiusMinFixes),
      stationaryWakeOnActivity: _bb(m, 'stationaryWakeOnActivity', d.stationaryWakeOnActivity),
      stationaryWakeOnImu: _bb(m, 'stationaryWakeOnImu', d.stationaryWakeOnImu),
      stationaryWakeOnDoppler: _bb(m, 'stationaryWakeOnDoppler', d.stationaryWakeOnDoppler),
      startupStillEnabled: _bb(m, 'startupStillEnabled', d.startupStillEnabled),
      startupStillStartOnly: _bb(m, 'startupStillStartOnly', d.startupStillStartOnly),
      startupStillMinConfidence: _ii(m, 'startupStillMinConfidence', d.startupStillMinConfidence),
      startupStillMinImuWindows: _ii(m, 'startupStillMinImuWindows', d.startupStillMinImuWindows),
      startupStillConfirmMs: _ii(m, 'startupStillConfirmMs', d.startupStillConfirmMs),
      startupHoldEnabled: _bb(m, 'startupHoldEnabled', d.startupHoldEnabled),
      startupHoldTimeoutMs: _ii(m, 'startupHoldTimeoutMs', d.startupHoldTimeoutMs),
      activityWatchdogBackoffEnabled: _bb(
        m,
        'activityWatchdogBackoffEnabled',
        d.activityWatchdogBackoffEnabled,
      ),
      activityWatchdogMaxMs: _ii(m, 'activityWatchdogMaxMs', d.activityWatchdogMaxMs),
      activitySilenceDoesNotArmGeofence: _bb(
        m,
        'activitySilenceDoesNotArmGeofence',
        d.activitySilenceDoesNotArmGeofence,
      ),
      activityDeadAfterSilentCycles: _ii(
        m,
        'activityDeadAfterSilentCycles',
        d.activityDeadAfterSilentCycles,
      ),
      activityKeepaliveMinConfidence: _ii(
        m,
        'activityKeepaliveMinConfidence',
        d.activityKeepaliveMinConfidence,
      ),
      stillProbeBackoffEnabled: _bb(m, 'stillProbeBackoffEnabled', d.stillProbeBackoffEnabled),
      stillProbeMaxIntervalMs: _ii(m, 'stillProbeMaxIntervalMs', d.stillProbeMaxIntervalMs),
      anchoredLowPowerDelayMs: _ii(m, 'anchoredLowPowerDelayMs', d.anchoredLowPowerDelayMs),
      highAccuracyOnAnchorExit: _bb(m, 'highAccuracyOnAnchorExit', d.highAccuracyOnAnchorExit),
      highAccuracyOnMovingDoppler: _bb(
        m,
        'highAccuracyOnMovingDoppler',
        d.highAccuracyOnMovingDoppler,
      ),
      highAccuracyBoostMinSpeedMps: _dd(
        m,
        'highAccuracyBoostMinSpeedMps',
        d.highAccuracyBoostMinSpeedMps,
      ),
      highAccuracyBoostMs: _ii(m, 'highAccuracyBoostMs', d.highAccuracyBoostMs),
      stillProbeUseExactAlarm: _bb(m, 'stillProbeUseExactAlarm', d.stillProbeUseExactAlarm),
      dopplerWakeIgnoreAfterAcquireMs: _ii(
        m,
        'dopplerWakeIgnoreAfterAcquireMs',
        d.dopplerWakeIgnoreAfterAcquireMs,
      ),
      dopplerAcquireGapMs: _ii(m, 'dopplerAcquireGapMs', d.dopplerAcquireGapMs),
      stationaryDopplerWakeRequiresImu: _bb(
        m,
        'stationaryDopplerWakeRequiresImu',
        d.stationaryDopplerWakeRequiresImu,
      ),
      dopplerWakeImuMinRms: _dd(m, 'dopplerWakeImuMinRms', d.dopplerWakeImuMinRms),
      dopplerWakeSustainedMs: _ii(m, 'dopplerWakeSustainedMs', d.dopplerWakeSustainedMs),
      stillProbeAfterVehicleWindowMs: _ii(
        m,
        'stillProbeAfterVehicleWindowMs',
        d.stillProbeAfterVehicleWindowMs,
      ),
      stillProbeAfterVehicleIntervalMs: _ii(
        m,
        'stillProbeAfterVehicleIntervalMs',
        d.stillProbeAfterVehicleIntervalMs,
      ),
      stillProbeAfterVehicleMode:
          m['stillProbeAfterVehicleMode'] as String? ?? d.stillProbeAfterVehicleMode,
      stillProbeVehicleSpeedMps: _dd(m, 'stillProbeVehicleSpeedMps', d.stillProbeVehicleSpeedMps),
      stillProbeSignificantMotionWake: _bb(
        m,
        'stillProbeSignificantMotionWake',
        d.stillProbeSignificantMotionWake,
      ),
      stillProbeSignificantMotionMinGapMs: _ii(
        m,
        'stillProbeSignificantMotionMinGapMs',
        d.stillProbeSignificantMotionMinGapMs,
      ),
      speedEvidenceQualityGate: _bb(m, 'speedEvidenceQualityGate', d.speedEvidenceQualityGate),
      speedEvidenceMaxAccuracyMeters: _dd(
        m,
        'speedEvidenceMaxAccuracyMeters',
        d.speedEvidenceMaxAccuracyMeters,
      ),
      speedEvidenceMinSatellites: _ii(
        m,
        'speedEvidenceMinSatellites',
        d.speedEvidenceMinSatellites,
      ),
      speedEvidenceWarmUpMs: _ii(m, 'speedEvidenceWarmUpMs', d.speedEvidenceWarmUpMs),
      speedEvidenceWarmUpAfterGapMs: _ii(
        m,
        'speedEvidenceWarmUpAfterGapMs',
        d.speedEvidenceWarmUpAfterGapMs,
      ),
      speedEvidenceAgreeMps: _dd(m, 'speedEvidenceAgreeMps', d.speedEvidenceAgreeMps),
      speedEvidenceAgreeRatio: _dd(m, 'speedEvidenceAgreeRatio', d.speedEvidenceAgreeRatio),
      speedEvidenceAgreeWindowMs: _ii(
        m,
        'speedEvidenceAgreeWindowMs',
        d.speedEvidenceAgreeWindowMs,
      ),
      speedEvidenceImuMinRms: _dd(m, 'speedEvidenceImuMinRms', d.speedEvidenceImuMinRms),
      stillProbeAfterVehicleBackupAlarm:
          m['stillProbeAfterVehicleBackupAlarm'] as String? ?? d.stillProbeAfterVehicleBackupAlarm,
      stillProbeAfterVehicleBackupGraceMs: _ii(
        m,
        'stillProbeAfterVehicleBackupGraceMs',
        d.stillProbeAfterVehicleBackupGraceMs,
      ),
    );
  }
}

/// Periodic status ping from the background isolate.
class HeartbeatConfig {
  /// Creates a HeartbeatConfig.
  const HeartbeatConfig({this.enabled = true, this.intervalMs = 60000, this.upload = false});

  /// Publish periodic heartbeats while tracking.
  final bool enabled;

  /// Interval (ms) between heartbeats.
  final int intervalMs;

  /// Also POST the heartbeat (`event: "heartbeat"`) to [SendConfig.url].
  final bool upload;

  /// Serializes this HeartbeatConfig to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {'enabled': enabled, 'intervalMs': intervalMs, 'upload': upload};

  /// Builds a HeartbeatConfig from a map; missing keys keep their defaults.
  factory HeartbeatConfig.fromMap(Map<dynamic, dynamic> m) {
    const d = HeartbeatConfig();
    return HeartbeatConfig(
      enabled: _bb(m, 'enabled', d.enabled),
      intervalMs: _ii(m, 'intervalMs', d.intervalMs),
      upload: _bb(m, 'upload', d.upload),
    );
  }
}

/// Barometer: relative altitude, floor-change estimate, lift/stairs cue.
class BarometerConfig {
  /// Creates a BarometerConfig.
  const BarometerConfig({
    this.enabled = true,
    this.floorHeightMeters = 3.0,
    this.settleMs = 4000,
    this.verticalSpeedThreshold = 0.25,
    this.stairsImuRms = 1.0,
    this.floorCommitFraction = 0.6,
    this.initialFloor,
  });

  /// Android TYPE_PRESSURE / iOS CMAltimeter. Absent sensor = fields stay null.
  final bool enabled;

  /// Height of one floor in metres, used to turn altitude changes into floors.
  final double floorHeightMeters;

  /// Vertical motion must stop this long before a floor change is committed.
  final int settleMs;

  /// |vertical speed| (m/s) above which the user counts as moving vertically.
  final double verticalSpeedThreshold;

  /// While moving vertically: IMU RMS at/above this = stairs, below = lift.
  final double stairsImuRms;

  /// Fraction of a floor height a change must reach before the floor number changes.
  final double floorCommitFraction;

  /// Floor number at tracking start (e.g. lobby = 3); null = uncalibrated.
  /// Can also be set at runtime with `calibrateFloor`.
  final int? initialFloor;

  /// Serializes this BarometerConfig to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {
    'enabled': enabled,
    'floorHeightMeters': floorHeightMeters,
    'settleMs': settleMs,
    'verticalSpeedThreshold': verticalSpeedThreshold,
    'stairsImuRms': stairsImuRms,
    'floorCommitFraction': floorCommitFraction,
    'initialFloor': initialFloor,
  };

  /// Builds a BarometerConfig from a map; missing keys keep their defaults.
  factory BarometerConfig.fromMap(Map<dynamic, dynamic> m) {
    const d = BarometerConfig();
    return BarometerConfig(
      enabled: _bb(m, 'enabled', d.enabled),
      floorHeightMeters: _dd(m, 'floorHeightMeters', d.floorHeightMeters),
      settleMs: _ii(m, 'settleMs', d.settleMs),
      verticalSpeedThreshold: _dd(m, 'verticalSpeedThreshold', d.verticalSpeedThreshold),
      stairsImuRms: _dd(m, 'stairsImuRms', d.stairsImuRms),
      floorCommitFraction: _dd(m, 'floorCommitFraction', d.floorCommitFraction),
      initialFloor: (m['initialFloor'] as num?)?.toInt(),
    );
  }
}

/// Battery / wake-lock / batching policy (Android).
class PowerConfig {
  /// Creates a PowerConfig.
  const PowerConfig({
    this.dispatchWakeLockMs = 10000,
    this.wakeLockTimeoutMs = 600000,
    this.locationBatching = true,
    this.maxUpdateDelayFactor = 10,
    this.maxUpdateDelayCapMs = 120000,
    this.batchWhenSendIntervalMs = 30000,
  });

  /// Short partial wake lock (`acquire(timeout)`) around every dispatch of
  /// location fixes to the background isolate. 0 = off. This replaces the
  /// always-on lock of 0.4.x (`LocationConfig.useWakeLock` is now opt-in).
  final int dispatchWakeLockMs;

  /// Timeout of the opt-in long-lived lock (`LocationConfig.useWakeLock`).
  /// The lock is never unbounded; the watchdog re-acquires it.
  final int wakeLockTimeoutMs;

  /// Fused `setMaxUpdateDelayMillis`: the OS batches fixes and delivers them
  /// together (fewer wake-ups). Used while STILL or when
  /// `send.intervalMs >= batchWhenSendIntervalMs`.
  final bool locationBatching;

  /// Delay = interval x factor (clamped to 10..60), capped by [maxUpdateDelayCapMs].
  final int maxUpdateDelayFactor;

  /// Upper limit (ms) of the OS batching delay.
  final int maxUpdateDelayCapMs;

  /// Batching is used when `send.intervalMs` is at least this many ms.
  final int batchWhenSendIntervalMs;

  /// Serializes this PowerConfig to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {
    'dispatchWakeLockMs': dispatchWakeLockMs,
    'wakeLockTimeoutMs': wakeLockTimeoutMs,
    'locationBatching': locationBatching,
    'maxUpdateDelayFactor': maxUpdateDelayFactor,
    'maxUpdateDelayCapMs': maxUpdateDelayCapMs,
    'batchWhenSendIntervalMs': batchWhenSendIntervalMs,
  };

  /// Builds a PowerConfig from a map; missing keys keep their defaults.
  factory PowerConfig.fromMap(Map<dynamic, dynamic> m) {
    const d = PowerConfig();
    return PowerConfig(
      dispatchWakeLockMs: _ii(m, 'dispatchWakeLockMs', d.dispatchWakeLockMs),
      wakeLockTimeoutMs: _ii(m, 'wakeLockTimeoutMs', d.wakeLockTimeoutMs),
      locationBatching: _bb(m, 'locationBatching', d.locationBatching),
      maxUpdateDelayFactor: _ii(m, 'maxUpdateDelayFactor', d.maxUpdateDelayFactor),
      maxUpdateDelayCapMs: _ii(m, 'maxUpdateDelayCapMs', d.maxUpdateDelayCapMs),
      batchWhenSendIntervalMs: _ii(m, 'batchWhenSendIntervalMs', d.batchWhenSendIntervalMs),
    );
  }
}

/// How the Android service restarts itself (Android 12+/14 restrictions).
class RestartConfig {
  /// Creates a RestartConfig.
  const RestartConfig({
    this.useAlarmClock = true,
    this.resumeNotification = true,
    this.resumeTitle = 'Tracking stopped',
    this.resumeText = 'Tap to resume tracking',
    this.resumeChannelName = 'Resume tracking',
    this.keepAliveMs = 900000,
  });

  /// Use `AlarmManager.setAlarmClock` when exact alarms are allowed (exempt
  /// from Doze; Android shows a next-alarm icon). false = `setExactAndAllowWhileIdle`.
  final bool useAlarmClock;

  /// When a restart is blocked (no background location, or neither exact
  /// alarms nor battery exemption, or the OS refuses a background FGS start):
  /// emit status `restartBlocked` and post a tap-to-resume notification.
  final bool resumeNotification;

  /// Title of the notification that asks the user to resume tracking.
  final String resumeTitle;

  /// Text of the notification that asks the user to resume tracking.
  final String resumeText;

  /// Name of the notification channel used by the resume notification.
  final String resumeChannelName;

  /// Safety net against a hard process kill (OEM task killer, low-memory killer,
  /// crash): while tracking, a restart alarm is kept armed this far ahead and
  /// slid forward by the running service, so it only ever fires after the
  /// process died (and START_STICKY did not bring it back - HyperOS/MIUI often
  /// does not). Uses `setExactAndAllowWhileIdle` (no status-bar alarm icon);
  /// needs the same eligibility as every restart. 0 = off. Default 15 min.
  final int keepAliveMs;

  /// Serializes this RestartConfig to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {
    'useAlarmClock': useAlarmClock,
    'resumeNotification': resumeNotification,
    'resumeTitle': resumeTitle,
    'resumeText': resumeText,
    'resumeChannelName': resumeChannelName,
    'keepAliveMs': keepAliveMs,
  };

  /// Builds a RestartConfig from a map; missing keys keep their defaults.
  factory RestartConfig.fromMap(Map<dynamic, dynamic> m) {
    const d = RestartConfig();
    return RestartConfig(
      useAlarmClock: _bb(m, 'useAlarmClock', d.useAlarmClock),
      resumeNotification: _bb(m, 'resumeNotification', d.resumeNotification),
      resumeTitle: m['resumeTitle'] as String? ?? d.resumeTitle,
      resumeText: m['resumeText'] as String? ?? d.resumeText,
      resumeChannelName: m['resumeChannelName'] as String? ?? d.resumeChannelName,
      keepAliveMs: _ii(m, 'keepAliveMs', d.keepAliveMs),
    );
  }
}

/// Where and how to send location fixes.
class SendConfig {
  /// Creates a SendConfig.
  const SendConfig({
    required this.url,
    this.headers = const {},
    this.extraFields = const {},
    this.intervalMs = 10000,
    this.mode = SendMode.dart,
    this.sendFiltered = true,
    this.batchSize = 1,
    this.maxQueueSize = 5000,
    this.retryBaseMs = 5000,
    this.retryMaxMs = 300000,
    this.timeoutMs = 15000,
    this.syncThreshold = 1,
    this.maxSyncLatencyMs = 0,
    this.wifiOnly = false,
    this.disableOnCellular = false,
    this.stillOnlyIfMoved = true,
    this.stillMoveMeters = 25,
    this.stillHeartbeatMs = 300000,
    this.keepAlive = true,
    this.recordIds = true,
    this.payload = const PayloadConfig(),
  });

  /// HTTP(S) endpoint receiving a JSON POST.
  final String url;

  /// Extra HTTP headers sent with every request (for example `Authorization`).
  final Map<String, String> headers;

  /// Added to every payload (e.g. `{'driverId': 'D-01'}`).
  final Map<String, dynamic> extraFields;

  /// Minimum time between two automatic sends.
  final int intervalMs;

  /// Who sends: [SendMode.dart] (background isolate) or [SendMode.none].
  final SendMode mode;

  /// Send Kalman-filtered fixes (true) or raw fixes (false).
  final bool sendFiltered;

  /// 1 = one JSON object per request; >1 = JSON array of up to N fixes.
  final int batchSize;

  /// Most records kept in the offline queue; the oldest are dropped beyond it.
  final int maxQueueSize;

  /// First retry delay (ms); doubles on every failure with jitter.
  final int retryBaseMs;

  /// Longest retry delay (ms).
  final int retryMaxMs;

  /// HTTP request timeout (ms).
  final int timeoutMs;

  /// Only attempt an upload once at least this many fixes are queued
  /// (1 = every enqueue). The request then carries up to
  /// `max(batchSize, syncThreshold)` fixes as one JSON array.
  final int syncThreshold;

  /// Upload anyway once the oldest queued fix is this old (0 = off).
  final int maxSyncLatencyMs;

  /// Upload only on Wi-Fi / ethernet (queue keeps growing otherwise).
  final bool wifiOnly;

  /// Never upload on a cellular network (other transports are allowed).
  final bool disableOnCellular;

  /// While the motion state is STILL only enqueue a fix when the position
  /// moved more than [stillMoveMeters] since the last queued one, or when
  /// [stillHeartbeatMs] elapsed (heartbeat due).
  final bool stillOnlyIfMoved;

  /// While still, a fix is only uploaded after moving this far (m) when `stillOnlyIfMoved` is on.
  final double stillMoveMeters;

  /// While still, upload at least one fix this often (ms).
  final int stillHeartbeatMs;

  /// Reuse one `HttpClient` (HTTP keep-alive) for all uploads.
  final bool keepAlive;

  /// Add a per-record `uuid` (random v4) and a monotonically increasing,
  /// persisted `seq` to every uploaded payload so the server can de-duplicate
  /// (retries / re-sent batches) and re-order (OS batching, retries).
  final bool recordIds;

  /// Which groups of fields are written into the uploaded JSON (all on by default).
  final PayloadConfig payload;

  /// Serializes this SendConfig to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {
    'url': url,
    'headers': headers,
    'extraFields': extraFields,
    'intervalMs': intervalMs,
    'mode': mode.name,
    'sendFiltered': sendFiltered,
    'batchSize': batchSize,
    'maxQueueSize': maxQueueSize,
    'retryBaseMs': retryBaseMs,
    'retryMaxMs': retryMaxMs,
    'timeoutMs': timeoutMs,
    'syncThreshold': syncThreshold,
    'maxSyncLatencyMs': maxSyncLatencyMs,
    'wifiOnly': wifiOnly,
    'disableOnCellular': disableOnCellular,
    'stillOnlyIfMoved': stillOnlyIfMoved,
    'stillMoveMeters': stillMoveMeters,
    'stillHeartbeatMs': stillHeartbeatMs,
    'keepAlive': keepAlive,
    'recordIds': recordIds,
    'payload': payload.toMap(),
  };

  /// Builds a SendConfig from a map; missing keys keep their defaults.
  factory SendConfig.fromMap(Map<dynamic, dynamic> m) {
    const d = SendConfig(url: '');
    int ii(String k, int def) => (m[k] as num?)?.toInt() ?? def;
    return SendConfig(
      url: m['url'] as String? ?? '',
      headers:
          (m['headers'] as Map?)?.map((k, v) => MapEntry(k.toString(), v.toString())) ?? const {},
      extraFields: (m['extraFields'] as Map?)?.map((k, v) => MapEntry(k.toString(), v)) ?? const {},
      intervalMs: ii('intervalMs', d.intervalMs),
      mode: SendMode.parse(m['mode']),
      sendFiltered: m['sendFiltered'] as bool? ?? d.sendFiltered,
      batchSize: ii('batchSize', d.batchSize),
      maxQueueSize: ii('maxQueueSize', d.maxQueueSize),
      retryBaseMs: ii('retryBaseMs', d.retryBaseMs),
      retryMaxMs: ii('retryMaxMs', d.retryMaxMs),
      timeoutMs: ii('timeoutMs', d.timeoutMs),
      syncThreshold: ii('syncThreshold', d.syncThreshold),
      maxSyncLatencyMs: ii('maxSyncLatencyMs', d.maxSyncLatencyMs),
      wifiOnly: m['wifiOnly'] as bool? ?? d.wifiOnly,
      disableOnCellular: m['disableOnCellular'] as bool? ?? d.disableOnCellular,
      stillOnlyIfMoved: m['stillOnlyIfMoved'] as bool? ?? d.stillOnlyIfMoved,
      stillMoveMeters: (m['stillMoveMeters'] as num?)?.toDouble() ?? d.stillMoveMeters,
      stillHeartbeatMs: ii('stillHeartbeatMs', d.stillHeartbeatMs),
      keepAlive: m['keepAlive'] as bool? ?? d.keepAlive,
      recordIds: m['recordIds'] as bool? ?? d.recordIds,
      payload: m['payload'] is Map ? PayloadConfig.fromMap(m['payload'] as Map) : d.payload,
    );
  }
}

/// Which groups of fields end up in the uploaded JSON (and `buildPayload`).
/// Everything is on by default; switch a group off to keep the payload small
/// or to avoid sending data you do not need. `latitude`, `longitude`,
/// `accuracy` and the timestamps are always present.
///
/// This only shapes the *upload*; the in-app streams still carry every field.
/// To avoid even *collecting* a signal use the matching switch on
/// [LocationConfig] ([LocationConfig.enableGnssStatus], [LocationConfig.enableImu],
/// [LocationConfig.readWifiState], [LocationConfig.readBattery], [BarometerConfig.enabled],
/// [MotionConfig.enableActivityRecognition], [MockConfig.enabled], [IndoorConfig.enabled]).
class PayloadConfig {
  /// Creates a PayloadConfig.
  const PayloadConfig({
    this.speed = true,
    this.bearing = true,
    this.altitude = true,
    this.gnss = true,
    this.imu = true,
    this.mock = true,
    this.indoor = true,
    this.motion = true,
    this.barometer = true,
    this.device = true,
    this.quality = true,
    this.snap = true,
  });

  /// `speed`, `speedAccuracy`, `speedKmh`.
  final bool speed;

  /// `bearing`, `bearingAccuracy`.
  final bool bearing;

  /// `altitude`, `verticalAccuracy`, `altitudeMsl`, `altitudeMslAccuracy`.
  final bool altitude;

  /// `satellites`, `usedInFix`, `cn0`, `hdop`, `validMeasurements`, `measurementCn0`,
  /// `pseudorangeRateUncertainty`, `fullTracking`.
  final bool gnss;

  /// `imuRms`, `imuSamples`.
  final bool imu;

  /// `isMock`, `mockSuspected`, `mockScore`, `mockReasons`, `developerOptionsEnabled`.
  final bool mock;

  /// `indoorScore`, `indoorLikely`, `indoorReasons`, `indoorState`.
  final bool indoor;

  /// `motionState`, `activity`, `activityConfidence`, `stationary`, `driveMode`,
  /// `leavingAnchor`, `distanceToAnchor`, `odometer`.
  final bool motion;

  /// `pressureHpa`, `baroAltitude`, `relativeAltitude`, `floorChange`, `floor`,
  /// `verticalMotion`, `verticalSpeed`.
  final bool barometer;

  /// `batteryLevel`, `isCharging`, `wifiOn`.
  final bool device;

  /// `quality`, `ageMs`, `filtered`, `rawLatitude`, `rawLongitude`, `rawAccuracy`, `reducedAccuracy`,
  /// `filterDecision`.
  final bool quality;

  /// `snappedLatitude`, `snappedLongitude`, `snapConfidence` (only present when a
  /// `RoadSnapper` produced them).
  final bool snap;

  static const _keys = <String, List<String>>{
    'speed': ['speed', 'speedAccuracy', 'speedKmh'],
    'bearing': ['bearing', 'bearingAccuracy'],
    'altitude': ['altitude', 'verticalAccuracy', 'altitudeMsl', 'altitudeMslAccuracy'],
    'gnss': [
      'satellites',
      'usedInFix',
      'cn0',
      'hdop',
      'cn0Top4',
      'validMeasurements',
      'measurementCn0',
      'pseudorangeRateUncertainty',
      'fullTracking',
    ],
    'imu': ['imuRms', 'imuSamples'],
    'mock': ['isMock', 'mockSuspected', 'mockScore', 'mockReasons', 'developerOptionsEnabled'],
    'indoor': ['indoorScore', 'indoorLikely', 'indoorReasons', 'indoorState'],
    'motion': [
      'motionState',
      'activity',
      'activityConfidence',
      'stationary',
      'driveMode',
      'leavingAnchor',
      'distanceToAnchor',
      'odometer',
    ],
    'barometer': [
      'pressureHpa',
      'baroAltitude',
      'relativeAltitude',
      'floorChange',
      'floor',
      'verticalMotion',
      'verticalSpeed',
    ],
    'device': ['batteryLevel', 'isCharging', 'wifiOn'],
    'quality': [
      'quality',
      'ageMs',
      'filtered',
      'rawLatitude',
      'rawLongitude',
      'rawAccuracy',
      'reducedAccuracy',
      'preset',
      'filterDecision',
    ],
    'snap': ['snappedLatitude', 'snappedLongitude', 'snapConfidence'],
  };

  /// Serializes this PayloadConfig to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, bool> toMap() => {
    'speed': speed,
    'bearing': bearing,
    'altitude': altitude,
    'gnss': gnss,
    'imu': imu,
    'mock': mock,
    'indoor': indoor,
    'motion': motion,
    'barometer': barometer,
    'device': device,
    'quality': quality,
    'snap': snap,
  };

  /// Builds a PayloadConfig from a map; missing keys keep their defaults.
  factory PayloadConfig.fromMap(Map<dynamic, dynamic> m) {
    bool b(String k) => m[k] as bool? ?? true;
    return PayloadConfig(
      speed: b('speed'),
      bearing: b('bearing'),
      altitude: b('altitude'),
      gnss: b('gnss'),
      imu: b('imu'),
      mock: b('mock'),
      indoor: b('indoor'),
      motion: b('motion'),
      barometer: b('barometer'),
      device: b('device'),
      quality: b('quality'),
      snap: b('snap'),
    );
  }

  /// Removes the keys of every disabled group from [payload] (in place).
  void apply(Map<String, dynamic> payload) {
    final on = toMap();
    for (final e in _keys.entries) {
      if (on[e.key] == false) payload.removeWhere((k, _) => e.value.contains(k));
    }
  }
}

/// Drive mode: detects "the device is in a vehicle" and (optionally) switches the
/// EKF to a vehicle motion model. Pure Dart, no sensor of its own: it only uses
/// the filtered speed, the OS activity and the motion state that are already
/// there. `enabled: false` = no detector, `LocationFix.driveMode` stays false and
/// nothing below applies.
class DriveConfig {
  /// Creates a DriveConfig.
  const DriveConfig({
    this.enabled = true,
    this.useActivity = true,
    this.vehicleModel = true,
    this.enterSpeedKmh = 15.0,
    this.enterSustainMs = 20000,
    this.minSpeedKmh = 10.0,
    this.exitSpeedKmh = 7.0,
    this.exitSustainMs = 60000,
    this.activityExitMs = 30000,
    this.lateralNoiseFactor = 0.2,
    this.lateralNoiseFactorWithCourse = 1.0,
    this.nhcMinSpeedMps = 3.0,
    this.nhcStdMps = 0.3,
    this.courseTrustMinSpeedMps = 5.0,
    this.courseTrustMaxAccuracyDeg = 15.0,
    this.courseTrustFactor = 1.0,
    this.elasticSeconds = 2.0,
    this.elasticMinMeters = 5.0,
    this.elasticMaxMeters = 60.0,
    this.elasticMaxIntervalMs = 10000,
    this.snapWindow = 8,
    this.snapIntervalMs = 5000,
    this.snapTimeoutMs = 8000,
  });

  /// Run the detector at all.
  final bool enabled;

  /// Also use the OS activity (`vehicle` enters, `walking`/`still` exit). false =
  /// speed only.
  final bool useActivity;

  /// Use the vehicle EKF model while in drive mode (anisotropic process noise
  /// rotated by the heading, zero-lateral-velocity pseudo-measurement, higher
  /// course trust). false = detect and report drive mode only.
  final bool vehicleModel;

  /// Enter: filtered speed above this for [enterSustainMs] ...
  final double enterSpeedKmh;

  /// Time (ms) the speed must stay above the enter speed before drive mode starts.
  final int enterSustainMs;

  /// ... or OS activity `vehicle`. Both also require the speed to be above this.
  final double minSpeedKmh;

  /// Exit: filtered speed below [exitSpeedKmh] for [exitSustainMs] (a traffic
  /// light shorter than this never exits), a walking/running OS activity for
  /// [activityExitMs], a `still` activity for [exitSustainMs], or motion state
  /// `still`.
  final double exitSpeedKmh;

  /// Time (ms) the speed must stay below the exit speed before drive mode ends.
  final int exitSustainMs;

  /// Time (ms) of a non-vehicle activity that ends drive mode.
  final int activityExitMs;

  /// Lateral process noise as a fraction of the longitudinal one (vehicles
  /// cannot slide sideways), used for fixes without a trusted GNSS course.
  final double lateralNoiseFactor;

  /// Lateral process noise factor for fixes with a trusted GNSS course (course
  /// accuracy below [courseTrustMaxAccuracyDeg] at or above [courseTrustMinSpeedMps]).
  ///
  /// Default 1.0 since 0.13.5 (before, [lateralNoiseFactor] applied to every fix). With
  /// a trusted course the direction of travel is measured, so the position may move
  /// sideways onto consistent fixes; with 0.2 the filtered track stayed 8-15 m beside
  /// them for tens of seconds in real drives, and turns (sideways acceleration) were
  /// under-modelled. Set it equal to [lateralNoiseFactor] for the 0.13.4 behaviour.
  final double lateralNoiseFactorWithCourse;

  /// Zero-lateral-velocity pseudo-measurement above this speed (m/s), with this
  /// standard deviation (m/s).
  final double nhcMinSpeedMps;

  /// Standard deviation (m/s) of the non-holonomic (no sideways motion) constraint.
  final double nhcStdMps;

  /// Above [courseTrustMinSpeedMps] and with a course accuracy below
  /// [courseTrustMaxAccuracyDeg] the course noise is multiplied by this factor.
  final double courseTrustMinSpeedMps;

  /// Worst course accuracy (degrees) at which the GNSS course is trusted.
  final double courseTrustMaxAccuracyDeg;

  /// Weight of a trusted GNSS course in the vehicle model: the course noise is
  /// multiplied by this factor (below 1.0 = trust the course more than its reported
  /// accuracy). Default 1.0 since 0.13.5 (was 0.8): the reported course accuracy is
  /// used as is.
  final double courseTrustFactor;

  /// `FilterConfig.driveElasticity`: distance = speed x [elasticSeconds], clamped
  /// to [elasticMinMeters]..[elasticMaxMeters]; at the latest every
  /// [elasticMaxIntervalMs] a fix is uploaded anyway.
  final double elasticSeconds;

  /// Smallest elastic gate radius (m) of the drive elasticity.
  final double elasticMinMeters;

  /// Largest elastic gate radius (m) of the drive elasticity.
  final double elasticMaxMeters;

  /// Longest time (ms) the elastic gate may withhold fixes; after it a fix is queued anyway.
  final int elasticMaxIntervalMs;

  /// Road snapping (only when a `RoadSnapper` is plugged in): sliding window of
  /// 5..10 fixes, one call per [snapIntervalMs] at most, give up after
  /// [snapTimeoutMs] (the fixes are then uploaded unsnapped).
  final int snapWindow;

  /// Minimum interval (ms) between road-snap requests.
  final int snapIntervalMs;

  /// Timeout (ms) of one road-snap request.
  final int snapTimeoutMs;

  /// Serializes this DriveConfig to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {
    'enabled': enabled,
    'useActivity': useActivity,
    'vehicleModel': vehicleModel,
    'enterSpeedKmh': enterSpeedKmh,
    'enterSustainMs': enterSustainMs,
    'minSpeedKmh': minSpeedKmh,
    'exitSpeedKmh': exitSpeedKmh,
    'exitSustainMs': exitSustainMs,
    'activityExitMs': activityExitMs,
    'lateralNoiseFactor': lateralNoiseFactor,
    'lateralNoiseFactorWithCourse': lateralNoiseFactorWithCourse,
    'nhcMinSpeedMps': nhcMinSpeedMps,
    'nhcStdMps': nhcStdMps,
    'courseTrustMinSpeedMps': courseTrustMinSpeedMps,
    'courseTrustMaxAccuracyDeg': courseTrustMaxAccuracyDeg,
    'courseTrustFactor': courseTrustFactor,
    'elasticSeconds': elasticSeconds,
    'elasticMinMeters': elasticMinMeters,
    'elasticMaxMeters': elasticMaxMeters,
    'elasticMaxIntervalMs': elasticMaxIntervalMs,
    'snapWindow': snapWindow,
    'snapIntervalMs': snapIntervalMs,
    'snapTimeoutMs': snapTimeoutMs,
  };

  /// Builds a DriveConfig from a map; missing keys keep their defaults.
  factory DriveConfig.fromMap(Map<dynamic, dynamic> m) {
    const d = DriveConfig();
    double dd(String k, double def) => (m[k] as num?)?.toDouble() ?? def;
    int ii(String k, int def) => (m[k] as num?)?.toInt() ?? def;
    return DriveConfig(
      enabled: m['enabled'] as bool? ?? d.enabled,
      useActivity: m['useActivity'] as bool? ?? d.useActivity,
      vehicleModel: m['vehicleModel'] as bool? ?? d.vehicleModel,
      enterSpeedKmh: dd('enterSpeedKmh', d.enterSpeedKmh),
      enterSustainMs: ii('enterSustainMs', d.enterSustainMs),
      minSpeedKmh: dd('minSpeedKmh', d.minSpeedKmh),
      exitSpeedKmh: dd('exitSpeedKmh', d.exitSpeedKmh),
      exitSustainMs: ii('exitSustainMs', d.exitSustainMs),
      activityExitMs: ii('activityExitMs', d.activityExitMs),
      lateralNoiseFactor: dd('lateralNoiseFactor', d.lateralNoiseFactor),
      lateralNoiseFactorWithCourse: dd(
        'lateralNoiseFactorWithCourse',
        d.lateralNoiseFactorWithCourse,
      ),
      nhcMinSpeedMps: dd('nhcMinSpeedMps', d.nhcMinSpeedMps),
      nhcStdMps: dd('nhcStdMps', d.nhcStdMps),
      courseTrustMinSpeedMps: dd('courseTrustMinSpeedMps', d.courseTrustMinSpeedMps),
      courseTrustMaxAccuracyDeg: dd('courseTrustMaxAccuracyDeg', d.courseTrustMaxAccuracyDeg),
      courseTrustFactor: dd('courseTrustFactor', d.courseTrustFactor),
      elasticSeconds: dd('elasticSeconds', d.elasticSeconds),
      elasticMinMeters: dd('elasticMinMeters', d.elasticMinMeters),
      elasticMaxMeters: dd('elasticMaxMeters', d.elasticMaxMeters),
      elasticMaxIntervalMs: ii('elasticMaxIntervalMs', d.elasticMaxIntervalMs),
      snapWindow: ii('snapWindow', d.snapWindow),
      snapIntervalMs: ii('snapIntervalMs', d.snapIntervalMs),
      snapTimeoutMs: ii('snapTimeoutMs', d.snapTimeoutMs),
    );
  }
}

/// A custom Dart entry point for the headless background engine. Needed for
/// anything that must be plugged into the background isolate (a `RoadSnapper`):
/// objects cannot cross isolates, so your own entry point builds them there.
///
/// ```dart
/// @pragma('vm:entry-point')
/// Future<void> myBackgroundMain() => runFlutterGetBackgroundLoc(roadSnapper: MySnapper());
///
/// LocationConfig(backgroundEntrypoint: BackgroundEntrypoint(
///     library: 'package:my_app/main.dart', function: 'myBackgroundMain'));
/// ```
class BackgroundEntrypoint {
  /// Creates a BackgroundEntrypoint.
  const BackgroundEntrypoint({required this.library, required this.function});

  /// Library URI, e.g. `package:my_app/main.dart`.
  final String library;

  /// Name of the top-level function annotated with `@pragma('vm:entry-point')`.
  final String function;

  /// Serializes this BackgroundEntrypoint to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {'library': library, 'function': function};

  /// Builds an entry point from a map; null for null or malformed input.
  static BackgroundEntrypoint? fromMap(Object? m) {
    if (m is! Map) return null;
    final l = m['library'];
    final f = m['function'];
    if (l is! String || f is! String || l.isEmpty || f.isEmpty) return null;
    return BackgroundEntrypoint(library: l, function: f);
  }
}

/// iOS-only options.
class IosConfig {
  /// Creates a IosConfig.
  const IosConfig({
    this.activityType = 'otherNavigation',
    this.showsBackgroundLocationIndicator = true,
    this.useSignificantChanges = true,
    this.useRegionMonitoring = true,
    this.geofenceRadiusMeters = 200.0,
    this.useBackgroundActivitySession = true,
    this.driveActivityType = 'automotiveNavigation',
  });

  /// `other`, `automotiveNavigation`, `fitness`, `otherNavigation`, `airborne`.
  final String activityType;

  /// Show the blue status-bar indicator while tracking in the background.
  final bool showsBackgroundLocationIndicator;

  /// Also monitor significant location changes so iOS relaunches the app
  /// after it was terminated.
  final bool useSignificantChanges;

  /// Dynamic geofence around the last fix, re-armed on every exit. Region
  /// exits (and significant changes) relaunch the app after a force-quit.
  final bool useRegionMonitoring;

  /// Radius (m) of the dynamic geofence used to relaunch the app after it was killed.
  final double geofenceRadiusMeters;

  /// iOS 17+: hold a `CLBackgroundActivitySession` so users who granted only
  /// *While Using* keep receiving updates in the background (blue indicator).
  /// Only created when the app is started in the foreground.
  final bool useBackgroundActivitySession;

  /// `CLActivityType` applied while drive mode is active (and [activityType]
  /// restored on exit). null = never switch.
  ///
  /// Risk: `automotiveNavigation` lets iOS snap/pause updates to *known roads*;
  /// on unmapped roads (off-road, new estates, private roads, some countries)
  /// updates can become sparse or stop (see transistorsoft/flutter_background_geolocation
  /// #1027 and capacitor-background-geolocation #240). Set null if your drivers
  /// use such roads.
  final String? driveActivityType;

  /// Serializes this IosConfig to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {
    'driveActivityType': driveActivityType,
    'activityType': activityType,
    'showsBackgroundLocationIndicator': showsBackgroundLocationIndicator,
    'useSignificantChanges': useSignificantChanges,
    'useRegionMonitoring': useRegionMonitoring,
    'geofenceRadiusMeters': geofenceRadiusMeters,
    'useBackgroundActivitySession': useBackgroundActivitySession,
  };

  /// Builds a IosConfig from a map; missing keys keep their defaults.
  factory IosConfig.fromMap(Map<dynamic, dynamic> m) => IosConfig(
    activityType: m['activityType'] as String? ?? 'otherNavigation',
    showsBackgroundLocationIndicator: m['showsBackgroundLocationIndicator'] as bool? ?? true,
    useSignificantChanges: m['useSignificantChanges'] as bool? ?? true,
    useRegionMonitoring: m['useRegionMonitoring'] as bool? ?? true,
    geofenceRadiusMeters: (m['geofenceRadiusMeters'] as num?)?.toDouble() ?? 200.0,
    useBackgroundActivitySession: m['useBackgroundActivitySession'] as bool? ?? true,
    driveActivityType: m.containsKey('driveActivityType')
        ? m['driveActivityType'] as String?
        : 'automotiveNavigation',
  );
}

/// Full service configuration passed to [FlutterGetBackgroundLoc.startService].
class LocationConfig {
  /// Creates a LocationConfig.
  const LocationConfig({
    this.intervalMs = 1000,
    this.fastestIntervalMs = 500,
    this.distanceFilter = 0,
    this.enableFullTracking = true,
    this.accuracyThresholdMeters = 15.0,
    this.providerMode = ProviderMode.auto,
    this.useWakeLock = false,
    this.restartOnTaskRemoved = true,
    this.startOnBoot = false,
    this.notification = const NotificationConfig(),
    this.filter = const FilterConfig(),
    this.mock = const MockConfig(),
    this.enableImu = true,
    this.enableGnssStatus = true,
    this.readWifiState = true,
    this.readBattery = true,
    this.indoor = const IndoorConfig(),
    this.motion = const MotionConfig(),
    this.heartbeat = const HeartbeatConfig(),
    this.barometer = const BarometerConfig(),
    this.power = const PowerConfig(),
    this.restart = const RestartConfig(),
    this.drive = const DriveConfig(),
    this.backgroundEntrypoint,
    this.send,
    this.ios = const IosConfig(),
    this.preset = TrackingPreset.balanced,
    this.priority = LocationPriority.high,
    this.enableGnssMeasurements = true,
    this.warmUp = const GnssWarmUpConfig(),
  });

  /// Applies [preset] on top of [base] (default: all defaults): the preset replaces the tuning
  /// fields (interval, distance filter, priority, GNSS measurements / full tracking, accuracy
  /// gates, low-power switches, batching) and keeps everything else (notification, send, ...).
  /// Any named argument then overrides the preset value. `TrackingPreset.custom` applies no
  /// preset values: only the overrides. See [withPreset].
  factory LocationConfig.forPreset(
    TrackingPreset preset, {
    LocationConfig base = const LocationConfig(),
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
  }) => base.withPreset(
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

  /// Preset this configuration was derived from (reported in health, status and every fix).
  /// `custom` = hand-tuned. Setting it in the constructor only labels the config; use
  /// [LocationConfig.forPreset] / [withPreset] to apply the preset values.
  final TrackingPreset preset;

  /// Fused priority while moving. [LocationPriority.balanced] keeps the receiver in the
  /// balanced-power mode all the time (power saver).
  final LocationPriority priority;

  /// Android: register the GNSS measurement listener at all (full tracking, Doppler detail,
  /// per-satellite data). false = never; a registered listener keeps the receiver tracking at
  /// 1 Hz. The satellite / C/N0 / HDOP status callback is separate ([enableGnssStatus]).
  final bool enableGnssMeasurements;

  /// Desired update interval.
  final int intervalMs;

  /// Fastest interval (ms) the OS may deliver fixes at.
  final int fastestIntervalMs;

  /// Minimum movement (m) between updates. 0 = every update.
  final double distanceFilter;

  /// Android 12+: GnssMeasurementRequest.setFullTracking(true) – disables
  /// chipset duty cycling for continuous, higher-quality tracking.
  final bool enableFullTracking;

  /// Horizontal accuracy gate (hAccuracy) used when HDOP is available.
  final double accuracyThresholdMeters;

  /// Which native location source to use ([ProviderMode]).
  final ProviderMode providerMode;

  /// Long-lived partial wake lock (raw-GPS mode). **Off by default**; when on it
  /// always has a timeout ([PowerConfig.wakeLockTimeoutMs]). Normal tracking uses
  /// the short per-dispatch lock ([PowerConfig.dispatchWakeLockMs]).
  final bool useWakeLock;

  /// Restart the service after the app was swiped away (Android).
  final bool restartOnTaskRemoved;

  /// Restart tracking after a device reboot or an app update (Android).
  final bool startOnBoot;

  /// Foreground-service notification settings (Android).
  final NotificationConfig notification;

  /// Dart filter settings (gating and EKF).
  final FilterConfig filter;

  /// Mock-location detection settings.
  final MockConfig mock;

  /// Stream accelerometer data (SensorManager / CoreMotion) for the
  /// IMU-vs-GNSS anti-spoofing check.
  final bool enableImu;

  /// Android: register the GNSS status/measurement listeners (satellites, C/N0,
  /// HDOP, Doppler). false = no listener at all and those fields stay null
  /// (the filter then gates on accuracy only).
  final bool enableGnssStatus;

  /// Android: read whether the Wi-Fi radio is on (`wifiOn`). false = never read.
  final bool readWifiState;

  /// Read the battery level / charging state. false = never read (iOS also
  /// leaves battery monitoring off).
  final bool readBattery;

  /// Indoor / high-rise degraded output path, stationary anchor, safe re-init.
  final IndoorConfig indoor;

  /// Motion state machine + activity recognition.
  final MotionConfig motion;

  /// Heartbeat settings.
  final HeartbeatConfig heartbeat;

  /// Barometer / floor settings.
  final BarometerConfig barometer;

  /// Wake-lock and batching settings.
  final PowerConfig power;

  /// Automatic restart policy.
  final RestartConfig restart;

  /// Drive-mode detection + vehicle model (pure Dart, costs no sensor).
  final DriveConfig drive;

  /// Custom background entry point (null = the package default). Required to
  /// plug a `RoadSnapper` into the background isolate.
  final BackgroundEntrypoint? backgroundEntrypoint;

  /// HTTP upload settings; null disables automatic sending.
  final SendConfig? send;

  /// iOS-specific settings.
  final IosConfig ios;

  /// Optional GNSS warm-up (`autoWarmUpBeforeStart` is **off** by default). See [GnssWarmUpConfig]
  /// and `FlutterGetBackgroundLoc.warmUpGnss`.
  final GnssWarmUpConfig warmUp;

  /// Serializes this LocationConfig to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {
    'intervalMs': intervalMs,
    'fastestIntervalMs': fastestIntervalMs,
    'distanceFilter': distanceFilter,
    'enableFullTracking': enableFullTracking,
    'accuracyThresholdMeters': accuracyThresholdMeters,
    'providerMode': providerMode.name,
    'useWakeLock': useWakeLock,
    'restartOnTaskRemoved': restartOnTaskRemoved,
    'startOnBoot': startOnBoot,
    'notification': notification.toMap(),
    'filter': filter.toMap(),
    'mock': mock.toMap(),
    'enableImu': enableImu,
    'enableGnssStatus': enableGnssStatus,
    'readWifiState': readWifiState,
    'readBattery': readBattery,
    'indoor': indoor.toMap(),
    'motion': motion.toMap(),
    'heartbeat': heartbeat.toMap(),
    'barometer': barometer.toMap(),
    'power': power.toMap(),
    'restart': restart.toMap(),
    'drive': drive.toMap(),
    'backgroundEntrypoint': backgroundEntrypoint?.toMap(),
    'send': send?.toMap(),
    'ios': ios.toMap(),
    'preset': preset.name,
    'priority': priority.name,
    'enableGnssMeasurements': enableGnssMeasurements,
    'warmUp': warmUp.toMap(),
  };

  /// Builds a LocationConfig from a map; missing keys keep their defaults.
  factory LocationConfig.fromMap(Map<dynamic, dynamic> m) {
    const d = LocationConfig();
    return LocationConfig(
      intervalMs: (m['intervalMs'] as num?)?.toInt() ?? d.intervalMs,
      fastestIntervalMs: (m['fastestIntervalMs'] as num?)?.toInt() ?? d.fastestIntervalMs,
      distanceFilter: (m['distanceFilter'] as num?)?.toDouble() ?? d.distanceFilter,
      enableFullTracking: m['enableFullTracking'] as bool? ?? d.enableFullTracking,
      accuracyThresholdMeters:
          (m['accuracyThresholdMeters'] as num?)?.toDouble() ?? d.accuracyThresholdMeters,
      providerMode: ProviderMode.values.firstWhere(
        (e) => e.name == m['providerMode'],
        orElse: () => ProviderMode.auto,
      ),
      useWakeLock: m['useWakeLock'] as bool? ?? d.useWakeLock,
      restartOnTaskRemoved: m['restartOnTaskRemoved'] as bool? ?? d.restartOnTaskRemoved,
      startOnBoot: m['startOnBoot'] as bool? ?? d.startOnBoot,
      notification: m['notification'] is Map
          ? NotificationConfig.fromMap(m['notification'] as Map)
          : d.notification,
      filter: m['filter'] is Map ? FilterConfig.fromMap(m['filter'] as Map) : d.filter,
      mock: m['mock'] is Map ? MockConfig.fromMap(m['mock'] as Map) : d.mock,
      enableImu: m['enableImu'] as bool? ?? d.enableImu,
      enableGnssStatus: m['enableGnssStatus'] as bool? ?? d.enableGnssStatus,
      readWifiState: m['readWifiState'] as bool? ?? d.readWifiState,
      readBattery: m['readBattery'] as bool? ?? d.readBattery,
      indoor: m['indoor'] is Map ? IndoorConfig.fromMap(m['indoor'] as Map) : d.indoor,
      motion: m['motion'] is Map ? MotionConfig.fromMap(m['motion'] as Map) : d.motion,
      heartbeat: m['heartbeat'] is Map
          ? HeartbeatConfig.fromMap(m['heartbeat'] as Map)
          : d.heartbeat,
      barometer: m['barometer'] is Map
          ? BarometerConfig.fromMap(m['barometer'] as Map)
          : d.barometer,
      power: m['power'] is Map ? PowerConfig.fromMap(m['power'] as Map) : d.power,
      restart: m['restart'] is Map ? RestartConfig.fromMap(m['restart'] as Map) : d.restart,
      drive: m['drive'] is Map ? DriveConfig.fromMap(m['drive'] as Map) : d.drive,
      backgroundEntrypoint: BackgroundEntrypoint.fromMap(m['backgroundEntrypoint']),
      send: m['send'] is Map ? SendConfig.fromMap(m['send'] as Map) : null,
      ios: m['ios'] is Map ? IosConfig.fromMap(m['ios'] as Map) : d.ios,
      preset: TrackingPreset.parse(m['preset']),
      priority: LocationPriority.parse(m['priority']),
      enableGnssMeasurements: m['enableGnssMeasurements'] as bool? ?? d.enableGnssMeasurements,
      warmUp: m['warmUp'] is Map ? GnssWarmUpConfig.fromMap(m['warmUp'] as Map) : d.warmUp,
    );
  }

  /// A copy with the given fields replaced (`send` / `backgroundEntrypoint` cannot be cleared
  /// with this; build a new config for that).
  LocationConfig copyWith({
    int? intervalMs,
    int? fastestIntervalMs,
    double? distanceFilter,
    bool? enableFullTracking,
    double? accuracyThresholdMeters,
    ProviderMode? providerMode,
    bool? useWakeLock,
    bool? restartOnTaskRemoved,
    bool? startOnBoot,
    NotificationConfig? notification,
    FilterConfig? filter,
    MockConfig? mock,
    bool? enableImu,
    bool? enableGnssStatus,
    bool? readWifiState,
    bool? readBattery,
    IndoorConfig? indoor,
    MotionConfig? motion,
    HeartbeatConfig? heartbeat,
    BarometerConfig? barometer,
    PowerConfig? power,
    RestartConfig? restart,
    DriveConfig? drive,
    BackgroundEntrypoint? backgroundEntrypoint,
    SendConfig? send,
    IosConfig? ios,
    TrackingPreset? preset,
    LocationPriority? priority,
    bool? enableGnssMeasurements,
    GnssWarmUpConfig? warmUp,
  }) => LocationConfig(
    intervalMs: intervalMs ?? this.intervalMs,
    fastestIntervalMs: fastestIntervalMs ?? this.fastestIntervalMs,
    distanceFilter: distanceFilter ?? this.distanceFilter,
    enableFullTracking: enableFullTracking ?? this.enableFullTracking,
    accuracyThresholdMeters: accuracyThresholdMeters ?? this.accuracyThresholdMeters,
    providerMode: providerMode ?? this.providerMode,
    useWakeLock: useWakeLock ?? this.useWakeLock,
    restartOnTaskRemoved: restartOnTaskRemoved ?? this.restartOnTaskRemoved,
    startOnBoot: startOnBoot ?? this.startOnBoot,
    notification: notification ?? this.notification,
    filter: filter ?? this.filter,
    mock: mock ?? this.mock,
    enableImu: enableImu ?? this.enableImu,
    enableGnssStatus: enableGnssStatus ?? this.enableGnssStatus,
    readWifiState: readWifiState ?? this.readWifiState,
    readBattery: readBattery ?? this.readBattery,
    indoor: indoor ?? this.indoor,
    motion: motion ?? this.motion,
    heartbeat: heartbeat ?? this.heartbeat,
    barometer: barometer ?? this.barometer,
    power: power ?? this.power,
    restart: restart ?? this.restart,
    drive: drive ?? this.drive,
    backgroundEntrypoint: backgroundEntrypoint ?? this.backgroundEntrypoint,
    send: send ?? this.send,
    ios: ios ?? this.ios,
    preset: preset ?? this.preset,
    priority: priority ?? this.priority,
    enableGnssMeasurements: enableGnssMeasurements ?? this.enableGnssMeasurements,
    warmUp: warmUp ?? this.warmUp,
  );

  /// This config with [preset] applied (see [LocationConfig.forPreset]); the named arguments
  /// override individual preset values. Switching presets at runtime:
  /// `FlutterGetBackgroundLoc.setPreset`.
  LocationConfig withPreset(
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
  }) {
    var c = copyWith(preset: preset);
    if (preset != TrackingPreset.custom) c = c._applyPresetValues(preset);
    return c.copyWith(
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
  }

  LocationConfig _applyPresetValues(TrackingPreset p) {
    Map<String, dynamic> patch(Map<String, dynamic> base, Map<String, dynamic> over) => {
      ...base,
      ...over,
    };
    switch (p) {
      case TrackingPreset.powerSaver:
        return copyWith(
          priority: LocationPriority.balanced,
          intervalMs: 30000,
          fastestIntervalMs: 15000,
          distanceFilter: 25,
          enableFullTracking: false,
          enableGnssMeasurements: false,
          accuracyThresholdMeters: 50,
          indoor: IndoorConfig.fromMap(patch(indoor.toMap(), {'coarseMaxAccuracyMeters': 100.0})),
          motion: MotionConfig.fromMap(
            patch(motion.toMap(), {
              'balancedWhileStill': true,
              'balancedWhenAnchored': true,
              'fullTrackingWhileStill': false,
              'stillIntervalMs': 60000,
              'stillMinDistanceMeters': 50.0,
            }),
          ),
          power: PowerConfig.fromMap(
            patch(power.toMap(), {'locationBatching': true, 'maxUpdateDelayCapMs': 120000}),
          ),
        );
      case TrackingPreset.balanced:
        return copyWith(
          priority: LocationPriority.high,
          intervalMs: 1000,
          fastestIntervalMs: 500,
          distanceFilter: 0,
          enableFullTracking: true,
          enableGnssMeasurements: true,
          accuracyThresholdMeters: 15,
          indoor: IndoorConfig.fromMap(patch(indoor.toMap(), {'coarseMaxAccuracyMeters': 30.0})),
          motion: MotionConfig.fromMap(
            patch(motion.toMap(), {
              'balancedWhileStill': true,
              'balancedWhenAnchored': true,
              'fullTrackingWhileStill': false,
              'stillIntervalMs': 30000,
              'stillMinDistanceMeters': 20.0,
            }),
          ),
          power: PowerConfig.fromMap(
            patch(power.toMap(), {'locationBatching': true, 'maxUpdateDelayCapMs': 120000}),
          ),
        );
      case TrackingPreset.highAccuracy:
        return copyWith(
          priority: LocationPriority.high,
          intervalMs: 1000,
          fastestIntervalMs: 500,
          distanceFilter: 0,
          enableFullTracking: true,
          enableGnssMeasurements: true,
          enableGnssStatus: true,
          enableImu: true,
          accuracyThresholdMeters: 15,
          indoor: IndoorConfig.fromMap(patch(indoor.toMap(), {'coarseMaxAccuracyMeters': 30.0})),
          motion: MotionConfig.fromMap(
            patch(motion.toMap(), {
              'balancedWhileStill': false,
              'balancedWhenAnchored': false,
              'fullTrackingWhileStill': true,
            }),
          ),
          power: PowerConfig.fromMap(patch(power.toMap(), {'locationBatching': false})),
        );
      case TrackingPreset.custom:
        return this;
    }
  }
}

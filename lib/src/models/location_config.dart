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

  /// Serializes this FilterConfig to a JSON-friendly map (the format sent to the native side and stored).
  Map<String, dynamic> toMap() => {
    'enabled': enabled,
    'warmUpAccuracyMeters': warmUpAccuracyMeters,
    'warmUpMinDurationMs': warmUpMinDurationMs,
    'warmUpStableCount': warmUpStableCount,
    'warmUpMaxDurationMs': warmUpMaxDurationMs,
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
    this.activityWatchdogMs = 600000,
    this.gnssSpeedEnabled = true,
    this.gnssStillSpeedMps = 0.5,
    this.gnssMovingSpeedMps = 1.0,
    this.gnssSpeedMaxAccuracyMps = 1.0,
    this.gnssSpeedMinFixes = 3,
    this.imuMotionMinFixes = 2,
    this.imuStrongMotionRms = 2.0,
    this.handJitterEnabled = true,
    this.imuJitterStillRms = 1.0,
    this.imuJitterMotionRms = 1.5,
    this.imuJitterMinFixes = 5,
    this.balancedWhenAnchored = true,
    this.fullTrackingWhileStill = false,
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

  /// Worst speed accuracy (m/s) at which the Doppler speed is trusted.
  final double gnssSpeedMaxAccuracyMps;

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
    'gnssSpeedMinFixes': gnssSpeedMinFixes,
    'imuMotionMinFixes': imuMotionMinFixes,
    'imuStrongMotionRms': imuStrongMotionRms,
    'handJitterEnabled': handJitterEnabled,
    'imuJitterStillRms': imuJitterStillRms,
    'imuJitterMotionRms': imuJitterMotionRms,
    'imuJitterMinFixes': imuJitterMinFixes,
    'balancedWhenAnchored': balancedWhenAnchored,
    'fullTrackingWhileStill': fullTrackingWhileStill,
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
      gnssSpeedMinFixes: _ii(m, 'gnssSpeedMinFixes', d.gnssSpeedMinFixes),
      imuMotionMinFixes: _ii(m, 'imuMotionMinFixes', d.imuMotionMinFixes),
      imuStrongMotionRms: _dd(m, 'imuStrongMotionRms', d.imuStrongMotionRms),
      handJitterEnabled: _bb(m, 'handJitterEnabled', d.handJitterEnabled),
      imuJitterStillRms: _dd(m, 'imuJitterStillRms', d.imuJitterStillRms),
      imuJitterMotionRms: _dd(m, 'imuJitterMotionRms', d.imuJitterMotionRms),
      imuJitterMinFixes: _ii(m, 'imuJitterMinFixes', d.imuJitterMinFixes),
      balancedWhenAnchored: _bb(m, 'balancedWhenAnchored', d.balancedWhenAnchored),
      fullTrackingWhileStill: _bb(m, 'fullTrackingWhileStill', d.fullTrackingWhileStill),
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

  /// `motionState`, `activity`, `stationary`, `driveMode`.
  final bool motion;

  /// `pressureHpa`, `baroAltitude`, `relativeAltitude`, `floorChange`, `floor`,
  /// `verticalMotion`, `verticalSpeed`.
  final bool barometer;

  /// `batteryLevel`, `isCharging`, `wifiOn`.
  final bool device;

  /// `quality`, `ageMs`, `filtered`, `rawLatitude`, `rawLongitude`, `rawAccuracy`, `reducedAccuracy`.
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
    'motion': ['motionState', 'activity', 'stationary', 'driveMode'],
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
    this.nhcMinSpeedMps = 3.0,
    this.nhcStdMps = 0.3,
    this.courseTrustMinSpeedMps = 5.0,
    this.courseTrustMaxAccuracyDeg = 15.0,
    this.courseTrustFactor = 0.8,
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
  /// cannot slide sideways).
  final double lateralNoiseFactor;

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

  /// Weight of a trusted GNSS course in the vehicle model.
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

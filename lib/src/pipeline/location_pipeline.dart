import 'dart:async';

import '../baro/barometer_tracker.dart';
import '../filter/adaptive_ekf.dart';
import '../geo.dart';
import '../filter/location_filter_engine.dart';
import '../indoor/indoor_scorer.dart';
import '../mock/mock_heuristics.dart';
import '../models/location_config.dart';
import '../models/location_fix.dart';
import '../motion/drive_mode_detector.dart';
import '../motion/motion_tracker.dart';
import '../snap/road_snapper.dart';
import '../models/status_models.dart';
import '../sender/location_uploader.dart';
import '../sender/payload_builder.dart';

/// raw fix -> mock heuristics -> filter engine (gating + EKF) -> uploader.
///
/// Exactly one instance lives in the background isolate; it is the single
/// owner of filtering and HTTP uploading.
class LocationPipeline {
  /// Creates a LocationPipeline.
  LocationPipeline({
    LocationConfig config = const LocationConfig(),
    this.storageDir,
    this.poster,
    this.onSendResult,
    this.networkType,
    this.flushGuard,
    this.onWarning,
    RoadSnapper? roadSnapper,
    this.onSnapped,
  }) : _config = config,
       _snapper = roadSnapper,
       drive = DriveModeDetector(config.drive),
       mock = MockHeuristics(config.mock),
       indoor = IndoorScorer(config.indoor),
       baro = BarometerTracker(config.barometer),
       engine = LocationFilterEngine(
         config: config.filter,
         maxAccuracyMeters: config.accuracyThresholdMeters,
         indoor: config.indoor,
         motionConfig: config.motion,
       ) {
    _buildUploader();
  }

  /// Directory of the persistent queue file; null keeps the queue in memory only.
  final String? storageDir;

  /// Overrides the HTTP poster (tests).
  final HttpPoster? poster;

  /// Called with every send result.
  final void Function(SendResult result)? onSendResult;

  /// Provides the current network type (`wifi`, `cellular`, ...).
  final NetworkTypeProvider? networkType;

  /// Non-fatal storage problems (e.g. corrupt queue lines discarded).
  final void Function(String message)? onWarning;

  /// Lets the host guard flushes (for example while the app is not allowed to send).
  final FlushGuard? flushGuard;

  /// Mock-location heuristics used by the pipeline.
  final MockHeuristics mock;

  /// Indoor scorer used by the pipeline.
  final IndoorScorer indoor;

  /// Barometer tracker used by the pipeline.
  final BarometerTracker baro;

  /// The filter engine used by the pipeline.
  final LocationFilterEngine engine;

  /// Drive-mode detector (pure logic; inactive when `drive.enabled` is false).
  final DriveModeDetector drive;

  /// Called with the fixes that got a road-snapped position (after the
  /// [RoadSnapper] answered).
  final void Function(List<LocationFix> fixes)? onSnapped;
  final RoadSnapper? _snapper;

  LocationConfig _config;
  LocationUploader? _uploader;

  /// The latest raw fix.
  LocationFix? lastRaw;

  /// The latest filtered fix.
  LocationFix? lastFiltered;

  /// Last fix published (fresh or held).
  LocationFix? lastEmitted;
  int _lastHeldUploadMs = 0;
  double? _lastQueuedLat;
  double? _lastQueuedLng;
  int _lastQueuedMs = 0;

  /// Fixes skipped by the still gate.
  int stillSkipped = 0;
  int _rejectedSinceHeartbeat = 0;
  MotionState? _lastPublishedMotion;
  bool _driveChanged = false;

  /// Fixes skipped by the drive elasticity gate.
  int elasticSkipped = 0;

  // ---- road snapping (drive mode + a RoadSnapper only)
  final List<LocationFix> _snapPending = [];
  List<LocationFix> _snapContext = [];
  int _snapLastCallMs = 0;
  bool _snapBusy = false;

  /// Road-snap requests made.
  int snapCalls = 0;

  /// Road-snap requests that failed.
  int snapFailures = 0;

  /// The motion tracker of the engine.
  MotionTracker get motion => engine.motion;

  /// The current configuration.
  LocationConfig get config => _config;

  /// The uploader, null when sending is disabled.
  LocationUploader? get uploader => _uploader;

  /// File name of the persistent queue inside the storage directory.
  static const queueFileName = 'flutter_get_background_loc_queue.jsonl';

  void _buildUploader() {
    _uploader?.dispose();
    final send = _config.send;
    if (send == null || send.url.isEmpty) {
      _uploader = null;
      return;
    }
    _uploader = LocationUploader(
      send,
      queueFilePath: storageDir == null ? null : '$storageDir/$queueFileName',
      poster: poster,
      onResult: onSendResult,
      networkType: networkType,
      flushGuard: flushGuard,
      onWarning: onWarning,
    );
  }

  /// Applies a new configuration.
  void configure(LocationConfig config) {
    _config = config;
    mock
      ..config = config.mock
      ..reset();
    drive.config = config.drive;
    indoor.config = config.indoor;
    baro.configure(config.barometer);
    engine.configure(
      config.filter,
      maxAccuracyMeters: config.accuracyThresholdMeters,
      indoor: config.indoor,
      motionConfig: config.motion,
    );
    _buildUploader();
  }

  /// Builds the upload payload for a fix with the configured payload fields.
  Map<String, dynamic> buildPayload(
    LocationFix fix, {
    Map<String, dynamic> extraFields = const {},
  }) => LocationPayloadBuilder.build(
    fix,
    fields: _config.send?.payload ?? const PayloadConfig(),
    extraFields: {...?_config.send?.extraFields, ...extraFields},
  );

  /// raw -> motion -> indoor score -> barometer -> mock heuristics -> engine.
  FilterResult process(LocationFix raw) {
    // Sample the stationary lock before this fix updates the motion tracker, the same
    // order the engine uses on its own, so a wake still arms the lock-release gate.
    engine.primeFix(raw);
    motion.onFix(raw);
    var fix = indoor.assess(raw, imuStill: motion.imuStill);
    fix = baro.enrich(fix);
    final dc = _config.drive;
    final inDrive = dc.enabled && drive.active;
    final enriched = mock.evaluate(fix).copyWith(driveMode: inDrive, preset: _config.preset.name);
    lastRaw = enriched;
    engine.vehicleModel = inDrive && dc.vehicleModel
        ? VehicleModel(
            lateralFactor: dc.lateralNoiseFactor,
            lateralFactorWithCourse: dc.lateralNoiseFactorWithCourse,
            nhcMinSpeed: dc.nhcMinSpeedMps,
            nhcStd: dc.nhcStdMps,
            courseTrustMinSpeed: dc.courseTrustMinSpeedMps,
            courseTrustMaxAccuracyDeg: dc.courseTrustMaxAccuracyDeg,
            courseTrustFactor: dc.courseTrustFactor,
          )
        : null;
    final result = engine.process(enriched);
    if (dc.enabled && !result.rejected) {
      final ts = enriched.timestamp.millisecondsSinceEpoch;
      final changed = drive.update(
        tsMs: ts,
        speedMps: result.output?.speed ?? enriched.speed,
        motionState: motion.state(ts),
        mockFlagged: enriched.isMock || enriched.mockSuspected,
      );
      if (changed) {
        _driveChanged = true;
        if (!drive.active) {
          _flushSnapPending();
          _snapContext = [];
        }
      }
    }
    final out = result.output;
    if (out != null) lastFiltered = out;
    final emitted = result.emitted;
    if (emitted != null) lastEmitted = emitted;
    if (result.rejected) _rejectedSinceHeartbeat++;
    _upload(result, enriched);
    return result;
  }

  /// Upload policy: good/degraded always, coarse when `indoor.uploadCoarse`,
  /// held only when `indoor.uploadHeld` (rate limited). In drive mode the fix may
  /// additionally be thinned (`filter.driveElasticity`) and road-snapped (when a
  /// [RoadSnapper] is plugged in) before it is queued.
  void _upload(FilterResult result, LocationFix enriched) {
    final send = _config.send;
    final canUpload = _uploader != null && send != null && send.mode == SendMode.dart;
    final snapping = _snapper != null && _config.drive.enabled;
    if (!canUpload && !snapping) return;
    if (send != null && !send.sendFiltered) {
      if (canUpload && _stillSkip(enriched, send)) return;
      _route(enriched);
      return;
    }
    final out = result.output;
    if (out != null) {
      if (out.quality == FixQuality.coarse && !_config.indoor.uploadCoarse) return;
      if (canUpload && _stillSkip(out, send)) return;
      _route(out);
      return;
    }
    final held = result.held;
    if (held != null && _config.indoor.uploadHeld) {
      final now = held.timestamp.millisecondsSinceEpoch;
      if (now - _lastHeldUploadMs >= _config.indoor.heldUploadIntervalMs) {
        if (canUpload && _stillSkip(held, send)) return;
        _lastHeldUploadMs = now;
        _route(held);
      }
    }
  }

  /// Elasticity, then snap window or direct upload.
  void _route(LocationFix f) {
    if (_elasticSkip(f)) return;
    _queued(f);
    if (_snapper != null && _config.drive.enabled && f.driveMode) {
      _snapPending.add(f);
      pumpSnap(f.timestamp.millisecondsSinceEpoch);
      return;
    }
    _flushSnapPending();
    _enqueueUpload(f);
  }

  void _enqueueUpload(LocationFix f) {
    final up = _uploader;
    final send = _config.send;
    if (up == null || send == null || send.mode != SendMode.dart) return;
    up.enqueue(buildPayload(f));
  }

  /// Distance (m) the vehicle must travel before the next fix is uploaded in
  /// drive mode: speed x `drive.elasticSeconds`, clamped.
  static double elasticDistanceMeters(double speedMps, DriveConfig c) =>
      (speedMps * c.elasticSeconds).clamp(c.elasticMinMeters, c.elasticMaxMeters).toDouble();

  bool _elasticSkip(LocationFix f) {
    if (!f.driveMode || !_config.filter.driveElasticity || _lastQueuedLat == null) return false;
    final dc = _config.drive;
    final ts = f.timestamp.millisecondsSinceEpoch;
    if (ts - _lastQueuedMs >= dc.elasticMaxIntervalMs) return false;
    final moved = haversineMeters(_lastQueuedLat!, _lastQueuedLng!, f.latitude, f.longitude);
    if (moved >= elasticDistanceMeters(f.speed ?? 0, dc)) return false;
    elasticSkipped++;
    return true;
  }

  // ------------------------------------------------------------ road snapping

  /// Delivers waiting fixes unsnapped (left drive mode / snapper gone).
  void _flushSnapPending() {
    if (_snapPending.isEmpty) return;
    final fixes = [..._snapPending];
    _snapPending.clear();
    fixes.forEach(_enqueueUpload);
  }

  /// Starts a snap call when due. Also called from the heartbeat so waiting
  /// fixes are never stuck.
  void pumpSnap(int nowMs) {
    final snapper = _snapper;
    if (snapper == null || _snapBusy || _snapPending.isEmpty) return;
    final dc = _config.drive;
    final window = dc.snapWindow.clamp(5, 10);
    final oldest = _snapPending.first.timestamp.millisecondsSinceEpoch;
    if (nowMs - oldest > dc.snapTimeoutMs + dc.snapIntervalMs * 2) {
      // Waited far too long (e.g. fixes very sparse): do not hold data back.
      _flushSnapPending();
      return;
    }
    if (nowMs - _snapLastCallMs < dc.snapIntervalMs) return;
    if (_snapContext.length + _snapPending.length < 5) return;

    final batch = _snapPending.length > window
        ? _snapPending.sublist(_snapPending.length - window)
        : [..._snapPending];
    final overflow = _snapPending.length - batch.length; // oldest, never snapped
    final skipped = _snapPending.sublist(0, overflow);
    _snapPending.clear();
    final ctxCount = window - batch.length;
    final ctx = ctxCount <= 0
        ? <LocationFix>[]
        : _snapContext.sublist(_snapContext.length > ctxCount ? _snapContext.length - ctxCount : 0);
    final inputs = [
      for (final f in [...ctx, ...batch])
        SnapInput(
          latitude: f.latitude,
          longitude: f.longitude,
          timestampMs: f.timestamp.millisecondsSinceEpoch,
          accuracy: f.accuracy,
          bearing: f.bearing,
        ),
    ];
    _snapBusy = true;
    _snapLastCallMs = nowMs;
    snapCalls++;
    unawaited(_runSnap(snapper, inputs, ctx.length, batch, skipped, dc.snapTimeoutMs));
  }

  Future<void> _runSnap(
    RoadSnapper snapper,
    List<SnapInput> inputs,
    int ctxLen,
    List<LocationFix> batch,
    List<LocationFix> skipped,
    int timeoutMs,
  ) async {
    List<SnapPoint?>? results;
    try {
      results = await snapper.snap(inputs).timeout(Duration(milliseconds: timeoutMs));
      if (results.length != inputs.length) {
        snapFailures++;
        results = null; // contract violated: deliver unsnapped
      }
    } catch (_) {
      snapFailures++;
    }
    final delivered = <LocationFix>[];
    final snappedFixes = <LocationFix>[];
    for (final f in skipped) {
      delivered.add(f);
    }
    for (var i = 0; i < batch.length; i++) {
      final r = results?[ctxLen + i];
      final f = r == null
          ? batch[i]
          : batch[i].copyWith(
              snappedLatitude: r.latitude,
              snappedLongitude: r.longitude,
              snapConfidence: r.confidence,
            );
      if (r != null) snappedFixes.add(f);
      delivered.add(f);
    }
    delivered.forEach(_enqueueUpload);
    _snapContext = [..._snapContext, ...batch];
    if (_snapContext.length > 10) _snapContext = _snapContext.sublist(_snapContext.length - 10);
    _snapBusy = false;
    if (snappedFixes.isNotEmpty) onSnapped?.call(snappedFixes);
  }

  /// While STILL: skip unless the position moved or the still-heartbeat is due.
  bool _stillSkip(LocationFix f, SendConfig send) {
    if (!send.stillOnlyIfMoved) return false;
    final ts = f.timestamp.millisecondsSinceEpoch;
    if (motion.state(ts) != MotionState.still) return false;
    if (_lastQueuedLat == null) return false;
    final moved = haversineMeters(_lastQueuedLat!, _lastQueuedLng!, f.latitude, f.longitude);
    if (moved > send.stillMoveMeters || ts - _lastQueuedMs >= send.stillHeartbeatMs) return false;
    stillSkipped++;
    return true;
  }

  void _queued(LocationFix f) {
    _lastQueuedLat = f.latitude;
    _lastQueuedLng = f.longitude;
    _lastQueuedMs = f.timestamp.millisecondsSinceEpoch;
  }

  /// Upload everything queued now (motion change, manual flush, BG refresh).
  Future<SendResult?> flushUploads() async => _uploader?.flush();

  /// OS activity event from native (`still`, `walking`, ...).
  void onActivity(String activity, {bool entering = true, int? timestampMs, int? confidence}) {
    final ts = timestampMs ?? DateTime.now().millisecondsSinceEpoch;
    motion.onActivity(activity, entering: entering, ts: ts, confidence: confidence);
    drive.onActivity(activity, entering: entering, ts: ts);
  }

  /// Native activity-recognition health (permission, registration, failures).
  void onActivityStatus({bool? permitted, bool? registered, bool? failed, int? timestampMs}) {
    motion.onActivityStatus(
      permitted: permitted,
      registered: registered,
      failed: failed,
      ts: timestampMs,
    );
  }

  /// Returns the new drive-mode value when it changed since the last call.
  bool? takeDriveChange() {
    if (!_driveChanged) return null;
    _driveChanged = false;
    return drive.active;
  }

  /// Location priority wanted at [ts] (pure; used by the background runtime
  /// and by replays / tests). Low power (balanced, [MotionConfig.stillIntervalMs])
  /// while the motion state is still, or ([MotionConfig.balancedWhenAnchored])
  /// while the stationary anchor is held, without recent motion, and the anchor
  /// or the stillness is at least [MotionConfig.anchoredLowPowerDelayMs] old. A boost
  /// ([MotionConfig.highAccuracyOnAnchorExit] /
  /// [MotionConfig.highAccuracyOnMovingDoppler]) forces high accuracy for
  /// [MotionConfig.highAccuracyBoostMs].
  LowPowerDecision lowPowerDecision(int ts) {
    final m = _config.motion;
    final still = motion.state(ts) == MotionState.still;
    final since = engine.anchoredSinceMs;
    final anchored =
        m.balancedWhenAnchored &&
        engine.isAnchored &&
        !drive.active &&
        !motion.hasRecentMotion(ts) &&
        // Delay from the anchor or from the start of the stillness, whichever is older:
        // a GNSS-gap reset re-forms the anchor mid-stop and must not restart the delay.
        (since == null ||
            ts - since >= m.anchoredLowPowerDelayMs ||
            motion.stillForMs(ts) >= m.anchoredLowPowerDelayMs);
    bool recent(int? t) => t != null && t <= ts && ts - t < m.highAccuracyBoostMs;
    String? boost;
    if (m.highAccuracyOnMovingDoppler && recent(motion.lastMovingDopplerTs)) {
      boost = 'movingDoppler';
    } else if (m.highAccuracyOnAnchorExit &&
        !still &&
        engine.isAnchored &&
        recent(engine.lastOutsideAnchorMs)) {
      boost = 'anchorExit';
    }
    final base = m.balancedWhileStill && (still || anchored);
    final wanted = base && boost == null;
    return LowPowerDecision(
      lowPower: wanted,
      probeBackoff: wanted && still && motion.probeBackoffAgreed(ts),
      probeIntervalMs: wanted ? motion.afterVehicleProbeIntervalMs(ts) : null,
      reason: wanted
          ? (still ? 'still' : 'anchored')
          : (base
                ? 'boost:$boost'
                : (engine.isAnchored && m.balancedWhenAnchored ? 'anchorYoungOrMotion' : 'moving')),
    );
  }

  /// Returns the new motion state when it changed since the last call.
  MotionState? takeMotionChange([int? ts]) {
    final s = motion.state(ts);
    if (s == _lastPublishedMotion) return null;
    _lastPublishedMotion = s;
    return s;
  }

  /// Heartbeat map (also what is uploaded when `heartbeat.upload`).
  Map<String, dynamic> buildHeartbeat({int? nowMs}) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final last = lastEmitted ?? lastRaw;
    final lastTs = last?.timestamp.millisecondsSinceEpoch;
    final hb = <String, dynamic>{
      'type': 'heartbeat',
      'timestamp': now,
      'lastFixAt': lastTs,
      'ageMs': lastTs == null ? null : now - lastTs,
      'quality': lastEmitted?.quality?.name,
      'indoorLikely': last?.indoorLikely ?? false,
      'indoorScore': last?.indoorScore ?? 0,
      'indoorState': last?.indoorState?.name,
      'motionState': motion.state(now).name,
      'activity': motion.activity,
      'activityConfidence': motion.activityConfidence,
      'anchored': engine.isAnchored,
      'leavingAnchor': engine.leavingAnchor,
      'odometer': engine.odometer,
      'driveMode': drive.active,
      'preset': _config.preset.name,
      'latitude': lastEmitted?.latitude,
      'longitude': lastEmitted?.longitude,
      'accuracy': lastEmitted?.accuracy,
      'floorChange': last?.floorChange,
      'floor': last?.floor,
      'rejectedSinceLast': _rejectedSinceHeartbeat,
      'queueSize': _uploader?.queueSize ?? 0,
    };
    _rejectedSinceHeartbeat = 0;
    return hb;
  }

  /// Queue the heartbeat for upload (`event: "heartbeat"`).
  void uploadHeartbeat(Map<String, dynamic> hb) {
    final up = _uploader;
    final send = _config.send;
    if (up == null || send == null || send.mode != SendMode.dart) return;
    final body = {...hb, 'event': 'heartbeat', ...send.extraFields}..remove('type');
    body.removeWhere((_, v) => v == null);
    up.enqueue(body);
  }

  /// Manual send: queued persistently and flushed immediately.
  Future<SendResult> sendNow({
    LocationFix? fix,
    Map<String, dynamic> extraFields = const {},
    String? requestId,
  }) async {
    final target = fix ?? lastEmitted ?? lastFiltered ?? lastRaw;
    final up = _uploader;
    if (up == null) {
      return SendResult(success: false, error: 'Send URL is not configured', requestId: requestId);
    }
    if (target == null) {
      return SendResult(
        success: false,
        error: 'No location fix yet',
        requestId: requestId,
        queueSize: up.queueSize,
      );
    }
    final r = await up.enqueue(
      buildPayload(target, extraFields: extraFields),
      force: true,
      requestId: requestId,
    );
    return r ??
        SendResult(
          success: false,
          error: 'A send is already in progress',
          queueSize: up.queueSize,
          requestId: requestId,
        );
  }

  /// Releases timers and the queue; the pipeline cannot be used afterwards.
  void dispose() {
    _flushSnapPending();
    _uploader?.dispose();
  }
}

/// Result of [LocationPipeline.lowPowerDecision].
class LowPowerDecision {
  /// Creates a LowPowerDecision.
  const LowPowerDecision({
    required this.lowPower,
    required this.probeBackoff,
    required this.reason,
    this.probeIntervalMs,
  });

  /// Balanced / sparse priority wanted (false = high accuracy, 1 Hz).
  final bool lowPower;

  /// Still-probe back-off active ([MotionConfig.stillProbeBackoffEnabled]).
  final bool probeBackoff;

  /// Still-probe interval (ms) capped by
  /// [MotionConfig.stillProbeAfterVehicleWindowMs], or null for the configured
  /// [MotionConfig.stillProbeIntervalMs].
  final int? probeIntervalMs;

  /// Low power inside [MotionConfig.stillProbeAfterVehicleWindowMs] with probes
  /// on (Android applies [MotionConfig.stillProbeAfterVehicleMode]).
  bool get afterVehicle => lowPower && probeIntervalMs != null;

  /// Short reason: `still`, `anchored`, `boost:movingDoppler`, `boost:anchorExit`,
  /// `anchorYoungOrMotion` or `moving`.
  final String reason;
}

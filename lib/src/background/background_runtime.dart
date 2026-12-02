import 'dart:async';
import 'dart:io' show Platform;

import '../models/location_config.dart';
import '../models/location_fix.dart';
import '../motion/motion_tracker.dart';
import '../pipeline/location_pipeline.dart';
import '../platform/flutter_get_background_loc_platform.dart';
import '../sender/location_uploader.dart';
import '../snap/road_snapper.dart';

/// Runs inside the headless background engine started by the native service
/// (Android) / tracker (iOS). Receives RAW fixes from native, runs the
/// [LocationPipeline] and publishes processed fixes + send results back to the
/// UI isolate through native.
class BackgroundRuntime {
  /// Creates a BackgroundRuntime.
  BackgroundRuntime({
    FlutterGetBackgroundLocPlatform? platform,
    this.poster,
    this.heartbeatOverride,
    this.roadSnapper,
    bool? isIos,
  }) : _isIos = isIos ?? Platform.isIOS,
       platform = platform ?? FlutterGetBackgroundLocPlatform.instance;

  /// The platform interface used to talk to native.
  final FlutterGetBackgroundLocPlatform platform;

  /// Overrides the HTTP poster (tests).
  final HttpPoster? poster;

  /// Optional map-matching service (drive mode only). See [RoadSnapper].
  final RoadSnapper? roadSnapper;
  final bool _isIos;

  /// Test hook: overrides the configured heartbeat interval.
  final Duration? heartbeatOverride;
  Timer? _heartbeatTimer;

  /// The pipeline of the running runtime, null before [start].
  LocationPipeline? pipeline;
  StreamSubscription<Map<dynamic, dynamic>>? _sub;
  final List<Map<dynamic, dynamic>> _pending = [];

  /// Attaches to native, builds the pipeline and starts processing raw fixes.
  Future<void> start() async {
    _sub = platform.events.listen(_onEvent);
    final ready = await platform.backgroundReady();
    final cfgMap = ready['config'];
    final config = cfgMap is Map ? LocationConfig.fromMap(cfgMap) : const LocationConfig();
    pipeline = LocationPipeline(
      config: config,
      storageDir: ready['storageDir'] as String?,
      poster: poster,
      onSendResult: (r) => platform.publish(r.toMap()),
      networkType: platform.networkType,
      flushGuard: _guard,
      onWarning: (m) =>
          platform.publish({'type': 'status', 'status': 'queueCorrupt', 'message': m}),
      roadSnapper: roadSnapper,
      onSnapped: (fixes) => platform.publish({
        'type': 'snapped',
        'fixes': [for (final f in fixes) f.toMap()],
      }),
    );
    _startHeartbeat();
    final pending = [..._pending];
    _pending.clear();
    pending.forEach(_onEvent);
  }

  /// iOS: keep the process alive while a flush is in flight.
  Future<void> _guard(Future<void> Function() body) async {
    int? id;
    try {
      id = await platform.beginBackgroundTask();
    } catch (_) {}
    try {
      await body();
    } finally {
      if (id != null) {
        try {
          await platform.endBackgroundTask(id);
        } catch (_) {}
      }
    }
  }

  Future<void> _onEvent(Map<dynamic, dynamic> event) async {
    final p = pipeline;
    if (p == null) {
      _pending.add(event);
      return;
    }
    switch (event['type']) {
      case 'location':
        final fix = event['fix'];
        if (fix is! Map) return;
        final result = p.process(LocationFix.fromMap(fix));
        await platform.publish({'type': 'processed', ...result.toMap()});
        await _publishMotionChange(p);
        await _publishDriveChange(p);
      case 'motion':
        // OS activity recognition (Android Transition API + activity updates /
        // iOS CMMotionActivity).
        final activity = event['activity'];
        if (activity is String) {
          final prev = p.motion.activity;
          p.onActivity(
            activity,
            entering: event['transition'] != 'exit',
            timestampMs: (event['timestamp'] as num?)?.toInt(),
            confidence: (event['confidence'] as num?)?.toInt(),
          );
          // Periodic "still" updates must not spam the UI; publish on a change.
          await _publishMotionChange(p, force: activity != prev, activity: activity);
          await _publishDriveChange(p);
        }
      case 'activityStatus':
        p.onActivityStatus(
          permitted: event['permitted'] as bool?,
          registered: event['registered'] as bool?,
          failed: event['failed'] as bool?,
          timestampMs: (event['timestamp'] as num?)?.toInt(),
        );
      case 'config':
        final cfg = event['config'];
        if (cfg is Map) {
          p.configure(LocationConfig.fromMap(cfg));
          _startHeartbeat();
          await _applyLowPower(p, null); // the preset may have changed the still / anchored switch
        }
      case 'command':
        if (event['command'] == 'sendNow') {
          final fix = event['fix'];
          final extra = event['extraFields'];
          final r = await p.sendNow(
            fix: fix is Map ? LocationFix.fromMap(fix) : null,
            extraFields: extra is Map ? extra.map((k, v) => MapEntry(k.toString(), v)) : const {},
            requestId: event['requestId'] as String?,
          );
          // Results with a status code were already published by the uploader.
          if (r.statusCode == null) await platform.publish(r.toMap());
        } else if (event['command'] == 'flushQueue') {
          await p.flushUploads();
          await platform.publish({'type': 'queueFlushed', 'queueSize': p.uploader?.queueSize ?? 0});
        } else if (event['command'] == 'clearQueue') {
          p.uploader?.clear();
        } else if (event['command'] == 'calibrateFloor') {
          final floor = (event['floor'] as num?)?.toInt();
          if (floor != null) p.baro.calibrateFloor(floor);
        }
    }
  }

  /// Publishes a `motion` event to the UI (and switches the native location
  /// priority when `motion.balancedWhileStill`) when the state changed.
  /// [nowMs] (heartbeat) lets the stop timeout elapse without new fixes.
  Future<void> _publishMotionChange(
    LocationPipeline p, {
    bool force = false,
    String? activity,
    int? nowMs,
  }) async {
    final changed = p.takeMotionChange(nowMs);
    await _applyLowPower(p, nowMs);
    if (changed == null && !force) return;
    final state = p.motion.state(nowMs);
    final ref = nowMs ?? p.motion.latestTs ?? DateTime.now().millisecondsSinceEpoch;
    await platform.publish({
      'type': 'motion',
      'state': state.name,
      'activity': activity ?? p.motion.activity,
      'activityConfidence': p.motion.activityConfidence,
      'stillForMs': p.motion.stillForMs(ref),
      'driveMode': p.drive.active,
      'wakeSource': p.motion.currentWakeSource(nowMs),
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    });
    if (changed != null) {
      // Motion change: deliver OS-batched fixes and upload the queue right away.
      await _safe(platform.flushLocations);
      if (changed != MotionState.unknown) _safe(p.flushUploads);
    }
  }

  bool _lowPower = false;
  bool _probeBackoffActive = false;

  /// Switches the native location priority between high accuracy and the balanced / sparse
  /// "low power" mode (`motion.balancedWhileStill`): low power while the motion state is
  /// `still`, or (`motion.balancedWhenAnchored`) while the stationary anchor is held without
  /// recent motion evidence. High accuracy returns on the first motion evidence, when the
  /// anchor is released, or while a fix lies outside the anchor's exit radius (probe).
  Future<void> _applyLowPower(LocationPipeline p, int? nowMs) async {
    final m = p.config.motion;
    final ts = nowMs ?? p.motion.latestTs ?? DateTime.now().millisecondsSinceEpoch;
    final still = p.motion.state(nowMs) == MotionState.still;
    final anchored =
        m.balancedWhenAnchored &&
        p.engine.isAnchored &&
        !p.drive.active &&
        !p.motion.hasRecentMotion(ts);
    // A still probe is the high-accuracy window while still. leavingAnchor no longer
    // raises accuracy by itself; a corroborated wake (state leaves still) does.
    final wanted = m.balancedWhileStill && (still || anchored);
    final backoff = wanted && still && p.motion.probeBackoffAgreed(ts);
    if (wanted == _lowPower && backoff == _probeBackoffActive) return;
    _lowPower = wanted;
    _probeBackoffActive = backoff;
    await _safe(
      () => platform.setLocationPriority(
        wanted ? 'balanced' : 'high',
        m.stillIntervalMs,
        minDistanceMeters: wanted ? m.stillMinDistanceMeters : 0,
        iosAccuracy: wanted ? m.stillIosAccuracy : null,
        stillProbeBackoffActive: backoff,
        stillProbeIntervalMs: backoff ? null : m.stillProbeIntervalMs,
      ),
    );
  }

  /// Drive mode changed: tell the UI and (iOS) switch the CLActivityType.
  Future<void> _publishDriveChange(LocationPipeline p) async {
    final drive = p.takeDriveChange();
    if (drive == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await platform.publish({
      'type': 'motion',
      'state': p.motion.state(now).name,
      'activity': p.motion.activity,
      'activityConfidence': p.motion.activityConfidence,
      'stillForMs': p.motion.stillForMs(now),
      'driveMode': drive,
      'driveReason': p.drive.lastReason,
      'wakeSource': p.motion.currentWakeSource(now),
      'timestamp': now,
    });
    final ios = p.config.ios;
    if (_isIos && ios.driveActivityType != null) {
      await _safe(
        () => platform.setActivityType(drive ? ios.driveActivityType! : ios.activityType),
      );
    }
  }

  Future<void> _safe(Future<Object?> Function() f) async {
    try {
      await f();
    } catch (_) {}
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    final p = pipeline;
    if (p == null) return;
    final hb = p.config.heartbeat;
    final interval =
        heartbeatOverride ?? Duration(milliseconds: hb.intervalMs.clamp(1000, 1 << 31));
    if (!hb.enabled && heartbeatOverride == null) return;
    _heartbeatTimer = Timer.periodic(interval, (_) => heartbeatNow());
  }

  /// Publish one heartbeat now (also called by the periodic timer).
  Future<void> heartbeatNow() async {
    final p = pipeline;
    if (p == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await _publishMotionChange(p, nowMs: now);
    p.pumpSnap(now);
    final hb = p.buildHeartbeat(nowMs: now);
    if (p.config.heartbeat.upload) p.uploadHeartbeat(hb);
    await platform.publish(hb);
  }

  /// Stops processing and releases resources.
  Future<void> dispose() async {
    _heartbeatTimer?.cancel();
    await _sub?.cancel();
    pipeline?.dispose();
  }
}

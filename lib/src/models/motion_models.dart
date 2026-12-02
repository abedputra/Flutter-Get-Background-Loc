import '../filter/location_filter_engine.dart';
import '../motion/motion_tracker.dart';
import 'indoor_state.dart';
import 'location_fix.dart';

DateTime? _ms(Object? v) =>
    v is num && v > 0 ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;

/// Motion state change published by the background isolate.
class MotionUpdate {
  /// Creates a MotionUpdate.
  const MotionUpdate({
    required this.state,
    this.activity,
    this.activityConfidence,
    this.stillForMs = 0,
    this.driveMode = false,
    this.driveReason,
    this.timestamp,
    this.wakeSource,
  });

  /// Builds a MotionUpdate from a map; missing keys keep their defaults.
  factory MotionUpdate.fromMap(Map<dynamic, dynamic> m) => MotionUpdate(
    state: MotionState.parse(m['state']),
    activity: m['activity'] as String?,
    activityConfidence: (m['activityConfidence'] as num?)?.toInt(),
    stillForMs: (m['stillForMs'] as num?)?.toInt() ?? 0,
    driveMode: m['driveMode'] == true,
    driveReason: m['driveReason'] as String?,
    timestamp: _ms(m['timestamp']),
    wakeSource: m['wakeSource'] as String?,
  );

  /// `unknown` / `moving` / `still` (after the configured stop timeout).
  final MotionState state;

  /// Last OS activity: `still`, `walking`, `running`, `vehicle`, `bicycle`, ...
  final String? activity;

  /// Activity-recognition confidence (0-100), when the platform reports it.
  final int? activityConfidence;

  /// Milliseconds since the device last moved.
  final int stillForMs;

  /// Drive-mode detector state (`drive.enabled`; false when disabled).
  final bool driveMode;

  /// Why drive mode last changed (`vehicleActivity`, `speed`, `lowSpeed`, `walking`,
  /// `stillActivity`, `motionStill`); only set on the change event.
  final String? driveReason;

  /// When the update was produced.
  final DateTime? timestamp;

  /// What woke the device out of the stationary lock for the current moving
  /// period (`imu`, `doppler`, `activity`, `displacement`, `geofence`); null
  /// while still or before the first wake.
  final String? wakeSource;

  @override
  String toString() =>
      'MotionUpdate($state, activity=$activity, confidence=$activityConfidence, drive=$driveMode, still ${stillForMs ~/ 1000}s, wake=$wakeSource)';
}

/// Periodic status ping from the background isolate (default every 60 s).
class Heartbeat {
  /// Creates a Heartbeat.
  const Heartbeat({
    required this.timestamp,
    this.lastFixAt,
    this.ageMs,
    this.quality,
    this.indoorLikely = false,
    this.indoorScore = 0,
    this.indoorState,
    this.motionState = MotionState.unknown,
    this.activity,
    this.anchored = false,
    this.driveMode = false,
    this.latitude,
    this.longitude,
    this.accuracy,
    this.floor,
    this.floorChange,
    this.rejectedSinceLast = 0,
    this.queueSize = 0,
  });

  /// Builds a Heartbeat from a map; missing keys keep their defaults.
  factory Heartbeat.fromMap(Map<dynamic, dynamic> m) => Heartbeat(
    timestamp: _ms(m['timestamp']) ?? DateTime.now(),
    lastFixAt: _ms(m['lastFixAt']),
    ageMs: (m['ageMs'] as num?)?.toInt(),
    quality: FixQuality.parse(m['quality']),
    indoorLikely: m['indoorLikely'] == true,
    indoorScore: (m['indoorScore'] as num?)?.toDouble() ?? 0,
    indoorState: IndoorState.parse(m['indoorState']),
    motionState: MotionState.parse(m['motionState']),
    activity: m['activity'] as String?,
    anchored: m['anchored'] == true,
    driveMode: m['driveMode'] == true,
    latitude: (m['latitude'] as num?)?.toDouble(),
    longitude: (m['longitude'] as num?)?.toDouble(),
    accuracy: (m['accuracy'] as num?)?.toDouble(),
    floor: (m['floor'] as num?)?.toInt(),
    floorChange: (m['floorChange'] as num?)?.toInt(),
    rejectedSinceLast: (m['rejectedSinceLast'] as num?)?.toInt() ?? 0,
    queueSize: (m['queueSize'] as num?)?.toInt() ?? 0,
  );

  /// When the heartbeat was produced.
  final DateTime timestamp;

  /// When the last fix arrived.
  final DateTime? lastFixAt;

  /// Age of the last fix in ms (null before the first fix).
  final int? ageMs;

  /// Quality of the last published fix.
  final FixQuality? quality;

  /// The indoor score says the device is probably indoors.
  final bool indoorLikely;

  /// Indoor score from 0 to 1.
  final double indoorScore;

  /// Tri-state indoor result; null while `IndoorConfig.robust` is disabled.
  final IndoorState? indoorState;

  /// The motion state machine's state.
  final MotionState motionState;

  /// Last OS activity.
  final String? activity;

  /// Stationary anchor frozen.
  final bool anchored;

  /// Drive-mode state at the time of the heartbeat.
  final bool driveMode;

  /// Latitude of the last fix, null if none.
  final double? latitude;

  /// Longitude of the last fix, null if none.
  final double? longitude;

  /// Accuracy (m) of the last fix, null if none.
  final double? accuracy;

  /// Floor number, null when not calibrated.
  final int? floor;

  /// Floors climbed since calibration.
  final int? floorChange;

  /// Raw fixes rejected since the previous heartbeat.
  final int rejectedSinceLast;

  /// Records waiting in the upload queue.
  final int queueSize;

  @override
  String toString() =>
      'Heartbeat(age=${ageMs == null ? '-' : '${ageMs! ~/ 1000}s'}, quality=${quality?.name}, '
      'motion=${motionState.name}, indoor=$indoorLikely, anchored=$anchored)';
}

/// A raw fix the filter rejected, with the reason.
class RejectedFix {
  /// Creates a RejectedFix.
  const RejectedFix({required this.fix, required this.decision, this.reason, this.held});

  /// Builds a rejected fix from a filter result.
  factory RejectedFix.fromResult(FilterResult r) =>
      RejectedFix(fix: r.raw, decision: r.decision, reason: r.detail, held: r.held);

  /// The rejected raw fix (with mock / indoor / baro enrichment).
  final LocationFix fix;

  /// Why the fix was rejected.
  final FilterDecision decision;

  /// e.g. `hAcc 32.0 m > 15.0 m`.
  final String? reason;

  /// Fix that was published instead (null when nothing could be held).
  final LocationFix? held;

  @override
  String toString() => 'RejectedFix(${decision.name}: $reason)';
}

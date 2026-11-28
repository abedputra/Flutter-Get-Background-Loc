/// Why a GNSS warm-up did not reach its target. See [GnssWarmUpResult.reason].
enum GnssWarmUpFailure {
  /// No location permission (neither fine nor coarse) is granted.
  permissionDenied,

  /// Only approximate (coarse) location is granted: the GPS provider needs the precise permission.
  preciseLocationRequired,

  /// Location services are switched off on the device (or the GPS provider is disabled).
  locationDisabled,

  /// `requireNetwork` was set and the device has no usable internet connection.
  networkUnavailable,

  /// The device has no GPS / GNSS receiver (or the platform cannot run a warm-up).
  unsupported,

  /// The timeout elapsed before any fix arrived (typical indoors or with no sky view).
  timeout,

  /// At least one fix arrived, but its accuracy never reached the requested target.
  accuracyNotReached,

  /// Another warm-up is already running.
  alreadyRunning,

  /// The platform reported an unexpected error (see [GnssWarmUpResult.message]).
  error,

  /// Unknown value reported by a newer native side.
  unknown;

  /// Parses the native wire value (null / unknown strings map to [unknown]).
  static GnssWarmUpFailure? parse(Object? v) {
    if (v == null) return null;
    return GnssWarmUpFailure.values.firstWhere((e) => e.name == v, orElse: () => unknown);
  }
}

/// Outcome of the optional assistance-data refresh that a warm-up may trigger (Android only).
///
/// The refresh is a best-effort request to the OS (`sendExtraCommand`). The OS decides whether and
/// when it downloads anything, so a [requested] refresh is **not** a guarantee of fresh data.
class GnssAssistanceRefresh {
  /// Creates an assistance refresh report.
  const GnssAssistanceRefresh({
    this.attempted = false,
    this.accepted = const [],
    this.rejected = const [],
    this.skippedReason,
  });

  /// Builds a report from the native map (missing keys give an empty report).
  factory GnssAssistanceRefresh.fromMap(Object? m) {
    if (m is! Map) return const GnssAssistanceRefresh();
    List<String> list(Object? v) => v is List ? [for (final e in v) '$e'] : const [];
    return GnssAssistanceRefresh(
      attempted: m['attempted'] == true,
      accepted: list(m['accepted']),
      rejected: list(m['rejected']),
      skippedReason: m['skippedReason'] as String?,
    );
  }

  /// true when at least one extra command was sent to the OS.
  final bool attempted;

  /// Extra commands (`force_time_injection`, `force_psds_injection`, ...) the OS accepted.
  /// "Accepted" means the call returned true, not that new data was downloaded.
  final List<String> accepted;

  /// Extra commands that were refused or threw (unsupported on this OS / vendor).
  final List<String> rejected;

  /// Why no command was sent (for example `disabled`, `permissionMissing`, `networkUnavailable`,
  /// `notSupported`); null when [attempted].
  final String? skippedReason;

  /// JSON-friendly map.
  Map<String, dynamic> toMap() => {
    'attempted': attempted,
    'accepted': accepted,
    'rejected': rejected,
    'skippedReason': skippedReason,
  };

  @override
  String toString() =>
      'GnssAssistanceRefresh(attempted: $attempted, accepted: $accepted, '
      'rejected: $rejected, skippedReason: $skippedReason)';
}

/// Result of [FlutterGetBackgroundLoc.warmUpGnss].
///
/// Never thrown: failures are reported through [success] / [reason] / [message]. A failed warm-up
/// can still carry partial data (for example a fix that did not reach the accuracy target).
class GnssWarmUpResult {
  /// Creates a result.
  const GnssWarmUpResult({
    required this.success,
    this.reason,
    this.message,
    this.timeToFirstFix,
    this.elapsed = Duration.zero,
    this.accuracyMeters,
    this.satellitesVisible,
    this.satellitesUsed,
    this.networkAvailable,
    this.assistance = const GnssAssistanceRefresh(),
    this.fixesReceived = 0,
    this.trackingWasRunning = false,
    this.provider,
    this.completedAt,
  });

  /// A failure without any GNSS data.
  factory GnssWarmUpResult.failure(GnssWarmUpFailure reason, [String? message]) => GnssWarmUpResult(
    success: false,
    reason: reason,
    message: message,
    completedAt: DateTime.now(),
  );

  /// Builds a result from the native map.
  factory GnssWarmUpResult.fromMap(Map<dynamic, dynamic> m) {
    int? i(Object? v) => (v as num?)?.toInt();
    final ttff = i(m['timeToFirstFixMs']);
    final completed = i(m['completedAt']);
    return GnssWarmUpResult(
      success: m['success'] == true,
      reason: GnssWarmUpFailure.parse(m['reason']),
      message: m['message'] as String?,
      timeToFirstFix: ttff == null ? null : Duration(milliseconds: ttff),
      elapsed: Duration(milliseconds: i(m['elapsedMs']) ?? 0),
      accuracyMeters: (m['accuracyMeters'] as num?)?.toDouble(),
      satellitesVisible: i(m['satellitesVisible']),
      satellitesUsed: i(m['satellitesUsed']),
      networkAvailable: m['networkAvailable'] as bool?,
      assistance: GnssAssistanceRefresh.fromMap(m['assistance']),
      fixesReceived: i(m['fixesReceived']) ?? 0,
      trackingWasRunning: m['trackingWasRunning'] == true,
      provider: m['provider'] as String?,
      completedAt: completed == null ? null : DateTime.fromMillisecondsSinceEpoch(completed),
    );
  }

  /// true when a fix with `accuracy <= targetAccuracyM` was received before the timeout.
  final bool success;

  /// Why the warm-up failed (null when [success]).
  final GnssWarmUpFailure? reason;

  /// Human readable detail (English), for logs. Not meant for end users.
  final String? message;

  /// Time from the start of the session to the first GPS fix. On Android this is the value reported
  /// by the OS (`GnssStatus.Callback.onFirstFix`) when available, otherwise measured locally. Null
  /// when no fix arrived.
  final Duration? timeToFirstFix;

  /// Total duration of the warm-up session.
  final Duration elapsed;

  /// Horizontal accuracy (metres, 68 %) of the best fix received; null when there was none.
  final double? accuracyMeters;

  /// Largest number of satellites seen at the same time during the session (Android only).
  final int? satellitesVisible;

  /// Largest number of satellites used in a fix during the session (Android only).
  final int? satellitesUsed;

  /// Whether a validated internet connection existed when the session started (null = unknown).
  /// Assistance data (ephemeris / predicted orbits) can only be downloaded while online.
  final bool? networkAvailable;

  /// What happened to the optional assistance-data refresh request (Android).
  final GnssAssistanceRefresh assistance;

  /// Number of location updates received during the session.
  final int fixesReceived;

  /// The tracking service was already running when the warm-up started. The warm-up does not
  /// interfere with it.
  final bool trackingWasRunning;

  /// Location provider used for the session (`gps` on Android, `corelocation` on iOS).
  final String? provider;

  /// When the session ended.
  final DateTime? completedAt;

  /// JSON-friendly map (durations in milliseconds).
  Map<String, dynamic> toMap() => {
    'success': success,
    'reason': reason?.name,
    'message': message,
    'timeToFirstFixMs': timeToFirstFix?.inMilliseconds,
    'elapsedMs': elapsed.inMilliseconds,
    'accuracyMeters': accuracyMeters,
    'satellitesVisible': satellitesVisible,
    'satellitesUsed': satellitesUsed,
    'networkAvailable': networkAvailable,
    'assistance': assistance.toMap(),
    'fixesReceived': fixesReceived,
    'trackingWasRunning': trackingWasRunning,
    'provider': provider,
    'completedAt': completedAt?.millisecondsSinceEpoch,
  };

  @override
  String toString() =>
      'GnssWarmUpResult(success: $success, reason: ${reason?.name}, '
      'ttff: $timeToFirstFix, accuracy: $accuracyMeters m, satellites: $satellitesUsed/'
      '$satellitesVisible, network: $networkAvailable, fixes: $fixesReceived)';
}

/// Optional automatic GNSS warm-up, part of `LocationConfig.warmUp`. **Off by default**: nothing
/// changes for existing apps unless [autoWarmUpBeforeStart] is true.
///
/// The same values are the defaults of [FlutterGetBackgroundLoc.warmUpGnss].
class GnssWarmUpConfig {
  /// Creates a warm-up configuration.
  const GnssWarmUpConfig({
    this.autoWarmUpBeforeStart = false,
    this.timeout = const Duration(seconds: 60),
    this.targetAccuracyM = 25,
    this.requireNetwork = false,
    this.refreshAssistance = true,
  });

  /// Builds a configuration from a map (missing keys use the defaults).
  factory GnssWarmUpConfig.fromMap(Map<dynamic, dynamic> m) {
    const d = GnssWarmUpConfig();
    return GnssWarmUpConfig(
      autoWarmUpBeforeStart: m['autoWarmUpBeforeStart'] as bool? ?? d.autoWarmUpBeforeStart,
      timeout: Duration(
        milliseconds: (m['timeoutMs'] as num?)?.toInt() ?? d.timeout.inMilliseconds,
      ),
      targetAccuracyM: (m['targetAccuracyM'] as num?)?.toDouble() ?? d.targetAccuracyM,
      requireNetwork: m['requireNetwork'] as bool? ?? d.requireNetwork,
      refreshAssistance: m['refreshAssistance'] as bool? ?? d.refreshAssistance,
    );
  }

  /// Run a warm-up inside `FlutterGetBackgroundLoc.startService` before the tracking service starts.
  /// It delays `startService` by up to [timeout] and never blocks the start: a failed warm-up is
  /// reported on `statusStream` (`gnssWarmUp`) and tracking starts anyway. Automatic restarts (boot,
  /// swipe-away) do not warm up, only calls to `startService` from the UI do.
  final bool autoWarmUpBeforeStart;

  /// Give up after this long (default 60 s). Cold starts can need 30 s or more with a clear sky.
  final Duration timeout;

  /// The warm-up succeeds as soon as a fix is at least this accurate (metres, default 25).
  final double targetAccuracyM;

  /// Fail with [GnssWarmUpFailure.networkUnavailable] when the device is offline. Use it when the
  /// point of the warm-up is to download assistance data. Default false: warm up anyway.
  final bool requireNetwork;

  /// Android: ask the OS to refresh assistance data (time / predicted orbits) first. Best effort.
  final bool refreshAssistance;

  /// JSON-friendly map.
  Map<String, dynamic> toMap() => {
    'autoWarmUpBeforeStart': autoWarmUpBeforeStart,
    'timeoutMs': timeout.inMilliseconds,
    'targetAccuracyM': targetAccuracyM,
    'requireNetwork': requireNetwork,
    'refreshAssistance': refreshAssistance,
  };

  /// A copy with the given fields replaced.
  GnssWarmUpConfig copyWith({
    bool? autoWarmUpBeforeStart,
    Duration? timeout,
    double? targetAccuracyM,
    bool? requireNetwork,
    bool? refreshAssistance,
  }) => GnssWarmUpConfig(
    autoWarmUpBeforeStart: autoWarmUpBeforeStart ?? this.autoWarmUpBeforeStart,
    timeout: timeout ?? this.timeout,
    targetAccuracyM: targetAccuracyM ?? this.targetAccuracyM,
    requireNetwork: requireNetwork ?? this.requireNetwork,
    refreshAssistance: refreshAssistance ?? this.refreshAssistance,
  );
}

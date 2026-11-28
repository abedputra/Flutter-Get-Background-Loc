/// Ready-made trade-offs between battery use and accuracy (0.10.0).
///
/// Apply one with `LocationConfig.forPreset(...)` / `LocationConfig.withPreset(...)` before
/// `startService`, or switch a running service with `FlutterGetBackgroundLoc.setPreset(...)`
/// (no service restart). The active preset is reported in `healthCheck()` (`preset`), in the
/// `presetChanged` status event, in every heartbeat and in every fix (`LocationFix.preset`).
enum TrackingPreset {
  /// Lowest battery use: balanced-power priority all the time, a long interval and a distance
  /// filter, GNSS measurements off. Accuracy roughly 20-50 m (network + opportunistic GPS).
  powerSaver,

  /// The default (the 0.9.0 behaviour): high accuracy while moving, balanced / sparse and
  /// GNSS measurements paused once the phone is still or anchored.
  balanced,

  /// Highest accuracy, highest battery use: high priority every second, GNSS full tracking,
  /// everything on, never drops to low power while still.
  highAccuracy,

  /// No preset values are applied: every field is used exactly as given. Also what a config
  /// becomes when it is built by hand and labelled `custom`.
  custom;

  /// Short human-readable label.
  String get label => switch (this) {
    TrackingPreset.powerSaver => 'Power saver',
    TrackingPreset.balanced => 'Balanced',
    TrackingPreset.highAccuracy => 'High accuracy',
    TrackingPreset.custom => 'Custom',
  };

  /// Parses a preset name; null or unknown values give [orElse].
  static TrackingPreset parse(Object? v, {TrackingPreset orElse = TrackingPreset.balanced}) =>
      TrackingPreset.values.firstWhere((e) => e.name == v, orElse: () => orElse);
}

/// Fused-location priority used while the device is moving (`LocationConfig.priority`).
/// The still / anchored low-power switch (`MotionConfig.balancedWhileStill`) still applies on top.
enum LocationPriority {
  /// `PRIORITY_HIGH_ACCURACY` (GPS).
  high,

  /// `PRIORITY_BALANCED_POWER_ACCURACY` (network + opportunistic GPS, ~20-50 m).
  balanced;

  /// Parses a priority name; null or unknown values give [LocationPriority.high].
  static LocationPriority parse(Object? v) =>
      LocationPriority.values.firstWhere((e) => e.name == v, orElse: () => LocationPriority.high);
}

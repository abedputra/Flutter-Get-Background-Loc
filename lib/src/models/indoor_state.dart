/// Tri-state result of the optional robust indoor detector
/// (`IndoorConfig.robust`).
///
/// Unlike the boolean `LocationFix.indoorLikely`, this keeps an explicit
/// [unknown] answer for the cases where the available signals do not allow an
/// honest decision, for example a single-storey house with a light roof, or
/// a phone whose GNSS measurements are paused while it lies still.
enum IndoorState {
  /// The signals consistently point to an obstructed sky (inside a building).
  indoor,

  /// The signals consistently point to a clear sky view.
  outdoor,

  /// Not enough data or mixed evidence; neither answer is supported.
  unknown;

  /// Parses a name produced by [IndoorState.name]; returns null for anything else.
  static IndoorState? parse(Object? value) {
    if (value is! String) return null;
    for (final s in IndoorState.values) {
      if (s.name == value) return s;
    }
    return null;
  }
}

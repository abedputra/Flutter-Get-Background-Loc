import 'dart:math' as math;

import '../models/location_config.dart';
import '../models/location_fix.dart';

/// Barometer based relative altitude, floor-change estimate and lift/stairs cue.
///
/// Input per fix (from native, null when the phone has no pressure sensor):
/// * `relativeAltitude` – iOS CMAltimeter relative altitude (m), or
/// * `baroAltitude` – Android `SensorManager.getAltitude(1013.25, hPa)`, or
/// * `pressureHpa`.
///
/// * Output `relativeAltitude` is relative to the first sample.
/// * A floor change is committed when vertical motion stopped for `settleMs`
///   and the altitude moved at least `floorCommitFraction * floorHeight` from
///   the reference; slow weather drift is absorbed into the reference.
/// * `calibrateFloor(n)` names the current floor (e.g. lobby = n); `fix.floor`
///   is then `n + floors climbed since`.
class BarometerTracker {
  /// Creates a BarometerTracker.
  BarometerTracker([BarometerConfig config = const BarometerConfig()]) : _c = config {
    _floorBase = config.initialFloor;
  }

  BarometerConfig _c;
  double? _alt0;
  double _ref = 0;
  int _floorChange = 0;
  int? _floorBase;
  int _changeAtCalibration = 0;
  int? _lastVerticalTs;
  int? _lastTs;
  final List<(int, double)> _window = [];

  static const _windowMs = 8000;

  /// The barometer configuration in use.
  BarometerConfig get config => _c;

  /// Floors climbed since the tracker started.
  int get floorChange => _floorChange;

  /// Calibrated floor number, null until `calibrateFloor` was called.
  int? get floor => _floorBase == null ? null : _floorBase! + _floorChange - _changeAtCalibration;

  /// Replaces the configuration.
  void configure(BarometerConfig c) {
    _c = c;
    _floorBase ??= c.initialFloor;
  }

  /// Clears the state.
  void reset() {
    _alt0 = null;
    _ref = 0;
    _floorChange = 0;
    _changeAtCalibration = 0;
    _lastVerticalTs = null;
    _lastTs = null;
    _window.clear();
    _floorBase = _c.initialFloor;
  }

  /// Declare the floor you are standing on right now (reference, e.g. lobby).
  void calibrateFloor(int floor) {
    _floorBase = floor;
    _changeAtCalibration = _floorChange;
  }

  /// Standard-atmosphere altitude (m) for a pressure in hPa.
  static double altitudeFromPressure(double hPa, [double seaLevelHPa = 1013.25]) =>
      44330.0 * (1.0 - math.pow(hPa / seaLevelHPa, 1.0 / 5.255));

  double? _source(LocationFix f) {
    if (f.relativeAltitude != null) return f.relativeAltitude;
    if (f.baroAltitude != null) return f.baroAltitude;
    if (f.pressureHpa != null && f.pressureHpa! > 300) return altitudeFromPressure(f.pressureHpa!);
    return null;
  }

  /// Adds relative altitude, floors and the vertical cue to [fix]. Without a
  /// barometer reading the fix is returned unchanged.
  LocationFix enrich(LocationFix fix) {
    if (!_c.enabled) return fix;
    final src = _source(fix);
    if (src == null) return fix;
    final ts = fix.timestamp.millisecondsSinceEpoch;
    if (_lastTs != null && ts <= _lastTs!) return fix;
    _lastTs = ts;
    _alt0 ??= src;
    final rel = src - _alt0!;

    _window.add((ts, rel));
    _window.removeWhere((s) => ts - s.$1 > _windowMs);
    final vs = _verticalSpeed();
    final moving = vs != null && vs.abs() >= _c.verticalSpeedThreshold;
    if (moving) _lastVerticalTs = ts;

    String cue = 'none';
    if (moving) {
      final rms = fix.imuRms;
      cue = rms == null ? 'vertical' : (rms >= _c.stairsImuRms ? 'stairs' : 'lift');
    }

    final settled = !moving && (_lastVerticalTs == null || ts - _lastVerticalTs! >= _c.settleMs);
    if (settled) {
      final delta = rel - _ref;
      if (delta.abs() >= _c.floorCommitFraction * _c.floorHeightMeters) {
        var n = (delta / _c.floorHeightMeters).round();
        if (n == 0) n = delta.sign.toInt();
        _floorChange += n;
        _ref = rel;
      } else {
        _ref += 0.02 * delta; // absorb weather / HVAC drift
      }
    }

    return fix.copyWith(
      relativeAltitude: rel,
      floorChange: _floorChange,
      floor: floor,
      verticalMotion: cue,
      verticalSpeed: vs,
    );
  }

  /// Least-squares slope (m/s) over the window; null with < 3 samples / < 3 s.
  double? _verticalSpeed() {
    if (_window.length < 3) return null;
    final span = _window.last.$1 - _window.first.$1;
    if (span < 3000) return null;
    final t0 = _window.first.$1;
    var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
    final n = _window.length;
    for (final (t, a) in _window) {
      final x = (t - t0) / 1000.0;
      sx += x;
      sy += a;
      sxx += x * x;
      sxy += x * a;
    }
    final den = n * sxx - sx * sx;
    if (den.abs() < 1e-9) return null;
    return (n * sxy - sx * sy) / den;
  }
}

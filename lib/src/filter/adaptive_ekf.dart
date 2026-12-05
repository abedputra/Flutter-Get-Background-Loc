import 'dart:math' as math;

import '../geo.dart';
import 'matrix.dart';

/// Result of one [AdaptiveKinematicEkf.process] step.
class EkfStep {
  /// Creates a EkfStep.
  const EkfStep({
    required this.accepted,
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.speed,
    required this.velocityStd,
    required this.accelStd,
    this.bearing,
    this.nis = 0,
    this.positionMahalanobis = 0,
    this.reinitialized = false,
  });

  /// The fix passed the Mahalanobis gate and updated the state.
  final bool accepted;

  /// Filtered latitude in degrees.
  final double latitude;

  /// Filtered longitude in degrees.
  final double longitude;

  /// Horizontal 1-sigma radius sqrt(Pxx + Pyy) in meters.
  final double accuracy;

  /// Filtered speed in m/s.
  final double speed;

  /// Filtered bearing in degrees, null when unknown.
  final double? bearing;

  /// 1-sigma velocity uncertainty (m/s).
  final double velocityStd;

  /// Current adaptive process-noise acceleration std-dev (m/s^2).
  final double accelStd;

  /// Normalized innovation squared of the full measurement vector.
  final double nis;

  /// Squared Mahalanobis distance of the position innovation (gating).
  final double positionMahalanobis;

  /// The filter re-initialised on the new measurement.
  final bool reinitialized;
}

/// Vehicle motion model options (drive mode only).
class VehicleModel {
  /// Creates a VehicleModel.
  const VehicleModel({
    this.lateralFactor = 0.2,
    this.lateralFactorWithCourse = 1.0,
    this.nhcMinSpeed = 3.0,
    this.nhcStd = 0.3,
    this.nhcMaxTurnDeg = 10.0,
    this.headingTauSeconds = 3.0,
    this.nhcRefNoiseFactor = 0.1,
    this.maxCourseAccuracyDeg = 25.0,
    this.turnDeg = 8.0,
    this.courseTrustMinSpeed = 5.0,
    this.courseTrustMaxAccuracyDeg = 15.0,
    this.courseTrustFactor = 1.0,
  });

  /// Lateral process noise as a fraction of the longitudinal one (no trusted course).
  final double lateralFactor;

  /// Lateral process noise factor for a fix with a trusted course (0.13.5).
  final double lateralFactorWithCourse;

  /// Zero-lateral-velocity pseudo-measurement above this speed (m/s) ...
  final double nhcMinSpeed;

  /// ... with this standard deviation (m/s).
  final double nhcStd;

  /// The pseudo-measurement is skipped while the heading differs from the lagged
  /// reference heading by more than this (turns).
  final double nhcMaxTurnDeg;

  /// Time constant (s) of the reference heading low-pass.
  final double headingTauSeconds;

  /// Fraction of the course noise (x speed) added to the pseudo-measurement noise
  /// because the reference heading is derived from the same course data.
  final double nhcRefNoiseFactor;

  /// Course accuracy (deg) at/above which the heading is considered unknown and
  /// the vehicle model is skipped for that fix.
  final double maxCourseAccuracyDeg;

  /// Course vs filtered heading difference (deg) above which the fix is treated
  /// as a turn and the normal model is used.
  final double turnDeg;

  /// Above this speed (m/s) and with a course accuracy below
  /// [courseTrustMaxAccuracyDeg] the course noise is scaled by [courseTrustFactor].
  final double courseTrustMinSpeed;

  /// Worst course accuracy (degrees) at which the GNSS course is trusted.
  final double courseTrustMaxAccuracyDeg;

  /// Weight of a trusted course in the vehicle model.
  final double courseTrustFactor;
}

/// Portable **Kinematic Adaptive Extended Kalman Filter** (AKF).
///
/// State `x = [px, py, vx, vy]^T` in a local ENU tangent plane (meters,
/// x = east, y = north). Works identically on Android and iOS because it only
/// needs position + kinematic velocity, not raw pseudoranges:
///
/// * Android: Doppler-derived `speed`/`bearing` of the GNSS chipset, with the
///   gated GnssMeasurement pseudorange-rate uncertainty as a floor for the
///   speed noise.
/// * iOS: `CLLocation.speed` / `course` (+ `speedAccuracy`, `courseAccuracy`).
///
/// Adaptive parts:
/// * **R_k** – position noise from the reported horizontal accuracy
///   (`σ² = hAcc² / 2` per axis); velocity noise propagated from
///   (speedAccuracy, courseAccuracy) through the polar->cartesian Jacobian.
///   If only a speed is known the non-linear measurement `h(x) = |v|` is used.
/// * **Q_k** – white-acceleration model whose std-dev is adapted from the
///   normalized innovation (NIS) and the Doppler-observed acceleration.
/// * **Gating** – Mahalanobis test of the position innovation rejects
///   multipath jumps; after too many consecutive rejections the filter
///   re-initializes so it can never lock onto a wrong track.
class AdaptiveKinematicEkf {
  /// Creates a AdaptiveKinematicEkf.
  AdaptiveKinematicEkf({
    this.initialAccelStd = 1.5,
    this.minAccelStd = 0.3,
    this.maxAccelStd = 8.0,
    this.adaptationRate = 0.2,
    this.mahalanobisGate = 13.8,
    this.maxConsecutiveRejections = 5,
    this.resetAfterGapMs = 60000,
    this.defaultSpeedStd = 1.0,
    this.defaultCourseStdDeg = 10.0,
    this.stationarySpeed = 0.5,
    this.autoReinit = true,
    this.stationaryAccelStd = 0.05,
    this.stationaryMaxPositionStd = 2.0,
  }) : _accelStd = initialAccelStd;

  /// Initial process-noise acceleration (m/s^2).
  final double initialAccelStd;

  /// Lower bound of the adaptive acceleration (m/s^2).
  final double minAccelStd;

  /// Upper bound of the adaptive acceleration (m/s^2).
  final double maxAccelStd;

  /// 0..1 – how fast Q follows the observed dynamics.
  final double adaptationRate;

  /// Chi-square 2-dof gate on the position innovation (13.8 = 99.9 %).
  final double mahalanobisGate;

  /// Consecutive rejections after which the filter re-initialises.
  final int maxConsecutiveRejections;

  /// A gap (ms) after which the filter resets.
  final int resetAfterGapMs;

  /// Speed standard deviation (m/s) used when the platform reports none.
  final double defaultSpeedStd;

  /// Course standard deviation (degrees) used when the platform reports none.
  final double defaultCourseStdDeg;

  /// Below this speed (m/s) the course is meaningless: zero-velocity update.
  final double stationarySpeed;

  /// true (default): re-initialise onto the newest fix after
  /// [maxConsecutiveRejections] rejections. [LocationFilterEngine] sets this to
  /// false and re-initialises itself only when the rejected fixes agree.
  final bool autoReinit;

  /// Tiny process noise (m/s²) used while the stationary anchor is frozen.
  final double stationaryAccelStd;

  /// While the stationary anchor is frozen the position 1-sigma (m) is capped here so a
  /// run of rejected fixes cannot inflate P (it would otherwise grow roughly with
  /// time^3 and open the gate for a persistent jump). 0 = no cap.
  final double stationaryMaxPositionStd;

  LocalProjection? _proj;
  List<double> _x = List.filled(4, 0);
  Mat _p = identity(4);
  double _accelStd;
  int? _lastTs;
  int _rejections = 0;
  double? _lastBearing;
  List<double>? _lastVelMeas;
  int? _lastVelTs;

  bool _stationary = false;

  /// true once the first measurement initialised the state.
  bool get isInitialized => _proj != null;

  /// Stationary anchor active: zero velocity, tiny Q.
  bool get isStationary => _stationary;

  /// The current adaptive process-noise acceleration (m/s^2).
  double get accelStd => _accelStd;

  /// Consecutive rejections so far.
  int get consecutiveRejections => _rejections;

  /// Current state [px, py, vx, vy] (local ENU meters, m/s).
  List<double> get state => List.unmodifiable(_x);

  /// Clears the state.
  void reset() {
    _proj = null;
    _lastTs = null;
    _rejections = 0;
    _lastBearing = null;
    _lastVelMeas = null;
    _lastVelTs = null;
    _accelStd = initialAccelStd;
    _stationary = false;
    _headX = _headY = null;
  }

  /// Processes one measurement and returns the step result.
  EkfStep process({
    required double latitude,
    required double longitude,
    required double accuracy,
    required int timestampMs,
    double? speed,
    double? speedAccuracy,
    double? bearing,
    double? bearingAccuracy,
    double? speedStdFloor,
    VehicleModel? vehicleModel,
  }) {
    // With a (nearly) useless course the heading is unknown: vehicle model off.
    var vehicle =
        vehicleModel != null &&
            (bearingAccuracy ?? defaultCourseStdDeg) < vehicleModel.maxCourseAccuracyDeg
        ? vehicleModel
        : null;
    final acc = math.max(accuracy, 1.0);
    final last = _lastTs;
    if (_proj == null || last == null || timestampMs - last > resetAfterGapMs) {
      return _init(latitude, longitude, acc, timestampMs, speed, speedAccuracy, bearing);
    }
    var dt = (timestampMs - last) / 1000.0;
    if (dt <= 0) dt = 0.001;

    if (vehicle != null &&
        bearing != null &&
        (bearingAccuracy ?? defaultCourseStdDeg) < vehicle.courseTrustMaxAccuracyDeg) {
      // (only with a trustworthy course: a noisy one cannot tell a turn from noise)
      // Turning (course differs from the filtered heading): constant-heading
      // assumptions do not hold, use the normal model for this fix.
      final sp0 = math.sqrt(_x[2] * _x[2] + _x[3] * _x[3]);
      if (sp0 > 1.0) {
        final dh = ((radToDeg(math.atan2(_x[2], _x[3])) - bearing + 540) % 360 - 180).abs();
        if (dh > math.max(vehicle.turnDeg, 1.5 * (bearingAccuracy ?? defaultCourseStdDeg))) {
          // The tight vehicle covariance is no longer valid: fall back to the
          // normal model and re-open the uncertainty so the turn is not gated out.
          vehicle = null;
          inflate(vehicleTurnInflation);
        }
      }
    }
    final courseTrustedNow =
        vehicle != null &&
        bearing != null &&
        bearingAccuracy != null &&
        bearingAccuracy < vehicle.courseTrustMaxAccuracyDeg &&
        (speed ?? 0) >= vehicle.courseTrustMinSpeed;
    _predict(dt, vehicle, courseTrustedNow);

    // ---- position innovation gating (multipath / jump rejection)
    final (ze, zn) = _proj!.toLocal(latitude, longitude);
    final rPos = acc * acc / 2;
    final d2 = _positionMahalanobis(ze, zn, rPos);
    if (d2 > mahalanobisGate) {
      _rejections++;
      _lastTs = timestampMs;
      if (autoReinit && _rejections > maxConsecutiveRejections) {
        return _init(latitude, longitude, acc, timestampMs, speed, speedAccuracy, bearing);
      }
      return _output(accepted: false, positionMahalanobis: d2);
    }

    // ---- build measurement vector z, h(x), H, R
    final z = <double>[ze, zn];
    final hx = <double>[_x[0], _x[1]];
    final rows = <List<double>>[
      [1, 0, 0, 0],
      [0, 1, 0, 0],
    ];
    final rBlocks = <Mat>[
      [
        [rPos, 0],
        [0, rPos],
      ],
    ];
    List<double>? velMeas;
    if (_stationary) {
      // Anchor frozen: zero-velocity pseudo-measurement, ignore Doppler/course.
      z.addAll([0, 0]);
      hx.addAll([_x[2], _x[3]]);
      rows.addAll([
        [0, 0, 1, 0],
        [0, 0, 0, 1],
      ]);
      rBlocks.add([
        [0.01, 0],
        [0, 0.01],
      ]);
    } else if (speed != null && speed >= 0) {
      final sStd = math.max(math.max(speedAccuracy ?? defaultSpeedStd, speedStdFloor ?? 0), 0.1);
      if (speed < stationarySpeed) {
        final r0 = math.pow(math.max(sStd, 0.3), 2).toDouble();
        z.addAll([0, 0]);
        hx.addAll([_x[2], _x[3]]);
        rows.addAll([
          [0, 0, 1, 0],
          [0, 0, 0, 1],
        ]);
        rBlocks.add([
          [r0, 0],
          [0, r0],
        ]);
        velMeas = [0, 0];
      } else if (bearing != null) {
        final th = degToRad(bearing);
        var cStd = degToRad(bearingAccuracy ?? defaultCourseStdDeg);
        if (vehicle != null &&
            speed >= vehicle.courseTrustMinSpeed &&
            bearingAccuracy != null &&
            bearingAccuracy < vehicle.courseTrustMaxAccuracyDeg) {
          // Fast and a good course: trust the course more.
          cStd = degToRad(
            math.max(bearingAccuracy * vehicle.courseTrustFactor, math.min(bearingAccuracy, 2.0)),
          );
        }
        final ve = speed * math.sin(th), vn = speed * math.cos(th);
        // R_v = J diag(σs², σθ²) J^T, J = d(ve,vn)/d(s,θ)
        final j = [
          [math.sin(th), speed * math.cos(th)],
          [math.cos(th), -speed * math.sin(th)],
        ];
        final rv = matMul(
          matMul(j, [
            [sStd * sStd, 0],
            [0, cStd * cStd],
          ]),
          transpose(j),
        );
        z.addAll([ve, vn]);
        hx.addAll([_x[2], _x[3]]);
        rows.addAll([
          [0, 0, 1, 0],
          [0, 0, 0, 1],
        ]);
        rBlocks.add(rv);
        velMeas = [ve, vn];
      } else {
        // Speed magnitude only: non-linear h(x) = sqrt(vx² + vy²).
        final s = math.sqrt(_x[2] * _x[2] + _x[3] * _x[3]);
        if (s > 0.3) {
          z.add(speed);
          hx.add(s);
          rows.add([0, 0, _x[2] / s, _x[3] / s]);
          rBlocks.add([
            [sStd * sStd],
          ]);
        }
      }
    }

    if (vehicle != null && !_stationary) {
      // Zero-lateral-velocity pseudo-measurement: a car does not slide sideways.
      // The reference heading is a smoothed (lagged) direction of travel, NOT the
      // current velocity direction (n.v would be 0 by construction). It is only
      // used while driving straight (current heading within nhcMaxTurnDeg of it).
      final sp = math.sqrt(_x[2] * _x[2] + _x[3] * _x[3]);
      final courseTrusted =
          bearing != null &&
          bearingAccuracy != null &&
          bearingAccuracy < vehicle.courseTrustMaxAccuracyDeg &&
          (speed ?? 0) >= vehicle.courseTrustMinSpeed;
      // With a trusted course the Doppler course measurement already pins the
      // direction; the pseudo-measurement is for fixes without a usable course.
      if (!courseTrusted && sp > vehicle.nhcMinSpeed && _headX != null) {
        final nx = -_headY!, ny = _headX!;
        final cosA = (_x[2] * _headX! + _x[3] * _headY!) / sp;
        if (cosA > math.cos(degToRad(vehicle.nhcMaxTurnDeg))) {
          z.add(0);
          hx.add(nx * _x[2] + ny * _x[3]);
          rows.add([0, 0, nx, ny]);
          // The reference heading inherits the course noise: weaken the constraint
          // when the course is poor (or missing) so a wrong heading cannot lock in.
          final courseStd = degToRad(bearingAccuracy ?? defaultCourseStdDeg);
          final refStd = sp * courseStd * vehicle.nhcRefNoiseFactor;
          rBlocks.add([
            [vehicle.nhcStd * vehicle.nhcStd + refStd * refStd],
          ]);
        }
      }
    }

    final m = z.length;
    final h = rows;
    final r = zeros(m, m);
    var off = 0;
    for (final b in rBlocks) {
      for (var i = 0; i < b.length; i++) {
        for (var k = 0; k < b.length; k++) {
          r[off + i][off + k] = b[i][k];
        }
      }
      off += b.length;
    }
    final y = List.generate(m, (i) => z[i] - hx[i]);
    final ht = transpose(h);
    final s = matAdd(matMul(matMul(h, _p), ht), r);
    final sInv = inverse(s);
    if (sInv == null) {
      _lastTs = timestampMs;
      return _output(accepted: false, positionMahalanobis: d2);
    }
    final k = matMul(matMul(_p, ht), sInv);
    final dx = matVec(k, y);
    for (var i = 0; i < 4; i++) {
      _x[i] += dx[i];
    }
    // Joseph form: P = (I-KH) P (I-KH)^T + K R K^T
    final ikh = matSub(identity(4), matMul(k, h));
    _p = matAdd(matMul(matMul(ikh, _p), transpose(ikh)), matMul(matMul(k, r), transpose(k)));

    // ---- adaptive Q
    final nis = quadForm(y, sInv);
    final innovationTarget = _accelStd * math.sqrt((nis / m).clamp(0.25, 4.0));
    double target = innovationTarget;
    if (velMeas != null && _lastVelMeas != null && _lastVelTs != null) {
      final vdt = math.max((timestampMs - _lastVelTs!) / 1000.0, 0.1);
      final a =
          math.sqrt(
            math.pow(velMeas[0] - _lastVelMeas![0], 2) + math.pow(velMeas[1] - _lastVelMeas![1], 2),
          ) /
          vdt;
      target = 0.5 * (a + innovationTarget);
    }
    if (velMeas != null) {
      _lastVelMeas = velMeas;
      _lastVelTs = timestampMs;
    }
    if (!_stationary) {
      _accelStd = ((1 - adaptationRate) * _accelStd + adaptationRate * target).clamp(
        minAccelStd,
        maxAccelStd,
      );
    }

    _updateHeadingRef(dt, vehicle);
    _rejections = 0;
    _lastTs = timestampMs;
    if (velMeas != null && (speed ?? 0) >= stationarySpeed && bearing != null) {
      _lastBearing = bearing;
    }
    _reanchorIfFar();
    return _output(accepted: true, nis: nis, positionMahalanobis: d2);
  }

  /// Re-initialise at a position (used by the engine's guarded re-init).
  EkfStep reinitAt({
    required double latitude,
    required double longitude,
    required double accuracy,
    required int timestampMs,
    double? speed,
    double? speedAccuracy,
    double? bearing,
  }) {
    _stationary = false;
    return _init(
      latitude,
      longitude,
      math.max(accuracy, 1.0),
      timestampMs,
      speed,
      speedAccuracy,
      bearing,
    );
  }

  /// Freeze the filter on a stationary anchor: position = [latitude]/[longitude]
  /// with 1-sigma [accuracy], zero velocity, tiny process noise.
  void anchorAt({
    required double latitude,
    required double longitude,
    required double accuracy,
    required int timestampMs,
  }) {
    _init(latitude, longitude, math.max(accuracy, 1.0), timestampMs, 0, 0.1, 0);
    _x = [0, 0, 0, 0];
    _p[2][2] = _p[3][3] = 0.01;
    _stationary = true;
  }

  /// Leave the stationary anchor: velocity uncertainty re-opened, Q reset.
  void release() {
    if (!_stationary) return;
    _stationary = false;
    _accelStd = initialAccelStd;
    _p[2][2] = math.max(_p[2][2], 1.0);
    _p[3][3] = math.max(_p[3][3], 1.0);
  }

  /// Multiply the covariance by [factor] (>1): "hold and inflate" while the
  /// measurements disagree with the track.
  void inflate(double factor) {
    for (var i = 0; i < 4; i++) {
      for (var j = 0; j < 4; j++) {
        _p[i][j] *= factor;
      }
    }
  }

  double _positionMahalanobis(double ze, double zn, double rPos) {
    final yPos = [ze - _x[0], zn - _x[1]];
    final sPos = [
      [_p[0][0] + rPos, _p[0][1]],
      [_p[1][0], _p[1][1] + rPos],
    ];
    final sPosInv = inverse(sPos);
    return sPosInv == null ? 0.0 : quadForm(yPos, sPosInv);
  }

  /// Covariance multiplier applied when a turn is detected in vehicle mode.
  static const double vehicleTurnInflation = 4.0;

  /// Lagged unit direction of travel (drive mode): low-pass of the velocity
  /// direction with time constant [VehicleModel.headingTauSeconds].
  double? _headX, _headY;

  void _updateHeadingRef(double dt, VehicleModel? vehicle) {
    if (vehicle == null) {
      _headX = _headY = null;
      return;
    }
    final sp = math.sqrt(_x[2] * _x[2] + _x[3] * _x[3]);
    if (sp < 1.0) return;
    final ux = _x[2] / sp, uy = _x[3] / sp;
    if (_headX == null) {
      _headX = ux;
      _headY = uy;
      return;
    }
    final a = 1 - math.exp(-dt / vehicle.headingTauSeconds);
    var hx = _headX! + a * (ux - _headX!);
    var hy = _headY! + a * (uy - _headY!);
    final n = math.sqrt(hx * hx + hy * hy);
    if (n < 1e-6) {
      hx = ux;
      hy = uy;
    } else {
      hx /= n;
      hy /= n;
    }
    _headX = hx;
    _headY = hy;
  }

  void _predict(double dt, [VehicleModel? vehicle, bool courseTrusted = false]) {
    final f = identity(4);
    final sp0 = math.sqrt(_x[2] * _x[2] + _x[3] * _x[3]);
    final ux = sp0 > 1.0 ? _x[2] / sp0 : 0.0, uy = sp0 > 1.0 ? _x[3] / sp0 : 0.0;
    f[0][2] = dt;
    f[1][3] = dt;
    _x = matVec(f, _x);
    final qStd = _stationary ? stationaryAccelStd : _accelStd;
    final q2 = qStd * qStd;
    final dt2 = dt * dt, dt3 = dt2 * dt, dt4 = dt3 * dt;
    final q = zeros(4, 4);
    if (vehicle != null && !_stationary && sp0 > 1.0) {
      // Acceleration covariance rotated by the heading u: longitudinal sigma =
      // qStd, lateral sigma = lateralFactor * qStd.
      final lf = courseTrusted ? vehicle.lateralFactorWithCourse : vehicle.lateralFactor;
      final l2 = q2, t2 = q2 * lf * lf;
      final axx = l2 * ux * ux + t2 * uy * uy;
      final ayy = l2 * uy * uy + t2 * ux * ux;
      final axy = (l2 - t2) * ux * uy;
      q[0][0] = axx * dt4 / 4;
      q[1][1] = ayy * dt4 / 4;
      q[0][1] = q[1][0] = axy * dt4 / 4;
      q[0][2] = q[2][0] = axx * dt3 / 2;
      q[1][3] = q[3][1] = ayy * dt3 / 2;
      q[0][3] = q[3][0] = q[1][2] = q[2][1] = axy * dt3 / 2;
      q[2][2] = axx * dt2;
      q[3][3] = ayy * dt2;
      q[2][3] = q[3][2] = axy * dt2;
    } else {
      q[0][0] = q[1][1] = q2 * dt4 / 4;
      q[0][2] = q[2][0] = q[1][3] = q[3][1] = q2 * dt3 / 2;
      q[2][2] = q[3][3] = q2 * dt2;
    }
    _p = matAdd(matMul(matMul(f, _p), transpose(f)), q);
    if (_stationary && stationaryMaxPositionStd > 0) {
      _capVariance(0, stationaryMaxPositionStd * stationaryMaxPositionStd);
      _capVariance(1, stationaryMaxPositionStd * stationaryMaxPositionStd);
      _capVariance(2, 0.04); // velocity 1-sigma 0.2 m/s
      _capVariance(3, 0.04);
    }
  }

  /// Scale row/column [i] so P[i][i] <= [maxVariance] (a congruence with a diagonal
  /// matrix: P stays symmetric positive semi-definite).
  void _capVariance(int i, double maxVariance) {
    final v = _p[i][i];
    if (v <= maxVariance) return;
    final k = math.sqrt(maxVariance / v);
    for (var j = 0; j < 4; j++) {
      _p[i][j] *= k;
      if (j != i) _p[j][i] *= k;
    }
    _p[i][i] = maxVariance;
  }

  EkfStep _init(
    double lat,
    double lng,
    double acc,
    int ts,
    double? speed,
    double? speedAcc,
    double? bearing,
  ) {
    _proj = LocalProjection(lat, lng);
    final hasVel = speed != null && bearing != null && speed >= 0;
    final ve = hasVel ? speed * math.sin(degToRad(bearing)) : 0.0;
    final vn = hasVel ? speed * math.cos(degToRad(bearing)) : 0.0;
    final velVar = hasVel
        ? math.max(math.pow(speedAcc ?? defaultSpeedStd, 2).toDouble(), 0.25)
        : 25.0;
    _x = [0, 0, ve, vn];
    _p = zeros(4, 4);
    _p[0][0] = _p[1][1] = acc * acc / 2;
    _p[2][2] = _p[3][3] = velVar;
    _lastTs = ts;
    _rejections = 0;
    _lastBearing = bearing;
    _lastVelMeas = hasVel ? [ve, vn] : null;
    _lastVelTs = hasVel ? ts : null;
    return _output(accepted: true, reinitialized: true);
  }

  void _reanchorIfFar() {
    if (_x[0].abs() < 20000 && _x[1].abs() < 20000) return;
    final (lat, lng) = _proj!.toGeo(_x[0], _x[1]);
    _proj = LocalProjection(lat, lng);
    _x[0] = 0;
    _x[1] = 0;
  }

  EkfStep _output({
    required bool accepted,
    double nis = 0,
    double positionMahalanobis = 0,
    bool reinitialized = false,
  }) {
    final (lat, lng) = _proj!.toGeo(_x[0], _x[1]);
    final speed = math.sqrt(_x[2] * _x[2] + _x[3] * _x[3]);
    var bearing = _lastBearing;
    if (speed >= stationarySpeed) {
      bearing = (radToDeg(math.atan2(_x[2], _x[3])) + 360) % 360;
    }
    return EkfStep(
      accepted: accepted,
      latitude: lat,
      longitude: lng,
      accuracy: math.sqrt(math.max(0, _p[0][0] + _p[1][1])),
      speed: speed,
      bearing: bearing,
      velocityStd: math.sqrt(math.max(0, _p[2][2] + _p[3][3])),
      accelStd: _accelStd,
      nis: nis,
      positionMahalanobis: positionMahalanobis,
      reinitialized: reinitialized,
    );
  }
}

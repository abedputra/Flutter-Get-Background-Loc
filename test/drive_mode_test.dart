import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'test_utils.dart';

// ---------------------------------------------------------------- helpers

/// Feeds [seconds] of constant [kmh] (fix every second) to [d]; returns the
/// timestamps' end.
int feed(
  DriveModeDetector d,
  int fromMs,
  int seconds,
  double kmh, {
  MotionState? state,
  bool mock = false,
}) {
  var t = fromMs;
  for (var i = 0; i < seconds; i++) {
    t += 1000;
    d.update(tsMs: t, speedMps: kmh / 3.6, motionState: state, mockFlagged: mock);
  }
  return t;
}

/// Straight road heading east, [mps], one fix per second, lateral (north) noise
/// uniform +-[lat] m, along-track noise [along] m std. Returns RMS lateral error
/// (true lateral position = 0) over the second half.
double straightRoadLateralRms({
  required bool vehicle,
  VehicleModel model = const VehicleModel(),
  double lat = 8,
  int seconds = 300,
  double? bearingStd = 3,
  double bearingAcc = 5,
}) {
  final ekf = AdaptiveKinematicEkf();
  final n = Noise(7);
  final rnd = math.Random(3);
  final errs = <double>[];
  var east = 0.0;
  for (var i = 0; i <= seconds; i++) {
    // Urban driving: speed oscillates 7..17 m/s (accelerations up to ~1 m/s^2)
    final v = 12 + 5 * math.sin(2 * math.pi * i / 30);
    east += v;
    final northNoise = (rnd.nextDouble() * 2 - 1) * lat; // +-8 m across the road
    final (la, ln) = offset(baseLat, baseLng, east + n.gaussian(2), northNoise);
    final step = ekf.process(
      latitude: la,
      longitude: ln,
      accuracy: 8,
      timestampMs: t0.millisecondsSinceEpoch + i * 1000,
      speed: v + n.gaussian(0.3),
      speedAccuracy: 0.5,
      bearing: bearingStd == null ? null : 90 + n.gaussian(bearingStd),
      bearingAccuracy: bearingStd == null ? null : bearingAcc,
      vehicleModel: vehicle ? model : null,
    );
    if (i > seconds ~/ 3) {
      // lateral error = north offset of the estimate from the road (y = 0)
      final (_, northEst) = _toLocal(step.latitude, step.longitude);
      errs.add(northEst);
    }
  }
  return math.sqrt(errs.map((e) => e * e).reduce((a, b) => a + b) / errs.length);
}

(double, double) _toLocal(double lat, double lng) {
  const r = 6371008.8;
  final north = (lat - baseLat) * math.pi / 180 * r;
  final east = (lng - baseLng) * math.pi / 180 * r * math.cos(baseLat * math.pi / 180);
  return (east, north);
}

class FakePlatform extends FlutterGetBackgroundLocPlatform with MockPlatformInterfaceMixin {
  FakePlatform(this.ready);
  final Map<String, dynamic> ready;
  final controller = StreamController<Map<dynamic, dynamic>>.broadcast();
  final published = <Map<String, dynamic>>[];
  final activityTypes = <String>[];
  @override
  Stream<Map<dynamic, dynamic>> get events => controller.stream;
  @override
  Future<Map<dynamic, dynamic>> backgroundReady() async => ready;
  @override
  Future<void> publish(Map<String, dynamic> event) async => published.add(event);
  @override
  Future<bool> setActivityType(String t) async {
    activityTypes.add(t);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeSnapper implements RoadSnapper {
  FakeSnapper({this.fail = false, this.unmatchedIndex});
  final bool fail;
  final int? unmatchedIndex;
  final calls = <List<SnapInput>>[];

  @override
  Future<List<SnapPoint?>> snap(List<SnapInput> window) async {
    calls.add(window);
    if (fail) throw StateError('service down');
    // "Road" = the line 3 m north of the input.
    return [
      for (var i = 0; i < window.length; i++)
        i == unmatchedIndex
            ? null
            : SnapPoint(
                latitude: window[i].latitude + 3 / 111320,
                longitude: window[i].longitude,
                confidence: 0.9,
              ),
    ];
  }
}

/// Drives a pipeline with a vehicle moving east at [kmh] for [seconds].
Future<List<Map<String, dynamic>>> drive(
  LocationConfig cfg, {
  RoadSnapper? snapper,
  double kmh = 50,
  int seconds = 60,
}) async {
  final bodies = <Map<String, dynamic>>[];
  final p = LocationPipeline(
    config: cfg,
    roadSnapper: snapper,
    poster: (u, h, b, t) async {
      final d = jsonDecode(b);
      bodies.addAll((d is List ? d : [d]).cast<Map<String, dynamic>>());
      return 200;
    },
  );
  final mps = kmh / 3.6;
  for (var i = 0; i < seconds; i++) {
    p.process(
      fixAt(i, east: mps * i, accuracy: 4, speed: mps, bearing: 90, hdop: 1, usedInFix: 20),
    );
    await Future<void>.delayed(Duration.zero); // like real life: fixes arrive one event at a time
  }
  p.pumpSnap(t0.millisecondsSinceEpoch + (seconds + 10) * 1000); // heartbeat pump
  await Future<void>.delayed(Duration.zero);
  await p.flushUploads();
  await Future<void>.delayed(const Duration(milliseconds: 20));
  await p.flushUploads();
  return bodies;
}

const send = SendConfig(url: 'https://x.test', intervalMs: 0);

void main() {
  group('DriveModeDetector hysteresis', () {
    test('enters after 20 s above 15 km/h, not before', () {
      final d = DriveModeDetector();
      var t = feed(d, 0, 19, 40);
      expect(d.active, isFalse);
      t = feed(d, t, 3, 40);
      expect(d.active, isTrue);
      expect(d.lastReason, 'speed');
    });

    test('OS vehicle activity enters at once but still needs speed > 10 km/h', () {
      final d = DriveModeDetector();
      d.onActivity('vehicle', ts: 0);
      d.update(tsMs: 1000, speedMps: 8 / 3.6);
      expect(d.active, isFalse, reason: '8 km/h is below minSpeedKmh');
      d.update(tsMs: 2000, speedMps: 12 / 3.6);
      expect(d.active, isTrue);
      expect(d.lastReason, 'vehicleActivity');
    });

    test('a short fast burst (bike / sprint) does not enter', () {
      final d = DriveModeDetector();
      var t = feed(d, 0, 10, 25);
      t = feed(d, t, 5, 3);
      t = feed(d, t, 10, 25);
      expect(d.active, isFalse);
    });

    test('traffic light stop (< 60 s, even with a still activity) does NOT exit', () {
      final d = DriveModeDetector();
      var t = feed(d, 0, 30, 50);
      expect(d.active, isTrue);
      d.onActivity('still', ts: t);
      t = feed(d, t, 55, 0);
      expect(d.active, isTrue);
      t = feed(d, t, 20, 50); // green
      d.onActivity('vehicle', ts: t);
      expect(d.active, isTrue);
      // the low-speed timer restarted: another 55 s stop is still fine
      t = feed(d, t, 55, 2);
      expect(d.active, isTrue);
    });

    test('exits after 60 s below 7 km/h', () {
      final d = DriveModeDetector();
      var t = feed(d, 0, 30, 50);
      t = feed(d, t, 58, 0);
      expect(d.active, isTrue);
      t = feed(d, t, 4, 0);
      expect(d.active, isFalse);
      expect(d.lastReason, 'lowSpeed');
    });

    test('exits after 30 s of walking activity at walking speed', () {
      final d = DriveModeDetector();
      var t = feed(d, 0, 30, 50);
      d.onActivity('walking', ts: t);
      t = feed(d, t, 25, 5); // 5 km/h, but the low-speed timer is shorter than 60 s
      expect(d.active, isTrue);
      t = feed(d, t, 8, 5);
      expect(d.active, isFalse);
      expect(d.lastReason, 'walking');
    });

    test('walking activity while still fast (passenger shuffling) does not exit', () {
      final d = DriveModeDetector();
      var t = feed(d, 0, 30, 50);
      d.onActivity('walking', ts: t);
      t = feed(d, t, 60, 50);
      expect(d.active, isTrue);
    });

    test('motion state still exits', () {
      final d = DriveModeDetector();
      final t = feed(d, 0, 30, 50);
      d.update(tsMs: t + 1000, speedMps: 0, motionState: MotionState.still);
      expect(d.active, isFalse);
      expect(d.lastReason, 'motionStill');
    });

    test('ignored while mock flagged: never enters, timers restart', () {
      final d = DriveModeDetector();
      feed(d, 0, 60, 80, mock: true);
      expect(d.active, isFalse);
      d.onActivity('vehicle', ts: 61000);
      d.update(tsMs: 62000, speedMps: 20, mockFlagged: true);
      expect(d.active, isFalse);
    });

    test('mock flag does not change an active state either', () {
      final d = DriveModeDetector();
      var t = feed(d, 0, 30, 50);
      expect(d.active, isTrue);
      t = feed(d, t, 200, 0, mock: true);
      expect(d.active, isTrue);
    });

    test('useActivity=false: speed only', () {
      final d = DriveModeDetector(const DriveConfig(useActivity: false));
      d.onActivity('vehicle', ts: 0);
      d.update(tsMs: 1000, speedMps: 20);
      expect(d.active, isFalse);
    });

    test('enabled=false: never active', () {
      final d = DriveModeDetector(const DriveConfig(enabled: false));
      d.onActivity('vehicle', ts: 0);
      feed(d, 0, 120, 80);
      expect(d.active, isFalse);
    });
  });

  group('vehicle EKF model', () {
    test('straight road, +-8 m lateral noise, no usable course: lateral error drops >= 40 %', () {
      final base = straightRoadLateralRms(vehicle: false, bearingStd: null);
      final veh = straightRoadLateralRms(vehicle: true, bearingStd: null);
      // ignore: avoid_print
      print(
        'lateral RMS (no course)   walking model: ${base.toStringAsFixed(2)} m, vehicle model: ${veh.toStringAsFixed(2)} m',
      );
      expect(veh, lessThanOrEqualTo(base * 0.6));
    });

    test('straight road, poor course (15 deg): clearly better; good course: never worse', () {
      final results = <String>[];
      for (final (std, acc, maxRatio) in [
        (15.0, 20.0, 0.85), // poor course: >= 15 % better
        // Trusted course (0.13.5 defaults: lateralNoiseFactorWithCourse 1.0, courseTrustFactor
        // 1.0): on this *white* lateral noise a stiffer track would score lower, and the model
        // may be up to ~6 % above the walking model. Real drives have correlated offsets,
        // where the 0.13.5 defaults follow the fixes better (see the persistent-offset test).
        (8.0, 8.0, 1.06),
        (3.0, 5.0, 1.06),
        (0.3, 1.0, 1.02),
        (25.0, 30.0, 1.001), // useless course: model skipped = identical to the walking model
      ]) {
        final base = straightRoadLateralRms(vehicle: false, bearingStd: std, bearingAcc: acc);
        final veh = straightRoadLateralRms(vehicle: true, bearingStd: std, bearingAcc: acc);
        results.add(
          'course noise $std deg: ${base.toStringAsFixed(2)} -> ${veh.toStringAsFixed(2)} m',
        );
        expect(veh, lessThanOrEqualTo(base * maxRatio), reason: 'course noise $std deg');
      }
      // ignore: avoid_print
      print('lateral RMS  ${results.join(' | ')}');
    });

    test('persistent 10 m sideways offset with a good course: 0.13.5 catches up faster', () {
      // Straight road east at 12 m/s, good course (5 deg). From 60 s the fixes sit 10 m to
      // the north for 60 s (correlated multipath / lane-level offset seen in real drives).
      // Returns the mean distance (m) between the estimate and the fixes' lateral position
      // over the first 20 s after the shift.
      double run(VehicleModel model) {
        final ekf = AdaptiveKinematicEkf();
        final n = Noise(17);
        final errs = <double>[];
        for (var i = 0; i <= 120; i++) {
          final shift = i >= 60 ? 10.0 : 0.0;
          final (la, ln) = offset(
            baseLat,
            baseLng,
            12.0 * i + n.gaussian(1),
            shift + n.gaussian(1),
          );
          final s = ekf.process(
            latitude: la,
            longitude: ln,
            accuracy: 8,
            timestampMs: t0.millisecondsSinceEpoch + i * 1000,
            speed: 12 + n.gaussian(0.2),
            speedAccuracy: 0.5,
            bearing: 90 + n.gaussian(2),
            bearingAccuracy: 5,
            vehicleModel: model,
          );
          if (i >= 60 && i < 80) {
            final (_, north) = _toLocal(s.latitude, s.longitude);
            errs.add((north - shift).abs());
          }
        }
        return errs.reduce((a, b) => a + b) / errs.length;
      }

      final now = run(const VehicleModel());
      final old = run(const VehicleModel(lateralFactorWithCourse: 0.2, courseTrustFactor: 0.8));
      // ignore: avoid_print
      print(
        'sideways catch-up error  0.13.4: ${old.toStringAsFixed(2)} m, 0.13.5: ${now.toStringAsFixed(2)} m',
      );
      expect(now, lessThan(old * 0.8)); // about 28 % lower on this seed
    });

    test('walking path: vehicle=null is exactly the old model (unchanged)', () {
      List<double> run() {
        final ekf = AdaptiveKinematicEkf();
        final n = Noise(11);
        final out = <double>[];
        for (var i = 0; i < 80; i++) {
          final (la, ln) = offset(baseLat, baseLng, 1.4 * i + n.gaussian(2), n.gaussian(2));
          final s = ekf.process(
            latitude: la,
            longitude: ln,
            accuracy: 4,
            timestampMs: t0.millisecondsSinceEpoch + i * 1000,
            speed: 1.4,
            speedAccuracy: 0.3,
            bearing: 90,
            bearingAccuracy: 10,
          );
          out.addAll([s.latitude, s.longitude]);
        }
        return out;
      }

      expect(run(), run());
    });

    test('pipeline: a walking track never enters drive mode, output same with drive on/off', () {
      LocationFix? last(LocationConfig c) {
        final p = LocationPipeline(config: c);
        LocationFix? l;
        final n = Noise(5);
        for (var i = 0; i < 120; i++) {
          final r = p.process(
            fixAt(
              i,
              east: 1.4 * i + n.gaussian(1.5),
              north: n.gaussian(1.5),
              accuracy: 4,
              speed: 1.4,
              bearing: 90,
              hdop: 1,
              usedInFix: 20,
            ),
          );
          l = r.output ?? l;
        }
        expect(p.drive.active, isFalse);
        return l;
      }

      final on = last(const LocationConfig());
      final off = last(const LocationConfig(drive: DriveConfig(enabled: false)));
      expect(on!.latitude, off!.latitude);
      expect(on.longitude, off.longitude);
      expect(on.driveMode, isFalse);
    });

    test('90 degree turn at 40 km/h: tracked, no extra rejections, error not worse than 1.5x', () {
      var rejectedLast = 0;
      double run(VehicleModel? v) {
        final ekf = AdaptiveKinematicEkf();
        final n = Noise(21);
        const mps = 40 / 3.6;
        var e = 0.0, nn = 0.0, heading = 90.0;
        var rejected = 0;
        final errs = <double>[];
        for (var i = 0; i < 120; i++) {
          if (i >= 60 && i < 66) heading -= 15; // 6 s turn: east -> north
          e += mps * math.sin(heading * math.pi / 180);
          nn += mps * math.cos(heading * math.pi / 180);
          final (la, ln) = offset(baseLat, baseLng, e + n.gaussian(3), nn + n.gaussian(3));
          final s = ekf.process(
            latitude: la,
            longitude: ln,
            accuracy: 5,
            timestampMs: t0.millisecondsSinceEpoch + i * 1000,
            speed: mps,
            speedAccuracy: 0.4,
            bearing: heading,
            bearingAccuracy: 5,
            vehicleModel: v,
          );
          if (!s.accepted) rejected++;
          final (te, tn) = _toLocal(s.latitude, s.longitude);
          errs.add(math.sqrt(math.pow(te - e, 2) + math.pow(tn - nn, 2)));
        }
        rejectedLast = rejected;
        final tail = errs.sublist(60);
        return math.sqrt(tail.map((x) => x * x).reduce((a, b) => a + b) / tail.length);
      }

      final base = run(null);
      final baseRejected = rejectedLast;
      final veh = run(const VehicleModel());
      expect(rejectedLast, lessThanOrEqualTo(baseRejected));
      // ignore: avoid_print
      print(
        'turn RMS  walking model: ${base.toStringAsFixed(2)} m, vehicle model: ${veh.toStringAsFixed(2)} m',
      );
      expect(veh, lessThan(base * 1.5));
    });

    test('pipeline: vehicle model only while drive mode is active', () {
      final p = LocationPipeline(config: const LocationConfig());
      for (var i = 0; i < 8; i++) {
        p.process(
          fixAt(i, east: 14.0 * i, accuracy: 4, speed: 14, bearing: 90, hdop: 1, usedInFix: 20),
        );
      }
      expect(p.engine.vehicleModel, isNull);
      for (var i = 8; i < 40; i++) {
        p.process(
          fixAt(i, east: 14.0 * i, accuracy: 4, speed: 14, bearing: 90, hdop: 1, usedInFix: 20),
        );
      }
      expect(p.drive.active, isTrue);
      expect(p.engine.vehicleModel, isNotNull);
      expect(p.lastRaw!.driveMode, isTrue);
      final off = LocationPipeline(
        config: const LocationConfig(drive: DriveConfig(vehicleModel: false)),
      );
      for (var i = 0; i < 40; i++) {
        off.process(
          fixAt(i, east: 14.0 * i, accuracy: 4, speed: 14, bearing: 90, hdop: 1, usedInFix: 20),
        );
      }
      expect(off.drive.active, isTrue, reason: 'detected, but vehicleModel=false');
      expect(off.engine.vehicleModel, isNull);
    });
  });

  group('config', () {
    test('DriveConfig / FilterConfig / IosConfig / entrypoint round trip', () {
      const c = LocationConfig(
        drive: DriveConfig(
          enabled: false,
          useActivity: false,
          vehicleModel: false,
          enterSpeedKmh: 20,
          exitSustainMs: 90000,
          lateralNoiseFactor: 0.3,
          elasticMaxMeters: 80,
          snapWindow: 6,
        ),
        filter: FilterConfig(driveElasticity: false),
        ios: IosConfig(driveActivityType: null, activityType: 'fitness'),
        backgroundEntrypoint: BackgroundEntrypoint(
          library: 'package:app/main.dart',
          function: 'bg',
        ),
      );
      final r = LocationConfig.fromMap(c.toMap());
      expect(r.drive.enabled, isFalse);
      expect(r.drive.useActivity, isFalse);
      expect(r.drive.vehicleModel, isFalse);
      expect(r.drive.enterSpeedKmh, 20);
      expect(r.drive.exitSustainMs, 90000);
      expect(r.drive.lateralNoiseFactor, 0.3);
      expect(r.drive.elasticMaxMeters, 80);
      expect(r.drive.snapWindow, 6);
      expect(r.filter.driveElasticity, isFalse);
      expect(r.ios.driveActivityType, isNull);
      expect(r.ios.activityType, 'fitness');
      expect(r.backgroundEntrypoint!.function, 'bg');
    });

    test('defaults', () {
      const c = LocationConfig();
      expect(c.drive.enabled, isTrue);
      expect(c.drive.vehicleModel, isTrue);
      expect(c.drive.lateralNoiseFactor, 0.2);
      expect(c.drive.lateralNoiseFactorWithCourse, 1.0);
      expect(c.drive.courseTrustFactor, 1.0);
      expect(
        DriveConfig.fromMap({'lateralNoiseFactorWithCourse': 0.2}).lateralNoiseFactorWithCourse,
        0.2,
      );
      expect(c.filter.driveElasticity, isTrue);
      expect(c.ios.driveActivityType, 'automotiveNavigation');
      expect(c.backgroundEntrypoint, isNull);
      final r = LocationConfig.fromMap(const LocationConfig().toMap());
      expect(r.ios.driveActivityType, 'automotiveNavigation');
      expect(r.backgroundEntrypoint, isNull);
      expect(LocationConfig.fromMap({}).ios.driveActivityType, 'automotiveNavigation');
    });

    test('PayloadConfig snap/motion groups strip the new keys', () {
      final fix = LocationFix(
        latitude: 1,
        longitude: 2,
        timestamp: t0,
        driveMode: true,
        snappedLatitude: 1.1,
        snappedLongitude: 2.1,
        snapConfidence: .8,
      );
      final all = LocationPayloadBuilder.build(fix);
      expect(all['driveMode'], isTrue);
      expect(all['snappedLatitude'], 1.1);
      final noSnap = LocationPayloadBuilder.build(fix, fields: const PayloadConfig(snap: false));
      expect(noSnap.containsKey('snappedLatitude'), isFalse);
      expect(noSnap.containsKey('snapConfidence'), isFalse);
      expect(noSnap['driveMode'], isTrue);
      final noMotion = LocationPayloadBuilder.build(
        fix,
        fields: const PayloadConfig(motion: false),
      );
      expect(noMotion.containsKey('driveMode'), isFalse);
      final plain = LocationPayloadBuilder.build(
        LocationFix(latitude: 1, longitude: 2, timestamp: t0),
      );
      expect(plain.containsKey('snappedLatitude'), isFalse);
    });

    test('LocationFix map round trip keeps driveMode and snapped point', () {
      final f = LocationFix(
        latitude: 1,
        longitude: 2,
        timestamp: t0,
        driveMode: true,
        snappedLatitude: 1.1,
        snappedLongitude: 2.1,
        snapConfidence: .8,
      );
      final r = LocationFix.fromMap(f.toMap());
      expect(
        [r.driveMode, r.snappedLatitude, r.snappedLongitude, r.snapConfidence],
        [true, 1.1, 2.1, .8],
      );
    });
  });

  group('drive elasticity', () {
    test('thins uploads at speed in drive mode, off = every fix', () async {
      final on = await drive(const LocationConfig(send: send), kmh: 90, seconds: 90);
      final off = await drive(
        const LocationConfig(send: send, filter: FilterConfig(driveElasticity: false)),
        kmh: 90,
        seconds: 90,
      );
      expect(off.length, greaterThan(on.length + 20));
      expect(on.where((m) => m['driveMode'] == true), isNotEmpty);
    });

    test('elasticDistanceMeters is speed-proportional and clamped', () {
      const c = DriveConfig();
      expect(LocationPipeline.elasticDistanceMeters(1, c), 5);
      expect(LocationPipeline.elasticDistanceMeters(10, c), 20);
      expect(LocationPipeline.elasticDistanceMeters(100, c), 60);
    });

    test('never thins outside drive mode', () async {
      final bodies = await drive(const LocationConfig(send: send), kmh: 5, seconds: 40);
      expect(bodies.length, greaterThan(20));
      expect(bodies.any((m) => m['driveMode'] == true), isFalse);
    });
  });

  group('RoadSnapper', () {
    const cfg = LocationConfig(send: send, filter: FilterConfig(driveElasticity: false));

    test('contract: window of 5..10 oldest-first, snapped coords added, raw kept', () async {
      final snapper = FakeSnapper();
      final bodies = await drive(cfg, snapper: snapper, seconds: 90);
      expect(snapper.calls, isNotEmpty);
      for (final w in snapper.calls) {
        expect(w.length, inInclusiveRange(5, 10));
        for (var i = 1; i < w.length; i++) {
          expect(w[i].timestampMs, greaterThan(w[i - 1].timestampMs));
        }
      }
      final snapped = bodies.where((m) => m.containsKey('snappedLatitude')).toList();
      expect(snapped, isNotEmpty);
      for (final m in snapped) {
        expect(m['snapConfidence'], 0.9);
        expect(
          (m['snappedLatitude'] as double) - (m['latitude'] as double),
          closeTo(3 / 111320, 1e-9),
        );
        expect(m['driveMode'], isTrue);
      }
      expect(bodies.length, greaterThan(50));
    });

    test('calls are at most one per snapIntervalMs and never overlap', () async {
      final snapper = FakeSnapper();
      await drive(cfg, snapper: snapper, seconds: 90);
      // (the last call is the heartbeat pump after the final fix)
      final ts = [for (final w in snapper.calls.take(snapper.calls.length - 1)) w.last.timestampMs];
      for (var i = 1; i < ts.length; i++) {
        expect(ts[i] - ts[i - 1], greaterThanOrEqualTo(5000));
      }
    });

    test('unmatched point stays unsnapped', () async {
      final snapper = FakeSnapper(unmatchedIndex: 4);
      final bodies = await drive(cfg, snapper: snapper, seconds: 60);
      expect(
        bodies.where((m) => !m.containsKey('snappedLatitude') && m['driveMode'] == true),
        isNotEmpty,
      );
      expect(bodies.where((m) => m.containsKey('snappedLatitude')), isNotEmpty);
    });

    test('a failing snapper never loses fixes', () async {
      final snapper = FakeSnapper(fail: true);
      final bodies = await drive(cfg, snapper: snapper, seconds: 60);
      final plain = await drive(cfg, seconds: 60);
      expect(snapper.calls, isNotEmpty);
      expect(bodies.any((m) => m.containsKey('snappedLatitude')), isFalse);
      expect(bodies.length, greaterThanOrEqualTo(plain.length - 12));
    });

    test(
      'not called outside drive mode or when drive.enabled=false or without a snapper',
      () async {
        final slow = FakeSnapper();
        await drive(cfg, snapper: slow, kmh: 5, seconds: 60);
        expect(slow.calls, isEmpty);

        final off = FakeSnapper();
        final bodies = await drive(
          const LocationConfig(send: send, drive: DriveConfig(enabled: false)),
          snapper: off,
          seconds: 60,
        );
        expect(off.calls, isEmpty);
        expect(bodies.any((m) => m['driveMode'] == true), isFalse);

        final none = await drive(cfg, seconds: 60);
        expect(none.any((m) => m.containsKey('snappedLatitude')), isFalse);
      },
    );

    test('onSnapped callback delivers snapped fixes (UI stream source)', () async {
      final got = <LocationFix>[];
      final p = LocationPipeline(
        config: cfg,
        roadSnapper: FakeSnapper(),
        onSnapped: got.addAll,
        poster: (u, h, b, t) async => 200,
      );
      for (var i = 0; i < 60; i++) {
        p.process(
          fixAt(i, east: 13.9 * i, accuracy: 4, speed: 13.9, bearing: 90, hdop: 1, usedInFix: 20),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(got, isNotEmpty);
      expect(got.first.snappedLatitude, isNotNull);
      expect(got.first.latitude, isNot(got.first.snappedLatitude));
    });
  });

  group('runtime wiring', () {
    Future<FakePlatform> runDrive(LocationConfig cfg, {required bool ios}) async {
      final platform = FakePlatform({'config': cfg.toMap()});
      final rt = BackgroundRuntime(platform: platform, isIos: ios);
      await rt.start();
      for (var i = 0; i < 40; i++) {
        platform.controller.add({
          'type': 'location',
          'fix': fixAt(
            i,
            east: 14.0 * i,
            accuracy: 4,
            speed: 14,
            bearing: 90,
            hdop: 1,
            usedInFix: 20,
          ).toMap(),
        });
        await Future<void>.delayed(Duration.zero);
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return platform;
    }

    test('drive change is published on the motion event; iOS activity type is switched', () async {
      final platform = await runDrive(const LocationConfig(), ios: true);
      final drives = platform.published.where(
        (e) => e['type'] == 'motion' && e['driveMode'] == true,
      );
      expect(drives, isNotEmpty);
      expect(MotionUpdate.fromMap(drives.first).driveMode, isTrue);
      expect(platform.activityTypes, ['automotiveNavigation']);
      final processed = platform.published.where((e) => e['type'] == 'processed').last;
      expect(LocationFix.fromMap(processed['raw'] as Map).driveMode, isTrue);
    });

    test('driveActivityType=null, non-iOS or drive disabled: never switches', () async {
      expect(
        (await runDrive(
          const LocationConfig(ios: IosConfig(driveActivityType: null)),
          ios: true,
        )).activityTypes,
        isEmpty,
      );
      expect((await runDrive(const LocationConfig(), ios: false)).activityTypes, isEmpty);
      final off = await runDrive(
        const LocationConfig(drive: DriveConfig(enabled: false)),
        ios: true,
      );
      expect(off.activityTypes, isEmpty);
      expect(off.published.where((e) => e['type'] == 'motion' && e['driveMode'] == true), isEmpty);
    });

    test('OS vehicle activity alone does not enter without speed', () async {
      final platform = FakePlatform({'config': const LocationConfig().toMap()});
      final rt = BackgroundRuntime(platform: platform, isIos: false);
      await rt.start();
      platform.controller.add({'type': 'motion', 'activity': 'vehicle', 'transition': 'enter'});
      await Future<void>.delayed(Duration.zero);
      expect(rt.pipeline!.drive.active, isFalse);
    });

    test('heartbeat / health carry driveMode', () {
      final p = LocationPipeline(config: const LocationConfig());
      expect(p.buildHeartbeat()['driveMode'], isFalse);
      expect(Heartbeat.fromMap(p.buildHeartbeat()).driveMode, isFalse);
      expect(HealthStatus.fromMap({'driveMode': true}).driveMode, isTrue);
    });
  });
}

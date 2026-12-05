// 0.13.5 fixes from the 3 Dec field run: start-only start-in-still (A), split Doppler accuracy caps (B),
// fast warm-up at session start, motion-trail hop credit and the gap bridge.
// The "3 Dec log" group replays short windows of a real drive as synthetic
// Eiffel Tower offsets (test/replay/field_20261203_eiffel.json, no real coordinates).
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

int _ms(num s) => t0.add(Duration(milliseconds: (s * 1000).round())).millisecondsSinceEpoch;

/// Feeds [tracker] a drive (vehicle activity, Doppler 10 m/s) for [driveS] seconds,
/// then a stop (still activity, quiet IMU, Doppler 0 m/s) until [endS].
void _driveThenStop(MotionTracker m, {int driveS = 60, int endS = 400}) {
  for (var s = 0; s <= endS; s++) {
    final ts = _ms(s);
    final driving = s < driveS;
    if (s % 10 == 0) {
      m.onActivity(driving ? 'vehicle' : 'still', ts: ts, confidence: driving ? 95 : 100);
    }
    m.onImu(rms: driving ? 1.2 : 0.05, samples: 20, ts: ts);
    m.onSpeed(driving ? 10.0 : 0.0, 0.3, ts: ts);
  }
}

void main() {
  group('A: start-in-still is start-only', () {
    test('a mid-trip stop stays moving until stopTimeoutMs', () {
      final m = MotionTracker();
      expect(const MotionConfig().startupStillStartOnly, isTrue);
      _driveThenStop(m, endS: 60 + 170);
      expect(m.tripMotionSeen, isTrue);
      expect(m.startupStillActive, isFalse);
      expect(m.state(_ms(60 + 170)), MotionState.moving);
      final m2 = MotionTracker();
      _driveThenStop(m2, endS: 60 + 185);
      expect(m2.state(_ms(60 + 185)), MotionState.still);
      expect(m2.startupStillActive, isFalse);
    });

    test('startupStillStartOnly: false restores the pre-fix mid-trip shortcut', () {
      final m = MotionTracker(const MotionConfig(startupStillStartOnly: false));
      _driveThenStop(m, endS: 60 + 10);
      expect(m.startupStillActive, isTrue);
      expect(m.state(_ms(70)), MotionState.still);
    });

    test('start-in-still still works at session start, even after a Start-button pickup', () {
      final m = MotionTracker();
      for (var s = 0; s <= 8; s++) {
        final ts = _ms(s);
        // Strong IMU for the first two windows (phone picked up to press Start).
        m.onImu(rms: s < 2 ? 3.0 : 0.05, samples: 20, ts: ts);
        if (s >= 2) m.onActivity('still', ts: ts, confidence: 100);
      }
      expect(m.tripMotionSeen, isFalse);
      expect(m.startupStillActive, isTrue);
      expect(m.state(_ms(8)), MotionState.still);
    });

    test('config map round trip', () {
      final c = MotionConfig.fromMap(
        const MotionConfig(startupStillStartOnly: false, gnssStillSpeedMaxAccuracyMps: 0.7).toMap(),
      );
      expect(c.startupStillStartOnly, isFalse);
      expect(c.gnssStillSpeedMaxAccuracyMps, 0.7);
      expect(MotionConfig.fromMap(const {}).startupStillStartOnly, isTrue);
      expect(MotionConfig.fromMap(const {}).gnssStillSpeedMaxAccuracyMps, 1.0);
    });
  });

  group('B: split Doppler accuracy caps', () {
    test('a 0 m/s fix at +/-1.4 is not a still vote; at +/-0.8 it is', () {
      final m = MotionTracker();
      for (var s = 0; s < 5; s++) {
        m.onSpeed(0.0, 1.4, ts: _ms(s));
      }
      expect(m.gnssStill, isFalse);
      for (var s = 5; s < 10; s++) {
        m.onSpeed(0.0, 0.8, ts: _ms(s));
      }
      expect(m.gnssStill, isTrue);
    });

    test('a 3.8 m/s fix at +/-1.4 still counts as moving (motion cap 1.5)', () {
      final m = MotionTracker();
      for (var s = 0; s < 4; s++) {
        m.onSpeed(3.8, 1.4, ts: _ms(s));
      }
      expect(m.gnssMoving, isTrue);
    });

    test('equal caps restore the 0.13.4 still vote', () {
      final m = MotionTracker(const MotionConfig(gnssStillSpeedMaxAccuracyMps: 1.5));
      for (var s = 0; s < 5; s++) {
        m.onSpeed(0.0, 1.4, ts: _ms(s));
      }
      expect(m.gnssStill, isTrue);
      const c = MotionConfig();
      expect(c.isUsableDopplerStillSpeed(0.2, 1.0), isTrue);
      expect(c.isUsableDopplerStillSpeed(0.2, 1.01), isFalse);
      expect(c.isUsableDopplerStillSpeed(0.6, 0.3), isFalse); // not below gnssStillSpeedMps
      expect(c.isUsableDopplerStillSpeed(null, 0.3), isFalse);
    });
  });

  group('fast warm-up at session start', () {
    LocationFilterEngine engine({double fast = 10}) => LocationFilterEngine(
      config: FilterConfig(warmUpFastAccuracyMeters: fast),
      motionConfig: const MotionConfig(startupStillEnabled: false),
    );

    test('two agreeing accurate fixes publish at the second fix', () {
      final e = engine();
      expect(e.process(fixAt(0, accuracy: 4)).decision, FilterDecision.warmingUp);
      expect(e.process(fixAt(1, east: 1, accuracy: 4)).decision, FilterDecision.accepted);
    });

    test('a lone accurate fix, disagreeing fixes or a disabled rule keep the full warm-up', () {
      final a = engine();
      a.process(fixAt(0, accuracy: 4));
      expect(a.process(fixAt(1, accuracy: 14)).decision, FilterDecision.warmingUp);
      final b = engine();
      b.process(fixAt(0, accuracy: 4));
      expect(b.process(fixAt(1, east: 30, accuracy: 4)).decision, FilterDecision.warmingUp);
      final c = engine(fast: 0);
      c.process(fixAt(0, accuracy: 4));
      expect(c.process(fixAt(1, accuracy: 4)).decision, FilterDecision.warmingUp);
    });

    test('after a gap reset the normal warm-up applies', () {
      final e = engine();
      for (var i = 0; i < 6; i++) {
        e.process(fixAt(i, accuracy: 4));
      }
      expect(e.process(fixAt(300, accuracy: 4)).decision, FilterDecision.warmingUp);
      expect(e.process(fixAt(301, accuracy: 4)).decision, FilterDecision.warmingUp);
    });
  });

  group('gap bridge', () {
    double drive({required bool bridge, required double resumeSpeed}) {
      final e = LocationFilterEngine(
        config: FilterConfig(ekfEnabled: false, odometerBridgeGap: bridge),
        motionConfig: const MotionConfig(handJitterEnabled: false, startupStillEnabled: false),
        indoor: const IndoorConfig(enabled: false),
      );
      for (var i = 0; i < 40; i++) {
        e.motion.onActivity('in_vehicle', ts: _ms(i), confidence: 90);
        e.process(
          fixAt(
            i,
            east: 10.0 * i,
            speed: 10,
            speedAccuracy: 0.3,
            imuRms: 1.2,
            imuSamples: 20,
            accuracy: 3,
          ),
        );
      }
      final before = e.odometer;
      // 90 s without fixes (tunnel), 900 m further on.
      for (var k = 0; k < 10; k++) {
        final s = 129 + k;
        e.motion.onActivity('in_vehicle', ts: _ms(s), confidence: 90);
        e.process(
          fixAt(
            s,
            east: 390 + 900 + resumeSpeed * k,
            speed: resumeSpeed,
            speedAccuracy: 0.3,
            imuRms: 1.2,
            imuSamples: 20,
            accuracy: 3,
          ),
        );
      }
      return e.odometer - before;
    }

    test('a drive through a 90 s gap is credited (straight line, after confirmation)', () {
      expect(drive(bridge: true, resumeSpeed: 10), greaterThan(900));
      expect(drive(bridge: false, resumeSpeed: 10), lessThan(200));
    });

    test('no moving Doppler after the gap: nothing is bridged', () {
      expect(drive(bridge: true, resumeSpeed: 0), lessThan(50));
    });
  });

  group('3 Dec log (synthetic offsets)', () {
    final data = jsonDecode(
      File('test/replay/field_20261203_eiffel.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    Map<String, dynamic> win(String name) =>
        (data['windows'] as List).cast<Map<String, dynamic>>().firstWhere((w) => w['name'] == name);

    /// Replays a window through the Balanced pipeline. Returns per raw fix:
    /// (t_s, published?, east, north, odometer, motion state).
    List<(double, bool, double, double, double, MotionState)> run(
      String name, {
      FilterConfig Function(FilterConfig)? filter,
      MotionConfig Function(MotionConfig)? motion,
    }) {
      final base = LocationConfig.forPreset(TrackingPreset.balanced);
      final p = LocationPipeline(
        config: base.copyWith(
          filter: filter == null ? base.filter : filter(base.filter),
          motion: motion == null ? base.motion : motion(base.motion),
        ),
      );
      final w = win(name);
      final evs = (w['events'] as List).cast<Map<String, dynamic>>();
      var ev = 0;
      final out = <(double, bool, double, double, double, MotionState)>[];
      for (final f in (w['fixes'] as List).cast<Map<String, dynamic>>()) {
        final t = (f['t_s'] as num).toDouble();
        while (ev < evs.length && (evs[ev]['t_s'] as num) <= t) {
          final e = evs[ev++];
          p.engine.motion.onActivity(
            e['activity'] as String,
            ts: _ms(e['t_s'] as num),
            confidence: e['confidence'] as int?,
          );
        }
        final speed = (f['speed'] as num?)?.toDouble();
        final r = p.process(
          fixAt(
            t,
            east: (f['east'] as num).toDouble(),
            north: (f['north'] as num).toDouble(),
            accuracy: (f['accuracy'] as num?)?.toDouble() ?? 50,
            speed: speed,
            speedAccuracy: (f['speedAcc'] as num?)?.toDouble() ?? (speed == null ? null : 0.5),
            bearing: (f['heading'] as num?)?.toDouble(),
            imuRms: (f['imuRms'] as num?)?.toDouble(),
            imuSamples: 20,
          ),
        );
        final o = r.emitted;
        var east = double.nan, north = double.nan;
        if (o != null) {
          // Back to metres from the landmark.
          north = (o.latitude - baseLat) * 6371008.8 * math.pi / 180;
          east =
              (o.longitude - baseLng) *
              6371008.8 *
              math.pi /
              180 *
              math.cos(baseLat * math.pi / 180);
        }
        out.add((t, o != null, east, north, p.engine.odometer, p.engine.motion.state(_ms(t))));
      }
      return out;
    }

    MotionConfig old(MotionConfig m) => MotionConfig.fromMap({
      ...m.toMap(),
      'startupStillStartOnly': false,
      'gnssStillSpeedMaxAccuracyMps': m.gnssSpeedMaxAccuracyMps,
    });
    FilterConfig oldF(FilterConfig f) => FilterConfig.fromMap({
      ...f.toMap(),
      'warmUpFastAccuracyMeters': 0,
      'odometerHopMotionTrail': false,
      'odometerBridgeGap': false,
    });

    double odoBetween(
      List<(double, bool, double, double, double, MotionState)> r,
      double a,
      double b,
    ) {
      double at(double t) => r.lastWhere((x) => x.$1 <= t, orElse: () => r.first).$5;
      return at(b) - at(a);
    }

    /// Seconds after [from] at which a published point is 20 m from the last
    /// published point before [from].
    double departure(List<(double, bool, double, double, double, MotionState)> r, double from) {
      final pub = r.where((x) => x.$2).toList();
      final anchor = pub.lastWhere((x) => x.$1 < from);
      for (final x in pub.where((x) => x.$1 >= from)) {
        final d =
            ((x.$3 - anchor.$3) * (x.$3 - anchor.$3) + (x.$4 - anchor.$4) * (x.$4 - anchor.$4));
        if (d >= 400) return x.$1 - from;
      }
      return double.infinity;
    }

    test('11:49 stop: no longer still 1 s after stopping (bug A)', () {
      // Window starts 11:47:30; the stop begins ~85 s in (11:48:55).
      final now = run('stop_1149_dep_1154');
      final before = run('stop_1149_dep_1154', motion: old);
      bool stillBy(List<(double, bool, double, double, double, MotionState)> r, double t) =>
          r.any((x) => x.$1 <= t && x.$6 == MotionState.still);
      expect(
        stillBy(before, 85 + 30),
        isTrue,
        reason: 'the field build went still ~1 s after the stop',
      );
      expect(stillBy(now, 85 + 150), isFalse, reason: 'stays moving until stopTimeoutMs');
    });

    test('11:54 short leg: the release hop is credited on a Doppler trail', () {
      // 11:54:23-11:55:16 = 413-466 s into the window; reference 171.8 m.
      final now = odoBetween(run('stop_1149_dep_1154'), 413, 466);
      final before = odoBetween(run('stop_1149_dep_1154', filter: oldF), 413, 466);
      expect(before, lessThan(140));
      expect(now, greaterThan(150));
      expect(now, lessThan(190));
    });

    test('12:53 creep of 50 m between sparse fixes is credited', () {
      // 12:53:01-12:53:45 = 781-825 s into the window.
      final now = odoBetween(run('creep_1253'), 781, 825);
      final before = odoBetween(run('creep_1253', filter: oldF), 781, 825);
      expect(now - before, greaterThan(40));
    });

    test('13:29:45 and 13:46:56 departures leave the stop sooner (bug B)', () {
      final d29 = departure(run('dep_1329'), 195);
      final d29old = departure(run('dep_1329', motion: old), 195);
      final d46 = departure(run('dep_1346'), 146);
      final d46old = departure(run('dep_1346', motion: old), 146);
      expect(d29, lessThan(d29old - 10));
      expect(d46, lessThan(d46old - 10));
    });

    test('session start: first published point with the second accurate fix', () {
      final r = run('start');
      final r0 = run('start', filter: oldF);
      final first = r.firstWhere((x) => x.$2).$1 - r.first.$1;
      final first0 = r0.firstWhere((x) => x.$2).$1 - r0.first.$1;
      expect(first, lessThanOrEqualTo(1.1));
      expect(first0, greaterThanOrEqualTo(2.9));
    });
  });
}

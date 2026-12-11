// 0.13.5 fixes from the 4 Dec field run: anchored low power waits
// (anchoredLowPowerDelayMs), high accuracy on an anchor-exit fix or the first
// moving Doppler (highAccuracyOnAnchorExit / highAccuracyOnMovingDoppler), a
// creep held by the anchor is credited across a gap (odometerHopTrailStepMaxMs
// + gap bridge), and the 12 m fast warm-up default.
// The "4 Dec log" group replays two short windows of a real drive as synthetic
// Eiffel Tower offsets (test/replay/field_20261204_eiffel.json, no real coordinates).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

int _ms(num s) => t0.add(Duration(milliseconds: (s * 1000).round())).millisecondsSinceEpoch;

typedef _Row = ({double t, bool published, double odometer, MotionState state, String power});

void main() {
  final data = jsonDecode(
    File('test/replay/field_20261204_eiffel.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  Map<String, dynamic> win(String name) =>
      (data['windows'] as List).cast<Map<String, dynamic>>().firstWhere((w) => w['name'] == name);

  /// Replays a window through the Balanced pipeline; per raw fix: time, published,
  /// odometer, motion state and the low-power decision after the fix.
  List<_Row> run(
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
    final out = <_Row>[];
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
      out.add((
        t: t,
        published: r.emitted != null,
        odometer: p.engine.odometer,
        state: p.engine.motion.state(_ms(t)),
        power: p.lowPowerDecision(_ms(t)).reason,
      ));
    }
    return out;
  }

  _Row at(List<_Row> r, double t) => r.lastWhere((x) => x.t <= t + 0.01, orElse: () => r.first);
  double odoBetween(List<_Row> r, double a, double b) => at(r, b).odometer - at(r, a).odometer;

  FilterConfig oldTrail(FilterConfig f) =>
      FilterConfig.fromMap({...f.toMap(), 'odometerHopTrailStepMaxMs': 30000});
  MotionConfig oldPower(MotionConfig m) => MotionConfig.fromMap({
    ...m.toMap(),
    'anchoredLowPowerDelayMs': 0,
    'highAccuracyOnAnchorExit': false,
    'highAccuracyOnMovingDoppler': false,
  });

  group('defaults', () {
    test('new options, defaults and round trip', () {
      const m = MotionConfig();
      expect(m.anchoredLowPowerDelayMs, 90000);
      expect(m.highAccuracyOnAnchorExit, isTrue);
      expect(m.highAccuracyOnMovingDoppler, isTrue);
      expect(m.highAccuracyBoostMinSpeedMps, 2.0);
      expect(m.highAccuracyBoostMs, 30000);
      const f = FilterConfig();
      expect(f.odometerHopTrailStepMaxMs, 5000);
      expect(f.warmUpFastAccuracyMeters, 12.0);
      final m2 = MotionConfig.fromMap(
        const MotionConfig(
          anchoredLowPowerDelayMs: 45000,
          highAccuracyOnAnchorExit: false,
          highAccuracyOnMovingDoppler: false,
          highAccuracyBoostMinSpeedMps: 3.5,
          highAccuracyBoostMs: 12000,
        ).toMap(),
      );
      expect(m2.anchoredLowPowerDelayMs, 45000);
      expect(m2.highAccuracyOnAnchorExit, isFalse);
      expect(m2.highAccuracyOnMovingDoppler, isFalse);
      expect(m2.highAccuracyBoostMinSpeedMps, 3.5);
      expect(m2.highAccuracyBoostMs, 12000);
      expect(
        FilterConfig.fromMap(const FilterConfig(odometerHopTrailStepMaxMs: 9000).toMap())
            .odometerHopTrailStepMaxMs,
        9000,
      );
    });
  });

  group('fast warm-up 12 m default', () {
    LocationFilterEngine engine() =>
        LocationFilterEngine(motionConfig: const MotionConfig(startupStillEnabled: false));

    test('two agreeing 11 m fixes publish at the second fix', () {
      final e = engine();
      expect(e.process(fixAt(0, accuracy: 11)).decision, FilterDecision.warmingUp);
      expect(e.process(fixAt(1, east: 2, accuracy: 11)).decision, FilterDecision.accepted);
    });

    test('13 m fixes, or 11 m fixes more than 3 s apart, keep the full warm-up', () {
      final a = engine();
      a.process(fixAt(0, accuracy: 13));
      expect(a.process(fixAt(1, accuracy: 13)).decision, FilterDecision.warmingUp);
      final b = engine();
      b.process(fixAt(0, accuracy: 11));
      expect(b.process(fixAt(3.4, accuracy: 11)).decision, FilterDecision.warmingUp);
    });
  });

  group('moving-Doppler sample (MotionTracker)', () {
    test('one usable sample is recorded, the state does not change', () {
      final m = MotionTracker();
      m.onActivity('still', ts: _ms(0), confidence: 100);
      for (var s = 0; s < 200; s++) {
        m.onImu(rms: 0.05, samples: 20, ts: _ms(s));
        m.onSpeed(0.0, 0.3, ts: _ms(s));
      }
      expect(m.state(_ms(199)), MotionState.still);
      // 0.13.6 speed-evidence gate: a single sample needs IMU motion on the same
      // fix (the real 21:39:34 WIB sample had IMU 0.345).
      m.onImu(rms: 0.35, samples: 20, ts: _ms(214));
      m.onSpeed(2.2, 1.5, ts: _ms(214));
      expect(m.lastMovingDopplerTs, _ms(214));
      expect(m.state(_ms(214)), MotionState.still);
    });

    test('walking-pace or inaccurate speeds are not recorded', () {
      final m = MotionTracker();
      m.onSpeed(1.4, 0.3, ts: _ms(1)); // below highAccuracyBoostMinSpeedMps
      m.onSpeed(2.5, 2.0, ts: _ms(2)); // accuracy above the cap, ratio < 3
      expect(m.lastMovingDopplerTs, isNull);
    });
  });

  group('low-power decision (LocationPipeline.lowPowerDecision)', () {
    /// A parked phone: still activity, quiet IMU, Doppler 0, 1 Hz fixes from [from] to [to].
    void park(LocationPipeline p, int from, int to) {
      for (var i = from; i < to; i++) {
        p.process(
          fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20, accuracy: 4),
        );
      }
    }

    LocationPipeline pipeline([MotionConfig m = const MotionConfig()]) {
      final p = LocationPipeline(config: LocationConfig(motion: m));
      p.engine.motion.onActivity('still', ts: _ms(0));
      return p;
    }

    test('anchored low power only after anchoredLowPowerDelayMs (90 s)', () {
      final p = pipeline();
      park(p, 1, 40);
      expect(p.engine.isAnchored, isTrue);
      expect(p.motion.state(_ms(39)), isNot(MotionState.still));
      expect(p.lowPowerDecision(_ms(39)).lowPower, isFalse);
      park(p, 40, 140);
      final d = p.lowPowerDecision(_ms(139));
      expect(d.lowPower, isTrue);
      expect(d.reason, 'anchored');
      final q = pipeline(const MotionConfig(anchoredLowPowerDelayMs: 0));
      park(q, 1, 40);
      expect(q.lowPowerDecision(_ms(39)).reason, 'anchored');
    });

    test('a fix outside the anchor raises high accuracy for highAccuracyBoostMs', () {
      final p = pipeline();
      park(p, 1, 140);
      expect(p.lowPowerDecision(_ms(139)).lowPower, isTrue);
      // One fix 40 m away (still rejected by the anchor hold), then back at the spot.
      p.process(
        fixAt(
          150,
          east: 40,
          speed: 0,
          speedAccuracy: 0.3,
          imuRms: 0.05,
          imuSamples: 20,
          accuracy: 4,
        ),
      );
      expect(p.engine.isAnchored, isTrue);
      expect(p.lowPowerDecision(_ms(150)).reason, 'boost:anchorExit');
      expect(p.lowPowerDecision(_ms(150)).lowPower, isFalse);
      park(p, 151, 185);
      expect(p.lowPowerDecision(_ms(184)).lowPower, isTrue);
      final off = pipeline(const MotionConfig(highAccuracyOnAnchorExit: false));
      park(off, 1, 140);
      off.process(
        fixAt(
          150,
          east: 40,
          speed: 0,
          speedAccuracy: 0.3,
          imuRms: 0.05,
          imuSamples: 20,
          accuracy: 4,
        ),
      );
      expect(off.lowPowerDecision(_ms(150)).lowPower, isTrue);
    });

    test('one moving Doppler while still: high accuracy, still state, 0 m, pinned', () {
      final p = pipeline();
      park(p, 1, 240);
      expect(p.motion.state(_ms(239)), MotionState.still);
      final odo = p.engine.odometer;
      final r = p.process(
        fixAt(
          254,
          east: 3,
          speed: 2.2,
          speedAccuracy: 1.5,
          imuRms: 0.3,
          imuSamples: 20,
          accuracy: 4,
        ),
      );
      expect(p.motion.state(_ms(254)), MotionState.still);
      expect(p.lowPowerDecision(_ms(254)).reason, 'boost:movingDoppler');
      expect(p.engine.odometer, odo);
      expect(r.emitted?.stationary ?? true, isTrue);
      // The boost ends after highAccuracyBoostMs without more moving samples.
      expect(p.lowPowerDecision(_ms(254 + 31)).lowPower, isTrue);
      final off = pipeline(const MotionConfig(highAccuracyOnMovingDoppler: false));
      park(off, 1, 240);
      off.process(
        fixAt(
          254,
          east: 3,
          speed: 2.2,
          speedAccuracy: 1.5,
          imuRms: 0.3,
          imuSamples: 20,
          accuracy: 4,
        ),
      );
      expect(off.lowPowerDecision(_ms(254)).lowPower, isTrue);
    });
  });

  group('gap bridge with a creep held by the anchor (synthetic)', () {
    /// Drive east, stop and anchor; at [creepS] one raw fix 33 m on at 5.2 m/s
    /// (rejected by the anchor hold), at +13 s one 78 m on, a 62 s gap, then the
    /// car stands at the new spot (IMU levels as logged on 4 Dec 21:04-21:06).
    /// [creepSpeed] null = a bad fix without Doppler.
    double run({double? creepSpeed = 5.2, double creepEast = 33, int stepMaxMs = 5000}) {
      final e = LocationFilterEngine(
        config: FilterConfig(odometerHopTrailStepMaxMs: stepMaxMs),
        motionConfig: const MotionConfig(handJitterEnabled: false, startupStillEnabled: false),
      );
      var east = 0.0;
      for (var i = 0; i < 30; i++) {
        e.motion.onActivity('in_vehicle', ts: _ms(i), confidence: 90);
        e.process(
          fixAt(
            i,
            east: east,
            speed: 10,
            speedAccuracy: 0.3,
            imuRms: 1.2,
            imuSamples: 20,
            accuracy: 3,
          ),
        );
        east += 10;
      }
      final stop = east;
      for (var i = 30; i < 90; i++) {
        e.motion.onActivity('still', ts: _ms(i), confidence: 100);
        e.process(
          fixAt(
            i,
            east: stop,
            speed: 0,
            speedAccuracy: 0.3,
            imuRms: 0.05,
            imuSamples: 20,
            accuracy: 3,
          ),
        );
      }
      expect(e.isAnchored, isTrue);
      final before = e.odometer;
      // Low-power cadence: 18 s, then 13 s.
      e.process(
        fixAt(
          108,
          east: stop + creepEast,
          speed: creepSpeed,
          speedAccuracy: creepSpeed == null ? null : 1.8,
          imuRms: 0.58,
          imuSamples: 20,
          accuracy: 3.9,
        ),
      );
      e.process(
        fixAt(
          121,
          east: stop + 78,
          speed: 0,
          speedAccuracy: 0.5,
          imuRms: 0.73,
          imuSamples: 20,
          accuracy: 5.7,
        ),
      );
      for (var i = 183; i < 205; i++) {
        e.process(
          fixAt(
            i,
            east: stop + 80,
            speed: 0,
            speedAccuracy: 0.3,
            imuRms: 0.4, // engine idling (4 Dec: 0.31-0.43): not IMU-still
            imuSamples: 20,
            accuracy: 3,
          ),
        );
      }
      return e.odometer - before;
    }

    test('a Doppler-consistent creep before the gap is credited (straight line)', () {
      final d = run();
      expect(d, greaterThan(70));
      expect(d, lessThan(90));
    });

    test('the pre-0.13.5 30 s step rule refuses it', () {
      expect(run(stepMaxMs: 30000), lessThan(5));
    });

    test('a lone bad fix without Doppler is not credited', () {
      expect(run(creepSpeed: null), lessThan(5));
    });

    test('a 1.5 km bad fix with a moving Doppler is not credited', () {
      // 1.5 km in 18 s is beyond what 5.2 m/s can cover: not trail evidence.
      expect(run(creepEast: 1500), lessThan(5));
    });
  });

  group('4 Dec log (synthetic offsets)', () {
    // creep_2104 starts 21:02:30 WIB: stop 21:04:16 (t 106), last 1 Hz fix 21:04:37
    // (t 127.2), creep fix 21:04:55 (t 145.2), 21:05:08 (t 158.9), gap until 21:06:10 (t 220.2).
    // The fixes keep the live low-power cadence, so only the odometer is tested here.
    test('21:04-21:06 creep (~80 m, Competitor A logged it) is credited after the gap', () {
      final r = run('creep_2104');
      final old = run('creep_2104', filter: oldTrail);
      final gained = odoBetween(r, 127.2, 240);
      expect(gained, greaterThan(70));
      expect(gained, lessThan(90));
      expect(odoBetween(old, 127.2, 240), lessThan(5));
    });

    // dep_2139 starts 21:33:00 WIB: stop 21:33:29, still (locked) by 21:39,
    // first moving fix 21:39:34 (t 394.2) at the 14 s still cadence.
    test('21:39:34 first moving Doppler: high accuracy at once, state stays still, 0 m', () {
      final r = run('dep_2139');
      final f = at(r, 394.2);
      expect(f.state, MotionState.still);
      expect(f.power, 'boost:movingDoppler');
      expect(odoBetween(r, 60, 394.2), 0);
      final old = run('dep_2139', motion: oldPower);
      expect(at(old, 394.2).power, 'still');
    });
  });
}

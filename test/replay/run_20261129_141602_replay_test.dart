// Synthetic Eiffel Tower replay of private run 20261129_141602: a short walk, then
// the phone lying on a running treadmill (truly stationary, but vibrating) with
// still-probe GNSS re-acquisitions, then a real walk away at the end.
// The fixture stores east/north offsets only — never real coordinates.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_utils.dart';

/// Phone placed on the treadmill (14:17:45 WIB in the source run).
const _stillFromS = 98.0;

/// Phone picked up for the real walk (14:29:44 WIB in the source run).
const _stillToS = 821.0;

void main() {
  late List<LocationFix> raw;
  late List<Map<String, dynamic>> events;

  setUpAll(() {
    final file = File('test/replay/run_20261129_141602_eiffel.json');
    expect(file.existsSync(), isTrue, reason: 'replay fixture must be checked in');
    final map = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    expect(map['landmark'], 'Eiffel Tower');
    expect(map['source_run_id'], '20261129_141602');
    final fixes = (map['fixes'] as List).cast<Map<String, dynamic>>();
    events = (map['events'] as List? ?? const []).cast<Map<String, dynamic>>();
    raw = [
      for (final f in fixes)
        fixAt(
          (f['t_s'] as num).toDouble(),
          east: (f['east'] as num).toDouble(),
          north: (f['north'] as num).toDouble(),
          accuracy: (f['accuracy'] as num?)?.toDouble() ?? 15,
          speed: (f['speed'] as num?)?.toDouble(),
          imuRms: (f['imuRms'] as num?)?.toDouble() ?? 0.05,
          imuSamples: 20,
        ),
    ];
  });

  ({double odoStill, double odoEnd, double pathStill, LocationFilterEngine e, List<String> wakes})
  replay({FilterConfig filter = const FilterConfig(), MotionConfig motion = const MotionConfig()}) {
    final e = LocationFilterEngine(config: filter, motionConfig: motion);
    var ev = 0;
    double? odoAtStillStart;
    double? odoAtStillEnd;
    LocationFix? lastPublished;
    var pathStill = 0.0;
    final wakes = <String>[];
    var wakeSeen = 0;
    for (final fix in raw) {
      final tSec = (fix.timestamp.millisecondsSinceEpoch - t0.millisecondsSinceEpoch) / 1000.0;
      while (ev < events.length && (events[ev]['t_s'] as num).toDouble() <= tSec) {
        final m = events[ev++];
        final a = m['activity'] as String?;
        if (m['type'] == 'motion' && a != null && a != 'unknown') {
          e.motion.onActivity(
            a,
            ts: t0
                .add(Duration(milliseconds: ((m['t_s'] as num).toDouble() * 1000).round()))
                .millisecondsSinceEpoch,
            confidence: m['activityConfidence'] as int?,
          );
        }
      }
      if (odoAtStillStart == null && tSec >= _stillFromS) odoAtStillStart = e.odometer;
      if (odoAtStillEnd == null && tSec >= _stillToS) odoAtStillEnd = e.odometer;
      final r = e.process(fix);
      if (e.motion.wakeCount != wakeSeen) {
        wakeSeen = e.motion.wakeCount;
        wakes.add('${tSec.toStringAsFixed(1)}s:${e.motion.lastWakeSource}');
      }
      final out = r.emitted;
      if (out == null) continue;
      if (lastPublished != null && tSec > _stillFromS && tSec < _stillToS) {
        pathStill += haversineMeters(
          lastPublished.latitude,
          lastPublished.longitude,
          out.latitude,
          out.longitude,
        );
      }
      lastPublished = out;
    }
    return (
      odoStill: (odoAtStillEnd ?? e.odometer) - (odoAtStillStart ?? 0),
      odoEnd: e.odometer,
      pathStill: pathStill,
      e: e,
      wakes: wakes,
    );
  }

  test('141602 treadmill: odometer stays ~0 while the phone lies still on the treadmill', () {
    final r = replay();
    // ignore: avoid_print
    print(
      '0.13.1 defaults: odometer during still ${r.odoStill.toStringAsFixed(1)} m, '
      'published path during still ${r.pathStill.toStringAsFixed(1)} m, '
      'total ${r.odoEnd.toStringAsFixed(1)} m, wakes ${r.wakes}',
    );
    expect(r.odoStill, lessThan(5), reason: 'the treadmill phase is truly stationary');
    expect(r.e.motion.state(), MotionState.moving, reason: 'the real walk at the end still wakes');
  });

  test('141602 treadmill: the 0.13.1 options are what removes the false distance', () {
    final old = replay(
      filter: const FilterConfig(
        wakeReleaseGateOnAnyWake: false,
        odometerRequireMotionEvidence: false,
        odometerMinNetDisplacementMeters: 0,
        odometerSkipReinitHop: false,
        odometerDopplerConsistency: false,
      ),
      motion: const MotionConfig(
        dopplerWakeIgnoreAfterAcquireMs: 0,
        stationaryDopplerWakeRequiresImu: false,
      ),
    );
    final now = replay();
    // ignore: avoid_print
    print(
      '0.13.0-equivalent: odometer during still ${old.odoStill.toStringAsFixed(1)} m, '
      'total ${old.odoEnd.toStringAsFixed(1)} m, wakes ${old.wakes}',
    );
    expect(now.odoStill, lessThan(old.odoStill));
  });

  // 0.13.5: the full pipeline (indoor scorer, drive mode, Balanced preset) feeds the
  // motion tracker before the engine. It must still sample the stationary lock first,
  // or a wake skips the lock-release gate and the pin-release hop is odometered.
  test(
    '141602 treadmill through LocationPipeline: still odometer stays ~0 (lock sampled first)',
    () {
      final p = LocationPipeline(config: LocationConfig.forPreset(TrackingPreset.balanced));
      var ev = 0;
      double? odoAtStillStart;
      double? odoAtStillEnd;
      for (final fix in raw) {
        final tSec = (fix.timestamp.millisecondsSinceEpoch - t0.millisecondsSinceEpoch) / 1000.0;
        while (ev < events.length && (events[ev]['t_s'] as num).toDouble() <= tSec) {
          final m = events[ev++];
          final a = m['activity'] as String?;
          if (m['type'] == 'motion' && a != null && a != 'unknown') {
            p.motion.onActivity(
              a,
              ts: t0
                  .add(Duration(milliseconds: ((m['t_s'] as num).toDouble() * 1000).round()))
                  .millisecondsSinceEpoch,
              confidence: m['activityConfidence'] as int?,
            );
          }
        }
        if (odoAtStillStart == null && tSec >= _stillFromS) odoAtStillStart = p.engine.odometer;
        if (odoAtStillEnd == null && tSec >= _stillToS) odoAtStillEnd = p.engine.odometer;
        p.process(fix);
      }
      final odoStill = (odoAtStillEnd ?? p.engine.odometer) - (odoAtStillStart ?? 0);
      final engineOnly = replay(filter: LocationConfig.forPreset(TrackingPreset.balanced).filter);
      // ignore: avoid_print
      print(
        'pipeline: still odometer ${odoStill.toStringAsFixed(1)} m '
        '(engine only ${engineOnly.odoStill.toStringAsFixed(1)} m)',
      );
      expect(odoStill, lessThan(5), reason: 'the treadmill phase is truly stationary');
      expect(p.motion.state(), MotionState.moving, reason: 'the real walk at the end still wakes');
    },
  );

  test('primeFix: the engine uses the lock sampled before the motion update', () {
    final e = LocationFilterEngine();
    final f = fixAt(0, accuracy: 5, imuRms: 0.02, imuSamples: 20);
    e.primeFix(f);
    e.motion.onFix(f);
    expect(e.process(f).decision, isNot(FilterDecision.rejectedStale));
    // A prime for another timestamp is ignored.
    final g = fixAt(1, accuracy: 5, imuRms: 0.02, imuSamples: 20);
    e.primeFix(fixAt(5));
    expect(e.process(g).decision, isNot(FilterDecision.rejectedStale));
  });
}

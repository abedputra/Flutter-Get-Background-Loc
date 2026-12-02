// Synthetic Eiffel Tower replay of private run 20261129_124637 (indoor, still).
// The fixture stores east/north offsets only — never real coordinates.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_utils.dart';

void main() {
  late List<LocationFix> raw;
  late List<Map<String, dynamic>> events;

  setUpAll(() {
    final file = File('test/replay/run_20261129_124637_eiffel.json');
    expect(file.existsSync(), isTrue, reason: 'replay fixture must be checked in');
    final map = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    expect(map['landmark'], 'Eiffel Tower');
    expect(map['source_run_id'], '20261129_124637');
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

  void playActivity(LocationFilterEngine e, double tSec) {
    Map<String, dynamic>? last;
    for (final ev in events) {
      if ((ev['t_s'] as num).toDouble() <= tSec && ev['activity'] != null) last = ev;
    }
    if (last != null) {
      e.motion.onActivity(
        last['activity'] as String,
        ts: t0
            .add(Duration(milliseconds: ((last['t_s'] as num).toDouble() * 1000).round()))
            .millisecondsSinceEpoch,
        confidence: last['activityConfidence'] as int?,
      );
    }
  }

  test('124637: first published fix is a coarse Start pin; later refine stays still', () {
    final e = LocationFilterEngine();
    LocationFix? lastPublished;
    LocationFix? pinAfterStill;
    FilterDecision? firstDecision;
    var firstPublishedAtMs = -1;
    var pathAfterStill = 0.0;
    var pathAll = 0.0;
    var maxHop = 0.0;
    var stillAtMs = 0;
    var refined = false;

    for (final fix in raw) {
      final tSec = (fix.timestamp.millisecondsSinceEpoch - t0.millisecondsSinceEpoch) / 1000.0;
      playActivity(e, tSec);
      final r = e.process(fix);
      final ts = fix.timestamp.millisecondsSinceEpoch;
      if (stillAtMs == 0 && e.motion.state(ts) == MotionState.still) {
        stillAtMs = ts - t0.millisecondsSinceEpoch;
        pinAfterStill = r.emitted ?? lastPublished;
      }
      if (r.decision == FilterDecision.initialRefine && r.output != null) {
        refined = true;
        if (stillAtMs > 0) pinAfterStill = r.output;
      }
      final out = r.emitted;
      if (out == null) continue;
      if (firstPublishedAtMs < 0) {
        firstPublishedAtMs = ts - t0.millisecondsSinceEpoch;
        firstDecision = r.decision;
      }
      if (lastPublished != null) {
        final d = haversineMeters(
          lastPublished.latitude,
          lastPublished.longitude,
          out.latitude,
          out.longitude,
        );
        if (r.decision != FilterDecision.initialRefine) {
          if (d > maxHop) maxHop = d;
          pathAll += d;
          if (stillAtMs > 0 && ts - t0.millisecondsSinceEpoch >= stillAtMs) {
            pathAfterStill += d;
          }
        }
      }
      lastPublished = out;
    }

    expect(firstPublishedAtMs, greaterThanOrEqualTo(0));
    expect(
      firstPublishedAtMs,
      lessThan(const FilterConfig().initialFixTimeoutMs),
      reason: 'the first published fix must arrive within the initial-fix window (was 790 s)',
    );
    expect(firstDecision, FilterDecision.initialCoarse);
    expect(stillAtMs, greaterThan(0));
    expect(
      stillAtMs,
      lessThan(const MotionConfig().stopTimeoutMs),
      reason: 'start-in-still must enter still well before stopTimeout',
    );
    expect(refined, isTrue, reason: 'the later ~20 m cluster must refine the coarse Start pin');
    expect(pathAfterStill, lessThan(25), reason: 'false distance after still stays small');
    expect(
      pathAll,
      lessThan(25),
      reason: 'full-window published path excluding refine stays small',
    );
    expect(maxHop, lessThan(50));
    expect(
      e.odometer,
      lessThan(25),
      reason: 'neither the coarse pin nor the refine hop is odometered',
    );
    expect(e.motion.state(), MotionState.still);
    expect(pinAfterStill, isNotNull);
    expect(lastPublished, isNotNull);
    expect(
      haversineMeters(
        lastPublished!.latitude,
        lastPublished.longitude,
        pinAfterStill!.latitude,
        pinAfterStill.longitude,
      ),
      lessThan(25),
      reason: 'after refine the parked pin must stay put',
    );
  });
}

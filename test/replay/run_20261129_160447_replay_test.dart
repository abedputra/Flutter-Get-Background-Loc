// Synthetic Eiffel Tower replay of private drive 20261129_160447 (session pull
// moving_20261129_175957): the outdoor run that showed the odometer reset after a
// GNSS gap, the release-gate hold and the 24 s spike-gate stretch.
// The fixture stores east/north offsets only — never real coordinates.
//
// The fixture does not carry speedAccuracy (that bench build did not log it), so
// the helper assumes 0.5 m/s. Variant B re-runs the same fixes with 1.5 m/s to match
// what the phone reports most of the time (~66 % of raw fixes had > 1.0).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_utils.dart';

class _Run {
  _Run(this.odometerEnd, this.odometerDrops, this.longestSpikeStreak, this.longestHoldMs);
  final double odometerEnd;
  final int odometerDrops;
  final int longestSpikeStreak;
  final int longestHoldMs;
}

void main() {
  late List<Map<String, dynamic>> fixJson;
  late List<Map<String, dynamic>> events;

  setUpAll(() {
    final file = File('test/replay/run_20261129_160447_eiffel.json');
    expect(file.existsSync(), isTrue, reason: 'replay fixture must be checked in');
    final map = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    expect(map['landmark'], 'Eiffel Tower');
    expect(map['source_run_id'], '20261129_160447');
    fixJson = (map['fixes'] as List).cast<Map<String, dynamic>>();
    events = (map['events'] as List? ?? const []).cast<Map<String, dynamic>>();
  });

  LocationFix toFix(Map<String, dynamic> f, double? speedAccuracyOverride) {
    final speed = (f['speed'] as num?)?.toDouble();
    return fixAt(
      (f['t_s'] as num).toDouble(),
      east: (f['east'] as num).toDouble(),
      north: (f['north'] as num).toDouble(),
      accuracy: (f['accuracy'] as num?)?.toDouble() ?? 15,
      speed: speed,
      // Fixture default 0.5; Variant B overrides it.
      speedAccuracy: speed == null ? null : (speedAccuracyOverride ?? 0.5),
      imuRms: (f['imuRms'] as num?)?.toDouble() ?? 0.05,
      imuSamples: 20,
    );
  }

  _Run replay({FilterConfig filter = const FilterConfig(), double? speedAccuracyOverride}) {
    final e = LocationFilterEngine(config: filter);
    var ev = 0;
    var lastOdo = 0.0;
    var drops = 0;
    var spikeStreak = 0;
    var longestSpike = 0;
    var holdStart = -1;
    var longestHold = 0;
    for (final f in fixJson) {
      final source = toFix(f, speedAccuracyOverride);
      final tSec = (source.timestamp.millisecondsSinceEpoch - t0.millisecondsSinceEpoch) / 1000.0;
      while (ev < events.length && (events[ev]['t_s'] as num).toDouble() <= tSec) {
        final m = events[ev++];
        if (m['type'] == 'motion') {
          final a = m['activity'] as String?;
          if (a != null && a != 'unknown') {
            e.motion.onActivity(
              a,
              ts: source.timestamp.millisecondsSinceEpoch,
              confidence: (m['activityConfidence'] as num?)?.toInt(),
            );
          }
        }
      }
      final r = e.process(source);
      final odo = e.odometer;
      if (odo + 0.01 < lastOdo) drops++;
      lastOdo = odo;
      if (r.decision == FilterDecision.rejectedSpike) {
        spikeStreak++;
        if (spikeStreak > longestSpike) longestSpike = spikeStreak;
      } else {
        spikeStreak = 0;
      }
      final ts = source.timestamp.millisecondsSinceEpoch;
      // Count a hold as "real driving" only when the raw fix has left the pin.
      // A parked car with activity still reporting vehicle can sit 3–6 m from the
      // pin for minutes; that is not a missed departure.
      final pin = e.lastOutput;
      final rawFar =
          pin != null &&
          haversineMeters(pin.latitude, pin.longitude, source.latitude, source.longitude) > 15;
      if (r.decision == FilterDecision.pinnedRelease && rawFar) {
        if (holdStart < 0) holdStart = ts;
        final d = ts - holdStart;
        if (d > longestHold) longestHold = d;
      } else {
        holdStart = -1;
      }
    }
    return _Run(lastOdo, drops, longestSpike, longestHold);
  }

  test('160447 replay: the odometer never decreases across the GNSS gaps', () {
    final r = replay();
    expect(r.odometerDrops, 0, reason: 'reset() after a gap must keep the odometer');
    expect(
      r.odometerEnd,
      greaterThan(14500),
      reason: 'soft target: reference ~16.5 km, corrected 0.13.1 ~15.9 km, got ${r.odometerEnd}',
    );
  });

  test('160447 replay: no spike-gate rejection streak longer than the cap', () {
    final r = replay();
    expect(
      r.longestSpikeStreak,
      lessThanOrEqualTo(8),
      reason: 'the agreed / consecutive-reject escape hatch must break the hold',
    );
  });

  test('160447 replay: the release gate no longer holds for tens of seconds', () {
    final r = replay();
    expect(
      r.longestHoldMs,
      lessThanOrEqualTo(3000),
      reason: 'longest pinnedRelease hold while raw was > 15 m from the pin: ${r.longestHoldMs} ms',
    );
  });

  test('160447 replay with a realistic speedAccuracy (1.5 m/s)', () {
    final r = replay(speedAccuracyOverride: 1.5);
    expect(r.odometerDrops, 0);
    expect(r.longestSpikeStreak, lessThanOrEqualTo(8));
    expect(
      r.longestHoldMs,
      lessThanOrEqualTo(3000),
      reason: 'the fix must not depend on a clean speedAccuracy; got ${r.longestHoldMs} ms',
    );
  });

  // Not part of the acceptance set: prints the before/after numbers for the report.
  test('160447 replay: report metrics (0.13.2 vs 0.13.1-equivalent)', () {
    const old = FilterConfig(
      odometerPreserveAcrossGap: false,
      lockReleaseFromPreviousRaw: false,
      lockReleaseVehicleFastWake: false,
      spikeAgreeFixes: 0,
      spikeMaxConsecutiveRejects: 0,
    );
    for (final entry in {
      '0.13.1-equivalent': replay(filter: old),
      '0.13.2 default': replay(),
      '0.13.2 speedAcc 1.5': replay(speedAccuracyOverride: 1.5),
    }.entries) {
      final r = entry.value;
      // ignore: avoid_print
      print(
        '${entry.key}: odometer=${r.odometerEnd.toStringAsFixed(1)} m, '
        'drops=${r.odometerDrops}, longestSpike=${r.longestSpikeStreak}, '
        'longestHold=${r.longestHoldMs} ms',
      );
    }
  });
}

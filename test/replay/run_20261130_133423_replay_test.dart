// Synthetic Eiffel Tower replay of the outdoor run 20261130_133423 (5 h 22 min,
// 13:34-18:56 WIB): a drive, then 4.6 h parked indoors (all raw fixes 100-350 m),
// then two more drives. Eiffel offsets only, never real coordinates.
//
// What it locks in for 0.13.3:
//  - the odometer never decreases across the long still and the GNSS gaps;
//  - a mid-drive IMU wake (speed bump) no longer skips real distance. In the field
//    run those skips lost 123.7 m + 96.3 m + 31.9 m of 5.8 km driven.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_utils.dart';

class _Run {
  _Run(this.odometerEnd, this.odometerDrops, this.stationaryOverride);
  final double odometerEnd;
  final int odometerDrops;
  final int stationaryOverride;
}

void main() {
  late List<Map<String, dynamic>> fixJson;
  late List<Map<String, dynamic>> events;

  setUpAll(() {
    final file = File('test/replay/run_20261130_133423_eiffel.json');
    expect(file.existsSync(), isTrue, reason: 'replay fixture must be checked in');
    final map = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    expect(map['landmark'], 'Eiffel Tower');
    expect(map['source_run_id'], '20261130_133423');
    fixJson = (map['fixes'] as List).cast<Map<String, dynamic>>();
    events = (map['events'] as List? ?? const []).cast<Map<String, dynamic>>();
  });

  _Run replay({
    FilterConfig filter = const FilterConfig(),
    void Function(double tS, double odometer)? onStep,
  }) {
    final e = LocationFilterEngine(config: filter);
    var ev = 0;
    var lastOdo = 0.0;
    var drops = 0;
    for (final f in fixJson) {
      final speed = (f['speed'] as num?)?.toDouble();
      final fix = fixAt(
        (f['t_s'] as num).toDouble(),
        east: (f['east'] as num).toDouble(),
        north: (f['north'] as num).toDouble(),
        accuracy: (f['accuracy'] as num?)?.toDouble() ?? 15,
        speed: speed,
        speedAccuracy: speed == null ? null : 0.5,
        imuRms: (f['imuRms'] as num?)?.toDouble() ?? 0.05,
        imuSamples: 20,
        hdop: 1.0,
        usedInFix: 8,
      );
      final tSec = (fix.timestamp.millisecondsSinceEpoch - t0.millisecondsSinceEpoch) / 1000.0;
      while (ev < events.length && (events[ev]['t_s'] as num).toDouble() <= tSec) {
        final m = events[ev++];
        if (m['type'] == 'motion') {
          final a = m['activity'] as String?;
          if (a != null && a != 'unknown') {
            e.motion.onActivity(
              a,
              ts: fix.timestamp.millisecondsSinceEpoch,
              confidence: (m['activityConfidence'] as num?)?.toInt(),
            );
          }
        }
      }
      e.process(fix);
      onStep?.call((f['t_s'] as num).toDouble(), e.odometer);
      if (e.odometer + 0.01 < lastOdo) drops++;
      lastOdo = e.odometer;
    }
    return _Run(lastOdo, drops, 0);
  }

  test('133423 replay: the odometer never decreases across the still period', () {
    final r = replay();
    expect(r.odometerDrops, 0, reason: 'gap resets must keep the distance');
    // Soft target only: the fixture carries no speedAccuracy, so the helper assumes
    // 0.5 m/s and the Doppler step cap truncates more than on the phone (field
    // 10191 m). The mid-drive skip-hop fix is asserted deterministically in
    // test/release_gate_details_test.dart.
    expect(r.odometerEnd, greaterThan(9000), reason: 'got ${r.odometerEnd} m');
  });

  // 18:25 WIB in the field run: GNSS returns after a ~16 min gap (t_s 17478.5,
  // first fix <= 25 m) about 1.5 km from the parked pin, already driving at
  // ~6.6 m/s. Competitor A independently credited ~1.45 km at the same moment, so
  // this is real distance driven during the gap. The large-hop confirmation guard
  // must still credit it (a few seconds later), not drop it.
  test('133423 replay: the post-gap drive hop at 18:25 is confirmed and credited', () {
    double at(List<List<double>> s, double t) =>
        s.lastWhere((x) => x[0] <= t, orElse: () => const [0, 0])[1];
    final on = <List<double>>[];
    final off = <List<double>>[];
    final rOn = replay(onStep: (t, o) => on.add([t, o]));
    final rOff = replay(
      filter: const FilterConfig(odometerConfirmLargeHop: false),
      onStep: (t, o) => off.add([t, o]),
    );
    const hopT = 17478.474;
    final base = at(on, hopT - 1);
    expect(at(off, hopT) - at(off, hopT - 1), greaterThan(1300), reason: 'guard off: at once');
    expect(at(on, hopT) - base, lessThan(50), reason: 'guard on: held for confirmation');
    expect(at(on, hopT + 10) - base, greaterThan(1300), reason: 'confirmed within seconds');
    expect(rOn.odometerEnd, closeTo(rOff.odometerEnd, 1.0), reason: 'same total either way');
    expect(rOn.odometerDrops, 0);
  });

  test('133423 replay: report metrics (field vs replay)', () {
    final r = replay();
    // ignore: avoid_print
    print(
      'replay odometer=${r.odometerEnd.toStringAsFixed(1)} m, drops=${r.odometerDrops} '
      '(field 0.13.2 run: 10191.3 m)',
    );
  });
}

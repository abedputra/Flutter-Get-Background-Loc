// 0.13.4: a large skip-hop (first fix after a GNSS gap, far from the pin) is
// credited only once the next fixes confirm it. A real drive during the gap is
// still counted; a lone bad far fix followed by a return to the pin is not.
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

LocationFilterEngine _parked({bool confirm = true}) {
  final e = LocationFilterEngine(
    config: FilterConfig(ekfEnabled: false, odometerConfirmLargeHop: confirm),
    motionConfig: const MotionConfig(handJitterEnabled: false, startupStillEnabled: false),
    indoor: const IndoorConfig(enabled: false),
  );
  for (var i = 0; i < 260; i++) {
    final ts = t0.add(Duration(seconds: i)).millisecondsSinceEpoch;
    if (i >= 2) e.motion.onActivity('still', ts: ts, confidence: 90);
    e.process(fixAt(i, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
  }
  return e;
}

/// After a 51 s gap: a fix 1500 m east at 6.5 m/s with vehicle IMU, then [n]
/// fixes continuing east at 6.5 m/s (a real drive).
List<double> _drive(LocationFilterEngine e, int n) {
  final odo = <double>[];
  const g = 310.0;
  for (var k = 0; k <= n; k++) {
    final ts = t0.add(Duration(seconds: (g + k).toInt())).millisecondsSinceEpoch;
    e.motion.onActivity('in_vehicle', ts: ts, confidence: 90);
    e.process(
      fixAt(
        g + k,
        east: 1500 + 6.5 * k,
        speed: 6.5,
        speedAccuracy: 0.3,
        imuRms: 1.2,
        imuSamples: 20,
        accuracy: 3,
      ),
    );
    odo.add(e.odometer);
  }
  return odo;
}

void main() {
  test('large-hop confirmation defaults and round-trip', () {
    const d = FilterConfig();
    expect(d.odometerConfirmLargeHop, isTrue);
    expect(d.odometerLargeHopConfirmFixes, 2);
    const cfg = LocationConfig(
      filter: FilterConfig(odometerConfirmLargeHop: false, odometerLargeHopConfirmFixes: 4),
    );
    final back = LocationConfig.fromMap(cfg.toMap());
    expect(back.filter.odometerConfirmLargeHop, isFalse);
    expect(back.filter.odometerLargeHopConfirmFixes, 4);
    expect(LocationConfig.fromMap({}).filter.odometerConfirmLargeHop, isTrue);
  });

  test('a real drive during a GNSS gap is credited after confirmation', () {
    final on = _drive(_parked(), 10);
    final off = _drive(_parked(confirm: false), 10);
    expect(off.first, greaterThan(400), reason: 'guard off credits the hop at once: $off');
    expect(on.first, lessThan(1), reason: 'guard on holds the hop: $on');
    expect(on.last, closeTo(off.last, 0.5), reason: 'same distance once confirmed: $on vs $off');
  });

  test('a lone bad far fix followed by a return to the pin is not credited', () {
    for (final confirm in [true, false]) {
      final e = _parked(confirm: confirm);
      const g = 310.0;
      final ts = t0.add(const Duration(seconds: 310)).millisecondsSinceEpoch;
      e.motion.onActivity('in_vehicle', ts: ts, confidence: 90);
      e.process(
        fixAt(
          g,
          east: 1500,
          speed: 6.5,
          speedAccuracy: 0.3,
          imuRms: 1.2,
          imuSamples: 20,
          accuracy: 3,
        ),
      );
      for (var k = 1; k <= 30; k++) {
        e.process(fixAt(g + k, speed: 0, speedAccuracy: 0.3, imuRms: 0.05, imuSamples: 20));
      }
      if (confirm) {
        expect(e.odometer, lessThan(1), reason: 'the bad fix must not stay in the odometer');
        expect(e.pendingOdometerMeters, 0);
      } else {
        expect(e.odometer, greaterThan(100), reason: '0.13.3 behaviour credited it');
      }
    }
  });
}

// Synthetic Eiffel Tower replay of private run 20261129_083900 (indoor, still).
// The fixture stores east/north offsets only — never real coordinates.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_utils.dart';

void main() {
  late List<LocationFix> raw;

  setUpAll(() {
    final file = File('test/replay/run_20261129_083900_eiffel.json');
    expect(file.existsSync(), isTrue, reason: 'replay fixture must be checked in');
    final map = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    expect(map['landmark'], 'Eiffel Tower');
    final fixes = (map['fixes'] as List).cast<Map<String, dynamic>>();
    raw = [
      for (final f in fixes)
        fixAt(
          (f['t_s'] as num).toDouble(),
          east: (f['east'] as num).toDouble(),
          north: (f['north'] as num).toDouble(),
          accuracy: (f['accuracy'] as num?)?.toDouble() ?? 15,
          speed: (f['speed'] as num?)?.toDouble(),
          imuRms: 0.05,
          imuSamples: 20,
        ),
    ];
  });

  test('indoor still run stays pinned; false distance < 25 m; 70 and 186 m/s snaps rejected', () {
    final e = LocationFilterEngine();
    LocationFix? lastPublished;
    var falseDistance = 0.0;
    var leftStillAfterTimeout = false;
    var impliedSnapsOver60 = 0;
    double? first70;
    double? first186;

    for (final fix in raw) {
      final r = e.process(fix);
      final out = r.emitted;
      final ts = fix.timestamp.millisecondsSinceEpoch;
      if (e.motion.state(ts) == MotionState.moving &&
          e.motion.stillForMs(ts) == 0 &&
          ts - t0.millisecondsSinceEpoch > const MotionConfig().stopTimeoutMs) {
        leftStillAfterTimeout = true;
      }
      if (out == null) continue;
      if (lastPublished != null) {
        final dt =
            (out.timestamp.millisecondsSinceEpoch -
                lastPublished.timestamp.millisecondsSinceEpoch) /
            1000.0;
        final d = haversineMeters(
          lastPublished.latitude,
          lastPublished.longitude,
          out.latitude,
          out.longitude,
        );
        if (r.decision != FilterDecision.initialRefine) {
          if (dt > 0) {
            final implied = d / dt;
            if (implied > 60) impliedSnapsOver60++;
            if (implied > 60 && implied < 90) first70 ??= implied;
            if (implied > 150) first186 ??= implied;
          }
          // Count movement after the stop timeout as false distance.
          // An initialRefine hop is a pin update, not travel.
          if (ts - t0.millisecondsSinceEpoch >= const MotionConfig().stopTimeoutMs) {
            falseDistance += d;
          }
        }
      }
      lastPublished = out;
    }

    expect(e.motion.state(), MotionState.still);
    expect(leftStillAfterTimeout, isFalse, reason: 'GNSS snaps must not leave still');
    expect(impliedSnapsOver60, 0, reason: 'published 70 / 186 m/s snaps must be rejected');
    expect(first70, isNull);
    expect(first186, isNull);
    expect(falseDistance, lessThan(25), reason: 'false distance after still must stay under 25 m');
    expect(
      e.odometer,
      lessThan(25 + 80),
      reason: 'odometer is not inflated by the indoor teleports',
    );
  });
}

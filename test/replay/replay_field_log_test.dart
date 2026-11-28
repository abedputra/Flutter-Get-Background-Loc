// Offline replay of a field log (JSON lines) through LocationFilterEngine.
//
// Skipped unless FGBL_REPLAY_LOG points at a log. Writes one JSON line per replayed
// fix to FGBL_REPLAY_OUT (default /tmp/fgbl_replay_out.jsonl):
//
//   FGBL_REPLAY_LOG=/path/field_log.jsonl FGBL_REPLAY_OUT=/tmp/after.jsonl \
//     flutter test test/replay/replay_field_log_test.dart
//
// The log carries no speedAccuracy: FGBL_REPLAY_SPEED_ACC (default 0.3 m/s) is assumed.
// FGBL_REPLAY_FROM / FGBL_REPLAY_TO (epoch ms) restrict the replayed window; the engine is
// then created at the first line inside it. Activity events logged in the same second are a
// pair: exit of the old activity, then enter of the new one.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final env = Platform.environment;
  final logPath = env['FGBL_REPLAY_LOG'];
  test('replay field log', () {
    final speedAcc = double.tryParse(env['FGBL_REPLAY_SPEED_ACC'] ?? '') ?? 0.3;
    final out = StringBuffer();
    final lines = File(logPath!).readAsLinesSync();
    LocationFilterEngine? engine;
    var session = 0;
    final from = int.tryParse(env['FGBL_REPLAY_FROM'] ?? '') ?? 0;
    final to = int.tryParse(env['FGBL_REPLAY_TO'] ?? '') ?? (1 << 62);
    LocationFilterEngine newEngine() {
      session++;
      // FGBL_REPLAY_NO_ACTIVITY=1: fast anchor without the activity vote (0.8.0 option).
      return LocationFilterEngine(
        maxAccuracyMeters: 15,
        indoor: IndoorConfig.fromMap({
          if (env['FGBL_REPLAY_NO_ACTIVITY'] == '1') 'fastAnchorRequireActivity': false,
        }),
      );
    }

    String? activityOf(Map<String, dynamic> d) =>
        RegExp(r'activity=(\w+)').firstMatch((d['m'] as String?) ?? '')?.group(1);

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.trim().isEmpty) continue;
      final d = jsonDecode(line) as Map<String, dynamic>;
      final k = d['k'];
      final tv = d['t'];
      if (tv is! num) continue; // perf lines carry an ISO string
      final t = tv.toInt();
      if (t < from || t > to) continue;
      if (k == 'boot') {
        // The UI isolate restarting does not restart the background engine: FGBL_REPLAY_IGNORE_BOOT=1.
        if (env['FGBL_REPLAY_IGNORE_BOOT'] != '1') engine = newEngine();
        continue;
      }
      engine ??= newEngine();
      if (k == 'motion') {
        final a = activityOf(d);
        if (a != null && a != 'null') {
          // First line of a same-second pair = exit of the old activity.
          var exiting = false;
          for (var j = i + 1; j < lines.length && j < i + 3; j++) {
            if (!lines[j].contains('"k":"motion"')) continue;
            final n = jsonDecode(lines[j]) as Map<String, dynamic>;
            final nt = (n['t'] as num).toInt();
            exiting = nt - t < 1500 && activityOf(n) != a;
            break;
          }
          engine.motion.onActivity(a, entering: !exiting, ts: t);
        }
        continue;
      }
      if (k != 'filter') continue;
      final r = d['raw'] as Map<String, dynamic>;
      final speed = (r['speed'] as num?)?.toDouble();
      final fix = LocationFix(
        latitude: (r['lat'] as num).toDouble(),
        longitude: (r['lng'] as num).toDouble(),
        timestamp: DateTime.fromMillisecondsSinceEpoch(
          (r['ts'] as num?)?.toInt() ?? t,
          isUtc: true,
        ),
        accuracy: (r['acc'] as num?)?.toDouble(),
        speed: speed,
        speedAccuracy: speed == null ? null : speedAcc,
        hdop: (r['hdop'] as num?)?.toDouble(),
        usedInFix: (r['used'] as num?)?.toInt(),
        satellites: (r['sats'] as num?)?.toInt(),
        cn0: (r['cn0'] as num?)?.toDouble(),
        imuRms: (r['imu'] as num?)?.toDouble(),
        imuSamples: r['imu'] == null ? null : 20,
        indoorLikely: r['indoor'] == true,
        provider: r['prov'] as String?,
      );
      final res = engine.process(fix);
      final o = res.output ?? res.held;
      out.writeln(
        jsonEncode({
          't': t,
          'session': session,
          'dec': res.decision.name,
          'anchored': engine.isAnchored,
          'ms': engine.motion.state(t).name,
          'rec': engine.motion.hasRecentMotion(t),
          'imuStill': engine.motion.imuStill,
          'lat': o?.latitude,
          'lng': o?.longitude,
          'acc': o?.accuracy,
          'out': res.output != null,
          'rawLat': fix.latitude,
          'rawLng': fix.longitude,
          'rawAcc': fix.accuracy,
        }),
      );
    }
    File(env['FGBL_REPLAY_OUT'] ?? '/tmp/fgbl_replay_out.jsonl').writeAsStringSync(out.toString());
  }, skip: logPath == null ? 'set FGBL_REPLAY_LOG' : false);
}

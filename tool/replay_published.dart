// Replay the 0.13.4 LocationFilterEngine over a raw-fixes CSV.
//
// Usage:
//   dart run tool/replay_published.dart <fixes.csv> <events.csv> <out.csv>
//
// Optional environment overrides (JSON merged onto the defaults):
//   REPLAY_FILTER_JSON='{"odometerConfirmLargeHop":false}'
//   REPLAY_MOTION_JSON='{"gnssSpeedMaxAccuracyMps":1.0}'
//
// fixes.csv must have a header and a `kind` column; only rows with kind=raw are
// fed to the engine. Required columns: fix_ms, lat, lon. Optional: accuracy_m,
// speed_mps, extra (semicolon key=value; imuRms and speedAcc are read).
// events.csv may be missing; motion rows with type=motion and a detail activity
// are applied before the next fix. Output columns: fix_ms, lat, lon, accuracy_m,
// decision, odometer, stationary, activity, quality, raw_lat, raw_lon.
// When speed_mps is set but extra has no speedAcc, speedAccuracy defaults to 0.5
// (same as the package replay tests).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_get_background_loc/src/filter/location_filter_engine.dart';
import 'package:flutter_get_background_loc/src/models/location_config.dart';
import 'package:flutter_get_background_loc/src/models/location_fix.dart';

Map<String, String> parseExtra(String? extra) {
  final out = <String, String>{};
  if (extra == null || extra.isEmpty) return out;
  for (final part in extra.split(';')) {
    final i = part.indexOf('=');
    if (i <= 0) continue;
    out[part.substring(0, i)] = part.substring(i + 1);
  }
  return out;
}

void main(List<String> args) {
  if (args.length < 3) {
    stderr.writeln('usage: replay_published.dart <fixes.csv> <events.csv> <out.csv>');
    exit(2);
  }
  final fixRows = readCsv(File(args[0]));
  final evRows = File(args[1]).existsSync() ? readCsv(File(args[1])) : <Map<String, String>>[];
  // Optional FilterConfig overrides as JSON, e.g. REPLAY_FILTER_JSON='{"odometerConfirmLargeHop":false}'.
  final overrides = Platform.environment['REPLAY_FILTER_JSON'];
  final filter = overrides == null || overrides.isEmpty
      ? const FilterConfig()
      : FilterConfig.fromMap({
          ...const FilterConfig().toMap(),
          ...(jsonDecode(overrides) as Map<String, dynamic>),
        });
  // Optional MotionConfig overrides as JSON (REPLAY_MOTION_JSON), same format.
  final motionOverrides = Platform.environment['REPLAY_MOTION_JSON'];
  final motion = motionOverrides == null || motionOverrides.isEmpty
      ? const MotionConfig()
      : MotionConfig.fromMap({
          ...const MotionConfig().toMap(),
          ...(jsonDecode(motionOverrides) as Map<String, dynamic>),
        });
  final engine = LocationFilterEngine(config: filter, motionConfig: motion);
  var ev = 0;
  final buf = StringBuffer();
  buf.writeln(
    'fix_ms,lat,lon,accuracy_m,decision,odometer,stationary,activity,quality,raw_lat,raw_lon',
  );
  var n = 0;
  for (final row in fixRows) {
    if (row['kind'] != 'raw') continue;
    final fixMs = int.parse(row['fix_ms']!);
    while (ev < evRows.length) {
      final e = evRows[ev];
      final t = int.tryParse(e['recv_ms'] ?? '') ?? 0;
      if (t > fixMs) break;
      ev++;
      if (e['type'] != 'motion') continue;
      final d = parseExtra(e['detail']);
      final a = d['activity'];
      if (a != null && a != 'unknown') {
        engine.motion.onActivity(a, ts: t, confidence: int.tryParse(d['activityConfidence'] ?? ''));
      }
    }
    final extra = parseExtra(row['extra']);
    final speed = double.tryParse(row['speed_mps'] ?? '');
    // When speed is present but speedAcc is omitted, default speedAccuracy to 0.5
    // (same as the package replay tests).
    final speedAcc = double.tryParse(extra['speedAcc'] ?? '') ?? (speed == null ? null : 0.5);
    final fix = LocationFix(
      latitude: double.parse(row['lat']!),
      longitude: double.parse(row['lon']!),
      accuracy: double.tryParse(row['accuracy_m'] ?? ''),
      speed: speed,
      speedAccuracy: speedAcc,
      imuRms: double.tryParse(extra['imuRms'] ?? ''),
      imuSamples: 20,
      timestamp: DateTime.fromMillisecondsSinceEpoch(fixMs),
    );
    final r = engine.process(fix);
    final pub = r.emitted;
    if (pub == null) continue;
    n++;
    buf.writeln(
      [
        fixMs,
        pub.latitude.toStringAsFixed(8),
        pub.longitude.toStringAsFixed(8),
        pub.accuracy ?? '',
        r.decision.name,
        engine.odometer.toStringAsFixed(2),
        pub.stationary,
        pub.activity ?? '',
        pub.quality?.name ?? "",
        fix.latitude.toStringAsFixed(8),
        fix.longitude.toStringAsFixed(8),
      ].join(','),
    );
  }
  File(args[2]).writeAsStringSync(buf.toString());
  stderr.writeln('wrote ${args[2]} n=$n odometer=${engine.odometer.toStringAsFixed(1)} m');
}

List<Map<String, String>> readCsv(File f) {
  final lines = f.readAsLinesSync();
  if (lines.isEmpty) return [];
  final headers = lines.first.split(',');
  final rows = <Map<String, String>>[];
  for (var i = 1; i < lines.length; i++) {
    if (lines[i].trim().isEmpty) continue;
    final cols = lines[i].split(',');
    final row = <String, String>{};
    for (var j = 0; j < headers.length; j++) {
      row[headers[j]] = j < cols.length ? cols[j] : '';
    }
    rows.add(row);
  }
  return rows;
}

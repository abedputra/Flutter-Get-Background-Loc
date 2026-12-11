// Replay raw fixes through the package filter over a raw-fixes CSV.
//
// Usage:
//   dart run tool/replay_published.dart <fixes.csv> <events.csv> <out.csv>
//
// By default the fixes go through the full LocationPipeline with the Balanced preset
// (drive mode and its vehicle model included), the same path the plugin uses on a phone.
// REPLAY_ENGINE_ONLY=1 feeds the LocationFilterEngine directly (the 0.13.4 behaviour).
// REPLAY_PRESET picks another TrackingPreset by name (e.g. highAccuracy).
//
// Optional environment overrides (JSON merged onto the preset's values):
//   REPLAY_FILTER_JSON='{"odometerConfirmLargeHop":false}'
//   REPLAY_MOTION_JSON='{"gnssSpeedMaxAccuracyMps":1.0}'
//   REPLAY_DRIVE_JSON='{"vehicleModel":false}'
// REPLAY_DEBUG_OUT=<path> also writes every raw fix (published or not) with the
// decision, detail, motion state, still-for time, low-power decision and whether
// the after-vehicle probe window is open (for bench debugging).
//
// fixes.csv must have a header and a `kind` column; only rows with kind=raw are
// fed to the engine. Required columns: fix_ms, lat, lon. Optional: accuracy_m,
// speed_mps, extra (semicolon key=value; imuRms, speedAcc, heading, headingAcc and sats are
// read).
// events.csv may be missing; motion rows with type=motion and a detail activity
// are applied before the next fix. Output columns: fix_ms, lat, lon, accuracy_m,
// decision, odometer, stationary, activity, quality, raw_lat, raw_lon, drive_mode.
// When speed_mps is set but extra has no speedAcc, speedAccuracy defaults to 0.5
// (same as the package replay tests).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_get_background_loc/src/filter/location_filter_engine.dart';
import 'package:flutter_get_background_loc/src/models/location_config.dart';
import 'package:flutter_get_background_loc/src/models/location_fix.dart';
import 'package:flutter_get_background_loc/src/models/tracking_preset.dart';
import 'package:flutter_get_background_loc/src/pipeline/location_pipeline.dart';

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
  final env = Platform.environment;
  final presetName = env['REPLAY_PRESET'] ?? 'balanced';
  final preset = TrackingPreset.values.firstWhere(
    (p) => p.name == presetName,
    orElse: () => TrackingPreset.balanced,
  );
  final base = LocationConfig.forPreset(preset);
  Map<String, dynamic> merge(Map<String, dynamic> a, String? json) =>
      json == null || json.isEmpty ? a : {...a, ...(jsonDecode(json) as Map<String, dynamic>)};
  // Optional overrides as JSON, e.g. REPLAY_FILTER_JSON='{"odometerConfirmLargeHop":false}'.
  final filter = FilterConfig.fromMap(merge(base.filter.toMap(), env['REPLAY_FILTER_JSON']));
  final motion = MotionConfig.fromMap(merge(base.motion.toMap(), env['REPLAY_MOTION_JSON']));
  final drive = DriveConfig.fromMap(merge(base.drive.toMap(), env['REPLAY_DRIVE_JSON']));
  final engineOnly = env['REPLAY_ENGINE_ONLY'] == '1';
  final LocationPipeline? pipeline = engineOnly
      ? null
      : LocationPipeline(
          config: base.copyWith(filter: filter, motion: motion, drive: drive),
        );
  final engine =
      pipeline?.engine ??
      LocationFilterEngine(config: filter, motionConfig: motion, indoor: base.indoor);
  var ev = 0;
  final buf = StringBuffer();
  buf.writeln(
    'fix_ms,lat,lon,accuracy_m,decision,odometer,stationary,activity,quality,raw_lat,raw_lon,'
    'drive_mode',
  );
  var n = 0;
  final dbgPath = env['REPLAY_DEBUG_OUT'];
  final dbg = StringBuffer(
    'fix_ms,emitted,decision,state,still_for_ms,odometer,detail,power,after_vehicle\n',
  );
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
      bearing: double.tryParse(extra['heading'] ?? ''),
      bearingAccuracy: double.tryParse(extra['headingAcc'] ?? ''),
      usedInFix: int.tryParse(extra['sats'] ?? ''),
      imuRms: double.tryParse(extra['imuRms'] ?? ''),
      imuSamples: 20,
      timestamp: DateTime.fromMillisecondsSinceEpoch(fixMs),
    );
    final r = pipeline?.process(fix) ?? engine.process(fix);
    final pub = r.emitted;
    if (dbgPath != null) {
      dbg.writeln(
        [
          fixMs,
          pub != null,
          r.decision.name,
          engine.motion.state(fixMs).name,
          engine.motion.stillForMs(fixMs),
          engine.odometer.toStringAsFixed(2),
          (r.detail ?? '').replaceAll(',', ' '),
          // Location priority the runtime would request after this fix.
          pipeline?.lowPowerDecision(fixMs).reason ?? '',
          // Inside the after-vehicle probe window (MotionConfig.stillProbeAfterVehicleWindowMs).
          engine.motion.afterVehicleProbeCap(fixMs),
        ].join(','),
      );
    }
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
        pub.driveMode,
      ].join(','),
    );
  }
  File(args[2]).writeAsStringSync(buf.toString());
  if (dbgPath != null) File(dbgPath).writeAsStringSync(dbg.toString());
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

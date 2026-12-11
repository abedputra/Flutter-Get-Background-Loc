# flutter_get_background_loc

[![pub package](https://img.shields.io/pub/v/flutter_get_background_loc.svg)](https://pub.dev/packages/flutter_get_background_loc)
[![pub points](https://img.shields.io/pub/points/flutter_get_background_loc)](https://pub.dev/packages/flutter_get_background_loc/score)
[![likes](https://img.shields.io/pub/likes/flutter_get_background_loc)](https://pub.dev/packages/flutter_get_background_loc/score)
[![monthly downloads](https://img.shields.io/pub/dm/flutter_get_background_loc)](https://pub.dev/packages/flutter_get_background_loc)
[![platform](https://img.shields.io/badge/platform-Android%20%7C%20iOS-blue.svg)](https://pub.dev/packages/flutter_get_background_loc)
[![CI](https://github.com/abedputra/Flutter-Get-Background-Loc/actions/workflows/ci.yml/badge.svg)](https://github.com/abedputra/Flutter-Get-Background-Loc/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/LICENSE)
[![style: flutter_lints](https://img.shields.io/badge/style-flutter__lints-40c4ff.svg)](https://pub.dev/packages/flutter_lints)

<a href="https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/videos/demo.mp4"><img src="https://raw.githubusercontent.com/abedputra/Flutter-Get-Background-Loc/main/doc/images/demo_preview.gif" width="280" alt="Demo: live tracking with filtered accuracy, satellites and the battery vs accuracy chart"></a>

*Live demo on an Android phone: filtered vs raw accuracy, satellites, C/N0 and the battery vs accuracy chart. Click the preview for the full 1:37 video.*

A Flutter plugin for **accurate background location** on Android and iOS. No dependencies besides
Flutter's `plugin_platform_interface`.

## Features

**Background and ownership**
- Android foreground service that restarts after a swipe-away, with a keep-alive alarm, optional start on boot and a provider watchdog. iOS can relaunch after a force-quit.
- Native code delivers raw fixes only; a headless Dart isolate filters and uploads, so the same point is not sent twice.

**Filter, still lock and odometer**
- Kinematic adaptive EKF with quality gating, a stationary anchor against still drift, and indoor quality labels (`good` / `degraded` / `coarse` / `held`).
- While still, the last published point is pinned (`pinPublishedWhileLocked`, default `true`). GNSS cannot walk the point away on its own. Configurable wakes (activity, IMU, sustained Doppler) and release paths (distance, max hold, IMU-sustained) so a real departure is not held. Doppler transients after a GNSS re-acquisition are ignored; after a long still, an IMU-only wake needs a second source.
- Start-in-still when activity recognition and the IMU agree, a startup publish hold, a post-unlock release gate, and a provisional first location at Start (coarse, later refined; neither hop is added to the odometer). The still lock is sampled before the motion tracker updates, so a wake arms the release gate on the phone (0.13.5). From 0.13.5 the start-in-still shortcut applies only before the first trip motion (`motion.startupStillStartOnly`), a near-zero Doppler votes still only with speed accuracy ≤ 1.0 m/s (`motion.gnssStillSpeedMaxAccuracyMps`), and two agreeing accurate fixes end the warm-up at session start (`filter.warmUpFastAccuracyMeters`, 12 m). Three agreeing accurate fixes far from a locked pin move it (`filter.lockRelocateEnabled`), and after a GNSS gap of 2 min or more a far fix is published only once confirmed, the stop being held meanwhile (`filter.postGapConfirmEnabled`); the distance across a gap is credited when moving Doppler follows it (`filter.odometerGapBridge*`).
- Drive mode with a vehicle model: a vehicle can be released from the previous raw fix (plus a Doppler fast path). Sideways process noise opens up when the GNSS course is trusted (`drive.lateralNoiseFactorWithCourse`, default 1.0). An accurate fix the EKF gate refused is retried when its step matches the Doppler speed (`filter.ekfGateDopplerRelief`, default `true`).
- The odometer keeps its total across a GNSS-gap reset, reports `wakeSource` on every fix, and adds a post-wake hop only when it is a residual snap (default cap 40 m) or after the next accepted fixes stay away from the old pin (`odometerConfirmLargeHop`, default `true`). A hop backed by a recent moving-Doppler trail is held and credited the same way (`odometerHopMotionTrail`), and the straight line across a short GNSS gap is bridged (`odometerBridgeGap`, up to 5 min).

**Power, GNSS and upload**
- Battery / accuracy presets, switchable at runtime, with low power while still and optional GNSS warm-up. From 0.13.5, low power at a stop starts only after 90 s of stillness at the anchor (`motion.anchoredLowPowerDelayMs`), and a fix outside the anchor or a single moving GNSS speed returns to 1 Hz high accuracy for 30 s (`motion.highAccuracyOnAnchorExit`, `motion.highAccuracyOnMovingDoppler`) without changing the motion state. From 0.13.6 that speed must come from a fix with accuracy ≤ 20 m and ≥ 4 satellites and be confirmed by IMU motion or a second agreeing sample (`motion.speedEvidenceQualityGate`), so a bad reading at a probe start neither boosts GNSS nor restarts the after-vehicle window. The still probe can start in the foreground and uses exact alarms when they are permitted, so it survives Doze. From 0.13.5 (Android) the probe interval stays at most 120 s for 30 min after a drive (`motion.stillProbeAfterVehicleWindowMs`), and the significant-motion sensor starts a probe as soon as the phone moves (`motion.stillProbeSignificantMotionWake`; it reacts to walking, not to a car pulling away while the phone stays seated). Inside that window the default `motion.stillProbeAfterVehicleMode: 'periodicRequest'` asks the fused provider for one high-accuracy fix every 120 s instead of relying on app alarms, which Doze defers and some ROMs align to a 5-minute grid (`alarmClock` and `probe` are the alternatives; battery cost is an estimate, see [`doc/motion-and-power.md`](doc/motion-and-power.md)). From 0.13.6 an exact backup alarm starts a probe when that request goes quiet (`motion.stillProbeAfterVehicleBackupAlarm`, default `exact`, needs the exact-alarm permission; `alarmClock` is an opt-in for ROMs that align exact alarms, such as MIUI), and each low-power fix reports how it arrived in a `lowPowerFix` status. From 0.13.5 the one-fix far-Doppler departure needs a GNSS-quality fix (`filter.lockReleaseFarDopplerMaxAccuracyMeters` 20 m, `lockReleaseFarDopplerMinSatellites` 4, distance at least 2 x accuracy), so an indoor network fix with a made-up speed does not wake a still phone. A lock relocation (three agreeing accurate fixes far from a stale pin) moves the published point, but adds distance to the odometer only with motion evidence (`filter.lockRelocateCreditRequiresMotion` default `true`, Doppler >= `lockRelocateCreditMinSpeedMps` 1.0 m/s or IMU / activity motion). From 0.13.6 a walk of 50-150 m while parked is followed too, when it happened between sparse fixes (`filter.lockRelocateNearMinDistanceMeters` 50 m: at least 60 s unobserved, three agreeing fixes with accuracy ≤ 8 m farther than max(50 m, 10 × accuracy)); slow indoor drift seen at 1 Hz is not.
- GNSS quality on Android: satellites, C/N0, HDOP, full tracking, Doppler uncertainty.
- Mock-location detection without `QUERY_ALL_PACKAGES`: OS flags, IMU-vs-GNSS, teleport detection, optional Play Integrity tokens.
- Persistent upload queue with backoff, `uuid` + `seq` per record, batching and a Wi-Fi-only option.
- Indoor score, motion state, barometer floors, heartbeat. Every feature can be switched off and then starts nothing.

`dart run tool/replay_published.dart` replays a raw-fixes CSV through the full pipeline (Balanced preset) by default; `REPLAY_FILTER_JSON`, `REPLAY_MOTION_JSON` and `REPLAY_DRIVE_JSON` override defaults.

Configurable wakes and defaults: [motion and power](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/motion-and-power.md#stationary-lock-0120),
[filtering](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/filtering.md#stationary-lock--implied-speed),
[configuration](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/configuration.md).
Changes per version: [CHANGELOG](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/CHANGELOG.md).

## Field measurement

<img src="https://raw.githubusercontent.com/abedputra/Flutter-Get-Background-Loc/main/doc/images/field_odometer_2dec2026.png" width="800" alt="Odometer over time on a 2 December 2026 field session, this package vs Competitor A">

*Real measured data from a field session on 2 December 2026 (15:27:50–16:16:27 Asia/Jakarta, WIB): odometer of this package (live, and a replay of the same raw fixes) and Competitor A, against the median-raw reference (not ground truth). Grey bands are still windows. Competitor A is unnamed.*

## Installation

```sh
flutter pub add flutter_get_background_loc
```

or in `pubspec.yaml`:

```yaml
dependencies:
  flutter_get_background_loc: ^0.13.6
```

```dart
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
```

> The background isolate runs the entry point `flutterGetBackgroundLocBackgroundMain` (already
> annotated with `@pragma('vm:entry-point')`). No extra Dart code is needed; just import the package.

### Android

Permissions, the foreground service and the receivers come from the plugin manifest (merged
automatically). `minSdk` 24. Google Play Services is used for the fused provider (raw GPS fallback).
Publishing on Google Play needs the background-location declaration; see
[Platform setup](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/platform-setup.md).

### iOS

Add to `ios/Runner/Info.plist`:

```xml
<key>NSLocationWhenInUseUsageDescription</key>
<string>Location is used to track your trips.</string>
<key>NSLocationAlwaysAndWhenInUseUsageDescription</key>
<string>Location is used in the background so tracking keeps running.</string>
<key>NSMotionUsageDescription</key>
<string>Motion and barometer data detect still/moving and floors.</string>
<key>UIBackgroundModes</key>
<array>
  <string>location</string>
  <string>fetch</string>
</array>
```

and call `FlutterGetBackgroundLocPlugin.restoreOnLaunch()` in `AppDelegate.swift` (before
`GeneratedPluginRegistrant.register`) so tracking resumes after a background relaunch. iOS 15.0 minimum.
Details: [Platform setup](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/platform-setup.md#ios).

## Quick start

Run the permission flow from a widget (it needs a `BuildContext`) **before** `startService`:

```dart
final bgLocation = FlutterGetBackgroundLoc();

// 1. Permissions: in-app dialogs, then the system prompts
final perm = await LocationPermissionFlow.run(context, appName: 'My App');
if (!perm.completed) return;

// 2. Start tracking with a preset (optional upload to your server)
await bgLocation.startService(
  config: LocationConfig.forPreset(
    TrackingPreset.balanced,
    base: const LocationConfig(
      notification: NotificationConfig(title: 'Tracking active', text: 'Location is on'),
      send: SendConfig(url: 'https://api.example.com/v1/locations'),
    ),
  ),
);

// 3. Filtered positions (processed by the background isolate)
bgLocation.positionStream.listen((fix) {
  print('${fix.latitude}, ${fix.longitude} ±${fix.accuracy} m, quality ${fix.quality?.name}');
});

// 4. Health and stop
final health = await bgLocation.healthCheck();
print(health.warnings);
await bgLocation.stopService();
```

When the app is opened again while the service is still running, just listen to `positionStream`
again. The full example (raw stream, filter results, manual send, all options) is in the
[API summary](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/api.md#full-usage-example);
a runnable app is in [`example/`](https://github.com/abedputra/Flutter-Get-Background-Loc/tree/main/example).

## Tracking presets

| Preset | Rate | Still / anchored | Expected accuracy | Battery |
|---|---|---|---|---|
| `powerSaver` | balanced power, 30 s / 25 m | 60 s / 50 m | ~20-50 m | lowest |
| `balanced` (default) | high accuracy, 1 s while moving | balanced, 30 s / 20 m | ~3-15 m | medium |
| `highAccuracy` | high accuracy, 1 s, full tracking | never low power | best available | highest |

Switch at runtime with `setPreset(TrackingPreset.highAccuracy)`; no restart. Values are indicative; see
[Presets, motion & power](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/motion-and-power.md)
and the [Benchmarks](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/benchmarks.md).

## Documentation

| Topic | Page |
|---|---|
| Architecture and design | [architecture.md](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/architecture.md) |
| Android / iOS setup, permissions, Google Play, OEM battery killers | [platform-setup.md](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/platform-setup.md) |
| Every config option and its default | [configuration.md](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/configuration.md) |
| EKF, gating, anchor, indoor score, drive mode, road snapping | [filtering.md](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/filtering.md) |
| Presets, low power, still probe, stationary lock, activity recognition, batching, restart | [motion-and-power.md](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/motion-and-power.md) |
| Upload, payload, queue, server dedup | [upload.md](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/upload.md) |
| GNSS warm-up | [gnss-warm-up.md](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/gnss-warm-up.md) |
| Mock-location detection, Play Integrity | [mock-detection.md](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/mock-detection.md) |
| Notification, permission flow and texts | [customization.md](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/customization.md) |
| Battery vs accuracy screenshots | [benchmarks.md](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/benchmarks.md) |
| Field testing and limitations | [troubleshooting.md](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/troubleshooting.md) |
| API summary | [api.md](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/api.md) |
| Development and releasing | [releasing.md](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/doc/releasing.md) |

Changes per version: [CHANGELOG](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/CHANGELOG.md).

## License

MIT, see [LICENSE](https://github.com/abedputra/Flutter-Get-Background-Loc/blob/main/LICENSE).

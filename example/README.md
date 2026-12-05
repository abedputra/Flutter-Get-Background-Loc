# flutter_get_background_loc example

A small app that shows the current API of the `flutter_get_background_loc` plugin:

- **Permissions**: `LocationPermissionFlow.run` (rationale, "all the time", notifications).
- **Start / stop** the foreground (Android) / background (iOS) tracking service.
- **Tracking presets**: power saver / balanced / high accuracy, switched in place with `setPreset`.
- **Streams**: `positionStream` (filtered fixes with quality, motion and indoor state), `motionStream`,
  `heartbeatStream` and `statusStream` (for example `priorityChanged`, `stillProbe`, `watchdogRestart`).
- **Health**: `healthCheck()` every 10 s (running, fix count, low-power priority, indoor score / state,
  GNSS data age, warnings).
- **GNSS warm-up**: `warmUpGnss()` with its result.
- **Options** (applied with `updateConfig` while running):
  - `IndoorConfig.robust` (`RobustIndoorConfig`): opt-in indoor / outdoor / unknown state.
  - `IndoorConfig.anchorTrailExitEnabled`: leave a parked position when the fixes move away.
  - `MotionConfig.stillProbeIntervalMs` / `stillProbeDurationMs` (Android): a short high-accuracy probe
    when the low-power request delivers no fix.
  - `FilterConfig.pinPublishedWhileLocked` (0.13.4, default on): keep the published point on the
    lock pin until the release gate passes.
  - `FilterConfig.odometerConfirmLargeHop` (0.13.4, default on): a large post-gap hop is added
    only after the next accepted fixes confirm it. While it is held, the engine exposes the
    distance as `LocationFilterEngine.pendingOdometerMeters`. The live fix also shows `odometer`.
  - 0.13.5 defaults (on in this example): `MotionConfig.startupStillStartOnly`,
    `anchoredLowPowerDelayMs` (90 s), `highAccuracyOnMovingDoppler` /
    `highAccuracyOnAnchorExit`, and `FilterConfig.odometerHopMotionTrail`,
    `odometerBridgeGap` and `warmUpFastAccuracyMeters` (12 m).

`lib/osrm_road_snapper.dart` shows how to plug a `RoadSnapper` into the background isolate. It uses the
public OSRM demo server, which is only meant for demos (not wired into the app by default).

## Run

```sh
cd example
flutter pub get
flutter run
```

Use a real device: background location, GNSS metrics and the warm-up need real hardware (and a clear
sky for the warm-up).

## Platform setup used here

- **Android**: the plugin manifest already declares the location, background location, foreground
  service (`location` type), notification, wake lock, boot and activity recognition permissions and the
  service; the app manifest needs nothing extra. `minSdk` is 24, as in the plugin.
- **iOS**: `ios/Runner/Info.plist` has `NSLocationWhenInUseUsageDescription`,
  `NSLocationAlwaysAndWhenInUseUsageDescription`, `NSMotionUsageDescription`,
  `UIBackgroundModes` (`location`, plus `fetch` for the optional `BGAppRefreshTask`) and
  `BGTaskSchedulerPermittedIdentifiers`.

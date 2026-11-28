# Architecture

## Overview

- **Android foreground service** (`foregroundServiceType="location"`, `stopWithTask=false`,
  `START_STICKY`) with a permanent notification, a **short per-dispatch wake lock** (long lock is
  opt-in), automatic restart after the app is swiped away (`onTaskRemoved` + `AlarmManager`), a
  keep-alive alarm against hard process kills, optional start on boot, and a provider watchdog.
- **Single owner.** Native code (Kotlin/Swift) is *only* the raw location source. Raw fixes are
  streamed to a **headless background Dart isolate**, the only owner of filtering (EKF) and the
  HTTP upload. There is no native uploader or filter, so **nothing is posted twice**.
- **Kinematic Adaptive EKF** (pure Dart, portable, unit-tested): state `[px, py, vx, vy]` in a
  local ENU frame, adaptive R from position/speed/course accuracy, adaptive Q (innovation + Doppler
  acceleration), Mahalanobis gating of multipath jumps.
- **Quality gating** that is the same on both platforms and **null-safe** (no satellites / HDOP
  `null` → evaluated on accuracy alone). Indoors the output degrades gracefully
  (`good` / `degraded` / `coarse` / `held`) instead of going silent.
- **GNSS quality** (Android): satellites visible/used, C/N0, **HDOP**, full tracking
  (`GnssMeasurementRequest.setFullTracking`, Android 12+), Doppler uncertainty.
- **Mock-location detection without `QUERY_ALL_PACKAGES`**: OS flags, an IMU-vs-GNSS check,
  teleport detection and Play Integrity tokens. Heuristics alone never accuse a user on one noisy cue.
- **Indoor detection**, motion state machine (activity recognition + IMU), barometer floors,
  heartbeat, iOS relaunch after force-quit (significant changes + dynamic geofence).
- A **persistent upload queue** (JSON lines) with exponential backoff + jitter, `uuid` + `seq` per
  record, 4xx bisecting, batching, Wi-Fi-only, still-gating.
- **Every feature is opt-in / opt-out through config** and a disabled feature starts nothing
  (see [Features & configuration](configuration.md#features--configuration)).

```
┌──────────────────────────────────────────────────────────────────────────┐
│ UI isolate (your app)        FlutterGetBackgroundLoc                     │
│   positionStream, filterResultStream, sendResultStream, healthCheck,     │
│   sendLocation() ──relay──┐                       ▲ processed/sendResult │
├───────────────────────────┼───────────────────────┼──────────────────────┤
│ Native (Kotlin / Swift)   ▼                       │                      │
│   LocationService / LocationTracker ── RAW fix ──┐   EventBus (routing)  │
│   GnssMonitor, ImuMonitor, IntegrityHelper (Android)                     │
│   BackgroundEngine (headless FlutterEngine)      │                       │
├──────────────────────────────────────────────────┼───────────────────────┤
│ Background isolate (Dart) – the ONLY owner       ▼                       │
│   BackgroundRuntime → LocationPipeline                                    │
│     MockHeuristics → LocationFilterEngine (gating + Adaptive EKF)         │
│     → LocationUploader (PersistentQueue, retry) → HTTP POST               │
│     → publish('processed' / 'sendResult') to the UI                       │
└──────────────────────────────────────────────────────────────────────────┘
```

Channels: `flutter_get_background_loc/methods` (MethodChannel) and
`flutter_get_background_loc/events` (EventChannel). Raw fixes are buffered natively (max 1000)
until the background isolate calls `backgroundReady`.

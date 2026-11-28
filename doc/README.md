# Documentation

The [main README](../README.md) covers installation and a quick start. These pages hold the details.

| Page | Contents |
|---|---|
| [Architecture](architecture.md) | Feature overview, the single-owner design (native source, background Dart isolate), channels |
| [Platform setup](platform-setup.md) | Android and iOS setup, permissions, Google Play disclosure and checklist, removing unused permissions, iOS force-quit relaunch, vendor "battery killer" devices (OEM autostart guide) |
| [Features & configuration](configuration.md) | Every feature switch of `LocationConfig` with defaults and what "off" means; send modes |
| [Filtering, anchor & indoor](filtering.md) | Quality gating, adaptive EKF, stationary anchor and hold, driving away from a parked spot, `good` / `degraded` / `coarse` / `held`, robust indoor score and state, drive mode and road snapping |
| [Presets, motion & power](motion-and-power.md) | Tracking presets, low power while still, the Android silence probe, wake locks, restart on Android 12+/14, location batching, background isolate, iOS background notes |
| [Upload, payload & server](upload.md) | Example payload, persistent queue, `uuid` + `seq` for server-side dedup, upload batching |
| [GNSS warm-up](gnss-warm-up.md) | `warmUpGnss()`, stale GNSS data in `HealthStatus`, optional automatic warm-up, caveats |
| [Mock-location detection](mock-detection.md) | OS flags, IMU-vs-GNSS check, heuristics, Play Integrity |
| [Customization](customization.md) | Foreground-service notification, permission flow texts and builders, iOS `Info.plist` strings, other texts |
| [Benchmarks](benchmarks.md) | Battery vs accuracy screenshots per preset, live accuracy example |
| [Field testing, troubleshooting & limitations](troubleshooting.md) | Field test checklist and known limitations |
| [API summary](api.md) | Public API at a glance |
| [Development & releasing](releasing.md) | Local commands, CI, tag-based publishing to pub.dev |

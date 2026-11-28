# GNSS warm-up (offline readiness)


> **Optional and off by default.** Nothing changes for existing apps unless you call
> `warmUpGnss` or set `LocationConfig.warmUp.autoWarmUpBeforeStart`.

A GPS receiver needs *assistance data* for a fast start: the broadcast ephemeris is only valid for
about **2-4 hours**, and Android additionally downloads predicted orbits (XTRA / PSDS, valid for
about a week) while the device is online. After a long time without a fix, or without ever having
been online, a cold start can take minutes, which hurts in a forest, on a hiking trail or
right after a flight. `warmUpGnss` lets you prime the receiver **before** the device goes offline:

```dart
final loc = FlutterGetBackgroundLoc();
await loc.ensurePermissions();            // the warm-up never shows a permission dialog itself

final r = await loc.warmUpGnss(
  timeout: const Duration(seconds: 90),   // give up after this long (default 60 s)
  targetAccuracyM: 20,                    // success once a fix is at least this accurate (default 25 m)
  requireNetwork: true,                   // fail when offline (default false)
);

if (r.success) {
  print('TTFF ${r.timeToFirstFix}, ${r.accuracyMeters} m, '
      '${r.satellitesUsed}/${r.satellitesVisible} satellites, network: ${r.networkAvailable}');
} else {
  // permissionDenied, preciseLocationRequired, locationDisabled, networkUnavailable,
  // unsupported, timeout, accuracyNotReached, alreadyRunning, error
  print('Warm-up failed: ${r.reason} ${r.message}');
}
```

`warmUpGnss` returns a `GnssWarmUpResult` and never throws:

| Field | Meaning |
|---|---|
| `success` / `reason` / `message` | Reached the accuracy target, or why not (`GnssWarmUpFailure`) |
| `timeToFirstFix` | Android: the OS value (`GnssStatus.Callback.onFirstFix`) when available, else measured locally |
| `accuracyMeters` | Best horizontal accuracy seen (also reported when the target was missed) |
| `satellitesVisible` / `satellitesUsed` | Largest counts seen during the session (Android; can be null for very short sessions) |
| `networkAvailable` | A validated internet connection existed at the start (null = unknown) |
| `assistance` | What happened to the best-effort assistance refresh (`attempted`, `accepted`, `rejected`, `skippedReason`) |
| `fixesReceived`, `trackingWasRunning`, `elapsed`, `provider`, `completedAt` | Session details |

**It does not need the tracking service and does not interfere with it.** The warm-up uses its own
short listener (Android: `LocationManager.GPS_PROVIDER` + `GnssStatus` callback; iOS: its own
`CLLocationManager`). If tracking runs, the fixes keep flowing as before and
`trackingWasRunning` is true. Only one warm-up runs at a time (`alreadyRunning`).

### Stale GNSS data in `HealthStatus`

`HealthStatus.lastGnssFixAt` is the time of the last *real* GNSS fix (Android: a `gps`-provider fix, or
a fused fix while the receiver reported satellites used; persisted across restarts and also updated by
`warmUpGnss`). `gnssDataAge` is the time since then and `isGnssDataStale([threshold = 4 h])` is a ready
made check, so you can warn users before they go offline:

```dart
final h = await loc.healthCheck();
if (h.isGnssDataStale()) {
  // "GPS data may be stale: open the app outdoors for a minute before you lose coverage."
}
```

On iOS CoreLocation does not expose the source of a fix, so the value is the time of the last fix with a
horizontal accuracy of 50 m or better. The stale-data check is **not** part of `warnings`; it is yours to
use.

### Optional automatic warm-up

```dart
await loc.startService(
  config: LocationConfig(
    warmUp: GnssWarmUpConfig(
      autoWarmUpBeforeStart: true,        // default false
      timeout: Duration(seconds: 45),
      targetAccuracyM: 25,
      requireNetwork: false,
    ),
  ),
);
```

With `autoWarmUpBeforeStart` `startService` first runs a warm-up (so `startService` takes up to
`timeout` longer), publishes the outcome on `statusStream` (`status: gnssWarmUp`, with the result map in
`result`) and **starts tracking whatever the outcome**. Automatic restarts (boot, swipe-away) never
warm up; only a `startService` call from the UI does.

### Assistance data refresh (Android, best effort)

When `refreshAssistance` is true (default), the warm-up first asks the OS to refresh assistance data with
`LocationManager.sendExtraCommand("gps", ...)` and the commands `force_time_injection`,
`force_psds_injection` and the legacy `force_xtra_injection`. Each call is wrapped in try/catch; the
result lists which ones the OS accepted. It needs the *normal* permission below in **your** app manifest
(the plugin does not declare it, so apps that never use the feature do not get it):

```xml
<uses-permission android:name="android.permission.ACCESS_LOCATION_EXTRA_COMMANDS" />
```

Without it `assistance.skippedReason` is `permissionMissing`; offline it is `networkUnavailable`. The
plugin never sends `delete_aiding_data`.

### Honest caveats

* **Best effort and OS dependent.** Whether the OS downloads or applies anything is up to the vendor
  GNSS stack. `accepted` means the call returned true, **not** that fresh data arrived. Many devices
  ignore some or all of the commands (the time-to-first-fix value is the only real evidence).
* **Nothing can guarantee that assistance data is downloaded.** Even with a network connection the
  provider (Google's XTRA / SUPL servers, the chipset vendor) decides. Some devices use data that
  was downloaded long ago, some need a data connection rather than Wi-Fi.
* **Ephemeris still expires** after about 2-4 hours. A warm-up before going offline helps for the next few
  hours; after a day offline a cold start is slow again. Predicted orbits (about a week) only help
  if the OS downloaded them.
* The receiver has to see the sky: indoors the warm-up typically ends with `timeout` or
  `accuracyNotReached`. Keep the device outdoors for a meaningful result.
* A warm-up uses the GPS for up to `timeout`: it costs battery, and needs precise location
  (`preciseLocationRequired` when only approximate location is granted).
* **iOS manages assistance data itself** and has no API to refresh it. The iOS warm-up only runs a short
  `kCLLocationAccuracyBest` session until the accuracy target or the timeout, and
  `assistance.skippedReason` is `managedByOs`.

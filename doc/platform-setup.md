# Platform setup

## Android

All permissions, the service and the receivers are declared in the plugin manifest and merged
automatically: `ACCESS_FINE/COARSE/BACKGROUND_LOCATION`, `FOREGROUND_SERVICE`,
`FOREGROUND_SERVICE_LOCATION`, `POST_NOTIFICATIONS`, `WAKE_LOCK`, `INTERNET`,
`ACCESS_NETWORK_STATE`, `ACCESS_WIFI_STATE`, `RECEIVE_BOOT_COMPLETED`,
`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`, `SCHEDULE_EXACT_ALARM` (Android 12+, see
[Restart on Android 12+/14](motion-and-power.md#restart-on-android-1214)), `ACTIVITY_RECOGNITION` (runtime permission on
Android 10+; ask with `requestActivityRecognitionPermission()`, without it still/moving detection
uses the IMU only). The barometer is optional (`uses-feature … barometer required=false`).
`QUERY_ALL_PACKAGES` is **not** used.

- `minSdk` 24. Needs Google Play Services for the fused provider (falls back to raw GPS
  automatically) and for Play Integrity.
- An `http://` (non-https) endpoint needs `android:usesCleartextTraffic="true"` in your app.
- Notification icon: put a monochrome drawable in your app (e.g. `res/drawable/ic_stat_location.png`)
  and set `NotificationConfig(iconName: 'ic_stat_location')`. Default: the launcher icon. See
  [Customization](customization.md#customization) for every notification, permission and text option.
- **Google Play**: background location and `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` must be
  justified in Play Console (permission form + demo video), see the [checklist](#google-play-checklist).
- The background engine registers only this plugin. Other plugins are not available in the
  background isolate (not needed: HTTP uses `dart:io`).

## iOS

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

`NSMotionUsageDescription` is **required** for activity recognition (`CMMotionActivityManager`) and
the barometer (`CMAltimeter`); without it both are disabled automatically (no crash).

In `AppDelegate.swift` call `restoreOnLaunch()` so tracking and the background isolate come back
when iOS relaunches the app in the background (significant change / geofence exit), including after a
**force-quit**:

```swift
import Flutter
import UIKit
import flutter_get_background_loc

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    FlutterGetBackgroundLocPlugin.restoreOnLaunch()
    GeneratedPluginRegistrant.register(with: self)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
```

iOS 15.0 minimum. Geofence and relaunch need **Always** permission. Frameworks: CoreLocation,
CoreMotion (the accelerometer needs no permission / Info.plist key).

## Android start pre-check
`startService()` first checks the location permission (Android 14 throws `SecurityException` for an
FGS of type `location` without it) and, when the app is in the background, the same rules as a restart
(ACCESS_BACKGROUND_LOCATION and exact alarm / battery exemption). If not allowed, `startService`
returns `false`, with an `error` event `startBlocked` + status `startBlocked` carrying the reason (also
`healthCheck().startBlocked`); `ForegroundServiceStartNotAllowedException` / `SecurityException` from the
OS are caught → `startForegroundFailed`. In the service `startForeground()` is called **first** in
`onStartCommand` (a minimal fallback notification if the full one cannot be built), the config is read
from a cache (`ConfigStore` memoised and pre-warmed on a background thread), and every later failure is
reported (`startFailed`).

## Exact-alarm permission changes
A receiver for `ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED`: when the permission is **granted**
→ status `exactAlarmGranted`, `restartBlocked` is cleared and the restart is rescheduled (or the service
is started right away if it should be running); when **revoked** → status `exactAlarmRevoked`.

## Wi-Fi & indoor accuracy (Android)
Fused location uses access-point scanning: **the Wi-Fi radio must be on, not connected** (or "Wi-Fi
scanning" enabled in Location settings). `healthCheck()` has `wifiEnabled` and `wifiScanAvailable`
(+ a "Wi-Fi is off" warning); each fix carries `wifiOn`, and the indoor score adds the reason `wifiOff`
(weight 0.10, only when accuracy is already poor). The manifest adds `ACCESS_WIFI_STATE` (a normal
permission; it neither scans nor reads the SSID). Disable with `readWifiState: false`.

## Background-location disclosure (Google Play)
```dart
final out = await BackgroundLocationDisclosure.requestWithDisclosure(
  context,
  appName: 'Fast Courier',
  texts: const BackgroundDisclosureTexts(
    purpose: 'track the courier position while delivering parcels',
    footer: 'Privacy policy: https://example.com/privacy',
  ),
);
if (!out.accepted) return; // no system prompt is shown
// out.permission == LocationPermissionStatus.always -> continue with startService
```
The default dialog is in English, cannot be dismissed by tapping outside (an explicit choice is
required), appears **before** the system location / background prompt, and is skipped when the
permission is already `always`. Replace the text with `BackgroundDisclosureTexts` (`{app}` and
`{purpose}` are substituted) or your own UI through `builder`. Keep the three mandatory statements: the
app **collects location data**, **even when the app is closed or not in use**, and **which feature uses it**.

#### Google Play checklist
(*Location permissions* & *User Data* policies)
1. **Play Console → App content → Sensitive app permissions → Location**: fill in the *Background
   location access declaration*; explain the core feature that needs background location and why
   foreground location is not enough.
2. **Demo video** (YouTube, unlisted, ≤ 30 s): show the user enabling the feature, the *disclosure*
   dialog (above), the system prompt "Allow all the time" and the feature running in the background
   (the tracking notification).
3. **Privacy policy**: a public URL in Play Console and in the app; state which location is collected,
   the purpose, where it is sent (your server), retention and how to delete the data.
4. **Data safety form**: Location (approximate & precise) *collected* + *shared* if sent to a server; mark
   the purpose (App functionality) and encryption in transit (use HTTPS).
5. Justify `SCHEDULE_EXACT_ALARM` (restart) and `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` if asked;
   **do not** use `USE_EXACT_ALARM`.
6. Do not ask for background permission the first time the app opens without context; call
   `requestWithDisclosure` when the user turns the tracking feature on.

## Removing permissions you do not use
The plugin declares `ACTIVITY_RECOGNITION` (Activity Transition API, still/moving detection). If you
disable `motion.enableActivityRecognition` and do not need the permission (avoiding Play questions / a
prompt), remove it in your **app** manifest:
```xml
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
          xmlns:tools="http://schemas.android.com/tools">
  <uses-permission android:name="android.permission.ACTIVITY_RECOGNITION" tools:node="remove" />
  <!-- without Wi-Fi state: -->
  <uses-permission android:name="android.permission.ACCESS_WIFI_STATE" tools:node="remove" />
</manifest>
```
Without that permission the plugin still works (still/moving detection uses the IMU / speed). Without
`ACCESS_WIFI_STATE`, `wifiEnabled` / `wifiOn` are `null`.

## iOS: `didFailWithError`
`kCLErrorDomain` 1 (*denied*) → status **and** error `permissionDenied`; code 0 (*locationUnknown*,
transient) → status `locationUnknown` only; other errors → `locationError` with domain/code.

## iOS: surviving a force-quit

- Normal tracking: `startUpdatingLocation`, `allowsBackgroundLocationUpdates`,
  `pausesLocationUpdatesAutomatically = false`.
- **Significant location change** (`useSignificantChanges`, ~500 m) and a **dynamic geofence**
  (`useRegionMonitoring`, radius `geofenceRadiusMeters` default 200 m, minimum 100 m) around the last
  accurate fix; re-armed when the user moves > ½ radius and on every `didExitRegion`.
- Both relaunch an app that was force-quit. `restoreOnLaunch()` in the AppDelegate restarts the standard
  updates + the background Dart isolate; the statuses `restored` / `geofenceExit` go to `statusStream`.

## Devices with a "battery killer" (Xiaomi, Oppo, Vivo, Samsung, …)

A foreground service + `stopWithTask=false` + `START_STICKY` is often not enough on MIUI/HyperOS,
ColorOS, FuntouchOS, One UI, etc. The plugin ships helpers **built from scratch** (no
`disable_battery_optimization_2` / `flutter_doki`) over the plugin's own `MethodChannel`:

| Native (Kotlin) | Dart |
|---|---|
| `PowerManager.isIgnoringBatteryOptimizations` | `isBatteryOptimizationIgnored()` |
| `ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` (`package:` URI, `NEW_TASK`) | `requestDisableBatteryOptimization()` |
| `Build.MANUFACTURER` | `getManufacturer()` |
| per-vendor autostart activity candidates | `openOemAutostartSettings()` → `OemSettingsResult` |
| non-stock vendor families | `needsOemAutostart()` |
| `SharedPreferences` ("user confirmed" flag) | used internally by `OemBackgroundHelper` |

The old names `isIgnoringBatteryOptimizations()` / `requestIgnoreBatteryOptimizations()` remain as aliases.
On iOS everything is a no-op (`true` / `false`).

```dart
// One call: standard battery request -> vendor-specific autostart guide.
final out = await OemBackgroundHelper.ensureBackgroundPermission(
  context,
  appName: 'Fleet Tracker',
  // force: true,                       // show again even if already confirmed
  // texts: OemGuideTexts(title: 'Enable Autostart ({brand})', steps: {...}),
  // builder: (ctx, guide) => MyDialog(guide),   // your own UI; use guide.openSettings()/close()
);
print(out.batteryOptimizationIgnored); // standard permission granted?
print(out.guideShown);                 // dialog shown this time?

// Or manually:
final r = await bgLocation.openOemAutostartSettings();
// r.outcome: vendor (vendor autostart page) | fallback (app details) | none
```

Flow of `ensureBackgroundPermission`:

1. If not yet exempt, show the system "ignore battery optimisation" dialog, wait for the user to return
   to the app, then re-check.
2. On a vendor device (Xiaomi/POCO/Redmi, Oppo/Realme, Vivo/iQOO, Huawei/Honor, Samsung, OnePlus, Asus,
   Letv, HTC, Nokia, Tecno/Infinix/itel, Meizu) show an **English guide dialog** (built on the widgets layer, so it works with the
   legacy Material library, `material_ui` or `cupertino_ui`; pass a `builder` for your own design) with vendor-specific steps: turn on *Autostart*, set the battery saver to *No restrictions*,
   lock the app in Recent apps. **Open settings** opens the vendor page.
3. Vendors **expose no API to read the Autostart state**, so the dialog has a checkbox *"I've set it up,
   don't remind me again"*. The choice is stored in native `SharedPreferences` (no `shared_preferences`
   package) so the dialog does not keep appearing. `force: true` or `OemBackgroundHelper.resetGuide()`
   shows it again.

`openOemAutostartSettings()` tries a **candidate list** of components per vendor (e.g. ColorOS old/new
`com.coloros.safecenter` → `com.oplus.safecenter` → `com.coloros.oppoguardelf`, Vivo
`com.vivo.permissionmanager` → `com.iqoo.secure`, Huawei `startupmgr` → `optimize.process.ProtectActivity`,
OnePlus, Asus, Letv, …). Each candidate is checked with `PackageManager.resolveActivity` and started in a
`try/catch`; if none opens → `ACTION_APPLICATION_DETAILS_SETTINGS` (`OemSettingsOutcome.fallback`).

Notes:
- Android 11+ package visibility is handled with a `<queries>` block (22 vendor packages) in the plugin
  manifest, **without** `QUERY_ALL_PACKAGES`. If you add candidates in `OemHelper.kt`, add their packages
  to `<queries>`.
- Samsung: the real Device Care package is `com.samsung.android.lool` (not `looper`);
  `com.samsung.android.looper/...OverviewActivity` from the first draft stays as the last candidate but
  is most likely absent and is skipped automatically.
- Vendor activity names are unofficial and change between ROM versions; the list is *best effort*.
- The service stays `stopWithTask=false`, `foregroundServiceType="location"`, `START_STICKY`.

Per-brand reference: <https://dontkillmyapp.com>.

# Customization


Everything a user sees can be changed, and everything is optional: the defaults reproduce the
behaviour of earlier versions.

| What | API | Platform |
|---|---|---|
| Notification texts, live-text format, location-off text | `NotificationConfig.title/text/liveTextTemplate/liveTitleTemplate/locationDisabledText/subText/mockLabel` | Android |
| Notification icons, colour | `iconName`, `largeIconName`, `color`, `colorized` | Android |
| Channel | `channelId/channelName/channelDescription/importance/showBadge` | Android 8+ |
| Lock screen, pinning, expand, timestamp | `visibility`, `ongoing`, `bigText`, `showTimestamp` | Android |
| Tap on the notification | `tapAction` (`openApp`/`deepLink`/`none`) + `tapDeepLink` | Android |
| Buttons | `actions: [NotificationAction.stop/openApp/deepLink/event]` (max 3) | Android |
| Update while tracking | `updateNotification(config)`, `setNotificationText(...)`, `clearNotificationText()` | Android (iOS: no-op) |
| Permission flow texts and UI | `LocationPermissionFlow.run(context, texts:, promptBuilder:, skip:)` | both |
| Own permission UI | `permissionState()`, `requestPermission()`, `requestBackgroundPermission()`, `openAppSettings()` | both |
| Play disclosure texts / UI | `BackgroundDisclosureTexts`, `BackgroundDisclosureBuilder` | both |
| Battery / OEM guide | `OemGuideTexts`, `OemGuideBuilder` | Android |
| Resume notification | `restart.resumeTitle/resumeText/resumeChannelName` | Android |
| Diagnostics wording | `HealthStatus.warningsWith(HealthWarningTexts(...))` | both |
| iOS permission strings | your `Info.plist` (see below) | iOS |

### Foreground-service notification
```dart
await bgLocation.startService(
  config: LocationConfig(
    notification: NotificationConfig(
      title: 'Delivery in progress',
      text: 'Waiting for GPS...',
      subText: 'Fast Courier',
      iconName: 'ic_stat_courier',      // white-on-transparent drawable of your app
      largeIconName: 'courier_logo',    // optional drawable/mipmap
      color: 0xFF00897B,                // ARGB; Colors.teal.toARGB32()
      colorized: true,
      channelId: 'courier_tracking',
      channelName: 'Courier tracking',
      channelDescription: 'Shown while your position is being shared',
      importance: NotificationImportance.low,
      visibility: NotificationVisibility.public,
      // Live text. Placeholders: {lat} {lng} {accuracy} {speedKmh} {speedMs} {speedMph} {bearing}
      // {altitude} {provider} {time} {battery} {satellites} {used} {mock} {mockSuffix}
      liveTextTemplate: '{speedKmh} km/h · ±{accuracy} m · {time}',
      liveTitleTemplate: 'Driving {speedKmh} km/h',
      mockLabel: 'FAKE GPS',
      liveUpdateIntervalMs: 3000,
      locationDisabledText: 'GPS is off - please turn it on',
      tapAction: NotificationTapAction.deepLink,
      tapDeepLink: 'myapp://delivery/current',
      actions: [
        NotificationAction.stop(label: 'End delivery'),
        NotificationAction.openApp(label: 'Open'),
        NotificationAction.event(id: 'pause', label: 'Pause'),
      ],
    ),
  ),
);

// React to the `event` button (the app does not open):
bgLocation.statusStream.listen((e) {
  if (e['status'] == 'notificationAction' && e['message'] == 'pause') { /* ... */ }
});

// Change it later without restarting tracking:
await bgLocation.updateNotification(const NotificationConfig(title: 'Delivery paused'));
// ...or just show your own text until you clear it:
await bgLocation.setNotificationText(title: 'Trip 12', text: '3.2 km so far');
await bgLocation.clearNotificationText();
```

* **Icons** are resource *names* of the host app (`drawable` first, then `mipmap`). The plugin also
  ships a monochrome pin: `iconName: 'fgbl_ic_location'`. A missing resource is never fatal: the app
  launcher icon is used, an `error` event `notificationIconMissing` is emitted once, and
  `healthCheck().notificationIconResolved` / `notificationLargeIconResolved` turn `false` (also listed
  in `HealthStatus.warnings`). Keep the status-bar icon a white silhouette on a transparent
  background, otherwise Android draws a solid square.
* Release builds with `shrinkResources true` remove drawables that are only referenced by name from
  Dart. Add `android/app/src/main/res/raw/keep.xml`:
  `<resources xmlns:tools="http://schemas.android.com/tools" tools:keep="@drawable/ic_stat_*,@drawable/courier_logo" />`
* `importance` (and the channel sound/vibration) is **frozen by Android** once a channel exists on the
  device. To apply a different importance, change `channelId`. Name and description update in place.
* `event` buttons report on `statusStream` (`status: notificationAction`, `message: <id>`); `openApp`
  buttons start your launcher activity with the string extra `fgbl_action` = the action id.
* `updateNotification` replaces the notification settings that are stored for automatic restarts and
  re-posts the notification immediately; the tracking engine is not restarted. `updateConfig` still
  restarts tracking.
* iOS has no persistent notification (iOS shows the blue status-bar indicator), so `NotificationConfig`
  does nothing there.

### Permission flow
`LocationPermissionFlow` is an optional ready-made flow: device location switch → rationale → system
prompt → (permanently denied: settings page) → Play disclosure → "Allow all the time" hint (Android) →
notification permission → activity recognition. Every dialog text is a `PermissionPrompt` (`{app}` is
substituted); set a prompt to `null` to drop that dialog, list steps in `skip`, or draw all dialogs
yourself with `promptBuilder`. Run it **before** `startService` (see Quick start).
```dart
final result = await LocationPermissionFlow.run(
  context,
  appName: 'Fast Courier',
  texts: const PermissionFlowTexts(
    rationale: PermissionPrompt(
      title: 'Where are you?',
      body: '{app} needs your position to assign parcels. Choose "While using the app" next.',
      confirm: 'Got it',
      cancel: 'Later',
    ),
    backgroundSettings: PermissionPrompt(
      title: 'One more step',
      body: 'Pick "Allow all the time" so {app} keeps working with the screen off.',
      confirm: 'Open settings',
    ),
    notification: PermissionPrompt(title: 'Notifications', body: 'We show a tracking notification.'),
    disclosure: BackgroundDisclosureTexts(purpose: 'track your delivery route'),
  ),
  // Optional: your own UI for every step (return true to continue).
  promptBuilder: (context, step, prompt) => showMyBottomSheet(context, step, prompt),
);
if (result.completed) { /* permission is "always" */ }
```
Prefer your own screens? Skip the class and use the granular API:
```dart
final s = await bgLocation.permissionState();
// s.location (denied / deniedForever / whileInUse / always), s.canAskAgain, s.permanentlyDenied,
// s.locationServicesEnabled, s.notificationsEnabled, s.batteryOptimizationIgnored, s.preciseLocation
if (s.permanentlyDenied) await bgLocation.openAppSettings();
else if (!s.foregroundGranted) await bgLocation.requestPermission();
else if (!s.backgroundGranted) await bgLocation.requestBackgroundPermission();
```
What **cannot** be customised: the system permission dialogs themselves (Android and iOS draw and word
them) and the iOS strings inside them (below).

### iOS `Info.plist` strings
iOS shows these strings verbatim, so they belong to your app and cannot be supplied by the plugin:

| Key | Needed for |
|---|---|
| `NSLocationWhenInUseUsageDescription` | **required**, foreground location |
| `NSLocationAlwaysAndWhenInUseUsageDescription` | **required**, "Always" upgrade |
| `NSLocationAlwaysUsageDescription` | recommended (iOS < 11 / fallback) |
| `NSMotionUsageDescription` | recommended (motion / still detection) |
| `NSLocationTemporaryUsageDescriptionDictionary` | only for `requestTemporaryFullAccuracy` |
| `UIBackgroundModes` → `location` | **required** for background tracking |

Suggested wording lives in `IosUsageDescriptions.suggestions`. Translate them with `InfoPlist.strings`
per language. `await bgLocation.checkIosUsageDescriptions()` reports at runtime which required keys or
the `location` background mode are missing (always complete on Android).

### Other texts
* Diagnostics: `health.warningsWith(const HealthWarningTexts(locationOff: 'GPS is off', ...))`.
* Battery / OEM guide dialog: `OemGuideTexts` and `OemGuideBuilder` (see the OEM section).
* Tap-to-resume notification after a blocked restart: `RestartConfig(resumeTitle:, resumeText:, resumeChannelName:)`.
* Everything else the plugin emits is machine-readable (event names, error codes) and never shown to users.

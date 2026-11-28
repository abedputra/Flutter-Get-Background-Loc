// Every dialog is guarded by `usable()` / `context.mounted` before it is shown.
// ignore_for_file: use_build_context_synchronously

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../ui/plain_dialog.dart';

import '../models/status_models.dart';
import '../platform/flutter_get_background_loc_platform.dart';
import 'background_disclosure.dart';

/// Granular snapshot of everything that decides whether tracking can run.
/// Build your own permission screens from it ([FlutterGetBackgroundLoc.permissionState]).
class LocationPermissionState {
  /// Creates a LocationPermissionState.
  const LocationPermissionState({
    required this.location,
    required this.locationServicesEnabled,
    this.notificationsEnabled,
    this.batteryOptimizationIgnored = true,
    this.activityRecognitionGranted = false,
    this.preciseLocation = true,
  });

  /// Location permission (see [LocationPermissionStatus]).
  final LocationPermissionStatus location;

  /// The device-wide location switch (GPS toggle) is on.
  final bool locationServicesEnabled;

  /// Notification permission (Android 13+); null when unknown.
  final bool? notificationsEnabled;

  /// Android: the app is exempt from battery optimisation (iOS: true).
  final bool batteryOptimizationIgnored;

  /// Android 10+ ACTIVITY_RECOGNITION / iOS motion permission.
  final bool activityRecognitionGranted;

  /// iOS 14+: false when only approximate location was granted.
  final bool preciseLocation;

  /// true when the foreground ("while in use") permission is granted.
  bool get foregroundGranted => location.isGranted;

  /// true when "all the time" location is granted.
  bool get backgroundGranted => location == LocationPermissionStatus.always;

  /// The system will not show its prompt again: the user has to use the
  /// app settings page (`openAppSettings`).
  bool get permanentlyDenied => location == LocationPermissionStatus.deniedForever;

  /// The system prompt can still be shown.
  bool get canAskAgain => location == LocationPermissionStatus.denied;

  /// Everything needed for reliable background tracking is in place.
  bool get readyForBackgroundTracking =>
      backgroundGranted && locationServicesEnabled && notificationsEnabled != false;

  @override
  String toString() =>
      'LocationPermissionState(location: ${location.name}, '
      'servicesEnabled: $locationServicesEnabled, notifications: $notificationsEnabled, '
      'batteryOptimizationIgnored: $batteryOptimizationIgnored, '
      'activityRecognition: $activityRecognitionGranted, precise: $preciseLocation)';
}

/// iOS location-related `Info.plist` keys. The strings are owned by the HOST
/// app (iOS shows them verbatim in the system prompt); the plugin cannot
/// supply or change them. Copy the suggestions below into your `Info.plist`.
class IosUsageDescriptions {
  const IosUsageDescriptions._();

  /// `Info.plist` key for when-in-use location.
  static const whenInUse = 'NSLocationWhenInUseUsageDescription';

  /// `Info.plist` key for always-and-when-in-use location.
  static const alwaysAndWhenInUse = 'NSLocationAlwaysAndWhenInUseUsageDescription';

  /// `Info.plist` key for legacy always location.
  static const always = 'NSLocationAlwaysUsageDescription';

  /// `Info.plist` key for motion access.
  static const motion = 'NSMotionUsageDescription';

  /// `Info.plist` key for temporary full accuracy purposes.
  static const temporaryFullAccuracy = 'NSLocationTemporaryUsageDescriptionDictionary';

  /// Keys the plugin needs for background tracking.
  static const required = [whenInUse, alwaysAndWhenInUse];

  /// Keys that improve behaviour when present.
  static const recommended = [motion, always];

  /// Example wording per key (replace `{purpose}` with your feature).
  static const suggestions = <String, String>{
    whenInUse: 'We use your location to {purpose} while you use the app.',
    alwaysAndWhenInUse:
        'We use your location to {purpose}, including when the app is closed or in the background.',
    always: 'We use your location to {purpose}, including when the app is in the background.',
    motion: 'Motion data helps us detect when you are moving to improve location accuracy and save battery.',
  };
}

/// Result of [FlutterGetBackgroundLoc.checkIosUsageDescriptions].
class IosUsageDescriptionReport {
  /// Creates a IosUsageDescriptionReport.
  const IosUsageDescriptionReport({
    this.isIos = false,
    this.present = const [],
    this.missing = const [],
    this.hasLocationBackgroundMode = true,
  });

  /// Builds a IosUsageDescriptionReport from a map; missing keys keep their defaults.
  factory IosUsageDescriptionReport.fromMap(Map<dynamic, dynamic> m) => IosUsageDescriptionReport(
    isIos: m['isIos'] == true,
    present: ((m['present'] as List?) ?? const []).map((e) => '$e').toList(),
    missing: ((m['missing'] as List?) ?? const []).map((e) => '$e').toList(),
    hasLocationBackgroundMode: m['hasLocationBackgroundMode'] as bool? ?? true,
  );

  /// false on Android: nothing to check.
  final bool isIos;

  /// Usage-description keys that are present.
  final List<String> present;

  /// Required keys that are absent from the app's `Info.plist`.
  final List<String> missing;

  /// `UIBackgroundModes` contains `location`.
  final bool hasLocationBackgroundMode;

  /// true when no required key is missing and the location background mode is declared.
  bool get isComplete => missing.isEmpty && hasLocationBackgroundMode;

  @override
  String toString() =>
      'IosUsageDescriptionReport(isIos: $isIos, missing: $missing, backgroundMode: $hasLocationBackgroundMode)';
}

/// Steps of [LocationPermissionFlow].
enum PermissionStep {
  /// Device location switch is off.
  locationServicesOff,

  /// Why the location permission is needed (before the system prompt).
  rationale,

  /// The system will not ask again; send the user to the settings page.
  deniedForever,

  /// Google Play prominent disclosure (before the background prompt).
  backgroundDisclosure,

  /// Android 11+: the system opens a settings page for "Allow all the time".
  backgroundSettings,

  /// Why notifications are needed (before the Android 13+ system prompt).
  notification,

  /// Android 10+ ACTIVITY_RECOGNITION / iOS Motion & Fitness (still / moving).
  activityRecognition,
}

/// One dialog: title, body and the two buttons. `{app}` is replaced in [body].
class PermissionPrompt {
  /// Creates a PermissionPrompt.
  const PermissionPrompt({
    required this.title,
    required this.body,
    this.confirm = 'Continue',
    this.cancel = 'Not now',
  });

  /// Dialog title.
  final String title;

  /// Dialog body.
  final String body;

  /// Label of the confirm button.
  final String confirm;

  /// Label of the cancel button.
  final String cancel;

  /// A copy with `{app}` replaced by [appName].
  PermissionPrompt rendered(String appName) => PermissionPrompt(
    title: title.replaceAll('{app}', appName),
    body: body.replaceAll('{app}', appName),
    confirm: confirm,
    cancel: cancel,
  );
}

/// All dialog texts of the flow. A `null` prompt skips that dialog (the
/// permission itself is still requested).
class PermissionFlowTexts {
  /// Creates a PermissionFlowTexts.
  const PermissionFlowTexts({
    this.rationale = const PermissionPrompt(
      title: 'Location access',
      body:
          '{app} needs your location to record your position. '
          'On the next screen, choose "While using the app" or "Precise".',
    ),
    this.deniedForever = const PermissionPrompt(
      title: 'Location permission is off',
      body: 'Location permission was denied. Open the app settings and allow location for {app}.',
      confirm: 'Open settings',
      cancel: 'Cancel',
    ),
    this.backgroundSettings = const PermissionPrompt(
      title: 'Allow location all the time',
      body:
          'To keep tracking when the app is closed, open the permission screen and choose '
          '"Allow all the time" for {app}.',
      confirm: 'Open permission screen',
      cancel: 'Not now',
    ),
    this.locationServicesOff = const PermissionPrompt(
      title: 'Location is switched off',
      body: 'Turn on location (GPS) in the device settings so {app} can track your position.',
      confirm: 'Open location settings',
      cancel: 'Not now',
    ),
    this.notification,
    this.activityRecognition = const PermissionPrompt(
      title: 'Physical activity',
      body:
          '{app} uses activity recognition to tell when you are still or moving, '
          'so it can save battery and keep the track accurate.',
    ),
    this.disclosure = const BackgroundDisclosureTexts(),
  });

  /// Prompt explaining why location is needed, shown before the system dialog.
  final PermissionPrompt? rationale;

  /// Prompt shown when the permission was denied for good (leads to the settings).
  final PermissionPrompt? deniedForever;

  /// Prompt that sends the user to the settings to choose "Allow all the time".
  final PermissionPrompt? backgroundSettings;

  /// Prompt shown when the device location switch is off.
  final PermissionPrompt? locationServicesOff;

  /// Shown before the Android 13+ notification prompt. null (default) = no dialog.
  final PermissionPrompt? notification;

  /// Shown before the activity-recognition / Motion & Fitness prompt.
  /// null = no in-app dialog (the system prompt is still requested). Declining this
  /// step skips the request but does not cancel the flow: tracking can start without it.
  final PermissionPrompt? activityRecognition;

  /// Texts of the background-location disclosure (use [BackgroundLocationDisclosure]'s builder
  /// via [LocationPermissionFlow.promptBuilder] to replace its UI).
  final BackgroundDisclosureTexts disclosure;
}

/// Replaces the built-in dialog UI of every step with your own. Return true
/// when the user agreed / wants to continue.
typedef PermissionPromptBuilder = Future<bool> Function(
  BuildContext context,
  PermissionStep step,
  PermissionPrompt prompt,
);

/// Result of [LocationPermissionFlow.run].
class PermissionFlowResult {
  /// Creates a PermissionFlowResult.
  const PermissionFlowResult({
    required this.permission,
    required this.shownSteps,
    this.cancelledAt,
    this.openedSettings = false,
  });

  /// Location permission after the flow.
  final LocationPermissionStatus permission;

  /// Steps for which a dialog was displayed.
  final List<PermissionStep> shownSteps;

  /// Step at which the user said "no" (null = never cancelled).
  final PermissionStep? cancelledAt;

  /// The flow sent the user to a system settings page.
  final bool openedSettings;

  /// true when the user declined a step.
  bool get cancelled => cancelledAt != null;

  /// true when the flow finished with "all the time" granted.
  bool get completed => !cancelled && permission == LocationPermissionStatus.always;

  @override
  String toString() =>
      'PermissionFlowResult(permission: ${permission.name}, shown: $shownSteps, cancelledAt: $cancelledAt)';
}

/// Ready-made permission flow with every text and every dialog replaceable.
///
/// Steps: location switch -> rationale -> system prompt -> (denied for good:
/// settings) -> background disclosure -> background prompt -> notification ->
/// activity recognition.
/// Set a prompt to `null` in [PermissionFlowTexts] to skip a dialog, pass a
/// [promptBuilder] to draw the dialogs yourself, or skip the whole class and
/// use `permissionState()` / `requestPermission()` / `openAppSettings()`.
///
/// The system permission dialogs themselves cannot be restyled or reworded:
/// Android and iOS draw them.
class LocationPermissionFlow {
  const LocationPermissionFlow._();

  static FlutterGetBackgroundLocPlatform get _platform => FlutterGetBackgroundLocPlatform.instance;

  static LocationPermissionStatus _p(Object? v) => LocationPermissionStatus.parse(v);

  static Future<bool> _ask(
    BuildContext context,
    PermissionStep step,
    PermissionPrompt prompt,
    PermissionPromptBuilder? builder,
    List<PermissionStep> shown,
  ) async {
    shown.add(step);
    if (builder != null) return builder(context, step, prompt);
    final r = await showPlainDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PlainDialog(
        title: prompt.title,
        content: Text(prompt.body),
        actions: [
          PlainDialogButton(label: prompt.cancel, onPressed: () => Navigator.of(ctx).pop(false)),
          PlainDialogButton(
            label: prompt.confirm,
            filled: true,
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
    );
    return r == true;
  }

  /// Runs the flow. [appName] replaces `{app}` in the texts.
  static Future<PermissionFlowResult> run(
    BuildContext context, {
    String appName = 'This app',
    PermissionFlowTexts texts = const PermissionFlowTexts(),
    PermissionPromptBuilder? promptBuilder,
    bool background = true,
    bool notification = true,
    bool activityRecognition = true,
    Set<PermissionStep> skip = const {},
    @visibleForTesting TargetPlatform? platformOverride,
  }) async {
    final shown = <PermissionStep>[];
    var openedSettings = false;
    var status = _p(await _platform.checkPermission());

    PermissionFlowResult done([PermissionStep? cancelledAt]) => PermissionFlowResult(
      permission: status,
      shownSteps: shown,
      cancelledAt: cancelledAt,
      openedSettings: openedSettings,
    );

    bool usable(PermissionStep s, PermissionPrompt? p) =>
        p != null && !skip.contains(s) && context.mounted;

    // 1. device location switch
    final health = await _platform.healthCheck();
    final servicesOn = health['locationEnabled'] != false;
    final offPrompt = texts.locationServicesOff;
    if (!servicesOn && usable(PermissionStep.locationServicesOff, offPrompt)) {
      final ok = await _ask(
        context,
        PermissionStep.locationServicesOff,
        offPrompt!.rendered(appName),
        promptBuilder,
        shown,
      );
      if (ok) {
        await _platform.openLocationSettings();
        openedSettings = true;
      }
    }

    // 2. foreground permission
    if (!status.isGranted) {
      if (status == LocationPermissionStatus.deniedForever) {
        final p = texts.deniedForever;
        if (usable(PermissionStep.deniedForever, p)) {
          final ok = await _ask(
            context,
            PermissionStep.deniedForever,
            p!.rendered(appName),
            promptBuilder,
            shown,
          );
          if (!ok) return done(PermissionStep.deniedForever);
          await _platform.openAppSettings();
          openedSettings = true;
        }
        return done();
      }
      final r = texts.rationale;
      if (usable(PermissionStep.rationale, r)) {
        final ok = await _ask(
          context,
          PermissionStep.rationale,
          r!.rendered(appName),
          promptBuilder,
          shown,
        );
        if (!ok) return done(PermissionStep.rationale);
      }
      status = _p(await _platform.requestPermission());
      if (!status.isGranted) {
        final p = texts.deniedForever;
        if (status == LocationPermissionStatus.deniedForever &&
            usable(PermissionStep.deniedForever, p)) {
          final ok = await _ask(
            context,
            PermissionStep.deniedForever,
            p!.rendered(appName),
            promptBuilder,
            shown,
          );
          if (ok) {
            await _platform.openAppSettings();
            openedSettings = true;
          } else {
            return done(PermissionStep.deniedForever);
          }
        }
        return done();
      }
    }

    // 3. background permission
    if (background && status != LocationPermissionStatus.always) {
      if (!skip.contains(PermissionStep.backgroundDisclosure) && context.mounted) {
        shown.add(PermissionStep.backgroundDisclosure);
        final agreed = await BackgroundLocationDisclosure.show(
          context,
          appName: appName,
          texts: texts.disclosure,
          builder: promptBuilder == null
              ? null
              : (c, title, message) => promptBuilder(
                  c,
                  PermissionStep.backgroundDisclosure,
                  PermissionPrompt(
                    title: title,
                    body: message,
                    confirm: texts.disclosure.accept,
                    cancel: texts.disclosure.decline,
                  ),
                ),
        );
        if (!agreed) return done(PermissionStep.backgroundDisclosure);
      }
      final platform = platformOverride ?? defaultTargetPlatform;
      final hint = texts.backgroundSettings;
      if (platform == TargetPlatform.android && usable(PermissionStep.backgroundSettings, hint)) {
        final ok = await _ask(
          context,
          PermissionStep.backgroundSettings,
          hint!.rendered(appName),
          promptBuilder,
          shown,
        );
        if (!ok) return done(PermissionStep.backgroundSettings);
      }
      status = _p(await _platform.requestBackgroundPermission());
    }

    // 4. notifications
    if (notification) {
      final p = texts.notification;
      if (usable(PermissionStep.notification, p)) {
        final ok = await _ask(
          context,
          PermissionStep.notification,
          p!.rendered(appName),
          promptBuilder,
          shown,
        );
        if (!ok) return done(PermissionStep.notification);
      }
      await _platform.requestNotificationPermission();
    }

    // 5. activity recognition (still / moving). Optional: declining the in-app
    // prompt skips the request but does not cancel the flow.
    if (activityRecognition) {
      final granted = await _platform.checkActivityRecognitionPermission();
      if (!granted) {
        final p = texts.activityRecognition;
        var agreed = true;
        if (usable(PermissionStep.activityRecognition, p)) {
          agreed = await _ask(
            context,
            PermissionStep.activityRecognition,
            p!.rendered(appName),
            promptBuilder,
            shown,
          );
        }
        if (agreed) await _platform.requestActivityRecognitionPermission();
      }
    }
    return done();
  }
}

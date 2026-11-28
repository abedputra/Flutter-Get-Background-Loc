import 'dart:async';

import 'package:flutter/widgets.dart';

import '../ui/plain_dialog.dart';

import '../models/status_models.dart';
import '../platform/flutter_get_background_loc_platform.dart';

/// Texts of the prominent background-location disclosure (English by default).
///
/// `{app}` and `{purpose}` are substituted. Google Play requires the text to
/// say (1) that the app collects location data, (2) that this happens even when
/// the app is closed or not in use, and (3) which feature uses it. Keep these
/// three statements when you customise it.
class BackgroundDisclosureTexts {
  /// Creates a BackgroundDisclosureTexts.
  const BackgroundDisclosureTexts({
    this.title = 'Background location access',
    this.body =
        '{app} collects your location data to {purpose}, '
        'even when the app is closed or not in use.\n\n'
        'Your location is sent to our server while tracking is active. '
        'You can stop it at any time from the app or your device settings.',
    this.purpose = 'track your trips and position',
    this.footer,
    this.accept = 'Agree & continue',
    this.decline = 'Decline',
  });

  /// Dialog title.
  final String title;

  /// Body text; `{app}` and `{purpose}` are substituted.
  final String body;

  /// Feature description inserted into `{purpose}`.
  final String purpose;

  /// Optional extra paragraph, e.g. "Privacy policy: https://…".
  final String? footer;

  /// Label of the accept button.
  final String accept;

  /// Label of the decline button.
  final String decline;

  /// The body with `{app}`, `{purpose}` and the footer substituted.
  String render(String appName) {
    final main = body.replaceAll('{app}', appName).replaceAll('{purpose}', purpose);
    final f = footer;
    return f == null || f.isEmpty ? main : '$main\n\n${f.replaceAll('{app}', appName)}';
  }
}

/// Fully custom disclosure UI. Return `true` when the user agreed.
typedef BackgroundDisclosureBuilder = Future<bool> Function(
  BuildContext context,
  String title,
  String message,
);

/// Result of [BackgroundLocationDisclosure.requestWithDisclosure].
class DisclosureOutcome {
  /// Creates a DisclosureOutcome.
  const DisclosureOutcome({required this.shown, required this.accepted, required this.permission});

  /// The disclosure dialog was displayed.
  final bool shown;

  /// The user agreed (also true when it was skipped because "always" was already granted).
  final bool accepted;

  /// Permission after the flow. When the user declined nothing was requested.
  final LocationPermissionStatus permission;

  @override
  String toString() =>
      'DisclosureOutcome(shown: $shown, accepted: $accepted, permission: ${permission.name})';
}

/// Prominent in-app disclosure that must be shown **before** the system
/// location / background-location prompt (Google Play "User Data" policy).
class BackgroundLocationDisclosure {
  const BackgroundLocationDisclosure._();

  static FlutterGetBackgroundLocPlatform get _platform => FlutterGetBackgroundLocPlatform.instance;

  /// Shows only the disclosure; returns whether the user agreed.
  static Future<bool> show(
    BuildContext context, {
    String appName = 'This app',
    BackgroundDisclosureTexts texts = const BackgroundDisclosureTexts(),
    BackgroundDisclosureBuilder? builder,
  }) async {
    final message = texts.render(appName);
    if (builder != null) return builder(context, texts.title, message);
    final r = await showPlainDialog<bool>(
      context: context,
      barrierDismissible: false, // an explicit choice is required
      builder: (ctx) => PlainDialog(
        title: texts.title,
        content: Text(message),
        actions: [
          PlainDialogButton(label: texts.decline, onPressed: () => Navigator.of(ctx).pop(false)),
          PlainDialogButton(
            label: texts.accept,
            filled: true,
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
    );
    return r == true;
  }

  /// Disclosure -> foreground permission -> background permission.
  ///
  /// Skipped when the permission is already `always`. If the user declines,
  /// **no** system prompt is shown. Safe to call repeatedly.
  static Future<DisclosureOutcome> requestWithDisclosure(
    BuildContext context, {
    String appName = 'This app',
    BackgroundDisclosureTexts texts = const BackgroundDisclosureTexts(),
    BackgroundDisclosureBuilder? builder,
  }) async {
    var status = LocationPermissionStatus.parse(await _platform.checkPermission());
    if (status == LocationPermissionStatus.always) {
      return DisclosureOutcome(shown: false, accepted: true, permission: status);
    }
    if (!context.mounted) {
      return DisclosureOutcome(shown: false, accepted: false, permission: status);
    }
    final agreed = await show(context, appName: appName, texts: texts, builder: builder);
    if (!agreed) return DisclosureOutcome(shown: true, accepted: false, permission: status);
    if (!status.isGranted) {
      status = LocationPermissionStatus.parse(await _platform.requestPermission());
    }
    if (status.isGranted && status != LocationPermissionStatus.always) {
      status = LocationPermissionStatus.parse(await _platform.requestBackgroundPermission());
    }
    return DisclosureOutcome(shown: true, accepted: true, permission: status);
  }
}

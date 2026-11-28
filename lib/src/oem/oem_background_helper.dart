import 'dart:async';

import 'package:flutter/material.dart';

import '../platform/flutter_get_background_loc_platform.dart';
import 'oem_models.dart';

/// Result of [OemBackgroundHelper.ensureBackgroundPermission].
class OemGuideOutcome {
  /// Creates a OemGuideOutcome.
  const OemGuideOutcome({
    required this.batteryOptimizationIgnored,
    required this.needsOemGuide,
    this.guideShown = false,
    this.openedSettings = false,
    this.userConfirmed = false,
    this.manufacturer = '',
  });

  /// Standard Android exemption granted (always true on iOS).
  final bool batteryOptimizationIgnored;

  /// Vendor with an extra autostart manager.
  final bool needsOemGuide;

  /// The dialog was displayed this call (false when skipped or already confirmed).
  final bool guideShown;

  /// The user pressed "Open settings" at least once.
  final bool openedSettings;

  /// The user ticked "already configured" (persisted natively).
  final bool userConfirmed;

  /// Device manufacturer, lower-cased.
  final String manufacturer;

  @override
  String toString() =>
      'OemGuideOutcome(ignored: $batteryOptimizationIgnored, needsGuide: $needsOemGuide, '
      'shown: $guideShown, opened: $openedSettings, confirmed: $userConfirmed)';
}

/// Handed to a custom [OemGuideBuilder] to drive the guide.
class OemGuideController {
  OemGuideController._({
    required this.manufacturer,
    required this.vendor,
    required this.appName,
    required this.texts,
    required this.steps,
    required this.confirmed,
    required Future<OemSettingsResult> Function() open,
    // ignore: prefer_initializing_formals
  }) : _open = open;

  /// Device manufacturer, lower-cased.
  final String manufacturer;

  /// The detected vendor.
  final OemVendor vendor;

  /// The app name shown in the guide.
  final String appName;

  /// The texts of the guide.
  final OemGuideTexts texts;

  /// Vendor steps with `{app}` already substituted.
  final List<String> steps;

  /// Current value of the "already configured" choice.
  bool confirmed;

  /// True once [openSettings] has been called.
  bool openedSettings = false;

  final Future<OemSettingsResult> Function() _open;
  VoidCallback? _close;

  /// Dialog title with placeholders substituted.
  String get title => texts.fill(
    texts.title,
    brand: vendor.hasCustomManager ? vendor.label : manufacturer,
    app: appName,
  );

  /// Introduction text with placeholders substituted.
  String get intro => texts.fill(texts.intro, brand: manufacturer, app: appName);

  /// Opens the vendor autostart page (fallback: app details). Keeps the guide open.
  Future<OemSettingsResult> openSettings() async {
    openedSettings = true;
    return _open();
  }

  /// Closes the guide. The "confirmed" choice is persisted by the helper.
  void close() => _close?.call();
}

/// Builds a custom guide UI from an [OemGuideController].
typedef OemGuideBuilder = Widget Function(BuildContext context, OemGuideController guide);

/// Standard battery exemption + themeable OEM autostart guide, written from
/// scratch on the plugin's own MethodChannel (no third-party packages).
///
/// Vendors expose no API for the real autostart state, so the guide remembers
/// (natively, SharedPreferences) that the user confirmed and then stops nagging
/// unless `force: true`.
class OemBackgroundHelper {
  const OemBackgroundHelper._();

  static FlutterGetBackgroundLocPlatform get _platform => FlutterGetBackgroundLocPlatform.instance;

  /// 1. Standard "ignore battery optimizations" request (waits until the user
  ///    returns from the system dialog, then re-checks).
  /// 2. On vendors with an autostart manager, shows the guide dialog unless the
  ///    user already confirmed (override with [force]).
  ///
  /// iOS / stock Android: nothing is shown; returns immediately.
  static Future<OemGuideOutcome> ensureBackgroundPermission(
    BuildContext context, {
    bool requestBatteryOptimization = true,
    bool force = false,
    String appName = 'this app',
    OemGuideTexts texts = const OemGuideTexts(),
    OemGuideBuilder? builder,
    bool useRootNavigator = true,
    bool waitForSystemDialog = true,
    Duration systemDialogTimeout = const Duration(seconds: 90),
  }) async {
    final p = _platform;
    var ignored = await p.isIgnoringBatteryOptimizations();
    if (!ignored && requestBatteryOptimization) {
      final listener = waitForSystemDialog ? _ReturnWaiter() : null;
      final launched = await p.requestIgnoreBatteryOptimizations();
      if (listener != null) {
        if (launched) await listener.wait(systemDialogTimeout);
        listener.dispose();
      }
      ignored = await p.isIgnoringBatteryOptimizations();
    }

    final needs = await p.needsOemAutostart();
    final manufacturer = await p.getManufacturer();
    if (!needs) {
      return OemGuideOutcome(
        batteryOptimizationIgnored: ignored,
        needsOemGuide: false,
        manufacturer: manufacturer,
      );
    }
    final alreadyConfirmed = await p.isOemGuideConfirmed();
    if ((alreadyConfirmed && !force) || !context.mounted) {
      return OemGuideOutcome(
        batteryOptimizationIgnored: ignored,
        needsOemGuide: true,
        userConfirmed: alreadyConfirmed,
        manufacturer: manufacturer,
      );
    }

    final vendor = OemVendor.fromManufacturer(manufacturer);
    final rawSteps = texts.steps?[vendor] ?? defaultOemSteps(vendor);
    final controller = OemGuideController._(
      manufacturer: manufacturer,
      vendor: vendor,
      appName: appName,
      texts: texts,
      steps: [for (final s in rawSteps) s.replaceAll('{app}', appName)],
      confirmed: alreadyConfirmed,
      open: () async => OemSettingsResult.fromMap(await p.openOemAutostartSettings()),
    );

    await showDialog<void>(
      context: context,
      useRootNavigator: useRootNavigator,
      builder: (ctx) {
        controller._close = () => Navigator.of(ctx, rootNavigator: useRootNavigator).pop();
        return builder != null ? builder(ctx, controller) : OemGuideDialog(guide: controller);
      },
    );

    if (controller.confirmed != alreadyConfirmed) {
      await p.setOemGuideConfirmed(controller.confirmed);
    }
    return OemGuideOutcome(
      batteryOptimizationIgnored: ignored,
      needsOemGuide: true,
      guideShown: true,
      openedSettings: controller.openedSettings,
      userConfirmed: controller.confirmed,
      manufacturer: manufacturer,
    );
  }

  /// Opens the vendor autostart page directly (no dialog).
  static Future<OemSettingsResult> openAutostartSettings() async =>
      OemSettingsResult.fromMap(await _platform.openOemAutostartSettings());

  /// Whether the user already confirmed the vendor settings.
  static Future<bool> isGuideConfirmed() => _platform.isOemGuideConfirmed();

  /// Forget the confirmation so the guide is shown again.
  static Future<void> resetGuide() async => _platform.setOemGuideConfirmed(false);
}

/// Default guide dialog: an [AlertDialog], so it follows the app theme.
class OemGuideDialog extends StatefulWidget {
  /// Creates a OemGuideDialog.
  const OemGuideDialog({super.key, required this.guide});

  /// The controller that drives the dialog.
  final OemGuideController guide;

  @override
  State<OemGuideDialog> createState() => _OemGuideDialogState();
}

class _OemGuideDialogState extends State<OemGuideDialog> {
  @override
  Widget build(BuildContext context) {
    final g = widget.guide;
    final t = g.texts;
    return AlertDialog(
      title: Text(g.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(g.intro),
            const SizedBox(height: 12),
            for (var i = 0; i < g.steps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text('${i + 1}. ${g.steps[i]}'),
              ),
            const SizedBox(height: 8),
            Text(t.footer, style: Theme.of(context).textTheme.bodySmall),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: g.confirmed,
              onChanged: (v) => setState(() => g.confirmed = v ?? false),
              title: Text(t.confirmLabel),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: g.close, child: Text(t.laterLabel)),
        FilledButton(onPressed: g.openSettings, child: Text(t.openLabel)),
      ],
    );
  }
}

/// Completes when the app goes inactive/paused and then resumes again, i.e.
/// when the user comes back from a system settings screen.
class _ReturnWaiter {
  _ReturnWaiter() {
    _listener = AppLifecycleListener(
      onInactive: () => _left = true,
      onHide: () => _left = true,
      onPause: () => _left = true,
      onResume: () {
        if (_left && !_done.isCompleted) _done.complete();
      },
    );
  }

  late final AppLifecycleListener _listener;
  final _done = Completer<void>();
  bool _left = false;

  Future<void> wait(Duration timeout) => _done.future.timeout(timeout, onTimeout: () {});

  void dispose() => _listener.dispose();
}

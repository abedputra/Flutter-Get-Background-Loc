import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_get_background_loc/src/ui/plain_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

/// Scriptable native side of the plugin MethodChannel.
class FakeNative {
  FakeNative({this.manufacturer = 'xiaomi', this.ignored = false, this.needsOem = true});

  String manufacturer;
  bool ignored;
  bool needsOem;
  bool confirmed = false;
  bool grantOnRequest = true;
  String openResult = 'vendor';
  final calls = <String>[];

  Future<Object?> handle(MethodCall call) async {
    calls.add(call.method);
    switch (call.method) {
      case 'isBatteryOptimizationIgnored':
        return ignored;
      case 'requestDisableBatteryOptimization':
        if (grantOnRequest) ignored = true;
        return true;
      case 'getManufacturer':
        return manufacturer;
      case 'needsOemAutostart':
        return needsOem;
      case 'openOemAutostartSettings':
        return {
          'result': openResult,
          'manufacturer': manufacturer,
          'family': 'xiaomi',
          'component': openResult == 'vendor' ? 'com.miui.securitycenter/x.Y' : null,
        };
      case 'isOemGuideConfirmed':
        return confirmed;
      case 'setOemGuideConfirmed':
        confirmed = (call.arguments as Map)['confirmed'] as bool;
        return true;
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_get_background_loc/methods');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late FakeNative native;

  void install(FakeNative n) {
    native = n;
    messenger.setMockMethodCallHandler(channel, n.handle);
  }

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  group('OemVendor', () {
    test('classifies manufacturers/brands', () {
      expect(OemVendor.fromManufacturer('Xiaomi'), OemVendor.xiaomi);
      expect(OemVendor.fromManufacturer('POCO'), OemVendor.xiaomi);
      expect(OemVendor.fromManufacturer('realme'), OemVendor.oppo);
      expect(OemVendor.fromManufacturer('OPPO'), OemVendor.oppo);
      expect(OemVendor.fromManufacturer('vivo'), OemVendor.vivo);
      expect(OemVendor.fromManufacturer('HONOR'), OemVendor.huawei);
      expect(OemVendor.fromManufacturer('samsung'), OemVendor.samsung);
      expect(OemVendor.fromManufacturer('OnePlus'), OemVendor.oneplus);
      expect(OemVendor.fromManufacturer('Google'), OemVendor.other);
      expect(OemVendor.other.hasCustomManager, isFalse);
    });

    test('every vendor has English steps', () {
      for (final v in OemVendor.values) {
        expect(defaultOemSteps(v), isNotEmpty);
      }
      expect(defaultOemSteps(OemVendor.xiaomi).first, contains('Autostart'));
    });
  });

  group('channel API (same plugin channel, no extra channel)', () {
    test('battery + oem methods map to channel names', () async {
      install(FakeNative(ignored: false));
      final plugin = FlutterGetBackgroundLoc();
      expect(await plugin.isBatteryOptimizationIgnored(), isFalse);
      expect(await plugin.requestDisableBatteryOptimization(), isTrue);
      expect(await plugin.isBatteryOptimizationIgnored(), isTrue);
      expect(await plugin.getManufacturer(), 'xiaomi');
      expect(await plugin.needsOemAutostart(), isTrue);
      final r = await plugin.openOemAutostartSettings();
      expect(r.outcome, OemSettingsOutcome.vendor);
      expect(r.openedVendorPage, isTrue);
      expect(r.component, contains('com.miui.securitycenter'));
    });

    test('legacy API names use the new native methods', () async {
      install(FakeNative());
      final plugin = FlutterGetBackgroundLoc();
      await plugin.isIgnoringBatteryOptimizations();
      await plugin.requestIgnoreBatteryOptimizations();
      expect(native.calls, ['isBatteryOptimizationIgnored', 'requestDisableBatteryOptimization']);
    });

    test('fallback / none results', () {
      expect(
        OemSettingsResult.fromMap({'result': 'fallback'}).outcome,
        OemSettingsOutcome.fallback,
      );
      expect(OemSettingsResult.fromMap({'result': 'fallback'}).opened, isTrue);
      expect(OemSettingsResult.fromMap(null).outcome, OemSettingsOutcome.none);
      expect(OemSettingsResult.fromMap({'result': 'none'}).opened, isFalse);
    });
  });

  Widget host(void Function(BuildContext) onTap) => MaterialApp(
    home: Builder(
      builder: (ctx) => Scaffold(
        body: Center(
          child: ElevatedButton(onPressed: () => onTap(ctx), child: const Text('go')),
        ),
      ),
    ),
  );

  group('OemBackgroundHelper.ensureBackgroundPermission', () {
    testWidgets('stock Android / iOS: no dialog', (tester) async {
      install(FakeNative(manufacturer: 'google', needsOem: false, ignored: true));
      OemGuideOutcome? out;
      await tester.pumpWidget(
        host((c) async {
          out = await OemBackgroundHelper.ensureBackgroundPermission(c);
        }),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.byType(PlainDialog), findsNothing);
      expect(out!.needsOemGuide, isFalse);
      expect(out!.batteryOptimizationIgnored, isTrue);
      expect(native.calls, isNot(contains('requestDisableBatteryOptimization')));
    });

    testWidgets('vendor device: standard request, then themed English guide', (tester) async {
      install(FakeNative(manufacturer: 'Xiaomi', ignored: false));
      OemGuideOutcome? out;
      await tester.pumpWidget(
        host((c) async {
          out = await OemBackgroundHelper.ensureBackgroundPermission(
            c,
            appName: 'Tracker',
            waitForSystemDialog: false,
          );
        }),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();

      expect(native.calls, contains('requestDisableBatteryOptimization'));
      expect(find.textContaining('Allow Autostart'), findsOneWidget);
      expect(find.textContaining('Turn on "Autostart"'), findsOneWidget);
      expect(find.textContaining('Tracker'), findsWidgets);
      expect(find.text('Open settings'), findsOneWidget);

      // Open settings keeps the dialog; tick confirm; close via "Later".
      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();
      expect(native.calls, contains('openOemAutostartSettings'));
      expect(find.byType(PlainDialog), findsOneWidget);
      await tester.tap(find.byType(PlainDialogCheck));
      await tester.pump();
      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();

      expect(find.byType(PlainDialog), findsNothing);
      expect(out!.guideShown, isTrue);
      expect(out!.openedSettings, isTrue);
      expect(out!.userConfirmed, isTrue);
      expect(out!.batteryOptimizationIgnored, isTrue);
      expect(native.confirmed, isTrue); // persisted natively
    });

    testWidgets('does not nag after confirmation; force re-shows', (tester) async {
      install(FakeNative(manufacturer: 'oppo', ignored: true)..confirmed = true);
      OemGuideOutcome? out;
      var force = false;
      await tester.pumpWidget(
        host((c) async {
          out = await OemBackgroundHelper.ensureBackgroundPermission(c, force: force);
        }),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.byType(PlainDialog), findsNothing);
      expect(out!.guideShown, isFalse);
      expect(out!.userConfirmed, isTrue);

      force = true;
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.byType(PlainDialog), findsOneWidget);
      await tester.tap(find.byType(PlainDialogCheck)); // un-confirm
      await tester.pump();
      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      expect(native.confirmed, isFalse);
      expect(out!.guideShown, isTrue);
    });

    testWidgets('"Later" without confirming does not persist', (tester) async {
      install(FakeNative(manufacturer: 'vivo', ignored: true));
      await tester.pumpWidget(host((c) => OemBackgroundHelper.ensureBackgroundPermission(c)));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      expect(native.confirmed, isFalse);
      expect(native.calls, isNot(contains('setOemGuideConfirmed')));
    });

    testWidgets('custom texts, steps and builder', (tester) async {
      install(FakeNative(manufacturer: 'samsung', ignored: true));
      await tester.pumpWidget(
        host(
          (c) => OemBackgroundHelper.ensureBackgroundPermission(
            c,
            texts: const OemGuideTexts(
              title: 'Judul {brand}',
              steps: {
                OemVendor.samsung: ['Custom step for {app}'],
              },
            ),
            appName: 'X',
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.text('Judul Samsung'), findsOneWidget);
      expect(find.textContaining('Custom step for X'), findsOneWidget);
      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        host(
          (c) => OemBackgroundHelper.ensureBackgroundPermission(
            c,
            builder: (ctx, g) => Dialog(
              child: TextButton(
                onPressed: () {
                  g.confirmed = true;
                  g.close();
                },
                child: Text('custom ${g.vendor.name} ${g.steps.length}'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('custom samsung'));
      await tester.pumpAndSettle();
      expect(native.confirmed, isTrue);
      await OemBackgroundHelper.resetGuide();
      expect(native.confirmed, isFalse);
    });

    testWidgets('waits for return from the system battery dialog, then re-checks', (tester) async {
      install(FakeNative(manufacturer: 'google', needsOem: false, ignored: false));
      OemGuideOutcome? out;
      await tester.pumpWidget(
        host((c) async {
          out = await OemBackgroundHelper.ensureBackgroundPermission(c);
        }),
      );
      await tester.tap(find.text('go'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(out, isNull); // still waiting for the user to come back
      for (final st in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(st);
      }
      await tester.pumpAndSettle();
      expect(out!.batteryOptimizationIgnored, isTrue);
    });
  });
}

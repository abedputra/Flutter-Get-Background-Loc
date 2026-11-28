import 'package:material_ui/material_ui.dart';
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_get_background_loc/src/ui/plain_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _Platform extends FlutterGetBackgroundLocPlatform with MockPlatformInterfaceMixin {
  _Platform({
    this.permission = 'denied',
    this.locationEnabled = true,
    this.activityRecognitionGranted = true,
  });
  String permission;
  final bool locationEnabled;
  bool activityRecognitionGranted;
  final calls = <String>[];
  Map<String, dynamic>? lastNotification;
  Map<String, dynamic>? lastText;

  @override
  Future<String> checkPermission() async => permission;
  @override
  Future<String> requestPermission() async {
    calls.add('requestPermission');
    permission = 'whileInUse';
    return permission;
  }

  @override
  Future<String> requestBackgroundPermission() async {
    calls.add('requestBackgroundPermission');
    permission = 'always';
    return permission;
  }

  @override
  Future<bool> requestNotificationPermission() async {
    calls.add('requestNotificationPermission');
    return true;
  }

  @override
  Future<bool> openAppSettings() async {
    calls.add('openAppSettings');
    return true;
  }

  @override
  Future<bool> openLocationSettings() async {
    calls.add('openLocationSettings');
    return true;
  }

  @override
  Future<Map<dynamic, dynamic>> healthCheck() async => {
    'locationEnabled': locationEnabled,
    'permission': permission,
    'notificationPermission': false,
  };
  @override
  Future<bool> isIgnoringBatteryOptimizations() async => false;
  @override
  Future<bool> checkActivityRecognitionPermission() async => activityRecognitionGranted;
  @override
  Future<bool> requestActivityRecognitionPermission() async {
    calls.add('requestActivityRecognitionPermission');
    activityRecognitionGranted = true;
    return true;
  }

  @override
  Future<bool> updateNotification(Map<String, dynamic> notification) async {
    lastNotification = notification;
    return true;
  }

  @override
  Future<bool> setNotificationText(Map<String, dynamic> args) async {
    lastText = args;
    return true;
  }

  @override
  Future<Map<dynamic, dynamic>> usageDescriptions() async => {
    'isIos': true,
    'present': ['NSLocationWhenInUseUsageDescription'],
    'missing': ['NSLocationAlwaysAndWhenInUseUsageDescription'],
    'hasLocationBackgroundMode': false,
  };
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(WidgetTester t, Future<void> Function(BuildContext) body) async {
  await t.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (c) => TextButton(onPressed: () => body(c), child: const Text('go')),
      ),
    ),
  );
  await t.tap(find.text('go'));
  await t.pump();
}

void main() {
  group('NotificationConfig', () {
    test('defaults reproduce the previous behaviour', () {
      const d = NotificationConfig();
      expect(d.title, 'Location tracking active');
      expect(d.importance, NotificationImportance.low);
      expect(d.visibility, NotificationVisibility.private);
      expect(d.tapAction, NotificationTapAction.openApp);
      expect(d.actions, isNull); // legacy Stop button
      expect(d.showStopAction, isTrue);
      expect(d.ongoing, isTrue);
      expect(d.liveUpdateIntervalMs, 5000);
      expect(d.effectiveLiveTextTemplate, NotificationTemplate.defaultLiveText);
    });

    test('an old stored map (without new keys) still parses to defaults', () {
      final c = NotificationConfig.fromMap({'title': 'T', 'text': 'x', 'iconName': 'ic'});
      expect(c.title, 'T');
      expect(c.iconName, 'ic');
      expect(c.importance, NotificationImportance.low);
      expect(c.actions, isNull);
      expect(c.locationDisabledText, const NotificationConfig().locationDisabledText);
    });

    test('full round trip', () {
      const c = NotificationConfig(
        title: 'Trip',
        channelId: 'trip',
        channelDescription: 'Trip tracking',
        importance: NotificationImportance.min,
        visibility: NotificationVisibility.public,
        color: 0xFF00897B,
        colorized: true,
        largeIconName: 'logo',
        subText: 'Live',
        bigText: true,
        showTimestamp: false,
        showBadge: true,
        ongoing: false,
        liveTextTemplate: '{speedKmh} km/h',
        liveTitleTemplate: '{time}',
        mockLabel: 'SPOOFED',
        liveUpdateIntervalMs: 2000,
        tapAction: NotificationTapAction.deepLink,
        tapDeepLink: 'myapp://trip',
        actions: [
          NotificationAction.stop(label: 'End trip'),
          NotificationAction.event(id: 'pause', label: 'Pause'),
          NotificationAction.deepLink(label: 'Map', uri: 'myapp://map'),
        ],
      );
      final r = NotificationConfig.fromMap(c.toMap());
      expect(r.toMap(), c.toMap());
      expect(r.actions!.map((a) => a.type), [
        NotificationActionType.stop,
        NotificationActionType.event,
        NotificationActionType.deepLink,
      ]);
      expect(r.color, 0xFF00897B);
      expect(r.showTimestamp, false);
    });

    test('an empty action list is kept (no buttons) and differs from null', () {
      final r = NotificationConfig.fromMap(const NotificationConfig(actions: []).toMap());
      expect(r.actions, isEmpty);
    });

    test('lives inside LocationConfig and RestartConfig carries the channel name', () {
      final cfg = LocationConfig(
        notification: const NotificationConfig(title: 'A', importance: NotificationImportance.high),
        restart: const RestartConfig(resumeChannelName: 'Resume'),
      );
      final r = LocationConfig.fromMap(cfg.toMap());
      expect(r.notification.title, 'A');
      expect(r.notification.importance, NotificationImportance.high);
      expect(r.restart.resumeChannelName, 'Resume');
      expect(const RestartConfig().resumeChannelName, 'Resume tracking');
    });

    test('copyWith keeps untouched fields', () {
      final c = const NotificationConfig(title: 'A', iconName: 'x').copyWith(text: 'B');
      expect([c.title, c.text, c.iconName], ['A', 'B', 'x']);
    });
  });

  group('NotificationTemplate', () {
    final fix = LocationFix(
      latitude: 48.8584,
      longitude: 2.2945,
      timestamp: DateTime(2026, 1, 1, 9, 5, 7),
      accuracy: 4.4,
      speed: 10,
      bearing: 90,
      batteryLevel: 80,
      satellites: 30,
      provider: 'fused',
    );

    test('default template matches the legacy live text', () {
      expect(
        NotificationTemplate.render(NotificationTemplate.defaultLiveText, fix),
        '48.858400, 2.294500  ±4 m  •  36.0 km/h',
      );
    });

    test('placeholders, unknown ones and mock label', () {
      expect(
        NotificationTemplate.render('{speedMs} m/s {bearing}° {battery}% {provider} {nope}', fix),
        '10.0 m/s 90° 80% fused {nope}',
      );
      expect(NotificationTemplate.render('{time}', fix), '09:05:07');
      final mock = fix.copyWith(isMock: true);
      expect(NotificationTemplate.render('x{mockSuffix}', mock, mockLabel: 'SPOOF'), 'x  •  SPOOF');
      expect(NotificationTemplate.render('x{mock}', fix), 'x');
    });
  });

  group('runtime API', () {
    test('updateNotification / setNotificationText reach the platform', () async {
      final p = _Platform();
      FlutterGetBackgroundLocPlatform.instance = p;
      final api = FlutterGetBackgroundLoc();
      expect(
        await api.updateNotification(const NotificationConfig(title: 'Live', iconName: 'ic')),
        isTrue,
      );
      expect(p.lastNotification!['title'], 'Live');
      expect(p.lastNotification!['iconName'], 'ic');
      await api.setNotificationText(title: 'Trip 3', text: '2 km');
      expect(p.lastText, {'title': 'Trip 3', 'text': '2 km', 'clear': false});
      await api.clearNotificationText();
      expect(p.lastText!['clear'], true);
    });

    test('permissionState composes the granular snapshot', () async {
      FlutterGetBackgroundLocPlatform.instance = _Platform(permission: 'deniedForever');
      final s = await FlutterGetBackgroundLoc().permissionState();
      expect(s.permanentlyDenied, isTrue);
      expect(s.canAskAgain, isFalse);
      expect(s.notificationsEnabled, isFalse);
      expect(s.batteryOptimizationIgnored, isFalse);
      expect(s.activityRecognitionGranted, isTrue);
      expect(s.readyForBackgroundTracking, isFalse);
      FlutterGetBackgroundLocPlatform.instance = _Platform(permission: 'always');
      expect((await FlutterGetBackgroundLoc().permissionState()).backgroundGranted, isTrue);
    });

    test('iOS usage-description report', () async {
      FlutterGetBackgroundLocPlatform.instance = _Platform();
      final r = await FlutterGetBackgroundLoc().checkIosUsageDescriptions();
      expect(r.isIos, isTrue);
      expect(r.missing, [IosUsageDescriptions.alwaysAndWhenInUse]);
      expect(r.isComplete, isFalse);
      expect(const IosUsageDescriptionReport().isComplete, isTrue);
    });
  });

  group('HealthStatus warnings', () {
    test('default English text, replaceable', () {
      final h = HealthStatus({
        'isRunning': false,
        'locationEnabled': false,
        'permission': 'whileInUse',
      });
      expect(h.warnings, contains('Location services (GPS) are off'));
      final id = h.warningsWith(const HealthWarningTexts(locationOff: 'GPS OFF!'));
      expect(id, contains('GPS OFF!'));
    });

    test('icon problems are reported with the name', () {
      final h = HealthStatus({
        'locationEnabled': true,
        'permission': 'always',
        'notificationIconResolved': false,
        'notificationIconName': 'ic_nope',
      });
      expect(h.notificationIconResolved, isFalse);
      expect(h.warnings.single, contains('ic_nope'));
    });
  });

  group('LocationPermissionFlow', () {
    testWidgets('shows rationale then requests, then disclosure + background hint', (t) async {
      final p = _Platform();
      FlutterGetBackgroundLocPlatform.instance = p;
      late PermissionFlowResult result;
      await _pump(t, (c) async {
        result = await LocationPermissionFlow.run(
          c,
          appName: 'Demo',
          texts: const PermissionFlowTexts(
            rationale: PermissionPrompt(title: 'Why?', body: 'Demo needs GPS', confirm: 'Sure'),
          ),
          platformOverride: TargetPlatform.android,
        );
      });
      expect(find.text('Why?'), findsOneWidget);
      await t.tap(find.text('Sure'));
      await t.pumpAndSettle();
      expect(find.text('Background location access'), findsOneWidget);
      await t.tap(find.text('Agree & continue'));
      await t.pumpAndSettle();
      expect(find.text('Allow location all the time'), findsOneWidget);
      await t.tap(find.text('Open permission screen'));
      await t.pumpAndSettle();
      expect(p.calls, [
        'requestPermission',
        'requestBackgroundPermission',
        'requestNotificationPermission',
      ]);
      expect(result.completed, isTrue);
      expect(result.shownSteps, [
        PermissionStep.rationale,
        PermissionStep.backgroundDisclosure,
        PermissionStep.backgroundSettings,
      ]);
    });

    testWidgets('null prompts and skip hide every dialog; a custom builder replaces the UI', (
      t,
    ) async {
      final p = _Platform();
      FlutterGetBackgroundLocPlatform.instance = p;
      final seen = <PermissionStep>[];
      late PermissionFlowResult result;
      await _pump(t, (c) async {
        result = await LocationPermissionFlow.run(
          c,
          texts: const PermissionFlowTexts(backgroundSettings: null),
          promptBuilder: (ctx, step, prompt) async {
            seen.add(step);
            return true;
          },
        );
      });
      await t.pumpAndSettle();
      expect(seen, [PermissionStep.rationale, PermissionStep.backgroundDisclosure]);
      expect(result.completed, isTrue);
      expect(find.byType(PlainDialog), findsNothing);

      // fully silent flow
      final p2 = _Platform();
      FlutterGetBackgroundLocPlatform.instance = p2;
      await _pump(t, (c) async {
        result = await LocationPermissionFlow.run(
          c,
          texts: const PermissionFlowTexts(rationale: null, backgroundSettings: null),
          skip: {PermissionStep.backgroundDisclosure},
        );
      });
      await t.pumpAndSettle();
      expect(result.shownSteps, isEmpty);
      expect(p2.calls.first, 'requestPermission');
    });

    testWidgets('declining the rationale stops the flow without a system prompt', (t) async {
      final p = _Platform();
      FlutterGetBackgroundLocPlatform.instance = p;
      late PermissionFlowResult result;
      await _pump(t, (c) async {
        result = await LocationPermissionFlow.run(c);
      });
      await t.tap(find.text('Not now'));
      await t.pumpAndSettle();
      expect(result.cancelledAt, PermissionStep.rationale);
      expect(p.calls, isEmpty);
    });

    testWidgets('permanently denied sends the user to settings', (t) async {
      final p = _Platform(permission: 'deniedForever');
      FlutterGetBackgroundLocPlatform.instance = p;
      late PermissionFlowResult result;
      await _pump(t, (c) async {
        result = await LocationPermissionFlow.run(c, appName: 'Demo');
      });
      expect(find.textContaining('allow location for Demo'), findsOneWidget);
      await t.tap(find.text('Open settings'));
      await t.pumpAndSettle();
      expect(p.calls, ['openAppSettings']);
      expect(result.openedSettings, isTrue);
    });

    testWidgets('location switch off prompts for location settings', (t) async {
      final p = _Platform(locationEnabled: false, permission: 'always');
      FlutterGetBackgroundLocPlatform.instance = p;
      await _pump(t, (c) async {
        await LocationPermissionFlow.run(c, notification: false);
      });
      await t.tap(find.text('Open location settings'));
      await t.pumpAndSettle();
      expect(p.calls, ['openLocationSettings']);
    });

    testWidgets('requests activity recognition when it is not already granted', (t) async {
      final p = _Platform(permission: 'always', activityRecognitionGranted: false);
      FlutterGetBackgroundLocPlatform.instance = p;
      late PermissionFlowResult result;
      await _pump(t, (c) async {
        result = await LocationPermissionFlow.run(c, notification: false, appName: 'Demo');
      });
      expect(find.text('Physical activity'), findsOneWidget);
      expect(find.textContaining('Demo uses activity recognition'), findsOneWidget);
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      expect(p.calls, ['requestActivityRecognitionPermission']);
      expect(result.completed, isTrue);
      expect(result.shownSteps, [PermissionStep.activityRecognition]);
    });

    testWidgets('declining activity recognition does not cancel the flow', (t) async {
      final p = _Platform(permission: 'always', activityRecognitionGranted: false);
      FlutterGetBackgroundLocPlatform.instance = p;
      late PermissionFlowResult result;
      await _pump(t, (c) async {
        result = await LocationPermissionFlow.run(c, notification: false);
      });
      await t.tap(find.text('Not now'));
      await t.pumpAndSettle();
      expect(p.calls, isEmpty);
      expect(result.cancelled, isFalse);
      expect(result.completed, isTrue);
    });
  });
}

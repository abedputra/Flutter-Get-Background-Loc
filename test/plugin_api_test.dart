import 'package:flutter/services.dart';
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_get_background_loc/methods');
  const events = EventChannel('flutter_get_background_loc/events');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  MockStreamHandlerEventSink? sink;

  setUpAll(() {
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(onListen: (args, s) => sink = s),
    );
  });

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'startService':
        case 'stopService':
        case 'isRunning':
          return true;
        case 'checkPermission':
          return 'always';
        case 'healthCheck':
          return {
            'isRunning': true,
            'permission': 'always',
            'locationEnabled': true,
            'fixCount': 3,
            'backgroundIsolateRunning': true,
          };
        case 'sendNow':
          final id = (call.arguments as Map)['requestId'];
          Future<void>.delayed(const Duration(milliseconds: 5), () {
            sink?.success({
              'type': 'sendResult',
              'success': true,
              'statusCode': 200,
              'requestId': id,
            });
          });
          return {'accepted': true};
        case 'requestIntegrityToken':
          return 'token-abc';
      }
      return null;
    });
  });

  test('startService serializes config (UI never uploads itself)', () async {
    final plugin = FlutterGetBackgroundLoc();
    await plugin.startService(
      config: const LocationConfig(intervalMs: 1500, send: SendConfig(url: 'https://x.test')),
    );
    final start = calls.firstWhere((c) => c.method == 'startService');
    expect((start.arguments as Map)['intervalMs'], 1500);
    expect(((start.arguments as Map)['send'] as Map)['mode'], 'dart');
  });

  test('processed events feed raw/filtered/decision streams', () async {
    final plugin = FlutterGetBackgroundLoc();
    final out = <LocationFix>[];
    final decisions = <FilterDecision>[];
    final s1 = plugin.positionStream.listen(out.add);
    final s2 = plugin.filterResultStream.listen((r) => decisions.add(r.decision));
    await Future<void>.delayed(Duration.zero);
    sink!.success({'type': 'processed', 'decision': 'warmingUp', 'raw': fixAt(0).toMap()});
    sink!.success({
      'type': 'processed',
      'decision': 'accepted',
      'raw': fixAt(1).toMap(),
      'output': fixAt(1).copyWith(filtered: true).toMap(),
    });
    await Future<void>.delayed(Duration.zero);
    expect(decisions, [FilterDecision.warmingUp, FilterDecision.accepted]);
    expect(out.single.filtered, isTrue);
    await s1.cancel();
    await s2.cancel();
  });

  test('sendLocation relays to the background isolate and awaits its result', () async {
    final plugin = FlutterGetBackgroundLoc();
    final r = await plugin.sendLocation(extraFields: {'note': 'manual'});
    expect(r.success, isTrue);
    final args = calls.lastWhere((c) => c.method == 'sendNow').arguments as Map;
    expect(args['extraFields'], {'note': 'manual'});
    expect(r.requestId, args['requestId']);
  });

  test('permission, health and integrity helpers', () async {
    final plugin = FlutterGetBackgroundLoc();
    expect(await plugin.checkPermission(), LocationPermissionStatus.always);
    final h = await plugin.healthCheck();
    expect(h.fixCount, 3);
    expect(h.backgroundIsolateRunning, isTrue);
    expect(await plugin.requestIntegrityToken(cloudProjectNumber: 123), 'token-abc');
  });
}

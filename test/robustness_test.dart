import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_get_background_loc/src/ui/plain_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('fgbl_rb'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('PersistentQueue corruption', () {
    test('discards corrupt / torn / non-object lines, counts them and repairs the file', () {
      final path = '${dir.path}/q.jsonl';
      File(path).writeAsStringSync(
        '{"n":1}\n'
        'this is not json\n'
        '\n'
        '123\n' // valid JSON but not a record
        '{"n":2}\n'
        '{"n":3,"torn":', // torn write: no closing, no trailing newline
      );
      var reported = -1;
      final q = PersistentQueue(filePath: path, onCorrupt: (n) => reported = n);
      expect(q.peek(10), ['{"n":1}', '{"n":2}']);
      expect(q.corruptLines, 3);
      expect(reported, 3);
      // The file was rewritten clean (atomic temp + rename) and ends with a newline.
      expect(File(path).readAsStringSync(), '{"n":1}\n{"n":2}\n');
      expect(File('$path.tmp').existsSync(), isFalse);
      // A later append must not glue onto a torn line.
      q.add('{"n":4}');
      expect(PersistentQueue(filePath: path).peek(10), ['{"n":1}', '{"n":2}', '{"n":4}']);
    });

    test('a missing trailing newline alone is repaired', () {
      final path = '${dir.path}/q.jsonl';
      File(path).writeAsStringSync('{"n":1}');
      final q = PersistentQueue(filePath: path);
      expect(q.corruptLines, 0);
      q.add('{"n":2}');
      expect(PersistentQueue(filePath: path).peek(5), ['{"n":1}', '{"n":2}']);
    });

    test('invalid UTF-8 does not crash the load', () {
      final path = '${dir.path}/q.jsonl';
      File(path).writeAsBytesSync([
        ...utf8.encode('{"n":1}\n'),
        0xff,
        0xfe,
        0x0a,
        ...utf8.encode('{"n":2}\n'),
      ]);
      final q = PersistentQueue(filePath: path);
      expect(q.peek(5), ['{"n":1}', '{"n":2}']);
      expect(q.corruptLines, 1);
    });

    test('uploader reports discarded lines through onWarning', () {
      final path = '${dir.path}/q.jsonl';
      File(path).writeAsStringSync('{"a":1}\nBROKEN\n');
      String? warning;
      final up = LocationUploader(
        const SendConfig(url: 'https://x.test'),
        queueFilePath: path,
        poster: (u, h, b, t) async => 200,
        onWarning: (m) => warning = m,
      );
      expect(up.queueSize, 1);
      expect(up.corruptLines, 1);
      expect(warning, contains('1 corrupt queue line(s)'));
      up.dispose();
    });
  });

  group('4xx bisect', () {
    test('only the bad record is dropped, the rest is delivered', () async {
      final delivered = <int>[];
      var posts = 0;
      final up = LocationUploader(
        const SendConfig(
          url: 'https://x.test',
          intervalMs: 0,
          batchSize: 16,
          syncThreshold: 16,
          recordIds: false,
        ),
        poster: (u, h, b, t) async {
          posts++;
          final list = (jsonDecode(b) as List).cast<Map<String, dynamic>>();
          if (list.any((m) => m['bad'] == true)) return 422;
          delivered.addAll(list.map((m) => m['n'] as int));
          return 200;
        },
      );
      for (var i = 0; i < 15; i++) {
        expect(await up.enqueue({'n': i, if (i == 9) 'bad': true}), isNull);
      }
      final r = await up.enqueue({'n': 15});
      expect(delivered, [
        for (var i = 0; i < 16; i++)
          if (i != 9) i,
      ], reason: 'order preserved');
      expect(up.queueSize, 0);
      expect(up.droppedCount, 1);
      expect(r!.sentCount, 15);
      expect(r.droppedCount, 1);
      expect(r.success, isFalse);
      expect(r.error, contains('1 record(s) rejected'));
      // bisection, not one request per record: 1 + ~2*log2(16)
      expect(posts, lessThanOrEqualTo(1 + 2 * 4 + 1));
      expect(up.waitingForRetry, isFalse);
      up.dispose();
    });

    test('a batch where every record is bad is dropped completely', () async {
      final up = LocationUploader(
        const SendConfig(
          url: 'https://x.test',
          intervalMs: 0,
          batchSize: 4,
          syncThreshold: 4,
          recordIds: false,
        ),
        poster: (u, h, b, t) async => 400,
      );
      for (var i = 0; i < 3; i++) {
        await up.enqueue({'n': i});
      }
      final r = await up.enqueue({'n': 3});
      expect(r!.sentCount, 0);
      expect(r.droppedCount, 4);
      expect(r.error, 'HTTP 400 (dropped)');
      expect(up.queueSize, 0);
      up.dispose();
    });

    test('a transient failure while bisecting keeps the undelivered records queued', () async {
      var phase = 0;
      final up = LocationUploader(
        const SendConfig(
          url: 'https://x.test',
          intervalMs: 0,
          batchSize: 4,
          syncThreshold: 4,
          recordIds: false,
          retryBaseMs: 60000,
        ),
        poster: (u, h, b, t) async {
          final list = (jsonDecode(b) as List);
          if (list.length == 4) return 400; // whole batch rejected
          if (phase++ == 0) return 200; // first half ok
          return 503; // second half: server down -> keep
        },
      );
      for (var i = 0; i < 3; i++) {
        await up.enqueue({'n': i});
      }
      final r = await up.enqueue({'n': 3});
      expect(r!.success, isFalse);
      expect(r.sentCount, 2);
      expect(up.queueSize, 2);
      expect(up.waitingForRetry, isTrue);
      up.dispose();
    });
  });

  group('uuid + seq', () {
    test('Uuid.v4 format, version/variant bits, uniqueness, seeded determinism', () {
      final re = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
      final seen = <String>{};
      for (var i = 0; i < 2000; i++) {
        final u = Uuid.v4();
        expect(u, matches(re));
        seen.add(u);
      }
      expect(seen.length, 2000);
      expect(Uuid.v4(Random(7)), Uuid.v4(Random(7)));
    });

    test('SequenceCounter is monotonic and never goes backwards after a crash', () {
      final path = '${dir.path}/seq';
      var c = SequenceCounter(filePath: path, block: 10);
      final first = [for (var i = 0; i < 25; i++) c.next()];
      expect(first, [for (var i = 1; i <= 25; i++) i]);
      // "crash": no clean shutdown, new instance reads the reserved ceiling
      c = SequenceCounter(filePath: path, block: 10);
      expect(c.next(), greaterThan(25));
      File(path).writeAsStringSync('garbage');
      expect(SequenceCounter(filePath: path).next(), 1); // corrupt file: restart, no crash
    });

    test(
      'every payload gets uuid + seq; retries keep the same ids; seq ascends across restarts',
      () async {
        final path = '${dir.path}/q.jsonl';
        final bodies = <String>[];
        var online = false;
        LocationUploader make() => LocationUploader(
          const SendConfig(url: 'https://x.test', intervalMs: 0, retryBaseMs: 1),
          queueFilePath: path,
          poster: (u, h, b, t) async {
            bodies.add(b);
            return online ? 200 : 503;
          },
        );
        var up = make();
        await up.enqueue({'n': 1});
        up.dispose();
        online = true;
        up = make(); // restart with the queued record
        await up.flush();
        await up.enqueue({'n': 2});
        up.dispose();
        final sent = bodies.map((b) => jsonDecode(b) as Map<String, dynamic>).toList();
        expect(sent.length, 3); // fail, retry of #1, #2
        expect(
          sent[0]['uuid'],
          sent[1]['uuid'],
          reason: 'a retry must keep its uuid (server de-dup)',
        );
        expect(sent[0]['seq'], sent[1]['seq']);
        expect(sent[2]['uuid'], isNot(sent[0]['uuid']));
        expect(sent[2]['seq'], greaterThan(sent[0]['seq'] as int));
        expect(sent[0]['n'], 1);
      },
    );

    test('recordIds: false leaves the payload untouched; an existing uuid/seq is kept', () async {
      final bodies = <String>[];
      LocationUploader make(bool ids) => LocationUploader(
        SendConfig(url: 'https://x.test', intervalMs: 0, recordIds: ids),
        poster: (u, h, b, t) async {
          bodies.add(b);
          return 200;
        },
      );
      await make(false).enqueue({'n': 1});
      expect(jsonDecode(bodies.last), {'n': 1});
      await make(true).enqueue({'n': 2, 'uuid': 'mine', 'seq': 99});
      expect(jsonDecode(bodies.last), {'n': 2, 'uuid': 'mine', 'seq': 99});
    });

    test('SendConfig.recordIds round-trips', () {
      expect(const SendConfig(url: 'x').recordIds, isTrue);
      expect(
        SendConfig.fromMap(const SendConfig(url: 'x', recordIds: false).toMap()).recordIds,
        isFalse,
      );
    });
  });

  group('RestartConfig keep-alive', () {
    test('default 15 min, round trips, 0 disables', () {
      expect(const RestartConfig().keepAliveMs, 15 * 60 * 1000);
      final r = RestartConfig.fromMap(const RestartConfig(keepAliveMs: 120000).toMap());
      expect(r.keepAliveMs, 120000);
      expect(RestartConfig.fromMap(const RestartConfig(keepAliveMs: 0).toMap()).keepAliveMs, 0);
      expect(
        LocationConfig.fromMap(
          const LocationConfig(restart: RestartConfig(keepAliveMs: 5000)).toMap(),
        ).restart.keepAliveMs,
        5000,
      );
    });
  });

  group('Wi-Fi flag', () {
    test('wifiOff only counts together with a poor accuracy', () {
      final scorer = IndoorScorer();
      LocationFix fix(double acc, bool? wifi) => LocationFix(
        latitude: 1,
        longitude: 1,
        timestamp: DateTime.utc(2026),
        accuracy: acc,
        wifiOn: wifi,
      );
      final poor = scorer.assess(fix(35, false));
      expect(poor.indoorReasons, contains('wifiOff'));
      expect(scorer.assess(fix(35, true)).indoorReasons, isNot(contains('wifiOff')));
      expect(scorer.assess(fix(5, false)).indoorReasons, isNot(contains('wifiOff')));
      expect(scorer.assess(fix(35, null)).indoorReasons, isNot(contains('wifiOff')));
      expect(LocationFix.fromMap(poor.toMap()).wifiOn, isFalse);
    });

    test('health reports Wi-Fi flags and warns when scanning is impossible', () {
      final h = HealthStatus.fromMap({
        'isRunning': true,
        'wifiEnabled': false,
        'wifiScanAvailable': false,
      });
      expect(h.wifiEnabled, isFalse);
      expect(h.wifiScanAvailable, isFalse);
      expect(h.warnings.any((w) => w.contains('Wi-Fi is off')), isTrue);
      expect(
        HealthStatus.fromMap({'wifiScanAvailable': true}).warnings
            .any((w) => w.contains('Wi-Fi is off')),
        isFalse,
      );
    });
  });

  group('BackgroundLocationDisclosure', () {
    const channel = MethodChannel('flutter_get_background_loc/methods');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<String> calls;
    late String permission;

    void install() {
      calls = [];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'checkPermission':
            return permission;
          case 'requestPermission':
            permission = 'whileInUse';
            return permission;
          case 'requestBackgroundPermission':
            permission = 'always';
            return permission;
        }
        return null;
      });
    }

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Widget host(Future<void> Function(BuildContext) run) => MaterialApp(
      home: Builder(
        builder: (c) => Scaffold(
          body: TextButton(onPressed: () => run(c), child: const Text('go')),
        ),
      ),
    );

    testWidgets('shows the English disclosure BEFORE any system prompt; accept requests both', (
      tester,
    ) async {
      permission = 'denied';
      install();
      DisclosureOutcome? out;
      await tester.pumpWidget(
        host((c) async {
          out = await BackgroundLocationDisclosure.requestWithDisclosure(c, appName: 'Tracker');
        }),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.text('Background location access'), findsOneWidget);
      expect(
        find.textContaining('Tracker collects your location data to track your trips'),
        findsOneWidget,
      );
      expect(find.textContaining('even when the app is closed or not in use'), findsOneWidget);
      expect(calls, ['checkPermission'], reason: 'no system prompt before the user agreed');
      await tester.tap(find.text('Agree & continue'));
      await tester.pumpAndSettle();
      expect(calls, ['checkPermission', 'requestPermission', 'requestBackgroundPermission']);
      expect(out!.shown && out!.accepted, isTrue);
      expect(out!.permission, LocationPermissionStatus.always);
    });

    testWidgets('works without any Material ancestor (plain WidgetsApp)', (tester) async {
      permission = 'denied';
      install();
      DisclosureOutcome? out;
      await tester.pumpWidget(
        WidgetsApp(
          color: const Color(0xFF006A6A),
          pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) =>
              PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
          home: Builder(
            builder: (c) => GestureDetector(
              onTap: () async => out = await BackgroundLocationDisclosure.requestWithDisclosure(c),
              child: const Text('go'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.byType(PlainDialog), findsOneWidget);
      expect(find.text('Background location access'), findsOneWidget);
      await tester.tap(find.text('Decline'));
      await tester.pumpAndSettle();
      expect(find.byType(PlainDialog), findsNothing);
      expect(out!.accepted, isFalse);
    });

    testWidgets('decline never triggers a system prompt; barrier does not dismiss', (tester) async {
      permission = 'denied';
      install();
      DisclosureOutcome? out;
      await tester.pumpWidget(
        host((c) async {
          out = await BackgroundLocationDisclosure.requestWithDisclosure(c);
        }),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(2, 2)); // outside the dialog
      await tester.pumpAndSettle();
      expect(find.byType(PlainDialog), findsOneWidget);
      await tester.tap(find.text('Decline'));
      await tester.pumpAndSettle();
      expect(calls, ['checkPermission']);
      expect(out!.shown, isTrue);
      expect(out!.accepted, isFalse);
      expect(out!.permission, LocationPermissionStatus.denied);
    });

    testWidgets('already "always": nothing shown, nothing requested', (tester) async {
      permission = 'always';
      install();
      DisclosureOutcome? out;
      await tester.pumpWidget(
        host((c) async {
          out = await BackgroundLocationDisclosure.requestWithDisclosure(c);
        }),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.byType(PlainDialog), findsNothing);
      expect(calls, ['checkPermission']);
      expect(out!.shown, isFalse);
      expect(out!.accepted, isTrue);
    });

    testWidgets('custom texts and custom builder', (tester) async {
      permission = 'whileInUse';
      install();
      var builderSaw = '';
      DisclosureOutcome? out;
      await tester.pumpWidget(
        host((c) async {
          out = await BackgroundLocationDisclosure.requestWithDisclosure(
            c,
            appName: 'Courier',
            texts: const BackgroundDisclosureTexts(
              title: 'Title',
              body: '{app}: {purpose}.',
              purpose: 'deliver parcels',
              footer: 'Privacy: https://example.com/privacy',
            ),
            builder: (ctx, title, message) async {
              builderSaw = '$title|$message';
              return true;
            },
          );
        }),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(builderSaw, 'Title|Courier: deliver parcels.\n\nPrivacy: https://example.com/privacy');
      expect(calls, [
        'checkPermission',
        'requestBackgroundPermission',
      ], reason: 'foreground already granted');
      expect(out!.permission, LocationPermissionStatus.always);
    });
  });
}

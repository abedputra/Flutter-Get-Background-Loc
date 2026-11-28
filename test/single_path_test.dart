import 'dart:async';

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'test_utils.dart';

/// Fake native side for the background isolate.
class FakePlatform extends FlutterGetBackgroundLocPlatform with MockPlatformInterfaceMixin {
  FakePlatform(this.ready);
  final Map<String, dynamic> ready;
  final controller = StreamController<Map<dynamic, dynamic>>.broadcast();
  final published = <Map<String, dynamic>>[];

  @override
  Stream<Map<dynamic, dynamic>> get events => controller.stream;
  @override
  Future<Map<dynamic, dynamic>> backgroundReady() async => ready;
  @override
  Future<void> publish(Map<String, dynamic> event) async => published.add(event);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const send = SendConfig(url: 'https://x.test', intervalMs: 0);
  const cfg = LocationConfig(send: send);

  test('pipeline uploads each accepted fix exactly once', () async {
    final bodies = <String>[];
    final p = LocationPipeline(
      config: cfg,
      poster: (u, h, b, t) async {
        bodies.add(b);
        return 200;
      },
    );
    var accepted = 0;
    for (var i = 0; i < 12; i++) {
      if (p.process(fixAt(i, accuracy: 4)).accepted) accepted++;
    }
    await Future<void>.delayed(Duration.zero);
    expect(accepted, greaterThan(0));
    expect(bodies.length, accepted); // warm-up fixes are not sent
    expect(p.uploader!.postCount, accepted);
  });

  test('SendMode.none: pipeline filters but never uploads', () async {
    var posts = 0;
    final p = LocationPipeline(
      config: const LocationConfig(
        send: SendConfig(url: 'https://x.test', mode: SendMode.none),
      ),
      poster: (u, h, b, t) async {
        posts++;
        return 200;
      },
    );
    for (var i = 0; i < 10; i++) {
      p.process(fixAt(i));
    }
    await Future<void>.delayed(Duration.zero);
    expect(posts, 0);
    expect(p.lastFiltered, isNotNull);
  });

  test('background runtime: raw in -> processed out, uploads once, answers sendNow', () async {
    final bodies = <String>[];
    final fake = FakePlatform({'config': cfg.toMap(), 'storageDir': null});
    final rt = BackgroundRuntime(
      platform: fake,
      poster: (u, h, b, t) async {
        bodies.add(b);
        return 200;
      },
    );
    // A fix arriving before the handshake completes is buffered, not lost.
    final start = rt.start();
    fake.controller.add({'type': 'location', 'fix': fixAt(0).toMap()});
    await start;
    for (var i = 1; i < 10; i++) {
      fake.controller.add({'type': 'location', 'fix': fixAt(i).toMap()});
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final processed = fake.published.where((e) => e['type'] == 'processed').toList();
    expect(processed.length, 10);
    final accepted = processed.where((e) => e['output'] != null).length;
    expect(bodies.length, accepted);

    fake.controller.add({
      'type': 'command',
      'command': 'sendNow',
      'requestId': 'r1',
      'extraFields': {'k': 1},
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final answer = fake.published.firstWhere((e) => e['requestId'] == 'r1');
    expect(answer['success'], isTrue);
    expect(bodies.last, contains('"k":1'));
    await rt.dispose();
  });

  test('background runtime applies config updates', () async {
    final fake = FakePlatform({'config': const LocationConfig().toMap()});
    final rt = BackgroundRuntime(platform: fake);
    await rt.start();
    expect(rt.pipeline!.uploader, isNull);
    fake.controller.add({'type': 'config', 'config': cfg.toMap()});
    await Future<void>.delayed(Duration.zero);
    expect(rt.pipeline!.uploader, isNotNull);
    await rt.dispose();
  });
}

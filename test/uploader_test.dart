import 'dart:convert';
import 'dart:io';

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('fgbl'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('PersistentQueue survives re-instantiation and drops oldest on overflow', () {
    final path = '${dir.path}/q.jsonl';
    final q = PersistentQueue(filePath: path, maxSize: 10);
    for (var i = 0; i < 3; i++) {
      q.add('{"n":$i}');
    }
    q.removeFirst(1);
    expect(PersistentQueue(filePath: path).peek(10), ['{"n":1}', '{"n":2}']);
    for (var i = 3; i < 12; i++) {
      q.add('{"n":$i}');
    }
    expect(q.length, lessThanOrEqualTo(10));
    expect(PersistentQueue(filePath: path).peek(1).first, isNot('{"n":1}'));
  });

  test('sends JSON with headers and empties the queue', () async {
    String? body;
    Map<String, String>? headers;
    final up = LocationUploader(
      const SendConfig(
        url: 'https://x.test',
        headers: {'X-Key': 'k'},
        intervalMs: 0,
        recordIds: false,
      ),
      poster: (u, h, b, t) async {
        body = b;
        headers = h;
        return 200;
      },
    );
    final r = await up.enqueue({'latitude': 1});
    expect(r!.success, isTrue);
    expect(jsonDecode(body!), {'latitude': 1});
    expect(headers!['X-Key'], 'k');
    expect(up.queueSize, 0);
  });

  test('offline: keeps queue on disk, backoff, then delivers after restart', () async {
    final path = '${dir.path}/q.jsonl';
    final offline = LocationUploader(
      const SendConfig(
        url: 'https://x.test',
        intervalMs: 0,
        retryBaseMs: 1000,
        retryMaxMs: 5000,
        recordIds: false,
      ),
      queueFilePath: path,
      poster: (u, h, b, t) async => throw const SocketException('offline'),
    );
    final r = await offline.enqueue({'a': 1});
    expect(r!.success, isFalse);
    expect(offline.queueSize, 1);
    expect(offline.waitingForRetry, isTrue);
    expect(offline.backoff(1), const Duration(seconds: 1));
    expect(offline.backoff(3), const Duration(seconds: 4));
    expect(offline.backoff(30), const Duration(seconds: 5));
    offline.dispose();

    final sent = <String>[];
    final online = LocationUploader(
      const SendConfig(url: 'https://x.test', intervalMs: 0, recordIds: false),
      queueFilePath: path,
      poster: (u, h, b, t) async {
        sent.add(b);
        return 201;
      },
    );
    expect(online.queueSize, 1);
    await online.flush();
    expect(sent, ['{"a":1}']);
    expect(online.queueSize, 0);
  });

  test('interval throttling and batching', () async {
    final bodies = <String>[];
    final up = LocationUploader(
      const SendConfig(url: 'https://x.test', intervalMs: 60000, batchSize: 10, recordIds: false),
      poster: (u, h, b, t) async {
        bodies.add(b);
        return 200;
      },
    );
    await up.enqueue({'n': 1});
    expect(await up.enqueue({'n': 2}), isNull);
    await up.enqueue({'n': 3}, force: true);
    expect(bodies.length, 2);
    expect(jsonDecode(bodies.first), [
      {'n': 1},
    ]);
  });

  test('permanent 4xx drops, 429 keeps', () async {
    var code = 422;
    final up = LocationUploader(
      const SendConfig(url: 'https://x.test', intervalMs: 0),
      poster: (u, h, b, t) async => code,
    );
    await up.enqueue({'a': 1});
    expect(up.queueSize, 0);
    code = 429;
    await up.enqueue({'a': 2});
    expect(up.queueSize, 1);
    up.dispose();
  });
}

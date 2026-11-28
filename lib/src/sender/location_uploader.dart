import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../models/location_config.dart';
import '../models/status_models.dart';
import '../util/uuid.dart';
import 'persistent_queue.dart';
import 'sequence_counter.dart';

/// Performs one HTTP POST and returns the status code. Injectable for tests.
typedef HttpPoster = Future<int> Function(
  Uri url,
  Map<String, String> headers,
  String body,
  Duration timeout,
);

/// `wifi`, `ethernet`, `cellular`, `none` or `unknown`.
typedef NetworkTypeProvider = Future<String> Function();

/// Wraps a flush so the OS keeps the process alive meanwhile (iOS
/// `beginBackgroundTask` / `endBackgroundTask`).
typedef FlushGuard = Future<void> Function(Future<void> Function() body);

/// One long-lived [HttpClient] (HTTP keep-alive, connection reuse). Recreated
/// after an I/O error.
class KeepAliveHttpPoster {
  HttpClient? _client;

  /// Number of HTTP clients created so far (a new one is created after an I/O error).
  int created = 0;

  HttpClient _get() {
    final c = _client;
    if (c != null) return c;
    created++;
    return _client = HttpClient()
      ..idleTimeout = const Duration(seconds: 60)
      ..maxConnectionsPerHost = 2;
  }

  /// POSTs [body] to [url] and returns the HTTP status code.
  Future<int> call(Uri url, Map<String, String> headers, String body, Duration timeout) async {
    final client = _get();
    try {
      final req = await client.postUrl(url).timeout(timeout);
      final bytes = utf8.encode(body);
      req.headers.contentType = ContentType.json;
      headers.forEach(req.headers.set);
      // Explicit Content-Length: without it dart:io sends `Transfer-Encoding: chunked`,
      // which many servers / proxies / CGI stacks read as an EMPTY body (seen on device:
      // a plain HTTP server answered 400 and the records were dropped as "rejected").
      req.contentLength = bytes.length;
      req.add(bytes);
      final res = await req.close().timeout(timeout);
      await res.drain<void>();
      return res.statusCode;
    } catch (_) {
      close(); // a broken connection must not poison later requests
      rethrow;
    }
  }

  /// Closes the current client; a new one is created on the next call.
  void close() {
    _client?.close(force: true);
    _client = null;
  }
}

/// Process-wide keep-alive poster shared by uploaders.
final KeepAliveHttpPoster sharedHttpPoster = KeepAliveHttpPoster();

/// Default poster: shared keep-alive client.
Future<int> defaultHttpPoster(
  Uri url,
  Map<String, String> headers,
  String body,
  Duration timeout,
) => sharedHttpPoster.call(url, headers, body, timeout);

/// One client per request (`SendConfig.keepAlive = false`).
Future<int> oneShotHttpPoster(
  Uri url,
  Map<String, String> headers,
  String body,
  Duration timeout,
) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final req = await client.postUrl(url).timeout(timeout);
    final bytes = utf8.encode(body);
    req.headers.contentType = ContentType.json;
    headers.forEach(req.headers.set);
    req.contentLength = bytes.length; // see KeepAliveHttpPoster: never chunked
    req.add(bytes);
    final res = await req.close().timeout(timeout);
    await res.drain<void>();
    return res.statusCode;
  } finally {
    client.close(force: true);
  }
}

/// The ONLY uploader of the plugin (runs in the background isolate).
///
/// Persistent JSON-lines queue, interval throttling, batching, exponential
/// backoff with jitter; 2xx = done, 4xx (except 408/429) = dropped, anything
/// else stays queued.
class LocationUploader {
  /// Creates a LocationUploader.
  LocationUploader(
    this.config, {
    String? queueFilePath,
    HttpPoster? poster,
    this.onResult,
    math.Random? random,
    this.networkType,
    this.flushGuard,
    this.onWarning,
    DateTime Function()? clock,
  }) : _poster = poster ?? (config.keepAlive ? defaultHttpPoster : oneShotHttpPoster),
       _random = random ?? math.Random(),
       _clock = clock ?? DateTime.now,
       _queue = PersistentQueue(filePath: queueFilePath, maxSize: config.maxQueueSize),
       _seq = SequenceCounter(filePath: queueFilePath == null ? null : '$queueFilePath.seq') {
    if (_queue.corruptLines > 0) {
      onWarning?.call(
        '${_queue.corruptLines} corrupt queue line(s) discarded on load '
        '(${_queue.length} valid record(s) kept)',
      );
    }
    if (!_queue.isEmpty) {
      _oldestQueuedAt = _clock();
      _scheduleLatencyTimer();
    }
  }

  /// The send configuration in use.
  SendConfig config;
  final HttpPoster _poster;
  final math.Random _random;
  final DateTime Function() _clock;
  final PersistentQueue _queue;
  final SequenceCounter _seq;

  /// Called with warnings (queue problems, send failures).
  final void Function(String message)? onWarning;

  /// Called with every send result.
  final void Function(SendResult result)? onResult;

  /// Provides the current network type for the Wi-Fi-only rules.
  final NetworkTypeProvider? networkType;

  /// Wraps a flush so the OS keeps the process alive meanwhile.
  final FlushGuard? flushGuard;

  DateTime? _lastEnqueue;

  /// When the last send attempt finished.
  DateTime? lastSendAt;
  DateTime? _oldestQueuedAt;
  int _failures = 0;
  bool _flushing = false;
  Timer? _retryTimer;
  Timer? _latencyTimer;
  Timer? _networkTimer;
  String? _netCached;
  DateTime? _netCachedAt;

  /// Number of HTTP POST requests issued.
  int postCount = 0;

  /// Records discarded because the server answered 4xx for them.
  int droppedCount = 0;

  /// Corrupt queue lines discarded while loading the queue file.
  int get corruptLines => _queue.corruptLines;

  /// Last sequence number handed out.
  int get lastSeq => _seq.current;

  /// Number of flushes that were postponed because of wifiOnly / disableOnCellular.
  int networkBlockedCount = 0;

  /// Records waiting in the queue.
  int get queueSize => _queue.length;

  /// Consecutive failed send attempts.
  int get consecutiveFailures => _failures;

  /// true while a retry timer is pending.
  bool get waitingForRetry => _retryTimer?.isActive ?? false;

  /// Fixes per request: `max(batchSize, syncThreshold)`.
  int get effectiveBatchSize => math.max(math.max(1, config.batchSize), config.syncThreshold);

  /// Backoff for the n-th consecutive failure (n >= 1), without jitter.
  Duration backoff(int n) => Duration(
    milliseconds: math.min(
      config.retryBaseMs * math.pow(2, math.min(n - 1, 20)).toInt(),
      config.retryMaxMs,
    ),
  );

  bool get _shouldFlush {
    if (_queue.length >= math.max(1, config.syncThreshold)) return true;
    final oldest = _oldestQueuedAt;
    return config.maxSyncLatencyMs > 0 &&
        oldest != null &&
        _clock().difference(oldest).inMilliseconds >= config.maxSyncLatencyMs;
  }

  /// Queue a payload respecting [SendConfig.intervalMs] unless [force].
  /// The queue is flushed when `syncThreshold` / `maxSyncLatencyMs` say so (or
  /// [force]). Returns null when throttled, held back or a retry is pending.
  Future<SendResult?> enqueue(
    Map<String, dynamic> payload, {
    bool force = false,
    String? requestId,
  }) async {
    final now = _clock();
    if (!force &&
        _lastEnqueue != null &&
        now.difference(_lastEnqueue!).inMilliseconds < config.intervalMs) {
      return null;
    }
    _lastEnqueue = now;
    if (config.recordIds) {
      // Stamped once, here: retries / re-sent batches carry the same uuid+seq.
      payload = {...payload};
      payload.putIfAbsent('uuid', Uuid.v4);
      payload.putIfAbsent('seq', _seq.next);
    }
    _queue.add(jsonEncode(payload));
    _oldestQueuedAt ??= now;
    if (force) {
      _retryTimer?.cancel();
      _retryTimer = null;
    }
    if (force || _shouldFlush) return flush(requestId: requestId);
    _scheduleLatencyTimer();
    return null;
  }

  void _scheduleLatencyTimer() {
    _latencyTimer?.cancel();
    _latencyTimer = null;
    final oldest = _oldestQueuedAt;
    if (config.maxSyncLatencyMs <= 0 || oldest == null || _queue.isEmpty) return;
    final due = oldest.add(Duration(milliseconds: config.maxSyncLatencyMs));
    var wait = due.difference(_clock());
    if (wait < Duration.zero) wait = Duration.zero;
    _latencyTimer = Timer(wait, () {
      _latencyTimer = null;
      flush();
    });
  }

  /// `null` when uploading is allowed now, otherwise the reason.
  Future<String?> _networkBlock() async {
    if (!config.wifiOnly && !config.disableOnCellular) return null;
    final provider = networkType;
    if (provider == null) return null;
    final now = _clock();
    if (_netCached == null ||
        _netCachedAt == null ||
        now.difference(_netCachedAt!).inSeconds >= 10) {
      try {
        _netCached = await provider();
      } catch (_) {
        _netCached = 'unknown';
      }
      _netCachedAt = now;
    }
    final t = _netCached!;
    if (t == 'none') return 'No network';
    if (config.wifiOnly && t != 'wifi' && t != 'ethernet') {
      return 'Waiting for Wi-Fi (wifiOnly), network: $t';
    }
    if (config.disableOnCellular && t == 'cellular') return 'Upload disabled on cellular network';
    return null;
  }

  /// Uploads everything queued now (ignores thresholds, honours wifiOnly /
  /// disableOnCellular, shares one in-flight flush).
  Future<SendResult?> flush({String? requestId}) async {
    if (_queue.isEmpty) return null;
    if (_flushing || waitingForRetry) return null;
    if (config.url.isEmpty) return null;
    SendResult? result;
    final run = flushGuard;
    Future<void> body() async => result = await _flushLoop(requestId);
    if (run == null) {
      await body();
    } else {
      await run(body);
    }
    return result;
  }

  Future<SendResult?> _flushLoop(String? requestId) async {
    if (_queue.isEmpty || _flushing) return null;
    _flushing = true;
    final blocked = await _networkBlock();
    if (blocked != null) {
      _flushing = false;
      networkBlockedCount++;
      _networkTimer?.cancel();
      _networkTimer = Timer(const Duration(seconds: 60), () {
        _networkTimer = null;
        _netCachedAt = null;
        flush();
      });
      return requestId == null
          ? null
          : SendResult(
              success: false,
              error: blocked,
              queueSize: _queue.length,
              requestId: requestId,
            );
    }
    SendResult? last;
    try {
      while (!_queue.isEmpty) {
        final n = math.min(effectiveBatchSize, _queue.length);
        final step = await _deliver(n);
        if (step.failed) {
          _failures++;
          last = SendResult(
            success: false,
            statusCode: step.code,
            error: step.error ?? 'HTTP ${step.code}',
            queueSize: _queue.length,
            sentCount: step.sent,
            droppedCount: step.dropped,
            requestId: requestId,
            lastSendAt: lastSendAt,
          );
          if (step.sent > 0 || step.dropped > 0) {
            _oldestQueuedAt = _queue.isEmpty ? null : _clock();
          }
          onResult?.call(last);
          final delay = backoff(_failures) + Duration(milliseconds: _random.nextInt(1000));
          _retryTimer = Timer(delay, () {
            _retryTimer = null;
            flush();
          });
          break;
        }
        _failures = 0;
        if (step.sent > 0) lastSendAt = _clock();
        _oldestQueuedAt = _queue.isEmpty ? null : _clock();
        droppedCount += step.dropped;
        last = SendResult(
          success: step.dropped == 0,
          statusCode: step.dropped > 0 ? step.code : 200,
          error: step.dropped == 0
              ? null
              : step.sent == 0
              ? 'HTTP ${step.code} (dropped)'
              : 'HTTP ${step.code}: ${step.dropped} record(s) rejected by the server and dropped, ${step.sent} sent',
          queueSize: _queue.length,
          sentCount: step.sent,
          droppedCount: step.dropped,
          requestId: requestId,
          lastSendAt: lastSendAt,
        );
        onResult?.call(last);
        requestId = null; // only the first batch answers the request
      }
    } finally {
      _flushing = false;
    }
    return last;
  }

  /// Posts the first [n] queued records. On a permanent (4xx) rejection of a
  /// multi-record batch the batch is bisected and each half retried, so that
  /// only the offending record(s) are dropped. Records are removed from the
  /// queue as soon as they are delivered / rejected, in order.
  Future<_Step> _deliver(int n) async {
    final batch = _queue.peek(n);
    final body = effectiveBatchSize > 1 ? '[${batch.join(',')}]' : batch.first;
    int? code;
    String? error;
    try {
      postCount++;
      code = await _poster(
        Uri.parse(config.url),
        config.headers,
        body,
        Duration(milliseconds: config.timeoutMs),
      );
    } catch (e) {
      error = e.toString();
    }
    final ok = code != null && code >= 200 && code < 300;
    if (ok) {
      _queue.removeFirst(n);
      return _Step(sent: n, code: code);
    }
    final permanent = code != null && code >= 400 && code < 500 && code != 408 && code != 429;
    if (!permanent) return _Step.failure(code: code, error: error);
    if (n == 1) {
      _queue.removeFirst(1); // the bad record
      return _Step(dropped: 1, code: code);
    }
    final half = n ~/ 2;
    final a = await _deliver(half);
    if (a.failed) return a;
    final b = await _deliver(n - half);
    final total = _Step(
      sent: a.sent + b.sent,
      dropped: a.dropped + b.dropped,
      code: b.dropped > 0 ? b.code : a.code,
      failed: b.failed,
      error: b.error,
    );
    return total;
  }

  /// Empties the queue.
  void clear() {
    _queue.clear();
    _oldestQueuedAt = null;
    _latencyTimer?.cancel();
    _latencyTimer = null;
  }

  /// Cancels timers and closes the queue.
  void dispose() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _latencyTimer?.cancel();
    _latencyTimer = null;
    _networkTimer?.cancel();
    _networkTimer = null;
  }
}

class _Step {
  const _Step({this.sent = 0, this.dropped = 0, this.code, this.failed = false, this.error});
  const _Step.failure({this.code, this.error}) : sent = 0, dropped = 0, failed = true;
  final int sent;
  final int dropped;
  final int? code;
  final bool failed;
  final String? error;
}

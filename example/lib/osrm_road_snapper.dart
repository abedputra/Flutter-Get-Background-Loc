import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';

/// [RoadSnapper] backed by an OSRM server (`/match/v1/driving`).
///
/// **Demo only.** The default [baseUrl] is the public demo server
/// `router.project-osrm.org`: it is rate limited, has no SLA and its usage policy
/// forbids heavy or commercial use. For a real app run your own OSRM instance (or
/// use another map-matching service) and pass its URL.
///
/// Uses `dart:io` only - no third-party package.
class OsrmRoadSnapper implements RoadSnapper {
  OsrmRoadSnapper({
    this.baseUrl = 'https://router.project-osrm.org',
    this.timeout = const Duration(seconds: 6),
    this.userAgent = 'flutter_get_background_loc-example',
    this.minRadius = 5,
    this.maxRadius = 50,
  });

  final String baseUrl;
  final Duration timeout;
  final String userAgent;

  /// Search radius (m) around each point = its accuracy clamped to this range.
  final double minRadius;
  final double maxRadius;

  HttpClient? _client;

  @override
  Future<List<SnapPoint?>> snap(List<SnapInput> window) async {
    if (window.length < 2) return List<SnapPoint?>.filled(window.length, null);
    final coords = window
        .map((p) => '${p.longitude.toStringAsFixed(6)},${p.latitude.toStringAsFixed(6)}')
        .join(';');
    final times = window.map((p) => (p.timestampMs ~/ 1000).toString()).join(';');
    final radii = window
        .map((p) => (p.accuracy ?? 15).clamp(minRadius, maxRadius).toStringAsFixed(0))
        .join(';');
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final uri = Uri.parse(
      '$base/match/v1/driving/$coords'
      '?overview=false&gaps=ignore&tidy=true&timestamps=$times&radiuses=$radii',
    );

    final client = _client ??= HttpClient()
      ..connectionTimeout = timeout
      ..userAgent = userAgent;
    final req = await client.getUrl(uri).timeout(timeout);
    final res = await req.close().timeout(timeout);
    final body = await res.transform(utf8.decoder).join().timeout(timeout);
    if (res.statusCode != 200) {
      // 429 (rate limit) / 400 (NoMatch, bad input): deliver unsnapped.
      throw HttpException('OSRM ${res.statusCode}', uri: uri);
    }
    final json = jsonDecode(body) as Map<String, dynamic>;
    if (json['code'] != 'Ok') return List<SnapPoint?>.filled(window.length, null);
    final matchings = (json['matchings'] as List?) ?? const [];
    final tracepoints = (json['tracepoints'] as List?) ?? const [];
    return [
      for (var i = 0; i < window.length; i++)
        if (i < tracepoints.length && tracepoints[i] is Map)
          _toPoint(tracepoints[i] as Map, matchings)
        else
          null,
    ];
  }

  SnapPoint? _toPoint(Map tp, List matchings) {
    final loc = tp['location'];
    if (loc is! List || loc.length < 2) return null;
    final mi = (tp['matchings_index'] as num?)?.toInt();
    final conf = mi != null && mi < matchings.length
        ? (matchings[mi]['confidence'] as num?)?.toDouble()
        : null;
    return SnapPoint(
      latitude: (loc[1] as num).toDouble(),
      longitude: (loc[0] as num).toDouble(),
      confidence: conf,
    );
  }

  void close() {
    _client?.close(force: true);
    _client = null;
  }
}

import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

const robustOn = IndoorConfig(robust: RobustIndoorConfig(enabled: true));

/// A fix at [second] with the cues of the robust detector.
LocationFix fx(
  num second, {
  double? top4,
  double? mean,
  int? used,
  double accuracy = 5,
  String provider = 'fused',
  String platform = 'android',
}) => LocationFix(
  latitude: baseLat,
  longitude: baseLng,
  timestamp: t0.add(Duration(milliseconds: (second * 1000).round())),
  accuracy: accuracy,
  provider: provider,
  platform: platform,
  usedInFix: used,
  cn0Top4: top4,
  cn0: mean,
);

/// Feeds [seconds] seconds of 1 Hz fixes and returns the last assessed fix.
LocationFix run(IndoorScorer s, num from, num seconds, LocationFix Function(num t) make) {
  late LocationFix out;
  for (var t = from; t < from + seconds; t++) {
    out = s.assess(make(t));
  }
  return out;
}

LocationFix openSky(num t) => fx(t, top4: 42, mean: 37, used: 30, accuracy: 3);
LocationFix deepIndoor(num t) => fx(t, top4: 21, mean: 20, used: 4, accuracy: 38);
// Ground floor of a single-storey house with a light roof: tight accuracy, many satellites,
// only mildly weakened signal.
LocationFix lightRoof(num t) => fx(t, top4: 36, mean: 30, used: 24, accuracy: 4);
// A phone on the ground floor of a house, measured live: top-4 about 35, mean about 25.
LocationFix groundFloorHouse(num t) => fx(t, top4: 34.6, mean: 24.5, used: 32, accuracy: 3);

void main() {
  group('score', () {
    IndoorScorer scorer() => IndoorScorer(robustOn);

    test('is off by default: legacy behaviour, no state', () {
      expect(const IndoorConfig().robust.enabled, isFalse);
      final out = IndoorScorer(const IndoorConfig()).assess(deepIndoor(0));
      expect(out.indoorState, isNull);
    });

    test('Android weights and normalization (0.5 accuracy, 0.35 C/N0, 0.15 satellites)', () {
      final s = scorer();
      // accuracy 25 m, top-4 27.5, mean 27 dB-Hz, 4 used sats: every cue 0.5  => 0.5
      expect(
        s.assess(fx(0, top4: 27.5, mean: 27, used: 4, accuracy: 25)).indoorScore,
        closeTo(0.5, 1e-9),
      );
      s.reset();
      // accuracy 40 m -> 1, all other cues clean -> 0  => weight of the accuracy cue
      expect(
        s.assess(fx(0, top4: 40, mean: 36, used: 12, accuracy: 40)).indoorScore,
        closeTo(0.15, 1e-9),
      );
      s.reset();
      // everything bad => ~1 (1 used satellite is 0.875); everything good => 0
      expect(
        s.assess(fx(0, top4: 18, mean: 20, used: 1, accuracy: 60)).indoorScore,
        closeTo(0.9875, 1e-9),
      );
      s.reset();
      expect(
        s.assess(fx(0, top4: 44, mean: 38, used: 30, accuracy: 3)).indoorScore,
        closeTo(0, 1e-9),
      );
    });

    test('accuracy is averaged over the recent window', () {
      final s = scorer();
      s.assess(fx(0, top4: 44, mean: 38, used: 30, accuracy: 10));
      final out = s.assess(fx(1, top4: 44, mean: 38, used: 30, accuracy: 40)); // avg 25 m -> 0.5
      expect(out.indoorScore, closeTo(0.5 * 0.15, 1e-9));
    });

    test('a cue without data is skipped and the weights renormalize', () {
      final s = scorer();
      // No top-4: the other cues cover 0.9 of the weight (>= minCoverage 0.6).
      // accuracy 1, mean 1, 4 used satellites 0.5 => (0.15 + 0.65 + 0.05) / 0.9
      final out = s.assess(fx(0, mean: 22, used: 4, accuracy: 40));
      expect(out.indoorScore, closeTo(0.85 / 0.9, 1e-9));
    });

    test('accuracy alone is not enough on Android: the state stays unknown', () {
      final s = scorer();
      final out = run(s, 0, 30, (t) => fx(t, accuracy: 60));
      expect(out.indoorState, IndoorState.unknown);
      expect(out.indoorReasons, ['insufficientData']);
    });

    test('network provider floors the score at 0.7, even without GNSS data', () {
      final s = scorer();
      final out = s.assess(fx(0, accuracy: 4, provider: 'network'));
      expect(out.indoorScore, closeTo(0.7, 1e-9));
      expect(out.indoorReasons, contains('networkProvider'));
      // The floor never lowers a higher score.
      s.reset();
      expect(
        s.assess(fx(0, top4: 18, mean: 20, used: 1, accuracy: 60, provider: 'network')).indoorScore,
        closeTo(0.9875, 1e-9),
      );
    });

    test('iOS uses accuracy only, with its own thresholds', () {
      final s = scorer();
      expect(s.assess(fx(0, accuracy: 15, platform: 'ios')).indoorScore, closeTo(0, 1e-9));
      s.reset();
      expect(s.assess(fx(0, accuracy: 40, platform: 'ios')).indoorScore, closeTo(0.5, 1e-9));
      s.reset();
      expect(s.assess(fx(0, accuracy: 65, platform: 'ios')).indoorScore, closeTo(1, 1e-9));
      // The same 40 m would score 1.0 on Android.
    });
  });

  group('state and hysteresis', () {
    IndoorScorer scorer() => IndoorScorer(robustOn);

    test('open sky becomes outdoor after the exit window, not on the first fix', () {
      final s = scorer();
      expect(s.assess(openSky(0)).indoorState, IndoorState.unknown);
      expect(s.assess(openSky(2)).indoorState, IndoorState.unknown);
      expect(s.assess(openSky(5)).indoorState, IndoorState.outdoor);
    });

    test('indoor needs the score >= 0.7 for the enter window (12 s)', () {
      final s = scorer();
      expect(run(s, 0, 11, deepIndoor).indoorState, isNot(IndoorState.indoor)); // t = 0..10
      final out = s.assess(deepIndoor(12));
      expect(out.indoorState, IndoorState.indoor);
      expect(out.indoorLikely, isTrue);
      expect(
        out.indoorReasons,
        containsAll(['lowTop4Cn0', 'lowMeanCn0', 'fewSatellites', 'poorAccuracy']),
      );
    });

    test('a short dip does not leave indoor; a sustained one does (4 s)', () {
      final s = scorer();
      run(s, 0, 20, deepIndoor);
      expect(s.assess(openSky(20)).indoorState, IndoorState.indoor);
      expect(s.assess(deepIndoor(21)).indoorState, IndoorState.indoor);
      // The accuracy average lags, so give it time: sustained open sky leaves indoor.
      final out = run(s, 30, 30, openSky);
      expect(out.indoorState, IndoorState.outdoor);
    });

    test('the middle band keeps indoor (hysteresis) but never creates it', () {
      final s = scorer();
      run(s, 0, 20, deepIndoor);
      // ~0.55: between exit (0.4) and enter (0.7)
      final mid = run(s, 40, 30, (t) => fx(t, top4: 27, mean: 26.5, used: 4, accuracy: 25));
      expect(mid.indoorScore, inInclusiveRange(0.4, 0.7));
      expect(mid.indoorState, IndoorState.indoor);
      final fresh = scorer();
      expect(
        run(fresh, 0, 40, (t) => fx(t, top4: 27, used: 4, accuracy: 25)).indoorState,
        IndoorState.unknown,
      );
    });

    test('light-roof single-storey case stays outdoor/unknown instead of guessing indoor', () {
      final out = run(scorer(), 0, 60, lightRoof);
      expect(out.indoorState, isNot(IndoorState.indoor));
      expect(out.indoorScore, lessThan(0.4));
    });

    test(
      'measured ground-floor house (mean 24.5, top-4 34.6, 32 sats, 3 m) is ambiguous, not outdoor',
      () {
        final out = run(scorer(), 0, 60, groundFloorHouse);
        expect(out.indoorScore, inInclusiveRange(0.45, 0.6));
        expect(out.indoorState, IndoorState.unknown);
        expect(out.indoorReasons, ['lowMeanCn0']);
      },
    );

    test('open sky stays outdoor (mean 32+ dB-Hz, top-4 38+, tight accuracy)', () {
      for (final mean in [32.0, 34.0, 37.0]) {
        final out = run(scorer(), 0, 60, (t) => fx(t, top4: 40, mean: mean, used: 28, accuracy: 4));
        expect(out.indoorState, IndoorState.outdoor, reason: 'mean $mean');
        expect(out.indoorScore, lessThan(0.15));
      }
    });

    test('data gaps: the state is held for staleHoldMs, then unknown', () {
      final s = scorer();
      run(s, 0, 20, deepIndoor);
      // GNSS measurements paused while still: only accuracy remains.
      expect(s.assess(fx(60, accuracy: 4)).indoorState, IndoorState.indoor);
      expect(s.assess(fx(130, accuracy: 4)).indoorState, IndoorState.indoor);
      expect(s.assess(fx(145, accuracy: 4)).indoorState, IndoorState.unknown);
    });

    test('reset forgets the state', () {
      final s = scorer();
      run(s, 0, 20, deepIndoor);
      s.reset();
      expect(s.assess(deepIndoor(30)).indoorState, IndoorState.unknown);
    });

    test('every threshold is configurable', () {
      final s = IndoorScorer(
        const IndoorConfig(
          robust: RobustIndoorConfig(
            enabled: true,
            indoorEnterScore: 0.3,
            indoorEnterMs: 2000,
            cn0OutdoorDbHz: 33,
          ),
        ),
      );
      // Light roof now counts as indoor for this stricter profile.
      final out = run(s, 0, 10, (t) => fx(t, top4: 28, mean: 26, used: 6, accuracy: 20));
      expect(out.indoorState, IndoorState.indoor);
    });
  });

  group('filter weights (never dropping data)', () {
    LocationFix indoorFix(LocationFix f) =>
        f.copyWith(indoorState: IndoorState.indoor, indoorLikely: true);

    test('indoor + moving: the jump margin and the EKF noise inflate, the fix is kept', () {
      LocationFilterEngine engine() => LocationFilterEngine(indoor: robustOn);
      final plain = engine();
      final weighted = engine();
      // 1.4 m/s eastwards, 5 m accuracy, no IMU data (so "moving").
      for (var i = 0; i < 25; i++) {
        final f = fixAt(i, east: i * 1.4);
        plain.process(f);
        weighted.process(indoorFix(f));
      }
      // A 110 m snap in 1 s is rejected by the published implied-speed gate (60 m/s)
      // even when indoor-moving inflation would have kept the raw-to-raw gate quiet.
      final snap = fixAt(25, east: 25 * 1.4 + 110, accuracy: 30);
      expect(plain.isSpeedJump(snap), isTrue);
      expect(weighted.isSpeedJump(indoorFix(snap)), isTrue);

      // 55 m in 1 s at 5 m accuracy: the raw-to-raw gate fires, indoor inflation
      // keeps it, and the published 60 m/s gate does not drop it.
      final jump = fixAt(25, east: 25 * 1.4 + 55, accuracy: 5);
      expect(plain.isSpeedJump(jump), isTrue);
      expect(weighted.isSpeedJump(indoorFix(jump)), isFalse);

      // A moderate outlier: the weighted engine follows it less (larger measurement noise).
      final outlier = fixAt(26, east: 26 * 1.4, north: 20, accuracy: 8);
      final a = plain.process(outlier);
      final b = weighted.process(indoorFix(outlier));
      expect(a.output, isNotNull);
      expect(b.output, isNotNull);
      final base = fixAt(26, east: 26 * 1.4);
      double shift(LocationFix o) =>
          haversineMeters(base.latitude, base.longitude, o.latitude, o.longitude);
      expect(shift(b.output!), lessThan(shift(a.output!)));
    });

    test('outdoor and unknown behave as before', () {
      final e = LocationFilterEngine(indoor: robustOn);
      for (var i = 0; i < 25; i++) {
        e.process(fixAt(i, east: i * 1.4).copyWith(indoorState: IndoorState.unknown));
      }
      final jump = fixAt(25, east: 25 * 1.4 + 110, accuracy: 30);
      expect(e.isSpeedJump(jump.copyWith(indoorState: IndoorState.outdoor)), isTrue);
      expect(e.isSpeedJump(jump.copyWith(indoorState: IndoorState.unknown)), isTrue);
    });

    test('with the detector disabled the indoor state has no effect on the filter', () {
      final e = LocationFilterEngine();
      for (var i = 0; i < 25; i++) {
        e.process(indoorFix(fixAt(i, east: i * 1.4)));
      }
      final jump = fixAt(25, east: 25 * 1.4 + 110, accuracy: 30);
      expect(e.isSpeedJump(indoorFix(jump)), isTrue);
    });

    test('indoor + still: a stronger anchor holds a drifting fix that a normal anchor rejects', () {
      LocationFix still(num t, {double east = 0, bool indoor = false}) {
        final f = fixAt(t, east: east, accuracy: 5, speed: null, imuRms: 0.05, imuSamples: 20);
        return indoor ? indoorFix(f) : f;
      }

      LocationFilterEngine anchored(bool indoor) {
        final e = LocationFilterEngine(indoor: robustOn);
        for (var i = 0; i < 70; i++) {
          e.process(still(i, indoor: indoor));
        }
        expect(e.isAnchored, isTrue);
        return e;
      }

      // 30 m wander: outside the normal 25 m radius, inside the indoor 37.5 m radius.
      final normal = anchored(false)..process(still(70, east: 30));
      final strong = anchored(true)..process(still(70, east: 30, indoor: true));
      expect(normal.anchorHeldCount, 1);
      expect(strong.anchorHeldCount, 0);
    });
  });

  group('serialization and exposure', () {
    test('RobustIndoorConfig round-trips through LocationConfig', () {
      const cfg = LocationConfig(
        indoor: IndoorConfig(
          robust: RobustIndoorConfig(
            enabled: true,
            cn0IndoorDbHz: 22,
            indoorEnterMs: 15000,
            networkFloor: 0.8,
          ),
        ),
      );
      final back = LocationConfig.fromMap(cfg.toMap()).indoor.robust;
      expect(back.enabled, isTrue);
      expect(back.cn0IndoorDbHz, 22);
      expect(back.indoorEnterMs, 15000);
      expect(back.networkFloor, 0.8);
      expect(LocationConfig.fromMap(const LocationConfig().toMap()).indoor.robust.enabled, isFalse);
    });

    test('LocationFix carries cn0Top4 and indoorState through map and copyWith', () {
      final f = LocationFix(
        latitude: baseLat,
        longitude: baseLng,
        timestamp: t0,
        cn0Top4: 31.5,
      ).copyWith(indoorState: IndoorState.unknown);
      final back = LocationFix.fromMap(f.toMap());
      expect(back.cn0Top4, 31.5);
      expect(back.indoorState, IndoorState.unknown);
      expect(IndoorState.parse('bogus'), isNull);
      expect(f.copyWith(indoorLikely: true).cn0Top4, 31.5);
    });

    test('HealthStatus exposes indoorScore and indoorState', () {
      final h = HealthStatus.fromMap({'indoorScore': 0.42, 'indoorState': 'unknown'});
      expect(h.indoorScore, 0.42);
      expect(h.indoorState, IndoorState.unknown);
      final none = HealthStatus.fromMap(const {});
      expect(none.indoorScore, isNull);
      expect(none.indoorState, isNull);
    });
  });
}

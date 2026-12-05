import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

void main() {
  late LocationFilterEngine engine;
  setUp(() => engine = LocationFilterEngine(maxAccuracyMeters: 15));

  void warm() {
    for (var i = 0; i < 6; i++) {
      engine.process(fixAt(i, accuracy: 5));
    }
  }

  group('warm-up', () {
    test('holds output until stable & min duration', () {
      engine.configure(const FilterConfig(warmUpAccuracyMeters: 10, warmUpFastAccuracyMeters: 0));
      final d = [
        for (var i = 0; i < 6; i++) engine.process(fixAt(i, accuracy: i < 2 ? 14 : 6)).decision,
      ];
      expect(d.sublist(0, 4), everyElement(FilterDecision.warmingUp));
      expect(d[4], FilterDecision.accepted);
    });

    test('long gap restarts warm-up', () {
      warm();
      expect(engine.process(fixAt(300)).decision, FilterDecision.warmingUp);
    });
  });

  group('null-safe HDOP gating', () {
    test('HDOP null -> pure accuracy fallback drops > fallbackAccuracyMeters', () {
      expect(engine.qualityGate(fixAt(0, accuracy: 16)), FilterDecision.rejectedAccuracyNoHdop);
      expect(engine.qualityGate(fixAt(0, accuracy: 9)), isNull);
    });

    test('satellites < 4 ignores (stale) HDOP and uses accuracy only', () {
      // HDOP 9 would be rejected, but with 3 satellites it is not trusted.
      expect(engine.qualityGate(fixAt(0, accuracy: 8, hdop: 9, usedInFix: 3)), isNull);
      expect(
        engine.qualityGate(fixAt(0, accuracy: 20, hdop: 1, usedInFix: 3)),
        FilterDecision.rejectedAccuracyNoHdop,
      );
    });

    test('known geometry (>= 4 sats) applies HDOP and hAccuracy gates', () {
      expect(engine.qualityGate(fixAt(0, hdop: 5.5, usedInFix: 9)), FilterDecision.rejectedHdop);
      expect(
        engine.qualityGate(fixAt(0, accuracy: 16, hdop: 1, usedInFix: 9)),
        FilterDecision.rejectedAccuracy,
      );
      expect(engine.qualityGate(fixAt(0, accuracy: 5, hdop: 1.1, usedInFix: 9)), isNull);
    });

    test('custom fallback threshold is configurable', () {
      engine.configure(const FilterConfig(fallbackAccuracyMeters: 8));
      expect(engine.qualityGate(fixAt(0, accuracy: 9)), FilterDecision.rejectedAccuracyNoHdop);
    });
  });

  group('iOS-style substitute gating', () {
    test('hard vertical gate (opt-in) rejects > 20 m, null vAcc ignored', () {
      engine.configure(const FilterConfig(maxVerticalAccuracyMeters: 20));
      expect(
        engine.qualityGate(fixAt(0, verticalAccuracy: 25)),
        FilterDecision.rejectedVerticalAccuracy,
      );
      expect(engine.qualityGate(fixAt(0, verticalAccuracy: 12)), isNull);
      expect(engine.qualityGate(fixAt(0)), isNull);
    });

    test('vertical gate is off by default (confidence only)', () {
      expect(engine.qualityGate(fixAt(0, verticalAccuracy: 80)), isNull);
    });

    test('reported speed > 150 km/h rejected', () {
      warm();
      expect(
        engine.process(fixAt(6, speed: 45, bearing: 0)).decision,
        FilterDecision.rejectedSpeedJump,
      );
    });

    test('implied jump > 150 km/h rejected, normal driving accepted', () {
      warm();
      // 300 m in 1 s = 1080 km/h
      expect(engine.process(fixAt(6, east: 300)).decision, FilterDecision.rejectedSpeedJump);
      // 25 m/s = 90 km/h is fine for the speed gate
      engine.configure(const FilterConfig(ekfEnabled: false));
      warm();
      expect(
        engine.process(fixAt(7, east: 25, speed: 25, bearing: 90)).decision,
        FilterDecision.accepted,
      );
    });

    test('persistent speed jumps re-anchor instead of locking up', () {
      warm();
      FilterDecision? d;
      for (var i = 6; i < 14; i++) {
        d = engine.process(fixAt(i, east: 2000)).decision;
      }
      expect(d, isNot(FilterDecision.rejectedSpeedJump));
    });
  });

  test('accuracy spike rejected', () {
    engine.configure(const FilterConfig(spikeFactor: 2));
    warm();
    expect(engine.process(fixAt(6, accuracy: 14.9)).decision, FilterDecision.rejectedSpike);
  });

  test('multipath jump rejected by EKF gate', () {
    warm();
    final r = engine.process(fixAt(6, east: 40, north: 20, speed: 0));
    expect(r.decision, FilterDecision.rejectedJump);
  });

  test('accepted output is filtered, keeps raw values', () {
    warm();
    final r = engine.process(fixAt(6, east: 1));
    expect(r.output!.filtered, isTrue);
    expect(r.output!.rawAccuracy, 5);
    expect(r.ekf, isNotNull);
  });

  test('rejectMock drops OS-flagged and suspected fixes', () {
    engine.configure(const FilterConfig(rejectMock: true));
    expect(engine.process(fixAt(0, isMock: true)).decision, FilterDecision.rejectedMock);
  });

  test('disabled engine passes through', () {
    engine.configure(const FilterConfig(enabled: false));
    expect(engine.process(fixAt(0, accuracy: 500)).decision, FilterDecision.passthrough);
  });
}

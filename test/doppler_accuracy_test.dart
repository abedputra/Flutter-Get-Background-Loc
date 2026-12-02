// 0.13.4: Doppler samples are trusted at 1.5 m/s accuracy, or when speed / accuracy >= 3.
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

void main() {
  test('defaults are 1.5 m/s and ratio 3.0, and they round-trip', () {
    const m = MotionConfig();
    expect(m.gnssSpeedMaxAccuracyMps, 1.5);
    expect(m.gnssSpeedMinRatio, 3.0);
    expect(m.isUsableDopplerSpeed(5, 1.4), isTrue);
    expect(m.isUsableDopplerSpeed(5, 2.0), isFalse, reason: '5 / 2.0 < 3');
    expect(m.isUsableDopplerSpeed(6, 2.0), isTrue, reason: '6 / 2.0 == 3');
    expect(m.isUsableDopplerSpeed(3, 2.0), isFalse, reason: '3 / 2.0 < 3');
    expect(m.isUsableDopplerSpeed(5, null), isFalse);
    final off = MotionConfig.fromMap({'gnssSpeedMinRatio': 0, 'gnssSpeedMaxAccuracyMps': 1.0});
    expect(off.gnssSpeedMinRatio, 0);
    expect(off.isUsableDopplerSpeed(6, 2.0), isFalse);
    expect(MotionConfig.fromMap({}).gnssSpeedMaxAccuracyMps, 1.5);
  });

  test('a 1.2 m/s speed accuracy is now counted as GNSS moving', () {
    final e = LocationFilterEngine();
    for (var i = 0; i < 10; i++) {
      e.process(fixAt(i, east: i * 5.0, speed: 5, speedAccuracy: 1.2, imuRms: 0.6, imuSamples: 20));
    }
    expect(e.motion.gnssMoving, isTrue);
  });

  test('a poor-accuracy sample is still counted when the ratio is met', () {
    final e = LocationFilterEngine();
    for (var i = 0; i < 10; i++) {
      e.process(
        fixAt(
          i,
          east: i * 8.0,
          speed: 8,
          speedAccuracy: 2.5, // 8 / 2.5 = 3.2
          imuRms: 0.6,
          imuSamples: 20,
        ),
      );
    }
    expect(e.motion.gnssMoving, isTrue);
  });
}

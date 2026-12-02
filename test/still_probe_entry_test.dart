// Dart-side contract for the Android still-probe alarm decision table
// (mirrors android/.../StillProbeEntry.kt). Keep the two in sync.
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

/// Must match `StillProbeEntry.Action` in StillProbeEntry.kt.
enum StillProbeAction { runOnRunningService, restartForegroundAndProbe, ignore }

/// Must match `StillProbeEntry.decide` in StillProbeEntry.kt.
StillProbeAction stillProbeDecide({required bool serviceRunning, required bool wasRunning}) {
  if (serviceRunning) return StillProbeAction.runOnRunningService;
  if (wasRunning) return StillProbeAction.restartForegroundAndProbe;
  return StillProbeAction.ignore;
}

void main() {
  test('a running service receives the probe without a new FGS start', () {
    expect(
      stillProbeDecide(serviceRunning: true, wasRunning: true),
      StillProbeAction.runOnRunningService,
    );
    expect(
      stillProbeDecide(serviceRunning: true, wasRunning: false),
      StillProbeAction.runOnRunningService,
    );
  });

  test(
    'after process death, tracking is restarted as a foreground service, then the probe runs',
    () {
      expect(
        stillProbeDecide(serviceRunning: false, wasRunning: true),
        StillProbeAction.restartForegroundAndProbe,
      );
    },
  );

  test('after the user stops, the alarm does not start the service cold', () {
    expect(stillProbeDecide(serviceRunning: false, wasRunning: false), StillProbeAction.ignore);
  });

  test('stillProbeUseExactAlarm defaults to true and round-trips', () {
    expect(const MotionConfig().stillProbeUseExactAlarm, isTrue);
    expect(
      MotionConfig.fromMap({'stillProbeUseExactAlarm': false}).stillProbeUseExactAlarm,
      isFalse,
    );
    expect(MotionConfig.fromMap({}).stillProbeUseExactAlarm, isTrue);
  });
}

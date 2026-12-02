// 0.13.2: accuracy-spike gate — accept a smooth accuracy rise (agreement +
// position consistency), keep a hard absolute cap, and cap the rejection streak.
import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_utils.dart';

/// `n` warm-up fixes at 5 m/s with hAcc 3 m (median baseline ~3 m).
List<LocationFix> _warm() => [
  for (var i = 0; i < 12; i++)
    fixAt(
      i,
      east: i * 5.0,
      accuracy: 3,
      speed: 5,
      speedAccuracy: 0.3,
      imuRms: 0.6,
      imuSamples: 20,
      hdop: 1.0,
      usedInFix: 8,
    ),
];

/// Applies [accuracies] after the warm-up and returns the decision names.
/// A `null` entry means "a fix rejected by the quality gate" (hAcc 40 m with no HDOP).
List<String> _run(
  List<double?> accuracies, {
  FilterConfig config = const FilterConfig(),
  double maxAccuracyMeters = 60,
}) {
  final e = LocationFilterEngine(config: config, maxAccuracyMeters: maxAccuracyMeters);
  var sec = 0;
  for (final f in _warm()) {
    e.process(f);
    sec++;
  }
  var east = 60.0;
  final seq = <String>[];
  for (final a in accuracies) {
    east += 5;
    final r = e.process(
      fixAt(
        sec++,
        east: east,
        // null = a fix the quality gate rejects before the spike stage.
        accuracy: a ?? 40,
        speed: 5,
        speedAccuracy: 0.3,
        imuRms: 0.6,
        imuSamples: 20,
        hdop: a == null ? null : 1.0,
        usedInFix: a == null ? null : 8,
      ),
    );
    seq.add(r.decision.name);
  }
  return seq;
}

void main() {
  test('a smooth accuracy rise is accepted after two rejections, not held', () {
    final seq = _run([11.4, 11.5, 11.55, 11.6, 11.6]);
    expect(seq.take(2), everyElement(FilterDecision.rejectedSpike.name), reason: '$seq');
    expect(seq[2], FilterDecision.accepted.name, reason: 'agreement releases the gate: $seq');
    expect(seq.where((d) => d == FilterDecision.rejectedSpike.name).length, 2);
  });

  test('a stable but coarse cluster is never accepted (absolute accuracy cap)', () {
    final seq = _run([50, 50, 50, 50, 50, 50], maxAccuracyMeters: 60);
    expect(
      seq,
      everyElement(FilterDecision.rejectedSpike.name),
      reason: 'hAcc 50 m > spikeAgreeMaxAccuracyMeters (25 m): $seq',
    );
  });

  test('steadily rising accuracy is released by spikeMaxConsecutiveRejects', () {
    final seq = _run([
      11,
      12,
      13,
      14,
      15,
    ], config: const FilterConfig(spikeAgreeRatio: 1.0, spikeMaxConsecutiveRejects: 3));
    expect(seq.take(3), everyElement(FilterDecision.rejectedSpike.name), reason: '$seq');
    expect(seq[3], FilterDecision.accepted.name, reason: 'streak cap: $seq');
  });

  test('with both options off the 0.13.1 hold is restored', () {
    final seq = _run([
      11.4,
      11.5,
      11.55,
      11.6,
      11.6,
    ], config: const FilterConfig(spikeAgreeFixes: 0, spikeMaxConsecutiveRejects: 0));
    expect(seq, everyElement(FilterDecision.rejectedSpike.name), reason: 'no escape hatch: $seq');
  });

  test('a fix rejected by another gate breaks the spike run', () {
    final seq = _run([11.4, null, 11.5, 11.55, 11.6]);
    expect(seq[0], FilterDecision.rejectedSpike.name, reason: '$seq');
    expect(seq[1], FilterDecision.rejectedAccuracyNoHdop.name, reason: '$seq');
    expect(seq[2], FilterDecision.rejectedSpike.name, reason: 'buffer restarted: $seq');
    expect(seq[3], FilterDecision.rejectedSpike.name, reason: 'still only 2: $seq');
    expect(seq[4], FilterDecision.accepted.name, reason: '3 consecutive fixes agree: $seq');
  });

  test('spike config round-trips and missing keys keep their defaults', () {
    const cfg = FilterConfig(
      spikeAgreeFixes: 4,
      spikeAgreeRatio: 1.2,
      spikeAgreeMaxAccuracyMeters: 30,
      spikeMaxConsecutiveRejects: 5,
    );
    final back = FilterConfig.fromMap(cfg.toMap());
    expect(back.spikeAgreeFixes, 4);
    expect(back.spikeAgreeRatio, 1.2);
    expect(back.spikeAgreeMaxAccuracyMeters, 30);
    expect(back.spikeMaxConsecutiveRejects, 5);

    final empty = FilterConfig.fromMap(const {});
    expect(empty.spikeAgreeFixes, 3);
    expect(empty.spikeAgreeRatio, 1.5);
    expect(empty.spikeAgreeMaxAccuracyMeters, 25);
    expect(empty.spikeMaxConsecutiveRejects, 8);
  });
}

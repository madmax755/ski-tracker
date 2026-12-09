// The warnings that the lift being ridden is nearly at its top: a minute
// out and half a minute out, once each a ride. Rides are drawn with
// [TrackSketch] over lines placed where the sketch went, and the watch is
// asked every five seconds, as the recorder asks it.
import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/lift_alert.dart';
import 'package:skitracker/core/lift_lines.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/track_point.dart';

import 'support/real_lifts.dart';
import 'support/track_sketch.dart';

const _seeds = [1, 2, 3, 7, 42];

typedef _Given = ({LiftAlert alert, int atMs, String? lift, bool descends});

/// What the watch gives from [fromMs] to [toMs], asked every [everyS]
/// seconds with the recording as it stood then. [hole] is a stretch of time
/// from which no fix was recorded.
List<_Given> _watch(
  TrackSketch k,
  List<MapWay> ways,
  int fromMs,
  int toMs, {
  int everyS = 5,
  ({int from, int to})? hole,
  LiftAlertWatch? watch,
}) {
  final w = watch ?? LiftAlertWatch();
  final lines = LiftLines(ways);
  final given = <_Given>[];
  for (int t = fromMs; t <= toMs; t += everyS * 1000) {
    final pts = <TrackPoint>[
      for (final p in k.points)
        if (p.t <= t && (hole == null || p.t < hole.from || p.t > hole.to)) p,
    ];
    final a = const MotionClassifier().analyze(pts, lines: lines);
    final due = w.check(a, lines, t);
    if (due != null) {
      given.add((alert: due.alert, atMs: t, lift: due.progress.name, descends: due.progress.descends));
    }
  }
  return given;
}

/// A sketch that has walked to a lift and queued for it.
TrackSketch _arrive(int seed) => TrackSketch(seed: seed)
  ..stand(60)
  ..walk(40)
  ..stand(30);

/// Seconds from [g] to [topMs].
double _before(_Given g, int topMs) => (topMs - g.atMs) / 1000;

void main() {
  test('a chair: a minute from the top, then half a minute, once each', () {
    for (final seed in _seeds) {
      final k = _arrive(seed);
      final bottom = k.here;
      final board = k.timeMs;
      k.straight(alongM: 1200, gainM: 400, speed: 5, bearing: 200);
      final top = k.timeMs;
      final ways = [liftLine('Plan des Mains', LiftType.chairLift, [bottom, k.here])];
      k.walk(20, speed: 1.5);
      k.stand(40);

      final given = _watch(k, ways, board, k.timeMs);
      final reason = 'seed $seed: $given';
      expect([for (final g in given) g.alert], [LiftAlert.minute, LiftAlert.halfMinute], reason: reason);
      expect(_before(given[0], top), inInclusiveRange(48, 66), reason: reason);
      expect(_before(given[1], top), inInclusiveRange(20, 36), reason: reason);
      expect(given[0].lift, 'Plan des Mains', reason: reason);
      expect(given[0].descends, isFalse, reason: reason);
    }
  });

  test('asked every second or every ten, the same two warnings', () {
    for (final every in [1, 10]) {
      final k = _arrive(3);
      final bottom = k.here;
      final board = k.timeMs;
      k.straight(alongM: 1500, gainM: 450, speed: 5, bearing: 200);
      final top = k.timeMs;
      final ways = [liftLine('', LiftType.chairLift, [bottom, k.here])];
      k.stand(30);

      final given = _watch(k, ways, board, k.timeMs, everyS: every);
      final reason = 'every $every s: $given';
      expect([for (final g in given) g.alert], [LiftAlert.minute, LiftAlert.halfMinute], reason: reason);
      expect(_before(given[0], top), inInclusiveRange(45, 66), reason: reason);
      expect(_before(given[1], top), inInclusiveRange(15, 36), reason: reason);
      expect(given[0].lift, isNull, reason: reason);
    }
  });

  test('a lift that stops is waited for: the warnings come once it runs again', () {
    for (final seed in _seeds) {
      final k = _arrive(seed);
      final bottom = k.here;
      final board = k.timeMs;
      // Stops for three minutes with 100 s still to ride.
      k.straight(alongM: 700, gainM: 230, speed: 5, bearing: 200);
      final stopped = k.timeMs;
      k.stand(180);
      final again = k.timeMs;
      k.straight(alongM: 500, gainM: 170, speed: 5, bearing: 200);
      final top = k.timeMs;
      final ways = [liftLine('Plan des Mains', LiftType.chairLift, [bottom, k.here])];
      k.stand(30);

      final given = _watch(k, ways, board, k.timeMs);
      final reason = 'seed $seed: $given (stopped ${(top - stopped) ~/ 1000} s, again ${(top - again) ~/ 1000} s before)';
      expect([for (final g in given) g.alert], [LiftAlert.minute, LiftAlert.halfMinute], reason: reason);
      // Neither while it stood, however near the top it was by the clock.
      expect(given[0].atMs, greaterThan(again), reason: reason);
      expect(_before(given[0], top), inInclusiveRange(45, 66), reason: reason);
      expect(_before(given[1], top), inInclusiveRange(15, 36), reason: reason);
    }
  });

  test('no fixes for the last stretch (a cabin without sky): still on time', () {
    for (final seed in _seeds) {
      final k = _arrive(seed);
      final bottom = k.here;
      final board = k.timeMs;
      k.straight(alongM: 1800, gainM: 500, speed: 6, bearing: 200);
      final top = k.timeMs;
      final ways = [liftLine('Saulire', LiftType.gondola, [bottom, k.here])];

      // The last 80 s of the ride leave no fix; the recorder ticks on.
      final given = _watch(k, ways, board, top, hole: (from: top - 80000, to: top));
      final reason = 'seed $seed: $given';
      expect([for (final g in given) g.alert], [LiftAlert.minute, LiftAlert.halfMinute], reason: reason);
      expect(_before(given[0], top), inInclusiveRange(45, 66), reason: reason);
      expect(_before(given[1], top), inInclusiveRange(15, 36), reason: reason);
    }
  });

  test('fixes gone for longer than a position can be carried on: nothing is guessed', () {
    final k = _arrive(3);
    final bottom = k.here;
    final board = k.timeMs;
    k.straight(alongM: 2400, gainM: 600, speed: 5, bearing: 200);
    final top = k.timeMs;
    final ways = [liftLine('Saulire', LiftType.gondola, [bottom, k.here])];
    // Four minutes without a fix, to the top.
    final given = _watch(k, ways, board, top, hole: (from: top - 240000, to: top));
    expect(given, isEmpty);
  });

  test('the same lift ridden again warns again', () {
    final k = _arrive(3);
    final bottom = k.here;
    final watch = LiftAlertWatch();
    final given = <_Given>[];
    final tops = <int>[];
    List<MapWay>? ways;
    final start = k.timeMs;
    for (int ride = 0; ride < 2; ride++) {
      k.straight(alongM: 1200, gainM: 400, speed: 5, bearing: 200);
      tops.add(k.timeMs);
      ways ??= [liftLine('Plan des Mains', LiftType.chairLift, [bottom, k.here])];
      k.walk(20, speed: 1.5);
      k.stand(40);
      k.skiTo(bottom, dropM: 400, speed: 11);
      k.stand(60);
    }
    given.addAll(_watch(k, ways!, start, k.timeMs, watch: watch));
    expect([for (final g in given) g.alert],
        [LiftAlert.minute, LiftAlert.halfMinute, LiftAlert.minute, LiftAlert.halfMinute],
        reason: '$given');
    expect(_before(given[1], tops[0]), inInclusiveRange(15, 36));
    expect(_before(given[3], tops[1]), inInclusiveRange(15, 36));
  });

  test('a lift too short for a minute of warning gives the half minute only', () {
    // 70 s of drag lift: by the time it is known to be a lift and how fast
    // it runs, the minute has gone. It is not given late.
    for (final seed in _seeds) {
      final k = _arrive(seed);
      final bottom = k.here;
      final board = k.timeMs;
      k.straight(alongM: 245, gainM: 75, speed: 3.5, bearing: 200);
      final top = k.timeMs;
      final ways = [liftLine('Stade', LiftType.dragLift, [bottom, k.here])];
      k.stand(30);

      final given = _watch(k, ways, board, k.timeMs);
      final reason = 'seed $seed: $given';
      expect(given.where((g) => g.alert == LiftAlert.minute), isEmpty, reason: reason);
      expect(given.length, lessThanOrEqualTo(1), reason: reason);
      for (final g in given) {
        expect(_before(g, top), greaterThan(15), reason: reason);
      }
    }
  });

  test('first known between the two, the minute is given only while most of it is left', () {
    // 86 s of drag lift, known to be one with some 50 s to go.
    int minutes = 0;
    for (final seed in _seeds) {
      final k = _arrive(seed);
      final bottom = k.here;
      final board = k.timeMs;
      k.straight(alongM: 300, gainM: 90, speed: 3.5, bearing: 200);
      final top = k.timeMs;
      final ways = [liftLine('Stade', LiftType.dragLift, [bottom, k.here])];
      k.stand(30);

      final given = _watch(k, ways, board, k.timeMs);
      final reason = 'seed $seed: $given';
      expect(given.last.alert, LiftAlert.halfMinute, reason: reason);
      expect(_before(given.last, top), inInclusiveRange(15, 36), reason: reason);
      for (final g in given.where((g) => g.alert == LiftAlert.minute)) {
        minutes++;
        expect(_before(g, top), greaterThanOrEqualTo(45), reason: reason);
      }
      expect(given.length, lessThanOrEqualTo(2), reason: reason);
    }
    expect(minutes, greaterThan(0));
  });

  test('the top of the whole lift, not of each section: mid-stations pass without a warning', () {
    final k = _arrive(3);
    final ways = <MapWay>[];
    final r = valleyGondolaUp(k, ways);
    k.stand(30);
    final given = _watch(k, ways, r.startMs, k.timeMs);
    expect([for (final g in given) g.alert], [LiftAlert.minute, LiftAlert.halfMinute], reason: '$given');
    expect(_before(given[0], r.endMs), inInclusiveRange(40, 70), reason: '$given');
    expect(_before(given[1], r.endMs), inInclusiveRange(12, 40), reason: '$given');
    expect(given[1].lift, 'Olympe 3');
  });

  test('ridden down, the warnings are for the bottom', () {
    final k = _arrive(3);
    final ways = <MapWay>[];
    valleyGondolaUp(k, ways);
    k.walk(30, bearing: 90);
    k.stand(120);
    final r = valleyGondolaDown(k);
    k.stand(30);
    final given = _watch(k, ways, r.startMs, k.timeMs);
    expect([for (final g in given) g.alert], [LiftAlert.minute, LiftAlert.halfMinute], reason: '$given');
    expect(given.every((g) => g.descends), isTrue);
    expect(given[1].lift, 'Olympe 1');
    expect(liftAlertTitle(LiftAlert.minute, descends: true), '1 minute to the bottom');
  });

  test('skiing, standing, or a lift the map does not have: nothing', () {
    final k = _arrive(3);
    final bottom = k.here;
    final start = k.timeMs;
    k.straight(alongM: 1200, gainM: 400, speed: 5, bearing: 200);
    final elsewhere = [
      liftLine('Elsewhere', LiftType.chairLift, [towards(bottom, 90, 3000), towards(bottom, 90, 4000)])
    ];
    k.stand(40);
    k.ski(dropM: 300, speed: 12, bearing: 20);
    k.stand(60);
    expect(_watch(k, elsewhere, start, k.timeMs), isEmpty);
    expect(_watch(k, const [], start, k.timeMs), isEmpty);
  });

  test('what the warnings say', () {
    expect(liftAlertTitle(LiftAlert.minute), '1 minute to the top');
    expect(liftAlertTitle(LiftAlert.halfMinute), '30 seconds to the top');
    expect(liftAlertTitle(LiftAlert.halfMinute, descends: true), '30 seconds to the bottom');
  });
}

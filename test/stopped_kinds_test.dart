// Stopped time by kind: queueing for a lift, pausing on a run, and the rest.
import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/incremental_analyzer.dart';
import 'package:skitracker/core/motion_classifier.dart';

import 'support/track_sketch.dart';

void main() {
  const classifier = MotionClassifier();

  /// Up a lift, a run with [pauseS] stood on the way, into a queue that
  /// shuffles forward for about [queueS] seconds, and up again.
  TrackSketch day(int seed, {int pauseS = 90, int queueS = 180, int lunchS = 0}) {
    final k = TrackSketch(seed: seed)
      ..stand(60)
      ..straight(alongM: 1500, gainM: 450, speed: 5, bearing: 200)
      ..stand(20)
      ..ski(dropM: 200, speed: 11, bearing: 20);
    if (pauseS > 0) k.stand(pauseS);
    k.ski(dropM: 120, speed: 11, bearing: 20);
    if (lunchS > 0) k.stand(lunchS, every: 30);
    k.ski(dropM: 110, speed: 11, bearing: 20);
    // The queue: a few steps, a stand, a few steps.
    for (int i = 0; i < queueS ~/ 30; i++) {
      k
        ..walk(8, speed: 0.8, bearing: 20)
        ..stand(22, every: 11);
    }
    k
      ..straight(alongM: 1500, gainM: 450, speed: 5, bearing: 200)
      ..stand(30);
    return k;
  }

  test('the queue before a lift is the lift\'s, and the run ends where it began', () {
    for (final seed in [1, 2, 3]) {
      final a = classifier.analyze(day(seed).points);
      final lifts = a.lifts.toList(), runs = a.runs.toList();
      expect(lifts, hasLength(2), reason: 'seed $seed');
      expect(lifts[0].queueMs, 0, reason: 'nobody queued for the first one');
      expect(lifts[1].queueMs, inInclusiveRange(135000, 215000), reason: 'seed $seed');
      expect(runs, hasLength(1));
      // The run does not reach into the queue, nor the queue count as skiing.
      expect(lifts[1].startTime - runs[0].endTime, greaterThanOrEqualTo(lifts[1].queueMs - 12000), reason: 'seed $seed');
      expect(a.stats.queueMs, lifts[1].queueMs);
      expect(a.stats.skiMs + a.stats.liftMs + a.stats.idleMs, a.stats.totalMs);
      expect(a.stats.queueMs + a.stats.pauseMs + a.stats.breakMs, a.stats.idleMs);
    }
  });

  test('a short stop on the way down is a pause; lunch is not', () {
    final short = classifier.analyze(day(4).points);
    expect(short.runs.single.pauseMs, inInclusiveRange(70000, 115000));
    expect(short.stats.pauseMs, short.runs.single.pauseMs);

    final lunch = classifier.analyze(day(4, lunchS: 40 * 60).points);
    final run = lunch.runs.reduce((x, y) => x.durationMs > y.durationMs ? x : y);
    expect(run.pauseMs, lessThan(130000), reason: 'the forty minutes are a break');
    expect(lunch.stats.breakMs, greaterThan(38 * 60000));
    expect(lunch.stats.pauseMs, lessThan(130000));
  });

  test('skiing straight onto a lift: no queue', () {
    final a = classifier.analyze(day(5, queueS: 0).points);
    expect(a.lifts.last.queueMs, 0);
    expect(a.stats.queueMs, 0);
  });

  test('recorded live it comes to the same', () {
    final pts = day(6).points;
    final whole = classifier.analyze(pts);
    final inc = IncrementalAnalyzer();
    for (int i = 0; i < pts.length; i++) {
      inc.add(pts[i]);
      if (i % 20 == 0) inc.update();
    }
    final live = inc.update();
    expect(live.stats.queueMs, whole.stats.queueMs);
    expect(live.stats.pauseMs, whole.stats.pauseMs);
    expect(live.lifts.last.queueMs, whole.lifts.last.queueMs);
  });

  test('totals keep their kinds through storage and through a day of several recordings', () {
    const s = DayStats(skiMs: 100, liftMs: 50, idleMs: 400, queueMs: 60, pauseMs: 90, pointCount: 2);
    final back = DayStats.fromJson(s.toJson());
    expect((back.queueMs, back.pauseMs, back.breakMs), (60, 90, 250));
    final both = DayStats.combine([s, s]);
    expect((both.queueMs, both.pauseMs, both.breakMs), (120, 180, 500));
    // Stored before the kinds existed: all of it is simply stopped.
    final old = DayStats.fromJson({'idleMs': 400, 'pointCount': 2});
    expect((old.queueMs, old.pauseMs, old.breakMs), (0, 0, 400));
  });
}

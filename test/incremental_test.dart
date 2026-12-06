import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/incremental_analyzer.dart';
import 'package:skitracker/core/lift_lines.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/track_point.dart';

import 'support/real_lifts.dart';
import 'support/synthetic_day.dart';

void expectSameStats(DayStats a, DayStats b, {String? reason}) {
  expect(a.runCount, b.runCount, reason: reason);
  expect(a.liftCount, b.liftCount, reason: reason);
  expect(a.verticalDescentM, closeTo(b.verticalDescentM, 1e-6), reason: reason);
  expect(a.skiDistanceM, closeTo(b.skiDistanceM, 1e-6), reason: reason);
  expect(a.topSpeed, closeTo(b.topSpeed, 1e-9), reason: reason);
  expect(a.skiMs, b.skiMs, reason: reason);
  expect(a.liftMs, b.liftMs, reason: reason);
  expect(a.idleMs, b.idleMs, reason: reason);
  expect(a.maxAltitudeM, closeTo(b.maxAltitudeM, 1e-9), reason: reason);
  expect(a.minAltitudeM, closeTo(b.minAltitudeM, 1e-9), reason: reason);
  expect(a.liftVerticalM, closeTo(b.liftVerticalM, 1e-6), reason: reason);
  expect(a.liftDistanceM, closeTo(b.liftDistanceM, 1e-6), reason: reason);
  expect(a.firstTime, b.firstTime, reason: reason);
  expect(a.lastTime, b.lastTime, reason: reason);
  expect(a.pointCount, b.pointCount, reason: reason);
}

void expectSameAnalysis(TrackAnalysis inc, TrackAnalysis full, {String? reason}) {
  expectSameStats(inc.stats, full.stats, reason: reason);
  expect(inc.points.length, full.points.length, reason: reason);
  expect(inc.segments.length, full.segments.length, reason: reason);
  for (int i = 0; i < full.segments.length; i++) {
    final a = inc.segments[i], b = full.segments[i];
    expect(a.type, b.type, reason: reason);
    expect(a.startIndex, b.startIndex, reason: reason);
    expect(a.endIndex, b.endIndex, reason: reason);
    expect(a.name, b.name, reason: reason);
    expect(a.verticalDropM, closeTo(b.verticalDropM, 1e-6), reason: reason);
    expect(a.distanceM, closeTo(b.distanceM, 1e-6), reason: reason);
    expect(a.maxSpeed, closeTo(b.maxSpeed, 1e-9), reason: reason);
    expect(a.movingMs, b.movingMs, reason: reason);
  }
  for (int i = 0; i < full.points.length; i += 97) {
    expect(inc.altitude[i], closeTo(full.altitude[i], 1e-9), reason: reason);
    expect(inc.speed[i], closeTo(full.speed[i], 1e-9), reason: reason);
  }
}

/// Three synthetic days back to back: 12 lifts, 12 runs, ~8 hours.
List<TrackPoint> longDay(int seed) {
  final out = <TrackPoint>[];
  int offset = 0;
  for (int k = 0; k < 3; k++) {
    final pts = SyntheticDayGenerator.fullDay(seed: seed + k).points;
    for (final p in pts) {
      out.add(TrackPoint(
          t: p.t + offset, lat: p.lat, lon: p.lon, alt: p.alt, speed: p.speed, accuracy: p.accuracy, heading: p.heading));
    }
    offset = out.last.t - pts.first.t + 60000;
  }
  return out;
}

void main() {
  const classifier = MotionClassifier();

  test('fed fix by fix, the result always equals a full re-classification', () {
    for (final seed in [1, 7, 42]) {
      final pts = SyntheticDayGenerator.fullDay(seed: seed).points;
      final inc = IncrementalAnalyzer();
      for (int i = 0; i < pts.length; i++) {
        inc.add(pts[i]);
        // Update at an irregular cadence, like the app does.
        if (i % 37 == 0 || i == pts.length - 1) {
          final a = inc.update();
          if (i % 370 == 0 || i == pts.length - 1) {
            expectSameAnalysis(a, classifier.analyze(pts.sublist(0, i + 1)), reason: 'seed $seed after ${i + 1} fixes');
          }
        }
      }
    }
  });

  test('final stats are exact for many seeds and update cadences', () {
    for (int seed = 200; seed < 220; seed++) {
      final pts = SyntheticDayGenerator.fullDay(seed: seed).points;
      final full = classifier.analyze(pts);
      for (final step in [1, 5, 61, 900]) {
        final inc = IncrementalAnalyzer();
        for (int i = 0; i < pts.length; i++) {
          inc.add(pts[i]);
          if (i % step == 0) inc.update();
        }
        expectSameAnalysis(inc.update(), full, reason: 'seed $seed step $step');
      }
    }
  });

  test('loading a whole recording at once (app reopened) is exact too, then stays exact', () {
    final pts = longDay(3);
    final half = pts.length ~/ 2;
    final inc = IncrementalAnalyzer()..addAll(pts.sublist(0, half));
    expectSameAnalysis(inc.update(), classifier.analyze(pts.sublist(0, half)));
    for (int i = half; i < pts.length; i++) {
      inc.add(pts[i]);
      if (i % 50 == 0) inc.update();
    }
    expectSameAnalysis(inc.update(), classifier.analyze(pts));
  });

  test('work per update stays bounded as the day grows', () {
    final pts = longDay(11);
    final inc = IncrementalAnalyzer();
    int maxWindowLate = 0;
    for (int i = 0; i < pts.length; i++) {
      inc.add(pts[i]);
      if (i % 20 == 0) {
        inc.update();
        if (i > pts.length ~/ 3) {
          if (inc.liveWindowLength > maxWindowLate) maxWindowLate = inc.liveWindowLength;
        }
      }
    }
    final full = classifier.analyze(pts);
    expectSameAnalysis(inc.update(), full);
    expect(full.stats.liftCount, 12);
    expect(full.stats.runCount, 12);
    // The window re-classified late in the day is a fraction of the recording.
    expect(maxWindowLate, lessThan(inc.length * 0.45), reason: 'window $maxWindowLate of ${inc.length}');
  });

  group('with lift lines', () {
    // The lines of the synthetic day's four lifts: the ground is the same
    // for every seed, only the noise differs.
    LiftLines dayLines() {
      final clean = classifier.analyze(SyntheticDayGenerator.fullDay(seed: 5, noise: false).points);
      int n = 0;
      return LiftLines([
        for (final s in clean.lifts)
          MapWay(id: ++n, kind: MapWayKind.lift, name: 'Lift $n', detail: 'chair_lift', coords: [
            clean.points[s.startIndex].lat, clean.points[s.startIndex].lon, //
            clean.points[s.endIndex].lat, clean.points[s.endIndex].lon,
          ]),
      ]);
    }

    test('fed fix by fix, the result always equals a full re-classification with the same lines', () {
      final lines = dayLines();
      for (final seed in [1, 7, 42]) {
        final pts = SyntheticDayGenerator.fullDay(seed: seed).points;
        final inc = IncrementalAnalyzer(lines: lines);
        for (int i = 0; i < pts.length; i++) {
          inc.add(pts[i]);
          if (i % 37 == 0 || i == pts.length - 1) {
            final a = inc.update();
            if (i % 370 == 0 || i == pts.length - 1) {
              expectSameAnalysis(a, classifier.analyze(pts.sublist(0, i + 1), lines: lines),
                  reason: 'seed $seed after ${i + 1} fixes');
            }
          }
        }
        expect(inc.analysis.lifts.map((l) => l.name), ['Lift 1', 'Lift 2', 'Lift 3', 'Lift 4']);
      }
    });

    // Gondola sections, lifts back to back, lifts ridden down, level tows,
    // a stoppage, descents under the lines: everything a line changes.
    test('a day on mapped lifts of every kind stays exact, whatever the cadence', () {
      for (final seed in [1, 2]) {
        final day = ResortDay(seed: seed);
        final lines = LiftLines(day.ways);
        final pts = day.points;
        final full = classifier.analyze(pts, lines: lines);
        expect(full.stats.liftCount, day.ridden.length);
        for (final step in [7, 61, 900]) {
          final inc = IncrementalAnalyzer(lines: lines);
          for (int i = 0; i < pts.length; i++) {
            inc.add(pts[i]);
            if (i % step != 0) continue;
            final a = inc.update();
            if (i % (step * (6300 ~/ step)) == 0 && i > 0) {
              expectSameAnalysis(a, classifier.analyze(pts.sublist(0, i + 1), lines: lines),
                  reason: 'seed $seed step $step after ${i + 1} fixes');
            }
          }
          expectSameAnalysis(inc.update(), full, reason: 'seed $seed step $step');
        }
      }
    });

    test('exact right through a long ride down, when a run turns out to have been a lift', () {
      final day = ResortDay(seed: 3);
      final lines = LiftLines(day.ways);
      final pts = day.points;
      final down = day.ridden.last;
      final inc = IncrementalAnalyzer(lines: lines);
      int checks = 0;
      for (int i = 0; i < pts.length; i++) {
        inc.add(pts[i]);
        if (i % 20 != 0) continue;
        final a = inc.update();
        // Every two minutes from the top station to well after the bottom.
        if (pts[i].t > down.startMs - 120000 && i % 120 == 0) {
          checks++;
          expectSameAnalysis(a, classifier.analyze(pts.sublist(0, i + 1), lines: lines), reason: 'after ${i + 1} fixes');
        }
      }
      expect(checks, greaterThan(12));
      expect(inc.update().lifts.last.name, down.name);
    });

    test('lines that arrive in the middle of a recording apply to all of it', () {
      final day = ResortDay(seed: 2);
      final lines = LiftLines(day.ways);
      final pts = day.points;
      final half = pts.length ~/ 2;
      final inc = IncrementalAnalyzer();
      expect(inc.lines, isNull);
      for (int i = 0; i < half; i++) {
        inc.add(pts[i]);
        if (i % 50 == 0) inc.update();
      }
      expectSameAnalysis(inc.update(), classifier.analyze(pts.sublist(0, half)));
      // The map has loaded.
      inc.lines = lines;
      expect(inc.isDirty, isTrue);
      expectSameAnalysis(inc.update(), classifier.analyze(pts.sublist(0, half), lines: lines));
      for (int i = half; i < pts.length; i++) {
        inc.add(pts[i]);
        if (i % 50 == 0) inc.update();
      }
      expectSameAnalysis(inc.update(), classifier.analyze(pts, lines: lines));
      // Setting the same lines again costs nothing; taking them away undoes them.
      final before = inc.liveWindowLength;
      inc.lines = lines;
      expect(inc.isDirty, isFalse);
      expect(inc.liveWindowLength, before);
      inc.lines = null;
      expectSameAnalysis(inc.update(), classifier.analyze(pts));
    });

    test('work per update stays bounded as the day grows', () {
      final day = ResortDay(seed: 1);
      final lines = LiftLines(day.ways);
      final pts = day.points;
      final inc = IncrementalAnalyzer(lines: lines);
      int maxWindowLate = 0;
      for (int i = 0; i < pts.length; i++) {
        inc.add(pts[i]);
        if (i % 20 == 0) {
          inc.update();
          if (i > pts.length ~/ 3 && inc.liveWindowLength > maxWindowLate) maxWindowLate = inc.liveWindowLength;
        }
      }
      expectSameAnalysis(inc.update(), classifier.analyze(pts, lines: lines));
      expect(maxWindowLate, lessThan(inc.length * 0.45), reason: 'window $maxWindowLate of ${inc.length}');

      // And on the synthetic days back to back, as without lines.
      final long = longDay(11);
      final onLines = IncrementalAnalyzer(lines: dayLines());
      maxWindowLate = 0;
      for (int i = 0; i < long.length; i++) {
        onLines.add(long[i]);
        if (i % 20 == 0) {
          onLines.update();
          if (i > long.length ~/ 3 && onLines.liveWindowLength > maxWindowLate) maxWindowLate = onLines.liveWindowLength;
        }
      }
      final full = classifier.analyze(long, lines: dayLines());
      expectSameAnalysis(onLines.update(), full);
      expect(full.stats.liftCount, 12);
      expect(full.stats.runCount, 12);
      expect(maxWindowLate, lessThan(onLines.length * 0.45), reason: 'window $maxWindowLate of ${onLines.length}');
    });
  });

  test('update without new fixes is a no-op; bad fixes are ignored', () {
    final inc = IncrementalAnalyzer();
    expect(inc.update().stats.isEmpty, isTrue);
    inc.add(const TrackPoint(t: 1000, lat: 45, lon: 6, alt: 2000, accuracy: 80));
    expect(inc.length, 0);
    inc.add(const TrackPoint(t: 1000, lat: 45, lon: 6, alt: 2000, accuracy: 5));
    inc.add(const TrackPoint(t: 900, lat: 45, lon: 6, alt: 2000, accuracy: 5));
    expect(inc.length, 1);
    final a = inc.update();
    expect(inc.isDirty, isFalse);
    expect(identical(inc.update(), a), isTrue);
    expect(a.stats.pointCount, 1);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/track_point.dart';

import 'support/synthetic_day.dart';

void main() {
  const classifier = MotionClassifier();

  group('synthetic full day', () {
    for (final seed in [1, 2, 3, 7, 42, 1234]) {
      test('seed $seed: runs, lifts, vertical, speed, distance, times', () {
        final day = SyntheticDayGenerator.fullDay(seed: seed);
        final truth = day.truth;
        final a = classifier.analyze(day.points);
        final s = a.stats;
        final reason = 'segments: ${a.segments.map((x) => '${x.type.name}'
            '(${(x.durationMs / 1000).round()}s,-${x.verticalDropM.round()},+${x.verticalGainM.round()})').join(' ')}';

        // Sanity of the generated scenario itself.
        expect(truth.runCount, 4);
        expect(truth.liftCount, 4);
        expect(truth.verticalDescentM, closeTo(2205, 15));

        expect(s.liftCount, truth.liftCount, reason: reason);
        expect(s.runCount, truth.runCount, reason: reason);
        expect(s.verticalDescentM, closeTo(truth.verticalDescentM, truth.verticalDescentM * 0.05), reason: reason);
        expect(s.liftVerticalM, closeTo(truth.liftVerticalM, truth.liftVerticalM * 0.05), reason: reason);
        // True top speed is the 24 m/s schuss; noise spikes of 40+ m/s must not leak through.
        expect(s.topSpeed, closeTo(truth.topSpeed, 1.5), reason: reason);
        expect(s.skiDistanceM, closeTo(truth.skiDistanceM, truth.skiDistanceM * 0.08), reason: reason);
        expect(s.maxAltitudeM, closeTo(truth.maxAltitudeM, 15), reason: reason);
        expect(s.liftMs / 1000, closeTo(truth.liftSeconds, truth.liftSeconds * 0.07), reason: reason);
        // Ski time is "moving time between lifts": shuffling through a lift queue right
        // after a run counts too, so allow for that on top of the pure skiing time.
        expect(s.skiMs / 1000, closeTo(truth.skiSeconds, truth.skiSeconds * 0.15), reason: reason);
        expect(s.skiMs / 1000, greaterThan(truth.skiSeconds * 0.95), reason: reason);
        // Lunch (45 min) and queues are idle, not skiing.
        expect(s.idleMs / 1000, greaterThan(45 * 60));
        expect(s.skiMs + s.liftMs + s.idleMs, s.lastTime - s.firstTime);
      });
    }

    test('run and lift counts are stable across 40 different noise seeds', () {
      final wrong = <String>[];
      for (int seed = 100; seed < 140; seed++) {
        final day = SyntheticDayGenerator.fullDay(seed: seed);
        final s = classifier.analyze(day.points).stats;
        final vertErr = (s.verticalDescentM - day.truth.verticalDescentM).abs() / day.truth.verticalDescentM;
        if (s.runCount != 4 || s.liftCount != 4 || vertErr > 0.05 || (s.topSpeed - 24).abs() > 1.5) {
          wrong.add('seed $seed: runs ${s.runCount}, lifts ${s.liftCount}, '
              'vertical ${s.verticalDescentM.round()}, top ${s.topSpeed.toStringAsFixed(1)}');
        }
      }
      expect(wrong, isEmpty);
    });

    test('per-run breakdown matches the scenario', () {
      final day = SyntheticDayGenerator.fullDay(seed: 5);
      final a = classifier.analyze(day.points);
      final runs = a.runs.toList();
      final lifts = a.lifts.toList();
      expect(runs.length, 4);
      expect(lifts.length, 4);
      expect(runs[0].verticalDropM, closeTo(504, 30));
      expect(runs[1].verticalDropM, closeTo(909, 45));
      expect(runs[2].verticalDropM, closeTo(288, 25));
      expect(runs[3].verticalDropM, closeTo(504, 30));
      expect(lifts[0].verticalGainM, closeTo(504, 25));
      expect(lifts[1].verticalGainM, closeTo(900, 30)); // gondola incl. mid-station is ONE lift
      expect(lifts[2].verticalGainM, closeTo(288, 25)); // drag lift
      // Run 2 contains the 45 min lunch: its moving time must not include it.
      expect(runs[1].durationMs, greaterThan(45 * 60 * 1000));
      expect(runs[1].movingMs, lessThan(12 * 60 * 1000));
      // The beginner-pace run is the slowest, the last run the fastest.
      expect(runs[2].maxSpeed, lessThan(12));
      expect(runs[3].maxSpeed, closeTo(24, 1.5));
      expect(runs[2].avgSpeed, closeTo(7, 1.5));
      // Segments are ordered, contiguous and never overlap.
      for (int i = 1; i < a.segments.length; i++) {
        expect(a.segments[i].startIndex, a.segments[i - 1].endIndex);
        expect(a.segments[i].startTime, greaterThanOrEqualTo(a.segments[i - 1].endTime));
      }
      expect(a.segments.first.startIndex, 0);
      expect(a.segments.last.endIndex, a.points.length - 1);
    });

    test('noise-free track gives near-exact numbers', () {
      final day = SyntheticDayGenerator.fullDay(noise: false);
      final s = classifier.analyze(day.points).stats;
      expect(s.runCount, 4);
      expect(s.liftCount, 4);
      expect(s.verticalDescentM, closeTo(day.truth.verticalDescentM, day.truth.verticalDescentM * 0.03));
      expect(s.topSpeed, closeTo(24, 0.5));
      expect(s.skiDistanceM, closeTo(day.truth.skiDistanceM, day.truth.skiDistanceM * 0.04));
    });

    test('inaccurate fixes are dropped', () {
      final day = SyntheticDayGenerator.fullDay(seed: 9);
      expect(day.points.any((p) => p.accuracy > 40), isTrue);
      final a = classifier.analyze(day.points);
      expect(a.points.every((p) => p.accuracy <= 40), isTrue);
      expect(a.points.length, lessThan(day.points.length));
    });
  });

  group('edge cases', () {
    test('empty and single-point tracks', () {
      expect(classifier.analyze(const []).stats.isEmpty, isTrue);
      final one = classifier.analyze(const [TrackPoint(t: 1000, lat: 45, lon: 6, alt: 2000, accuracy: 5)]);
      expect(one.stats.pointCount, 1);
      expect(one.stats.runCount, 0);
      expect(one.liveActivity(1500), Activity.idle);
    });

    test('standing around with GPS jitter is neither a run nor a lift', () {
      final g = SyntheticDayGenerator(seed: 3, distanceFilterM: 0);
      g.idle(1800);
      final a = classifier.analyze(g.build().points);
      expect(a.stats.runCount, 0);
      expect(a.stats.liftCount, 0);
      expect(a.stats.verticalDescentM, 0);
      expect(a.stats.skiDistanceM, 0);
    });

    test('a short uphill skate is not a lift; a tiny descent is not a run', () {
      final g = SyntheticDayGenerator(seed: 4);
      g.idle(30);
      g.skateUphill(seconds: 40, vertRate: 0.4); // +16 m
      g.idle(30);
      g.ski(dropM: 16, speed: 6);
      g.idle(60);
      final a = classifier.analyze(g.build().points);
      expect(a.stats.liftCount, 0);
      expect(a.stats.runCount, 0);
    });

    test('a lift stoppage does not split the lift', () {
      final g = SyntheticDayGenerator(seed: 6);
      g.idle(30);
      g.lift(gainM: 200, speed: 5, vertRate: 1.2);
      g.idle(150); // chair stops for 2.5 min
      g.lift(gainM: 200, speed: 5, vertRate: 1.2);
      g.truth.liftCount = 1;
      g.idle(30);
      g.ski(dropM: 400, speed: 12, countRun: true);
      g.idle(30);
      final a = classifier.analyze(g.build().points);
      expect(a.stats.liftCount, 1);
      expect(a.stats.runCount, 1);
      expect(a.lifts.first.verticalGainM, closeTo(400, 20));
    });

    test('two laps without stopping at the bottom', () {
      final g = SyntheticDayGenerator(seed: 8);
      for (int i = 0; i < 2; i++) {
        g.lift(gainM: 300, speed: 4.5, vertRate: 1.0);
        g.ski(dropM: 300, speed: 15, countRun: true);
      }
      final a = classifier.analyze(g.build().points);
      expect(a.stats.liftCount, 2);
      expect(a.stats.runCount, 2);
      expect(a.stats.verticalDescentM, closeTo(600, 60));
    });

    test('works without receiver speed (derived from positions)', () {
      final day = SyntheticDayGenerator.fullDay(seed: 11);
      final stripped = [
        for (final p in day.points)
          TrackPoint(t: p.t, lat: p.lat, lon: p.lon, alt: p.alt, accuracy: p.accuracy),
      ];
      final s = classifier.analyze(stripped).stats;
      expect(s.runCount, 4);
      expect(s.liftCount, 4);
      expect(s.topSpeed, closeTo(24, 5));
    });

    test('out-of-order and duplicate timestamps are ignored', () {
      final day = SyntheticDayGenerator.fullDay(seed: 12);
      final messy = <TrackPoint>[];
      for (int i = 0; i < day.points.length; i++) {
        messy.add(day.points[i]);
        if (i % 50 == 10) messy.add(day.points[i]); // duplicate
        if (i % 70 == 20) messy.add(day.points[i - 5]); // stale fix delivered late
      }
      final s = classifier.analyze(messy).stats;
      expect(s.runCount, 4);
      expect(s.liftCount, 4);
    });
  });

  group('live activity', () {
    List<TrackPoint> upTo(List<TrackPoint> pts, int tMs) => pts.where((p) => p.t <= tMs).toList();

    test('follows idle -> lift -> skiing -> idle', () {
      final g = SyntheticDayGenerator(seed: 2);
      final t0 = (g.timeSeconds * 1000).round();
      g.idle(120);
      g.lift(gainM: 360, speed: 5, vertRate: 1.2); // 300 s, ends at t0+420 s
      g.idle(60); // until t0+480
      g.ski(dropM: 360, speed: 12, slope: 0.25); // ~120 s, until ~t0+600
      g.idle(300);
      final pts = g.build().points;

      Activity at(int seconds) {
        final now = t0 + seconds * 1000;
        return classifier.analyze(upTo(pts, now)).liveActivity(now);
      }

      expect(at(100), Activity.idle);
      expect(at(160), Activity.lift, reason: 'provisional lift after ~40 s of climbing');
      expect(at(300), Activity.lift);
      expect(at(410), Activity.lift);
      expect(at(470), Activity.idle);
      expect(at(520), Activity.skiing);
      expect(at(580), Activity.skiing);
      expect(at(700), Activity.idle);
    });
  });

  group('DayStats', () {
    test('combine adds sessions and json round-trips', () {
      final a = classifier.analyze(SyntheticDayGenerator.fullDay(seed: 1).points).stats;
      final g = SyntheticDayGenerator(seed: 2, start: DateTime.utc(2026, 12, 7, 15));
      g.lift(gainM: 300, speed: 5, vertRate: 1.2);
      g.ski(dropM: 300, speed: 12);
      final b = classifier.analyze(g.build().points).stats;
      final c = DayStats.combine([a, b, DayStats.empty]);
      expect(c.runCount, a.runCount + b.runCount);
      expect(c.liftCount, a.liftCount + b.liftCount);
      expect(c.verticalDescentM, closeTo(a.verticalDescentM + b.verticalDescentM, 1e-6));
      expect(c.topSpeed, a.topSpeed > b.topSpeed ? a.topSpeed : b.topSpeed);
      expect(c.firstTime, a.firstTime);
      expect(c.lastTime, b.lastTime);
      final back = DayStats.fromJson(c.toJson());
      expect(back.runCount, c.runCount);
      expect(back.skiDistanceM, c.skiDistanceM);
      expect(back.lastTime, c.lastTime);
      expect(DayStats.combine(const []).isEmpty, isTrue);
    });
  });
}

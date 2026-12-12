// Regression tests for failures first seen on real recordings (see
// test/corpus/README.md for how real days are checked). Each scenario is a
// synthetic reconstruction of what the real track looked like.
import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/geo.dart';
import 'package:skitracker/core/incremental_analyzer.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/track_point.dart';

import 'support/synthetic_day.dart';
import 'support/track_sketch.dart';

String _describe(TrackAnalysis a) => a.segments
    .map((x) => '${x.type.name}(${(x.durationMs / 1000).round()}s,-${x.verticalDropM.round()},+${x.verticalGainM.round()})')
    .join(' ');

void main() {
  const classifier = MotionClassifier();
  const seeds = [1, 2, 3, 7, 42];

  group('holes in the recording', () {
    // A Garmin watch in ski mode pauses on every lift: the track is runs
    // only, each lift a hole of several minutes. The same happens when a
    // cabin or a funicular tunnel blocks the sky for the whole ride.
    test('a lift with no fixes at all is still a lift, and separates two runs', () {
      for (final seed in seeds) {
        final day = SyntheticDayGenerator.fullDay(seed: seed);
        final lifts = classifier.analyze(day.points).lifts.toList();
        expect(lifts, hasLength(4));
        final holed = [
          for (final p in day.points)
            if (!lifts.any((l) => p.t > l.startTime + 5000 && p.t < l.endTime - 5000)) p,
        ];
        final a = classifier.analyze(holed);
        final reason = 'seed $seed: ${_describe(a)}';
        expect(a.stats.liftCount, 4, reason: reason);
        expect(a.stats.runCount, 4, reason: reason);
        expect(a.stats.liftVerticalM, closeTo(day.truth.liftVerticalM, day.truth.liftVerticalM * 0.06), reason: reason);
        expect(a.stats.verticalDescentM, closeTo(day.truth.verticalDescentM, day.truth.verticalDescentM * 0.05),
            reason: reason);
        expect(a.stats.liftMs / 1000, closeTo(day.truth.liftSeconds, day.truth.liftSeconds * 0.1), reason: reason);
      }
    });

    test('a three-minute outage in the middle of a lift does not make it two', () {
      for (final seed in seeds) {
        final day = SyntheticDayGenerator.fullDay(seed: seed);
        final gondola = classifier.analyze(day.points).lifts.toList()[1];
        final mid = (gondola.startTime + gondola.endTime) ~/ 2;
        final holed = [
          for (final p in day.points)
            if ((p.t - mid).abs() > 90000) p,
        ];
        final a = classifier.analyze(holed);
        expect(a.stats.liftCount, 4, reason: 'seed $seed: ${_describe(a)}');
        expect(a.stats.runCount, 4, reason: 'seed $seed: ${_describe(a)}');
        expect(a.lifts.toList()[1].verticalGainM, closeTo(900, 30));
      }
    });

    test('a hole while standing still, walking or skiing down is not a lift', () {
      for (final seed in seeds) {
        final day = SyntheticDayGenerator.fullDay(seed: seed);
        final base = classifier.analyze(day.points);
        final lunch = base.runs.firstWhere((r) => r.durationMs - r.movingMs > 40 * 60000);
        final lastRun = base.runs.last;
        bool cut(TrackPoint p) =>
            // 20 minutes of lunch, and two minutes in the middle of the last descent.
            (p.t > lunch.startTime + 15 * 60000 && p.t < lunch.startTime + 35 * 60000) ||
            (p.t - (lastRun.startTime + lastRun.endTime) ~/ 2).abs() < 60000;
        final a = classifier.analyze([
          for (final p in day.points)
            if (!cut(p)) p,
        ]);
        final reason = 'seed $seed: ${_describe(a)}';
        expect(a.stats.liftCount, 4, reason: reason);
        expect(a.stats.runCount, 4, reason: reason);
        expect(a.stats.verticalDescentM, closeTo(day.truth.verticalDescentM, day.truth.verticalDescentM * 0.05),
            reason: reason);
      }
    });

    test('a recording resumed hours later and higher up is not a lift', () {
      final g = SyntheticDayGenerator(seed: 3);
      g.idle(60);
      g.ski(dropM: 300, speed: 12, countRun: true);
      g.idle(120);
      final first = g.points.length;
      // Recording stops in the village; next morning it starts at the top.
      final morning = SyntheticDayGenerator(seed: 4, start: DateTime.utc(2026, 12, 8, 8, 0));
      morning.idle(60);
      morning.ski(dropM: 300, speed: 12, countRun: true);
      final pts = [
        ...g.points,
        for (final p in morning.points)
          TrackPoint(t: p.t, lat: p.lat + 0.01, lon: p.lon, alt: p.alt + 600, speed: p.speed, accuracy: p.accuracy, heading: p.heading),
      ];
      expect(pts[first].alt - pts[first - 1].alt, greaterThan(500));
      final a = classifier.analyze(pts);
      expect(a.stats.liftCount, 0, reason: _describe(a));
      expect(a.stats.runCount, 1, reason: _describe(a)); // lift-to-lift: no lift in between, so one run
    });

    test('incremental analysis agrees with the full pass on a day full of holes', () {
      final day = SyntheticDayGenerator.fullDay(seed: 9);
      final lifts = classifier.analyze(day.points).lifts.toList();
      final holed = [
        for (final p in day.points)
          if (!lifts.any((l) => p.t > l.startTime + 5000 && p.t < l.endTime - 5000)) p,
      ];
      final inc = IncrementalAnalyzer();
      for (int i = 0; i < holed.length; i += 37) {
        inc.addAll(holed.sublist(i, i + 37 > holed.length ? holed.length : i + 37));
        inc.update();
      }
      final full = classifier.analyze(holed);
      expect(inc.analysis.stats.liftCount, full.stats.liftCount);
      expect(inc.analysis.stats.runCount, full.stats.runCount);
      expect(inc.analysis.stats.verticalDescentM, closeTo(full.stats.verticalDescentM, 1e-6));
      expect(inc.analysis.segments.map((s) => '${s.type.name}@${s.startTime}').toList(),
          full.segments.map((s) => '${s.type.name}@${s.startTime}').toList());
    });
  });

  group('lifts that do not climb all the way', () {
    SyntheticDayGenerator lap(int seed) => SyntheticDayGenerator(seed: seed)
      ..idle(60)
      ..shuffle(60)
      ..idle(60);

    void finish(SyntheticDayGenerator g) {
      g.idle(40);
      g.ski(dropM: 300, speed: 13, countRun: true);
      g.idle(120);
    }

    // Lac Blanc funitel (Val Thorens), Crap Sogn Gion - Crap Masegn cable car
    // (Laax): the cable drops 12-15 m over a ridge for half a minute to a
    // minute, at unchanged speed, then climbs on.
    test('a cable that dips over a ridge is one lift', () {
      for (final seed in seeds) {
        final g = lap(seed);
        g.lift(gainM: 250, speed: 6.5, vertRate: 1.0, bearingDeg: 280);
        g.liftDown(dropM: 14, speed: 6.5, vertRate: 0.25, bearingDeg: 280); // 56 s
        g.lift(gainM: 170, speed: 6.5, vertRate: 0.8, bearingDeg: 280);
        finish(g);
        final a = classifier.analyze(g.build().points);
        expect(a.stats.liftCount, 1, reason: 'seed $seed: ${_describe(a)}');
        expect(a.lifts.single.verticalGainM, closeTo(250 - 14 + 170, 20));
        expect(a.stats.runCount, 1, reason: 'seed $seed: ${_describe(a)}');
      }
    });

    // Lärchenhanglift I (Nauders): a T-bar whose middle part is nearly flat
    // for over two minutes. (The real one runs at 1.7 m/s; the generator's
    // uncorrelated jitter makes a track that slow too crooked to pass as a
    // lift at all, flat stretch or not.)
    test('a drag lift with a long flat stretch is one lift', () {
      for (final seed in seeds) {
        final g = lap(seed);
        g.lift(gainM: 60, speed: 2.5, vertRate: 0.5, bearingDeg: 140);
        g.lift(gainM: 10, speed: 2.5, vertRate: 0.07, bearingDeg: 140); // 143 s, below the exit rate
        g.lift(gainM: 240, speed: 2.4, vertRate: 0.6, bearingDeg: 140);
        finish(g);
        final a = classifier.analyze(g.build().points);
        expect(a.stats.liftCount, 1, reason: 'seed $seed: ${_describe(a)}');
        expect(a.lifts.single.verticalGainM, closeTo(310, 20));
      }
    });

    // Pralong chairlift (Courchevel): slowed to a crawl for two and a half
    // minutes, covering about 100 m meanwhile, then ran normally again.
    test('a lift that crawls for a few minutes is one lift', () {
      for (final seed in seeds) {
        final g = lap(seed);
        g.lift(gainM: 190, speed: 3.6, vertRate: 0.7);
        g.lift(gainM: 4, speed: 0.65, vertRate: 0.027); // ~150 s, ~97 m
        g.lift(gainM: 140, speed: 3.6, vertRate: 0.75);
        finish(g);
        final a = classifier.analyze(g.build().points);
        expect(a.stats.liftCount, 1, reason: 'seed $seed: ${_describe(a)}');
      }
    });

    test('two lifts in a row that are not on one line stay two lifts', () {
      for (final seed in seeds) {
        final g = lap(seed);
        g.lift(gainM: 250, speed: 5, vertRate: 1.0, bearingDeg: 200);
        // Slide across to the next chair: three minutes, 200 m to the side.
        g.shuffle(180, speed: 1.3, bearingDeg: 290);
        g.lift(gainM: 250, speed: 5, vertRate: 1.0, bearingDeg: 200);
        finish(g);
        final a = classifier.analyze(g.build().points);
        expect(a.stats.liftCount, 2, reason: 'seed $seed: ${_describe(a)}');
      }
    });

    test('a real descent between two lifts on one line keeps them apart', () {
      for (final seed in seeds) {
        final g = lap(seed);
        g.lift(gainM: 250, speed: 5, vertRate: 1.0, bearingDeg: 200);
        // Straight on down the far side for 60 m of vertical, then the next lift.
        g.schuss(seconds: 20, speed: 10, slope: 0.3, bearingDeg: 200);
        g.idle(30);
        g.lift(gainM: 250, speed: 5, vertRate: 1.0, bearingDeg: 200);
        finish(g);
        final a = classifier.analyze(g.build().points);
        expect(a.stats.liftCount, 2, reason: 'seed $seed: ${_describe(a)}');
        expect(a.stats.runCount, 2, reason: 'seed $seed: ${_describe(a)}');
      }
    });
  });

  group('top speed from positions alone', () {
    // What the speeds would be without the energy bound.
    const unbounded = MotionClassifier(ClassifierConfig(speedGainSlackM: 1e9));

    /// The schuss of [run] along its slope: 24 m/s over the map, falling 90 m
    /// in 290.
    const schuss = 25.13;

    /// A run with an honest 86 km/h schuss in it and a stop half-way down,
    /// recorded as an imported GPX has it: no receiver speed, no accuracy.
    ({List<TrackPoint> points, int stopFrom, int stopTo}) run(int seed) {
      final k = TrackSketch(seed: seed, bare: true)..stand(60);
      k.ski(dropM: 150, speed: 12, bearing: 40);
      k.straight(alongM: 80, gainM: -24, speed: 18, bearing: 40);
      k.straight(alongM: 290, gainM: -90, speed: 24, bearing: 40);
      k.ski(dropM: 60, speed: 10, bearing: 40);
      final from = k.points.length;
      k.stand(300, every: 8);
      final to = k.points.length;
      k.ski(dropM: 200, speed: 12, bearing: 40);
      k.stand(60);
      return (points: k.points, stopFrom: from, stopTo: to);
    }

    // A watch without sky (in a pocket, indoors) that flips between where
    // it is and a guess half a kilometre away, a few fixes at a time. With
    // no accuracy to reject them by, the positions alone say 220 km/h. The
    // bound looks back a minute: a burst within that is held, a longer
    // one only at its start.
    test('positions that flip-flop while standing still do not set the top speed', () {
      for (final seed in seeds) {
        final r = run(seed);
        final pts = [...r.points];
        for (int i = r.stopFrom + 3; i < r.stopFrom + 6; i += 2) {
          final away = destination(pts[i].lat, pts[i].lon, 120, 500);
          pts[i] = TrackPoint(t: pts[i].t, lat: away.lat, lon: away.lon, alt: pts[i].alt);
        }
        final honest = classifier.analyze(r.points).stats.topSpeed;
        expect(honest, closeTo(schuss, 1.5), reason: 'seed $seed');
        expect(unbounded.analyze(pts).stats.topSpeed, greaterThan(40), reason: 'seed $seed');

        final a = classifier.analyze(pts);
        expect(a.points.length, pts.length, reason: 'none of it is rejected as a teleport');
        expect(a.stats.topSpeed, closeTo(honest, 0.01), reason: 'seed $seed');
        // Standing on level ground, nothing gets past what a free fall
        // through the altitude slack (twice over, at most) would give,
        // however far the positions jump.
        for (int i = r.stopFrom + 2; i < r.stopTo; i++) {
          expect(a.speed[i], lessThan(23), reason: 'seed $seed fix $i');
        }
      }
    });

    test('an honest 86 km/h is left exactly as it was', () {
      for (final seed in seeds) {
        final r = run(seed);
        final a = classifier.analyze(r.points), b = unbounded.analyze(r.points);
        expect(a.stats.topSpeed, closeTo(schuss, 1.5), reason: 'seed $seed');
        expect(a.stats.topSpeed, b.stats.topSpeed, reason: 'seed $seed');
        for (final s in a.runs) {
          expect(s.maxSpeed, b.segments[a.segments.indexOf(s)].maxSpeed);
        }
        // So is a day recorded by the app, receiver speed and all.
        final day = SyntheticDayGenerator.fullDay(seed: seed).points;
        expect(classifier.analyze(day).stats.topSpeed, unbounded.analyze(day).stats.topSpeed, reason: 'seed $seed');
      }
    });

    // Ski Tracks exports repeat one altitude for 16 to 24 s at a time. Read
    // literally, a skier who speeds up within such a stretch lost no height
    // to do it with.
    test('a logger that repeats its altitude for 20 s does not lower an honest reading', () {
      for (final seed in seeds) {
        final r = run(seed);
        double held = 0;
        final pts = [
          for (int i = 0; i < r.points.length; i++)
            TrackPoint(
              t: r.points[i].t,
              lat: r.points[i].lat,
              lon: r.points[i].lon,
              alt: held = (r.points[i].t ~/ 1000) % 20 == 0 || i == 0 ? r.points[i].alt : held,
            ),
        ];
        final a = classifier.analyze(pts);
        // Nor can the slope be read from such altitudes: the speed is the
        // one over the map.
        expect(a.stats.topSpeed, closeTo(24, 1.5), reason: 'seed $seed');
        expect(a.stats.topSpeed, unbounded.analyze(pts).stats.topSpeed, reason: 'seed $seed');
      }
    });
  });
}

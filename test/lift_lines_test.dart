// Lift detection with the mapped lift lines of the area. The lifts and the
// descents are redrawn from real recordings (test/support/real_lifts.dart);
// test/corpus/README.md says how the real days themselves are checked.
import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/lift_lines.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';

import 'support/real_lifts.dart';
import 'support/synthetic_day.dart';
import 'support/track_sketch.dart';

const _classifier = MotionClassifier();
const _seeds = [1, 2, 3, 7, 42];

String _clock(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String().substring(11, 19);

String _describe(TrackAnalysis a) => a.segments
    .where((s) => s.type != SegmentType.idle)
    .map((s) => '${s.type.name} ${_clock(s.startTime)}-${_clock(s.endTime)} '
        '+${s.verticalGainM.round()} -${s.verticalDropM.round()} ${s.name ?? ''}')
    .join(' | ');

TrackAnalysis _withLines(TrackSketch k, List<MapWay> ways) => _classifier.analyze(k.points, lines: LiftLines(ways));

/// A sketch that has walked to a lift and queued for it.
TrackSketch _arrive(int seed) => TrackSketch(seed: seed)
  ..stand(60)
  ..walk(40)
  ..stand(60);

/// Off the lift, a breather, and a run away from it.
void _leave(TrackSketch k, {double bearing = 30}) {
  k.walk(20, speed: 1.5);
  k.stand(40);
  k.ski(dropM: 200, speed: 13, bearing: bearing);
  k.stand(90);
}

/// The lift that covers a real ride from start to end, give or take [slackS].
void _expectRide(TrackAnalysis a, Ridden r, {int slackS = 30, String? reason}) {
  final why = '${reason ?? ''} ${r.name} ${_clock(r.startMs)}-${_clock(r.endMs)}: ${_describe(a)}';
  final lifts = a.lifts.where((l) => l.startTime < r.endMs && l.endTime > r.startMs).toList();
  expect(lifts, hasLength(1), reason: why);
  expect(lifts.single.name, r.name, reason: why);
  expect((lifts.single.startTime - r.startMs).abs(), lessThanOrEqualTo(slackS * 1000), reason: why);
  expect((lifts.single.endTime - r.endMs).abs(), lessThanOrEqualTo(slackS * 1000), reason: why);
}

/// No lift at any time between [fromMs] and [toMs].
void _expectNoLift(TrackAnalysis a, int fromMs, int toMs, {String? reason}) {
  expect(a.lifts.where((l) => l.startTime < toMs && l.endTime > fromMs), isEmpty,
      reason: '${reason ?? ''} ${_clock(fromMs)}-${_clock(toMs)}: ${_describe(a)}');
}

void main() {
  group('a ride on a mapped lift is a lift from station to station', () {
    test('a gentle valley gondola ridden down in three sections is one lift, not a run', () {
      for (final seed in _seeds) {
        final ways = <MapWay>[];
        final k = _arrive(seed);
        final up = valleyGondolaUp(k, ways);
        k.stand(60);
        k.ski(dropM: 300, speed: 13, bearing: 240);
        k.stand(60);
        k.skiTo(up.top, dropM: 150, speed: 11);
        k.stand(60);
        final down = valleyGondolaDown(k);
        k.walk(60, bearing: 60);
        k.stand(120);

        final a = _withLines(k, ways);
        final reason = 'seed $seed';
        expect(a.stats.liftCount, 2, reason: '$reason: ${_describe(a)}');
        _expectRide(a, up, reason: reason);
        _expectRide(a, down, reason: reason);
        expect(a.stats.runCount, 1, reason: reason);
        expect(a.stats.verticalDescentM, closeTo(450, 45), reason: reason);
        expect(a.stats.liftVerticalM, closeTo(825, 25), reason: reason);

        // Without the map only the steep bottom section is seen as a lift
        // ridden down; the two gentle ones (9 %) count as 340 m of skiing.
        final blind = _classifier.analyze(k.points);
        expect(blind.stats.verticalDescentM, greaterThan(700), reason: reason);
        expect(blind.lifts.every((l) => l.name == null), isTrue);
      }
    });

    test('the flat first third of a slow chair is part of the ride', () {
      for (final seed in _seeds) {
        final ways = <MapWay>[];
        final k = _arrive(seed);
        final r = slowChairWithFlatStart(k, ways);
        _leave(k);
        final a = _withLines(k, ways);
        expect(a.stats.liftCount, 1, reason: 'seed $seed: ${_describe(a)}');
        _expectRide(a, r, reason: 'seed $seed');
        expect(a.lifts.single.verticalGainM, closeTo(302, 15));
        expect(a.stats.runCount, 1);
        // By its climb alone the lift is only found six minutes up the line.
        final blind = _classifier.analyze(k.points).lifts.first;
        expect(blind.startTime - r.startMs, greaterThan(5 * 60000), reason: 'seed $seed');
      }
    });

    test('a T-bar that starts and ends on level ground is a lift over its whole length', () {
      for (final seed in _seeds) {
        final ways = <MapWay>[];
        final k = _arrive(seed);
        final r = tBarWithFlatEnds(k, ways);
        _leave(k);
        final a = _withLines(k, ways);
        expect(a.stats.liftCount, 1, reason: 'seed $seed: ${_describe(a)}');
        _expectRide(a, r, reason: 'seed $seed');
        // By its climb alone it starts where the slope does.
        final blind = _classifier.analyze(k.points).lifts.single;
        expect(blind.startTime - r.startMs, greaterThan(2 * 60000), reason: 'seed $seed');
      }
    });

    test('a bend and a slow minute at an angle station do not make two lifts', () {
      for (final seed in _seeds) {
        final ways = <MapWay>[];
        final k = _arrive(seed);
        final r = angleStationGondola(k, ways);
        _leave(k);
        final a = _withLines(k, ways);
        expect(a.stats.liftCount, 1, reason: 'seed $seed: ${_describe(a)}');
        _expectRide(a, r, reason: 'seed $seed');
        expect(a.lifts.single.verticalGainM, closeTo(174, 15));
        expect(a.stats.runCount, 1);
      }
      // By the climb alone it comes apart at the station, as it did for real.
      final ways = <MapWay>[];
      final k = _arrive(1);
      angleStationGondola(k, ways);
      _leave(k);
      expect(_classifier.analyze(k.points).stats.liftCount, 2);
    });

    test('a three-minute stoppage just below the top does not cost the rest of the ride', () {
      for (final seed in _seeds) {
        final ways = <MapWay>[];
        final k = _arrive(seed);
        final r = stoppedChair(k, ways);
        _leave(k);
        final a = _withLines(k, ways);
        expect(a.stats.liftCount, 1, reason: 'seed $seed: ${_describe(a)}');
        _expectRide(a, r, reason: 'seed $seed');
        expect(a.stats.runCount, 1);
        expect(a.stats.verticalDescentM, closeTo(200, 25));
        // By the climb alone the lift ends where the chair stopped.
        final blind = _classifier.analyze(k.points).lifts.single;
        expect(r.endMs - blind.endTime, greaterThan(4 * 60000), reason: 'seed $seed');
      }
    });

    test('short lifts that gain less than a lift is known by', () {
      for (final seed in _seeds) {
        for (final draw in [ropeTow, shortPlatter]) {
          final ways = <MapWay>[];
          final k = _arrive(seed);
          final r = draw(k, ways);
          _leave(k);
          final a = _withLines(k, ways);
          expect(a.stats.liftCount, 1, reason: 'seed $seed ${r.name}: ${_describe(a)}');
          _expectRide(a, r, reason: 'seed $seed');
          expect(a.stats.runCount, 1);
          expect(_classifier.analyze(k.points).stats.liftCount, 0);
        }
      }
    });

    test('three chairs taken one straight after the other are three lifts', () {
      for (final seed in _seeds) {
        final ways = <MapWay>[];
        final k = _arrive(seed);
        final rides = [slowChairWithFlatStart(k, ways), secondChair(k, ways), thirdChair(k, ways)];
        _leave(k);
        final a = _withLines(k, ways);
        final reason = 'seed $seed: ${_describe(a)}';
        expect(a.lifts.map((l) => l.name), ['Lärchenhanglift I', 'Lärchenhanglift II', 'Zirmbahn'], reason: reason);
        for (final r in rides) {
          _expectRide(a, r, reason: 'seed $seed');
        }
        // Nothing but the 25 and 48 s from one to the next lies between them.
        expect(a.stats.runCount, 1, reason: reason);
        // By the climb alone the stations 68 and 88 m apart go unnoticed.
        expect(_classifier.analyze(k.points).stats.liftCount, lessThan(3), reason: 'seed $seed');
      }
    });

    test('the sections of one gondola, sharing their mid-stations, are one lift', () {
      for (final seed in _seeds) {
        final ways = <MapWay>[];
        final k = _arrive(seed);
        final r = valleyGondolaUp(k, ways);
        _leave(k);
        final a = _withLines(k, ways);
        expect(a.stats.liftCount, 1, reason: 'seed $seed: ${_describe(a)}');
        _expectRide(a, r, reason: 'seed $seed');
        expect(a.lifts.single.verticalGainM, closeTo(825, 20));
      }
    });

    test('getting off at a mid-station for a coffee makes two lifts of the sections', () {
      final ways = <MapWay>[];
      final k = _arrive(4);
      final bottom = k.here;
      final start = k.timeMs;
      k.straight(alongM: 1500, gainM: 300, speed: 5, bearing: 150);
      final mid = k.here;
      final pause = k.timeMs;
      k.walk(40, bearing: 60);
      k.stand(8 * 60, every: 15);
      k.walk(40, bearing: 240);
      k.skiTo(mid, dropM: 0, speed: 1, turnDeg: 0);
      k.stand(30);
      final again = k.timeMs;
      k.straight(alongM: 1400, gainM: 280, speed: 5, bearing: 165);
      final end = k.timeMs;
      ways.add(liftLine('Lower', LiftType.gondola, [bottom, mid]));
      ways.add(liftLine('Upper', LiftType.gondola, [mid, k.here]));
      _leave(k);
      final a = _withLines(k, ways);
      expect(a.lifts.map((l) => l.name), ['Lower', 'Upper'], reason: _describe(a));
      _expectRide(a, Ridden('Lower', start, pause, mid, mid));
      _expectRide(a, Ridden('Upper', again, end, mid, mid));
    });

    test('level connecting lifts are lifts, with a run either side', () {
      for (final seed in _seeds) {
        for (final draw in [flatPlatter, flatRopeTow]) {
          final ways = <MapWay>[];
          final k = TrackSketch(seed: seed)..stand(30);
          k.ski(dropM: 200, speed: 13, bearing: 60);
          // Run out onto the flat, as on the real approach.
          k.straight(alongM: 60, gainM: -7, speed: 6, bearing: 75);
          final r = draw(k, ways);
          k.straight(alongM: 90, gainM: -2, speed: 5, bearing: 100);
          k.ski(dropM: 150, speed: 12, bearing: 100);
          k.stand(90);
          final a = _withLines(k, ways);
          final reason = 'seed $seed ${r.name}: ${_describe(a)}';
          expect(a.stats.liftCount, 1, reason: reason);
          _expectRide(a, r, reason: 'seed $seed');
          expect(a.stats.runCount, 2, reason: reason);
          expect(a.stats.verticalDescentM, closeTo(359, 40), reason: reason);
          // Without the map: one long run, tow included.
          final blind = _classifier.analyze(k.points);
          expect(blind.stats.liftCount, 0);
          expect(blind.stats.runCount, 1);
        }
      }
    });

    test('a cabin without sky: a ride with a ten-minute hole in it is still one lift on its line', () {
      final ways = <MapWay>[];
      final k = _arrive(6);
      final bottom = k.here;
      final start = k.timeMs;
      k.straight(alongM: 400, gainM: 60, speed: 5, bearing: 150);
      k.straight(alongM: 3000, gainM: 420, speed: 5, bearing: 150, recorded: false);
      k.straight(alongM: 300, gainM: 50, speed: 5, bearing: 150);
      ways.add(liftLine('Höllkar', LiftType.gondola, [bottom, k.here]));
      final r = Ridden('Höllkar', start, k.timeMs, bottom, k.here);
      _leave(k);
      final a = _withLines(k, ways);
      expect(a.stats.liftCount, 1, reason: _describe(a));
      _expectRide(a, r);
      expect(a.lifts.single.verticalGainM, closeTo(530, 20));
    });
  });

  group('skiing near a lift line is never a ride', () {
    // Ride a chair, come back down right under it, ride it again.
    // Measured under real chairs: 1137 m in 84 s (Zirmbahn), 1548 m in four
    // minutes (Lärchenhanglift I), 734 m in 213 s, the chair's own speed
    // (Plan des Mains).
    test('down the piste under the chair just ridden, fast, slowly, or at the chair\'s own speed', () {
      for (final seed in _seeds) {
        for (final (speed, turnDeg) in [(15.0, 35.0), (6.5, 30.0), (3.6, 20.0), (3.6, 8.0)]) {
          final ways = <MapWay>[];
          final k = _arrive(seed);
          final first = thirdChair(k, ways);
          k.walk(15, speed: 1.5, bearing: 240);
          k.stand(40);
          final from = k.timeMs;
          k.skiTo(first.bottom, dropM: 311, speed: speed, turnDeg: turnDeg);
          final to = k.timeMs;
          k.stand(60);
          final again = k.timeMs;
          k.straight(alongM: 1137, gainM: 311, speed: 3.6, bearing: 240);
          final second = Ridden('Zirmbahn', again, k.timeMs, first.bottom, k.here);
          _leave(k);

          final a = _withLines(k, ways);
          final reason = 'seed $seed, $speed m/s: ${_describe(a)}';
          expect(a.stats.liftCount, 2, reason: reason);
          _expectRide(a, first, reason: reason);
          _expectRide(a, second, reason: reason);
          _expectNoLift(a, from, to, reason: reason);
          expect(a.stats.runCount, 2, reason: reason);
          expect(a.stats.verticalDescentM, closeTo(511, 60), reason: reason);
          // The rule itself, not only its outcome: nothing along the line
          // on the way down passes for a ride.
          final down = LiftLines(ways).project(a.points).passes(a.altitude).where((p) => p.gainM < 0).toList();
          expect(down, isNotEmpty, reason: reason);
          expect(down.where(TrackOnLines.isRide), isEmpty, reason: reason);
        }
      }
    });

    // Acherfeldlift, Alpbachtal: 171 m and 41 m of drop straight down the tow
    // track in 40 s. Tallift, Nauders: 378 m at 13.5 m/s along a platter on
    // a 9 % slope.
    test('straight down the track of a drag lift', () {
      for (final seed in _seeds) {
        for (final (alongM, gainM, speed) in [(171.0, 41.0, 4.3), (378.0, 34.0, 13.5)]) {
          final ways = <MapWay>[];
          final k = _arrive(seed);
          final bottom = k.here;
          k.straight(alongM: alongM, gainM: gainM, speed: 2.2, bearing: 300);
          ways.add(liftLine('Platter', LiftType.platter, [bottom, k.here]));
          k.stand(30);
          final from = k.timeMs;
          k.straight(alongM: alongM, gainM: -gainM, speed: speed, bearing: 120);
          final to = k.timeMs;
          k.ski(dropM: 120, speed: 11, bearing: 100);
          k.stand(90);
          final a = _withLines(k, ways);
          final reason = 'seed $seed, $alongM m: ${_describe(a)}';
          expect(a.stats.liftCount, 1, reason: reason);
          expect(a.lifts.single.name, 'Platter', reason: reason);
          _expectNoLift(a, from, to, reason: reason);
          expect(a.stats.runCount, 1, reason: reason);
        }
      }
    });

    // Laax - Larnags: a piste that follows a 628 m gondola line from top
    // station to bottom station, wandering 30 m either side of it.
    test('a piste that follows a gondola line from station to station', () {
      for (final seed in _seeds) {
        for (final narrow in [false, true]) {
          final ways = <MapWay>[];
          final k = _arrive(seed);
          final bottom = k.here;
          final start = k.timeMs;
          k.straight(alongM: 628, gainM: 78, speed: 4, bearing: 20);
          final up = Ridden('Larnags', start, k.timeMs, bottom, k.here);
          ways.add(liftLine('Larnags', LiftType.gondola, [bottom, k.here]));
          k.stand(60);
          final from = k.timeMs;
          if (narrow) {
            // Linked turns right under the cable all the way.
            k.skiTo(bottom, dropM: 78, speed: 6.5, turnDeg: 35);
          } else {
            k.skiTo(towards(towards(bottom, 20, 420), 110, 30), dropM: 26, speed: 6.5, turnDeg: 20);
            k.skiTo(towards(towards(bottom, 20, 210), 290, 30), dropM: 26, speed: 6.5, turnDeg: 20);
            k.skiTo(bottom, dropM: 26, speed: 6.5, turnDeg: 20);
          }
          final to = k.timeMs;
          k.stand(90);
          final a = _withLines(k, ways);
          final reason = 'seed $seed${narrow ? ' narrow' : ''}: ${_describe(a)}';
          expect(a.stats.liftCount, 1, reason: reason);
          _expectRide(a, up, reason: reason);
          _expectNoLift(a, from, to, reason: reason);
          expect(a.stats.runCount, 1, reason: reason);
        }
      }
    });

    test('a piste beside the line, and crossing under it', () {
      for (final seed in _seeds) {
        final ways = <MapWay>[];
        final k = _arrive(seed);
        final up = thirdChair(k, ways);
        k.stand(30);
        // Over to a piste 25 m to the side, down it, and across under the
        // chair to the station at the bottom.
        final from = k.timeMs;
        k.skiTo(towards(towards(up.bottom, 240, 1050), 150, 25), dropM: 20, speed: 8);
        k.skiTo(towards(towards(up.bottom, 240, 500), 150, 25), dropM: 150, speed: 9, turnDeg: 30);
        k.skiTo(towards(towards(up.bottom, 240, 250), 330, 30), dropM: 70, speed: 9, turnDeg: 30);
        k.skiTo(up.bottom, dropM: 71, speed: 9, turnDeg: 30);
        final to = k.timeMs;
        k.stand(90);
        final a = _withLines(k, ways);
        final reason = 'seed $seed: ${_describe(a)}';
        expect(a.stats.liftCount, 1, reason: reason);
        _expectNoLift(a, from, to, reason: reason);
        expect(a.stats.runCount, 1, reason: reason);
        expect(a.stats.verticalDescentM, closeTo(311, 35), reason: reason);
      }
    });

    test('hanging about a station, queueing along the line and skiing off across it', () {
      for (final seed in _seeds) {
        final k = TrackSketch(seed: seed)..stand(60);
        final station = k.here;
        final ways = [
          liftLine('Chair', LiftType.chairLift, [station, towards(station, 240, 1100)]),
          liftLine('Tow', LiftType.platter, [towards(station, 150, 20), towards(towards(station, 150, 20), 240, 300)]),
        ];
        k.walk(70, bearing: 240);
        k.stand(120);
        k.walk(70, bearing: 60);
        k.stand(8 * 60, every: 10);
        k.walk(40, bearing: 240);
        k.ski(dropM: 180, speed: 12, bearing: 150);
        k.stand(60);
        final a = _withLines(k, ways);
        expect(a.stats.liftCount, 0, reason: 'seed $seed: ${_describe(a)}');
        expect(a.stats.runCount, 1);
      }
    });
  });

  group('names', () {
    test('a lift is named after the line it was found on; the map index names the rest', () {
      final onLines = <MapWay>[];
      final others = <MapWay>[];
      final k = _arrive(5);
      final first = thirdChair(k, onLines);
      k.stand(40);
      final top = k.here;
      k.skiTo(towards(top, 100, 900), dropM: 220, speed: 12, turnDeg: 20);
      others.add(Piste(id: 900, name: 'Blue 5', difficulty: Difficulty.easy, coords: [
        top.lat, top.lon, k.here.lat, k.here.lon, //
      ]));
      k.stand(90);
      final second = stoppedChair(k, others);
      _leave(k, bearing: 0);

      // The classifier knows only the first chair's line.
      final a = _withLines(k, onLines);
      expect(a.lifts.map((l) => l.name), ['Zirmbahn', null], reason: _describe(a));
      expect(a.runs.map((r) => r.name), [null, null]);
      _expectRide(a, first);

      PisteIndex([...onLines, ...others]).label(a);
      expect(a.lifts.map((l) => l.name), ['Zirmbahn', 'Plan des Mains']);
      expect(a.runs.first.name, 'Blue 5');
      expect(a.runs.first.difficulty, Difficulty.easy);
      expect(a.lifts.last.startTime, lessThan(second.startMs + 30000));
    });

    test('a ride through several sections carries their names in the order ridden', () {
      final ways = <MapWay>[];
      final k = _arrive(8);
      valleyGondolaUp(k, ways);
      _leave(k);
      final a = _withLines(k, ways);
      expect(a.lifts.single.name, 'Olympe 1 · Olympe 2 · Olympe 3');
      // Labelling afterwards leaves it alone.
      PisteIndex(ways).label(a);
      expect(a.lifts.single.name, 'Olympe 1 · Olympe 2 · Olympe 3');
    });

    test('a line the map has no name for gives a lift without one', () {
      final ways = <MapWay>[];
      final k = _arrive(9);
      final bottom = k.here;
      k.straight(alongM: 169, gainM: 20, speed: 1.5, bearing: 20);
      ways.add(liftLine('', LiftType.ropeTow, [bottom, k.here]));
      _leave(k);
      final a = _withLines(k, ways);
      expect(a.stats.liftCount, 1);
      expect(a.lifts.single.name, isNull);
    });
  });

  group('lines that are not ridden change nothing', () {
    List<String> shape(TrackAnalysis a) => [
          for (final s in a.segments) '${s.type.name} ${s.startIndex}-${s.endIndex} ${s.name}',
        ];

    test('no lines, lines elsewhere, lines merely crossed: the same segments and totals', () {
      for (final seed in _seeds) {
        final pts = SyntheticDayGenerator.fullDay(seed: seed).points;
        final plain = _classifier.analyze(pts);
        const base = (lat: 45.3250, lon: 6.5400);
        final elsewhere = liftLine('Elsewhere', LiftType.gondola, [towards(base, 0, 30000), towards(base, 10, 32000)]);
        // Square across the lifts and runs of the day, 600 m up the hill.
        final across = liftLine('Across', LiftType.chairLift, [
          towards(towards(base, 200, 600), 290, 900),
          towards(towards(base, 200, 600), 110, 900),
        ]);
        for (final ways in [
          <MapWay>[],
          [elsewhere],
          [across],
          [elsewhere, across],
        ]) {
          final a = _classifier.analyze(pts, lines: LiftLines(ways));
          expect(shape(a), shape(plain), reason: 'seed $seed, ${ways.map((w) => w.name)}');
          expect(a.stats.verticalDescentM, plain.stats.verticalDescentM);
          expect(a.stats.topSpeed, plain.stats.topSpeed);
          expect(a.stats.liftMs, plain.stats.liftMs);
          expect(a.stats.skiMs, plain.stats.skiMs);
        }
      }
    });

    test('pistes and broken ways in the map are not lift lines', () {
      const piste = Piste(id: 1, name: 'P', difficulty: Difficulty.easy, coords: [45.3, 6.5, 45.4, 6.6]);
      const stub = Lift(id: 2, name: 'Stub', type: LiftType.gondola, coords: [45.3, 6.5]);
      expect(LiftLines(const [piste, stub]).isEmpty, isTrue);
      expect(LiftLines(const []).isEmpty, isTrue);
    });
  });

  group('a whole day on mapped lifts', () {
    test('every ride is one lift with its name, every descent a run', () {
      for (final seed in [1, 2, 3]) {
        final day = ResortDay(seed: seed);
        final a = _classifier.analyze(day.points, lines: LiftLines(day.ways));
        final reason = 'seed $seed: ${_describe(a)}';
        expect(a.stats.liftCount, day.ridden.length, reason: reason);
        for (final r in day.ridden) {
          _expectRide(a, r, reason: 'seed $seed');
        }
        expect(a.stats.runCount, 9, reason: reason);
        expect(a.stats.verticalDescentM, closeTo(day.skiedM, day.skiedM * 0.08), reason: reason);
        // The same day without the map: lifts missed, merged and cut short,
        // and the gondola home counted as skiing.
        final blind = _classifier.analyze(day.points);
        expect(blind.stats.liftCount, lessThan(day.ridden.length - 2));
        expect(blind.stats.verticalDescentM, greaterThan(a.stats.verticalDescentM + 250));
      }
    });

    test('a logger that writes a fix every four seconds sees the same day', () {
      final day = ResortDay(seed: 4, everyS: 4);
      final a = _classifier.analyze(day.points, lines: LiftLines(day.ways));
      expect(a.stats.liftCount, day.ridden.length, reason: _describe(a));
      for (final r in day.ridden) {
        _expectRide(a, r);
      }
      expect(a.stats.runCount, 9, reason: _describe(a));
    });
  });
}

// How far up the mapped lift being ridden the rider is, and when they reach
// the top. Rides are drawn with [TrackSketch] over lines placed where the
// sketch went, and cut off at the moment the Track screen would ask.
import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/lift_lines.dart';
import 'package:skitracker/core/lift_progress.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/track_point.dart';

import 'support/real_lifts.dart';
import 'support/track_sketch.dart';

const _seeds = [1, 2, 3, 7, 42];

/// The sketch as recorded up to [tMs].
List<TrackPoint> _upTo(TrackSketch k, int tMs) => [
      for (final p in k.points)
        if (p.t <= tMs) p,
    ];

int _indexAt(List<TrackPoint> pts, int tMs) => pts.indexWhere((p) => p.t >= tMs);

/// Progress at [tMs] on a ride boarded at [boardMs].
LiftProgress? _at(TrackSketch k, List<MapWay> ways, int boardMs, int tMs, {List<RideFixes> earlier = const []}) {
  final pts = _upTo(k, tMs);
  return LiftProgress.of(
    lines: LiftLines(ways),
    pts: pts,
    altitude: [for (final p in pts) p.alt],
    board: _indexAt(pts, boardMs),
    earlier: earlier,
  );
}

/// A sketch that has walked to a lift and queued for it.
TrackSketch _arrive(int seed, {double jitterM = 2.5}) => TrackSketch(seed: seed, jitterM: jitterM)
  ..stand(60)
  ..walk(40)
  ..stand(30);

void main() {
  group('a straight chair', () {
    test('how far up, how fast, when at the top, how much climbed', () {
      for (final seed in _seeds) {
        final k = _arrive(seed);
        final bottom = k.here;
        final board = k.timeMs;
        k.straight(alongM: 1200, gainM: 400, speed: 5, bearing: 200);
        final ways = [liftLine('Plan des Mains', LiftType.chairLift, [bottom, k.here])];
        final reason = 'seed $seed';

        // 96 s in: 480 m of 1200.
        final p = _at(k, ways, board, board + 96000)!;
        expect(p.name, 'Plan des Mains', reason: reason);
        expect(p.lengthM, closeTo(1200, 2), reason: reason);
        expect(p.doneM, closeTo(480, 15), reason: reason);
        expect(p.fractionAt(p.atMs), closeTo(0.4, 0.015), reason: reason);
        expect(p.remainingM, closeTo(720, 15), reason: reason);
        expect(p.speed, closeTo(5, 0.3), reason: reason);
        expect((p.arriveAt! - (board + 240000)).abs(), lessThan(12000), reason: reason);
        expect(p.climbedM, closeTo(160, 8), reason: reason);
        expect(p.descends, isFalse);
        expect(p.paused, isFalse);
        expect(p.verticalToGoM, isNull, reason: 'no earlier ride: not known');
        expect(p.nextMidStationM, isNull);
        expect(p.midStationAt, isNull);
      }
    });

    test('the bar goes on between fixes at the speed so far, for two minutes at most and never past the top', () {
      final k = _arrive(1);
      final bottom = k.here;
      final board = k.timeMs;
      k.straight(alongM: 1200, gainM: 400, speed: 5, bearing: 200);
      final ways = [liftLine('Plan des Mains', LiftType.chairLift, [bottom, k.here])];
      final p = _at(k, ways, board, board + 60000)!;
      expect(p.doneAt(p.atMs - 5000), p.doneM);
      expect(p.doneAt(p.atMs + 10000) - p.doneM, closeTo(10 * p.speed!, 0.01));
      expect(p.doneAt(p.atMs + 10 * 60000), p.doneM + LiftProgress.maxCarryMs / 1000 * p.speed!);
      final late = _at(k, ways, board, board + 220000)!;
      expect(late.doneAt(late.atMs + 100000), late.lengthM);
      expect(late.fractionAt(late.atMs + 100000), 1);
    });

    test('a short way in, before a block of steady travel, the speed is the average so far', () {
      final k = _arrive(2);
      final bottom = k.here;
      final board = k.timeMs;
      k.straight(alongM: 1200, gainM: 400, speed: 5, bearing: 200);
      final ways = [liftLine('Chair', LiftType.chairLift, [bottom, k.here])];
      final p = _at(k, ways, board, board + 9000);
      expect(p, isNull, reason: 'under 50 m along the line: no direction yet');
      final q = _at(k, ways, board, board + 25000)!;
      expect(q.speed, closeTo(5, 0.6));
    });
  });

  test('a bent line: distance is along the line, through the angle station', () {
    for (final seed in _seeds) {
      final k = _arrive(seed);
      final bottom = k.here;
      final board = k.timeMs;
      k.straight(alongM: 600, gainM: 150, speed: 4, bearing: 10);
      final angle = k.here;
      final atAngle = k.timeMs;
      k.straight(alongM: 700, gainM: 200, speed: 4, bearing: 60);
      final top = k.here;
      final ways = [liftLine('Jardin Alpin', LiftType.gondola, [bottom, angle, top])];
      final reason = 'seed $seed';

      final p = _at(k, ways, board, atAngle)!;
      expect(p.lengthM, closeTo(1300, 3), reason: reason);
      expect(p.doneM, closeTo(600, 15), reason: reason);
      final q = _at(k, ways, board, atAngle + 100000)!;
      expect(q.doneM, closeTo(1000, 15), reason: reason);
      expect(q.speed, closeTo(4, 0.3), reason: reason, skip: false);
      expect(q.course.midStationsM, isEmpty, reason: 'one line, however bent');
      expect((q.arriveAt! - (atAngle + 175000)).abs(), lessThan(10000), reason: reason);
    }
  });

  test('a line drawn top to bottom is ridden from its bottom all the same', () {
    final k = _arrive(3);
    final bottom = k.here;
    final board = k.timeMs;
    k.straight(alongM: 900, gainM: 300, speed: 5, bearing: 120);
    final ways = [liftLine('Drawn backwards', LiftType.chairLift, [k.here, bottom])];
    final p = _at(k, ways, board, board + 120000)!;
    expect(p.doneM, closeTo(600, 15));
    expect(p.descends, isFalse);
  });

  test('boarding in the middle of the line: progress counts from the bottom station', () {
    for (final seed in _seeds) {
      final k = _arrive(seed);
      final board = k.timeMs;
      final bottom = towards(k.here, 200 + 180, 600);
      k.straight(alongM: 900, gainM: 300, speed: 5, bearing: 200);
      final ways = [liftLine('Mid boarding', LiftType.chairLift, [bottom, k.here])];
      final p = _at(k, ways, board, board + 60000)!;
      expect(p.lengthM, closeTo(1500, 3));
      expect(p.doneM, closeTo(900, 15), reason: 'seed $seed');
      expect(p.climbedM, closeTo(100, 8), reason: 'climbed since boarding, seed $seed');
      expect((p.arriveAt! - (board + 180000)).abs(), lessThan(10000), reason: 'seed $seed');
    }
  });

  test('riding a gondola down: towards the bottom station, the descent so far', () {
    for (final seed in _seeds) {
      final k = _arrive(seed);
      final top = k.here;
      final board = k.timeMs;
      k.straight(alongM: 2000, gainM: -600, speed: 5, bearing: 30);
      // Mapped as lifts are, from the bottom up.
      final ways = [liftLine('Saulire', LiftType.gondola, [k.here, top])];
      final p = _at(k, ways, board, board + 150000)!;
      expect(p.doneM, closeTo(750, 15), reason: 'seed $seed');
      expect(p.climbedM, closeTo(-225, 10), reason: 'seed $seed');
      expect(p.descends, isTrue);
      expect((p.arriveAt! - (board + 400000)).abs(), lessThan(12000), reason: 'seed $seed');
    }
  });

  group('a lift mapped in sections that share their mid-stations', () {
    test('one course through all of them, the section ridden named, the next station ahead', () {
      for (final seed in _seeds) {
        final ways = <MapWay>[];
        final k = _arrive(seed);
        final r = valleyGondolaUp(k, ways);
        final reason = 'seed $seed';
        // 2536 m up section 1, crawling through the mid-station, then 1000
        // s at 4.9 m/s up section 2.
        final firstMid = r.startMs + (2524 / 4.9 * 1000).round() + 24000;
        final t = firstMid + 24000 + 200000;
        final p = _at(k, ways, r.startMs, t)!;
        expect(p.course.sections.map((w) => w.name), ['Olympe 1', 'Olympe 2', 'Olympe 3'], reason: reason);
        expect(p.lengthM, closeTo(6340, 10), reason: reason);
        expect(p.course.midStationsM, [closeTo(2530, 3), closeTo(4787, 5)], reason: reason);
        expect(p.name, 'Olympe 2', reason: reason);
        expect(p.doneM, closeTo(2530 + 6 + 980, 25), reason: reason);
        expect(p.speed, closeTo(4.9, 0.3), reason: reason);
        expect(p.nextMidStationM, closeTo(4787, 5), reason: reason);
        expect((p.midStationAt! - (t + ((4787 - p.doneM) / 4.9 * 1000).round())).abs(), lessThan(10000), reason: reason);
        expect(p.arriveAt, greaterThan(p.midStationAt!));
        // Up section 3 there is no mid-station left.
        final q = _at(k, ways, r.startMs, r.endMs - 60000)!;
        expect(q.name, 'Olympe 3', reason: reason);
        expect(q.nextMidStationM, isNull, reason: reason);
        expect(q.fractionAt(q.atMs), greaterThan(0.95), reason: reason);
      }
    });

    test('the bar never runs on past a mid-station between fixes', () {
      final ways = <MapWay>[];
      final k = _arrive(1);
      final r = valleyGondolaUp(k, ways);
      final p = _at(k, ways, r.startMs, r.startMs + 480000)!;
      expect(p.doneAt(p.atMs + LiftProgress.maxCarryMs), closeTo(2530, 3));
    });

    test('crawling round a mid-station is a pause: no arrival time until it moves on', () {
      final ways = <MapWay>[];
      final k = _arrive(2);
      final r = valleyGondolaUp(k, ways);
      final crawl = r.startMs + (2524 / 4.9 * 1000).round();
      final p = _at(k, ways, r.startMs, crawl + 45000)!;
      expect(p.paused, isTrue);
      expect(p.arriveAt, isNull);
      expect(p.doneAt(p.atMs + 60000), p.doneM);
      final q = _at(k, ways, r.startMs, crawl + 48000 + 60000)!;
      expect(q.paused, isFalse);
      expect(q.arriveAt, isNotNull);
    });

    test('boarding at the mid-station: the ride is from there to the top', () {
      final ways = <MapWay>[];
      final k = _arrive(4);
      final bottom = k.here;
      k.straight(alongM: 1500, gainM: 300, speed: 5, bearing: 150);
      final mid = k.here;
      k.walk(40, bearing: 60);
      k.stand(8 * 60, every: 15);
      k.walk(40, bearing: 240);
      k.skiTo(mid, dropM: 0, speed: 1, turnDeg: 0);
      k.stand(30);
      final again = k.timeMs;
      k.straight(alongM: 1500, gainM: 300, speed: 5, bearing: 165);
      ways.add(liftLine('Tougnète 1', LiftType.gondola, [bottom, mid]));
      ways.add(liftLine('Tougnète 2', LiftType.gondola, [mid, k.here]));
      final p = _at(k, ways, again, again + 60000)!;
      expect(p.name, 'Tougnète 2');
      // 300 m up the 1500 m left to ride, not 1800 of the whole lift's 3000.
      expect(p.course.sections.map((w) => w.name), ['Tougnète 2']);
      expect(p.lengthM, closeTo(1500, 5));
      expect(p.course.midStationsM, isEmpty);
      expect(p.doneM, closeTo(300, 20));
      expect(p.fractionAt(p.atMs), closeTo(0.2, 0.02));
      expect((p.arriveAt! - (again + 300000)).abs(), lessThan(12000));
    });

    test('two lifts of their own names that merely share a station are two courses', () {
      final ways = <MapWay>[];
      final k = _arrive(5);
      final bottom = k.here;
      final board = k.timeMs;
      k.straight(alongM: 1500, gainM: 300, speed: 5, bearing: 150);
      final mid = k.here;
      k.straight(alongM: 1400, gainM: 280, speed: 5, bearing: 165);
      ways.add(liftLine('Lower', LiftType.gondola, [bottom, mid]));
      ways.add(liftLine('Upper', LiftType.gondola, [mid, k.here]));
      final p = _at(k, ways, board, board + 120000)!;
      expect(p.course.sections.map((w) => w.name), ['Lower']);
      expect(p.lengthM, closeTo(1500, 3));
    });

    test('sections of one name but another kind of lift, or turning back, are not chained', () {
      final a = (lat: 45.3, lon: 6.5);
      final b = towards(a, 0, 1000);
      final up = liftLine('Roc 1', LiftType.chairLift, [a, b]);
      final drag = liftLine('Roc 2', LiftType.dragLift, [b, towards(b, 0, 500)]);
      final back = liftLine('Roc 3', LiftType.chairLift, [b, towards(b, 170, 500)]);
      expect(LiftCourse.build(up, 1, [up, drag, back]).sections, [up]);
      final on = liftLine('Roc 2', LiftType.chairLift, [b, towards(b, 20, 500)]);
      expect(LiftCourse.build(up, 1, [up, on, back]).sections, [up, on]);
      // Two ways on from the station: no telling which one is taken.
      final fork = liftLine('Roc 4', LiftType.chairLift, [b, towards(b, 340, 500)]);
      expect(LiftCourse.build(up, 1, [up, on, fork]).sections, [up]);
      // Ridden down, the course runs the other way.
      final down = LiftCourse.build(on, -1, [up, on]);
      expect(down.sections, [on, up]);
      expect(down.midStationsM.single, closeTo(500, 1));
    });
  });

  group('GPS jitter', () {
    test('a wandering receiver and a wild fix barely move the bar, and the speed holds', () {
      for (final seed in _seeds) {
        final k = _arrive(seed, jitterM: 8);
        final bottom = k.here;
        final board = k.timeMs;
        k.straight(alongM: 1500, gainM: 450, speed: 5, bearing: 250);
        final ways = [liftLine('Chair', LiftType.chairLift, [bottom, k.here])];
        double prev = 0;
        for (int s = 60; s <= 280; s += 20) {
          final t = board + s * 1000;
          final p = _at(k, ways, board, t)!;
          expect(p.doneM, closeTo(5.0 * s, 25), reason: 'seed $seed at $s s');
          expect(p.doneM, greaterThan(prev - 10), reason: 'seed $seed at $s s');
          expect(p.speed, closeTo(5, 0.5), reason: 'seed $seed at $s s');
          prev = p.doneM;
        }
        // The newest fix jumps 35 m sideways and 60 m ahead.
        final pts = _upTo(k, board + 150000);
        final last = pts.removeLast();
        final jump = towards(towards((lat: last.lat, lon: last.lon), 250, 60), 340, 35);
        pts.add(TrackPoint(t: last.t, lat: jump.lat, lon: jump.lon, alt: last.alt));
        final p = LiftProgress.of(
            lines: LiftLines(ways), pts: pts, altitude: [for (final q in pts) q.alt], board: _indexAt(pts, board))!;
        expect(p.doneM, closeTo(750, 25), reason: 'seed $seed');
      }
    });
  });

  test('a lift stopped part way: paused, no arrival time, the bar stays put', () {
    final k = _arrive(6);
    final bottom = k.here;
    final board = k.timeMs;
    k.straight(alongM: 500, gainM: 150, speed: 5, bearing: 200);
    final stop = k.timeMs;
    k.stand(120);
    k.straight(alongM: 500, gainM: 150, speed: 5, bearing: 200);
    final ways = [liftLine('Chair', LiftType.chairLift, [bottom, k.here])];
    final p = _at(k, ways, board, stop + 60000)!;
    expect(p.paused, isTrue);
    expect(p.arriveAt, isNull);
    expect(p.doneM, closeTo(500, 15));
    expect(p.doneAt(p.atMs + 30000), p.doneM);
    final q = _at(k, ways, board, stop + 120000 + 40000)!;
    expect(q.paused, isFalse);
    expect(q.speed, closeTo(5, 0.5));
  });

  group('the height still to climb', () {
    test('read off an earlier ride of the same lift today', () {
      for (final seed in _seeds) {
        final k = _arrive(seed);
        final bottom = k.here;
        final first = k.timeMs;
        // Steep at first, gentle at the top: not a straight share of the total.
        k.straight(alongM: 600, gainM: 300, speed: 5, bearing: 200);
        k.straight(alongM: 600, gainM: 60, speed: 5, bearing: 200);
        final top = k.here;
        final firstEnd = k.timeMs;
        k.stand(30);
        k.skiTo(bottom, dropM: 360, speed: 10);
        k.stand(40);
        final board = k.timeMs;
        k.straight(alongM: 600, gainM: 300, speed: 5, bearing: 200);
        k.straight(alongM: 600, gainM: 60, speed: 5, bearing: 200);
        final ways = [liftLine('Chair', LiftType.chairLift, [bottom, top])];
        final pts = _upTo(k, board + 60000);
        final alt = [for (final p in pts) p.alt];
        final ride = (points: pts, altitude: alt, start: _indexAt(pts, first), end: _indexAt(pts, firstEnd) - 1);
        final p = _at(k, ways, board, board + 60000, earlier: [ride])!;
        // 300 m along: 150 m up, 210 m to go.
        expect(p.climbedM, closeTo(150, 8), reason: 'seed $seed');
        expect(p.verticalToGoM, closeTo(210, 10), reason: 'seed $seed');
      }
    });

    test('not from another lift, nor from a ride that got off below here or went the other way', () {
      final k = _arrive(1);
      final bottom = k.here;
      final first = k.timeMs;
      k.straight(alongM: 1200, gainM: 360, speed: 5, bearing: 200);
      final top = k.here;
      final firstEnd = k.timeMs;
      k.stand(30);
      k.skiTo(bottom, dropM: 360, speed: 10);
      final board = k.timeMs;
      k.straight(alongM: 1200, gainM: 360, speed: 5, bearing: 200);
      final ways = [liftLine('Chair', LiftType.chairLift, [bottom, top])];
      final pts = _upTo(k, board + 120000);
      final alt = [for (final p in pts) p.alt];
      final i0 = _indexAt(pts, first), i1 = _indexAt(pts, firstEnd) - 1;
      // Elsewhere entirely: the ski down.
      final elsewhere = (points: pts, altitude: alt, start: i1 + 40, end: _indexAt(pts, board) - 1);
      expect(_at(k, ways, board, board + 120000, earlier: [elsewhere])!.verticalToGoM, isNull);
      // Only the first half of the earlier ride.
      final half = (points: pts, altitude: alt, start: i0, end: (i0 + i1) ~/ 2);
      expect(_at(k, ways, board, board + 120000, earlier: [half])!.verticalToGoM, isNull);
      // The same ride the other way.
      final reversed = [...pts.sublist(i0, i1 + 1).reversed];
      final down = (points: reversed, altitude: [for (final p in reversed) p.alt], start: 0, end: reversed.length - 1);
      expect(_at(k, ways, board, board + 120000, earlier: [down])!.verticalToGoM, isNull);
    });
  });

  test('of two lines side by side, the one ridden', () {
    final k = _arrive(3);
    final bottom = k.here;
    final board = k.timeMs;
    k.straight(alongM: 1000, gainM: 300, speed: 5, bearing: 90);
    final ridden = liftLine('Ridden', LiftType.chairLift, [bottom, k.here]);
    final beside = liftLine('Beside', LiftType.chairLift, [towards(bottom, 0, 30), towards(k.here, 0, 30)]);
    final p = _at(k, [beside, ridden], board, board + 120000)!;
    expect(p.name, 'Ridden');
  });

  test('an unnamed line still gives progress, without a name', () {
    final k = _arrive(3);
    final bottom = k.here;
    final board = k.timeMs;
    k.straight(alongM: 1000, gainM: 300, speed: 5, bearing: 90);
    final p = _at(k, [liftLine('', LiftType.chairLift, [bottom, k.here])], board, board + 120000)!;
    expect(p.name, isNull);
    expect(p.doneM, closeTo(600, 15));
  });

  group('no match: nothing to show', () {
    late TrackSketch k;
    late Place bottom;
    late int board;
    setUp(() {
      k = _arrive(1);
      bottom = k.here;
      board = k.timeMs;
      k.straight(alongM: 1000, gainM: 300, speed: 5, bearing: 90);
    });

    test('no lines at all, or none here', () {
      expect(_at(k, [], board, board + 120000), isNull);
      final far = towards(bottom, 0, 5000);
      expect(_at(k, [liftLine('Far', LiftType.chairLift, [far, towards(far, 90, 1000)])], board, board + 120000), isNull);
    });

    test('an unmapped lift running 100 m from a mapped one', () {
      final off = liftLine('Next door', LiftType.chairLift, [towards(bottom, 0, 100), towards(k.here, 0, 100)]);
      expect(_at(k, [off], board, board + 120000), isNull);
    });

    test('a lift that crosses under a mapped line', () {
      final mid = towards(bottom, 90, 500);
      final across = liftLine('Across', LiftType.chairLift, [towards(mid, 0, 600), towards(mid, 180, 600)]);
      expect(_at(k, [across], board, board + 120000), isNull);
    });

    test('a lift only mapped for its first stretch, once past its end', () {
      final short = liftLine('Short', LiftType.chairLift, [bottom, towards(bottom, 90, 300)]);
      expect(_at(k, [short], board, board + 40000), isNotNull);
      expect(_at(k, [short], board, board + 150000), isNull);
    });

    test('too few fixes since boarding, or a boarding fix not in the track', () {
      final ways = [liftLine('Chair', LiftType.chairLift, [bottom, towards(bottom, 90, 1000)])];
      expect(_at(k, ways, board, board + 5000), isNull);
      final pts = _upTo(k, board + 120000);
      expect(LiftProgress.of(lines: LiftLines(ways), pts: pts, altitude: [for (final p in pts) p.alt], board: -1), isNull);
    });
  });
}

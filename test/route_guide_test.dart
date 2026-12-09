import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/route_guide.dart';
import 'package:skitracker/core/ski_route.dart';

import 'support/piste_fixture.dart';

/// A point [east] and [north] metres from 45° N 6° E.
(double, double) at(double east, double north) =>
    (45 + north / 111320, 6 + east / (111320 * math.cos(45 * math.pi / 180)));

List<double> line(List<(double, double)> pts) => [
      for (final (e, n) in pts) ...[at(e, n).$1, at(e, n).$2]
    ];

MapWay piste(int id, String name, List<(double, double)> pts, {Difficulty? difficulty = Difficulty.easy}) =>
    Piste(id: id, name: name, difficulty: difficulty, coords: line(pts));

MapWay lift(int id, String name, List<(double, double)> pts, {LiftType type = LiftType.chairLift}) =>
    Lift(id: id, name: name, type: type, coords: line(pts));

SkiRoute? go(SkiGraph g, (double, double) from, (double, double) to,
    {RouteProfile profile = RouteProfile.fastest, bool onLift = false}) {
  final a = at(from.$1, from.$2), b = at(to.$1, to.$2);
  return g.route(fromLat: a.$1, fromLon: a.$2, toLat: b.$1, toLon: b.$2, profile: profile, onLift: onLift);
}

PlannedRoute plan(SkiGraph g, (double, double) from, (double, double) to,
    {RouteProfile profile = RouteProfile.fastest}) {
  final r = go(g, from, to, profile: profile)!;
  final b = at(to.$1, to.$2);
  return PlannedRoute(r, toLat: b.$1, toLon: b.$2);
}

List<String> named(SkiRoute r) => [
      for (final l in r.legs)
        if (l.kind != LegKind.walk) '${l.kind.name}:${l.name}'
    ];

double metres((double, double) a, double lat, double lon) {
  final dy = (lat - a.$1) * 111320, dx = (lon - a.$2) * 111320 * math.cos(a.$1 * math.pi / 180);
  return math.sqrt(dx * dx + dy * dy);
}

/// A chairlift up the middle; from its top a straight black, a winding red
/// and a long blue all come back down.
final chair = lift(10, 'Middle', [(0, 0), (0, 2000)]);
final black = piste(1, 'Wall', [(-20, 2000), (-20, 1000), (-20, 0)], difficulty: Difficulty.advanced);
final red = piste(2, 'Zigzag', [(20, 2000), (700, 1000), (20, 0)], difficulty: Difficulty.intermediate);
final blue = piste(3, 'Cruise', [(30, 2010), (1400, 1000), (30, 0)]);
final mountain = [chair, black, red, blue];

void main() {
  group('choosing among the ways down', () {
    final g = SkiGraph(mountain);
    const top = (0.0, 2000.0), foot = (0.0, -30.0);

    test('the quickest takes the black; the easiest the long blue', () {
      expect(named(go(g, top, foot)!), ['piste:Wall']);
      expect(named(go(g, top, foot, profile: const RouteProfile(easy: true))!), ['piste:Cruise']);
    });

    test('avoiding blacks leaves the black out, whatever is quickest', () {
      expect(named(go(g, top, foot, profile: const RouteProfile(avoidBlack: true))!), ['piste:Zigzag']);
      expect(named(go(g, top, foot, profile: const RouteProfile(easy: true, avoidBlack: true))!), ['piste:Cruise']);
      // With only the black there is no way at all.
      final only = SkiGraph([chair, black]);
      expect(go(only, top, foot, profile: const RouteProfile(avoidBlack: true)), isNull);
      expect(go(only, top, foot), isNotNull);
    });

    test('the times are real ones, not the weights that chose the way', () {
      final easy = go(g, top, foot, profile: const RouteProfile(easy: true))!;
      final skied = easy.legs.where((l) => l.kind == LegKind.piste).fold(0.0, (t, l) => t + l.seconds);
      final metres = easy.legs.where((l) => l.kind == LegKind.piste).fold(0.0, (m, l) => m + l.lengthM);
      expect(skied, closeTo(metres / pisteSpeed(Difficulty.easy), 1));
      expect(easy.seconds, closeTo(easy.legs.fold(0.0, (t, l) => t + l.seconds), 0.01));
      // The fastest profile is the router as it always was.
      expect(go(g, top, foot, profile: RouteProfile.fastest)!.seconds, go(g, top, foot)!.seconds);
    });

    test('profiles compare by value', () {
      expect(const RouteProfile(easy: true), const RouteProfile(easy: true));
      expect(const RouteProfile(easy: true) == const RouteProfile(avoidBlack: true), isFalse);
      expect(const RouteProfile(easy: true).pisteWeight(Difficulty.intermediate), 2);
      expect(const RouteProfile(avoidBlack: true).pisteWeight(Difficulty.advanced), isNull);
      expect(const RouteProfile(avoidBlack: true).pisteWeight(Difficulty.freeride), isNull);
      expect(RouteProfile.fastest.pisteWeight(Difficulty.expert), 1);
    });
  });

  group('the way drawn', () {
    final g = SkiGraph(mountain);

    test('runs from the start to the place, each leg on from the last', () {
      const from = (150.0, -60.0), to = (-20.0, 1000.0);
      final r = go(g, from, to)!;
      final a = at(from.$1, from.$2), b = at(to.$1, to.$2);
      expect(r.legs.first.path.take(2), [a.$1, a.$2]);
      final last = r.legs.last.path;
      expect(last.skip(last.length - 2), [b.$1, b.$2]);
      for (var i = 1; i < r.legs.length; i++) {
        final p = r.legs[i - 1].path, q = r.legs[i].path;
        expect(metres((p[p.length - 2], p.last), q[0], q[1]), lessThan(0.01), reason: 'leg $i');
      }
      // The walk to the lift is as long as it is.
      expect(r.legs.first.kind, LegKind.walk);
      final w = r.legs.first.path;
      var walked = 0.0;
      for (var i = 2; i + 1 < w.length; i += 2) {
        walked += metres((w[i - 2], w[i - 1]), w[i], w[i + 1]);
      }
      expect(r.legs.first.lengthM, closeTo(walked, 0.5));
      // The lift as the map draws it.
      final up = r.legs.firstWhere((l) => l.kind == LegKind.lift);
      expect(up.path, chair.coords);
    });

    test('a cabin ridden down is drawn top to bottom', () {
      final gondola = lift(20, 'Cabin', [(0, 0), (0, 1000), (0, 2000)], type: LiftType.gondola);
      final r = go(SkiGraph([gondola]), (0, 2000), (0, -20))!;
      final down = r.legs.firstWhere((l) => l.kind == LegKind.liftDown);
      expect(down.path, line([(0, 2000), (0, 1000), (0, 0)]));
    });

    test('riding a lift already: from here to its top, no wait', () {
      final r = go(g, (0, 1000), (-20, 0), onLift: true)!;
      final ride = r.legs.first;
      expect(ride.kind, LegKind.lift);
      final a = at(0, 1000), top = at(0, 2000);
      expect(ride.path.take(2), [a.$1, a.$2]);
      expect(ride.path.skip(ride.path.length - 2), [top.$1, top.$2]);
      expect(ride.lengthM, closeTo(1000, 2));
      final steps = buildSteps(r);
      expect(steps.first.waitS, 0);
      expect(steps.first.seconds, closeTo(1000 / liftSpeed(LiftType.chairLift), 1));
    });
  });

  group('steps', () {
    RouteLeg leg(LegKind kind, MapWay? way, double s, double m) => RouteLeg(kind, way, s, m, path: way?.coords ?? line([(0, 0), (0, m)]));

    test('one piste in several pieces is one step', () {
      final pieces = [
        piste(1, 'Long', [(0, 3000), (0, 2000)]),
        piste(2, 'Long', [(0, 2000), (0, 1000)]),
        piste(3, 'Long', [(0, 1000), (0, 0)]),
      ];
      final r = go(SkiGraph(pieces), (0, 3000), (0, 0))!;
      final steps = buildSteps(r);
      expect(steps.length, 1);
      expect(steps.single.kind, LegKind.piste);
      expect(steps.single.name, 'Long');
      expect(steps.single.lengthM, closeTo(3000, 2));
      expect(steps.single.wayIds, {1, 2, 3});
    });

    test('stubs go with what they lead to, and unnamed stretches with their piste', () {
      final l = lift(10, 'Up', [(0, 0), (0, 1000)]);
      final stub = piste(20, '', [(0, 1000), (0, 1040)]);
      final a = piste(21, 'Alpha', [(0, 1040), (0, 1840)]);
      final plain = piste(22, '', [(0, 1840), (0, 2140)], difficulty: Difficulty.intermediate);
      final b = piste(23, 'Beta', [(0, 2140), (0, 2640)], difficulty: Difficulty.intermediate);
      final board = liftBoardS(LiftType.chairLift);
      final r = SkiRoute(1000, [
        leg(LegKind.walk, null, 25, 20),
        leg(LegKind.lift, l, board + 250, 1000),
        leg(LegKind.piste, stub, 10, 40),
        leg(LegKind.piste, a, 180, 800),
        leg(LegKind.piste, plain, 70, 300),
        leg(LegKind.piste, b, 110, 500),
        leg(LegKind.walk, null, 20, 15),
        leg(LegKind.walk, null, 180, 150),
      ]);
      final steps = buildSteps(r);
      expect([for (final s in steps) '${s.kind.name}:${s.name}'], ['lift:Up', 'piste:Alpha', 'piste:Beta', 'walk:']);
      expect(steps[0].seconds, 25 + board + 250);
      expect(steps[0].waitS, closeTo(board, 0.01));
      expect(steps[0].moveS, closeTo(25 + 250, 0.01));
      expect(steps[1].lengthM, 40 + 800 + 300);
      // The unnamed red makes Alpha's stretch red.
      expect(steps[1].difficulty, Difficulty.intermediate);
      expect(steps[3].lengthM, 165);
      expect(steps.fold(0.0, (t, s) => t + s.seconds), closeTo(r.legs.fold(0.0, (t, l) => t + l.seconds), 0.01));
    });

    test('a route that is nothing but a short walk is still a step', () {
      final steps = buildSteps(SkiRoute(20, [leg(LegKind.walk, null, 20, 25)]));
      expect(steps.single.kind, LegKind.walk);
    });
  });

  group('a planned route', () {
    final g = SkiGraph(mountain);
    // Half way down the black: out of walking reach from the lift's foot.
    const from = (150.0, -60.0), to = (-20.0, 1000.0), foot = (-20.0, -10.0);

    test('says how hard it is, and when an easier one is worth offering', () {
      final fast = plan(g, (0, 2000), foot);
      final easy = plan(g, (0, 2000), foot, profile: const RouteProfile(easy: true));
      expect(fast.hardest, Difficulty.advanced);
      expect(fast.hasBlack, isTrue);
      expect(easy.hardest, Difficulty.easy);
      expect(fast.easierBy(easy), isTrue);
      expect(fast.easierBy(fast), isFalse);
      expect(easy.easierBy(fast), isFalse);
    });

    test('counts the time left by its steps, the wait for a lift until on it', () {
      final r = plan(g, from, to);
      expect(r.steps.map((s) => s.kind), [LegKind.walk, LegKind.lift, LegKind.piste]);
      expect(r.remainingS(0), closeTo(r.seconds, 1));
      expect(r.remainingS(r.lengthM), 0);
      final liftStart = r.stepStartM[1];
      final lift = r.steps[1];
      expect(r.stepAt(liftStart + 1), 1);
      expect(r.remainingS(liftStart + 1), closeTo(lift.seconds + r.steps[2].seconds, 2));
      // Halfway up: the wait is behind, half the ride ahead.
      final half = liftStart + (r.stepEndM(1) - liftStart) / 2;
      expect(r.remainingS(half), closeTo(lift.moveS / 2 + r.steps[2].seconds, 2));
    });

    test('finds where a position is along it', () {
      final r = plan(g, from, to);
      final p = at(5, 1000);
      final fix = r.locate(p.$1, p.$2);
      expect(fix.offM, closeTo(5, 0.5));
      expect(fix.alongM, closeTo(r.stepStartM[1] + 1000, 3));
    });
  });

  group('following it', () {
    final g = SkiGraph(mountain);
    const from = (150.0, -60.0), to = (-20.0, 1000.0);

    RouteProgress fix(RouteFollower f, double e, double n, {int? liftWayId}) {
      final p = at(e, n);
      return f.update(p.$1, p.$2, liftWayId: liftWayId);
    }

    test('goes up the lift, then down the run beside it, never back', () {
      final r = plan(g, from, to);
      final f = RouteFollower(r);
      expect(fix(f, 140, -55).step, 0);
      final onLift = fix(f, 2, 500);
      expect(onLift.step, 1);
      expect(onLift.newStep, isTrue);
      expect(fix(f, 2, 520).newStep, isFalse);
      expect(fix(f, 0, 1990).step, 1);
      // The black runs 20 m from the lift: down it, progress is on the
      // black, not back on the lift.
      final down = fix(f, -18, 1500);
      expect(down.step, 2);
      expect(down.alongM, greaterThan(r.stepStartM[2] + 400));
      expect(down.offRoute, isFalse);
      expect(down.remainingS, lessThan(r.steps[2].seconds));
    });

    test('off the way for three fixes in a row: plan again', () {
      final f = RouteFollower(plan(g, from, to));
      fix(f, 2, 500);
      expect(fix(f, 600, 900).offRoute, isFalse);
      expect(fix(f, 610, 920).offRoute, isFalse);
      expect(fix(f, 620, 940).offRoute, isTrue);
      // Back on it: all is well again.
      expect(fix(f, 2, 600).offRoute, isFalse);
      // One stray fix is not enough.
      expect(fix(f, 600, 900).offRoute, isFalse);
      expect(fix(f, 2, 620).offRoute, isFalse);
    });

    test('on a lift the route does not take: plan again sooner', () {
      final f = RouteFollower(plan(g, from, to));
      fix(f, 140, -55);
      expect(fix(f, 70, 50, liftWayId: 99).offRoute, isFalse);
      expect(fix(f, 75, 80, liftWayId: 99).offRoute, isTrue);
      // On the route's own lift nothing is wrong.
      final g2 = RouteFollower(plan(g, from, to));
      expect(fix(g2, 2, 300, liftWayId: chair.id).offRoute, isFalse);
      expect(fix(g2, 2, 340, liftWayId: chair.id).offRoute, isFalse);
    });

    test('arrives near the end, not when passing the place early on', () {
      final r = plan(g, from, to);
      final f = RouteFollower(r);
      // The place is 20 m from the lift: riding past it on the way up is
      // not arriving.
      fix(f, 140, -55);
      expect(fix(f, 0, 1000).arrived, isFalse);
      fix(f, 0, 1990);
      fix(f, -20, 1800);
      fix(f, -20, 1300);
      expect(fix(f, -20, 1150).arrived, isFalse);
      final there = fix(f, -20, 1040);
      expect(there.arrived, isTrue);
      expect(there.offRoute, isFalse);
    });
  });

  test('on the real map: steps read as a skier would say them', () {
    final ways = fixtureWays();
    final g = SkiGraph(ways);
    // From the foot of the Croisette to the top of the Mont de la Chambre.
    final top = ways.firstWhere((w) => w.kind == MapWayKind.lift && w.name == 'Mont de la Chambre');
    final to = (top.coords[top.coords.length - 2], top.coords.last);
    final r = g.route(fromLat: 45.3215, fromLon: 6.5375, toLat: to.$1, toLon: to.$2)!;
    final planned = PlannedRoute(r, toLat: to.$1, toLon: to.$2);
    expect([for (final s in planned.steps) '${s.kind.name}:${s.name}'],
        ['walk:', 'lift:Menuires', 'piste:Montagnette', 'lift:Mont de la Chambre']);
    // Far fewer steps than legs, and nothing lost on the way.
    expect(r.legs.length, greaterThan(planned.steps.length));
    expect(planned.steps.fold(0.0, (t, s) => t + s.seconds), closeTo(r.seconds, 0.5));
    expect(planned.lengthM, closeTo(r.legs.fold(0.0, (m, l) => m + l.lengthM), 60));
  });
}

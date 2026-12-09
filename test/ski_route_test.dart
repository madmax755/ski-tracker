import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/ski_route.dart';
import 'package:skitracker/core/slope_status.dart';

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
    {StatusOf? statusOf, int? nowMinutes, bool onLift = false, double scale = 1}) {
  final a = at(from.$1, from.$2), b = at(to.$1, to.$2);
  return g.route(
      fromLat: a.$1,
      fromLon: a.$2,
      toLat: b.$1,
      toLon: b.$2,
      statusOf: statusOf,
      nowMinutes: nowMinutes,
      onLift: onLift,
      scale: scale);
}

SlopeStatus status(String name, SlopeState state, {String? closes, bool lift = true}) => SlopeStatus(
    name: name, isLift: lift, state: state, area: 'les-menuires', checkedAt: 0, source: SlopeSource.openPiste, closes: closes);

List<String> kinds(SkiRoute r) => [for (final l in r.legs) if (l.kind != LegKind.walk) '${l.kind.name}:${l.name}'];

void main() {
  group('a small mountain', () {
    final run = piste(1, 'Long Blue', [(0, 2000), (0, 1000), (0, 0)]);

    test('pistes go down only', () {
      final g = SkiGraph([run]);
      final down = go(g, (0, 2000), (0, 0))!;
      expect(kinds(down), ['piste:Long Blue']);
      // 2 km of blue at an ordinary skier's pace, give or take the ends.
      expect(down.seconds, closeTo(2000 / pisteSpeed(Difficulty.easy), 30));
      expect(go(g, (0, 0), (0, 2000)), isNull);
    });

    test('a lift takes you up, with the wait to board', () {
      final g = SkiGraph([run, lift(10, 'Chair', [(100, 0), (100, 2000)])]);
      final up = go(g, (0, 0), (0, 2000))!;
      expect(kinds(up), ['lift:Chair']);
      expect(up.seconds, greaterThan(liftBoardS(LiftType.chairLift) + 2000 / liftSpeed(LiftType.chairLift)));
      expect(up.seconds, lessThan(liftBoardS(LiftType.chairLift) + 2000 / liftSpeed(LiftType.chairLift) + 180));
      expect(up.summary, 'Chair chairlift');
      expect(up.usesLift, isTrue);
    });

    test('a closed lift is gone round, and with none open there is no way', () {
      final g = SkiGraph([
        run,
        lift(10, 'Near', [(100, 0), (100, 2000)]),
        lift(11, 'Far', [(250, 0), (250, 2000)], type: LiftType.gondola),
      ]);
      expect(kinds(go(g, (0, 0), (0, 2000))!), ['lift:Near']);
      SlopeStatus? nearClosed(MapWay w) => w.name == 'Near' ? status('Near', SlopeState.closed) : null;
      expect(kinds(go(g, (0, 0), (0, 2000), statusOf: nearClosed)!), ['lift:Far']);
      SlopeStatus? allClosed(MapWay w) => w.kind == MapWayKind.lift ? status(w.name, SlopeState.closed) : null;
      expect(go(g, (0, 0), (0, 2000), statusOf: allClosed), isNull);
      // Nothing known is never read as closed.
      expect(go(g, (0, 0), (0, 2000), statusOf: (_) => null), isNotNull);
      // A closed piste is not skied either.
      expect(go(g, (0, 2000), (0, 0), statusOf: (w) => status(w.name, SlopeState.closed, lift: false)), isNull);
    });

    test('a lift that closes before you reach it: another way, or the route says so', () {
      final near = lift(10, 'Near', [(100, 0), (100, 2000)]);
      final far = lift(11, 'Far', [(250, 0), (250, 2000)], type: LiftType.gondola);
      SlopeStatus? closing(MapWay w) => w.name == 'Near' ? status('Near', SlopeState.open, closes: '16:00') : null;
      // At 15:59 the minute and a half on foot to the bottom is too long.
      final both = SkiGraph([run, near, far]);
      final r = go(both, (0, 0), (0, 2000), statusOf: closing, nowMinutes: 15 * 60 + 59)!;
      expect(kinds(r), ['lift:Far']);
      expect(r.lateLifts, isEmpty);
      // In good time, the near one.
      expect(kinds(go(both, (0, 0), (0, 2000), statusOf: closing, nowMinutes: 15 * 60)!), ['lift:Near']);
      // Only the closing one: the way is still shown, with the warning.
      final only = SkiGraph([run, near]);
      final late = go(only, (0, 0), (0, 2000), statusOf: closing, nowMinutes: 15 * 60 + 59)!;
      expect(kinds(late), ['lift:Near']);
      expect([for (final l in late.lateLifts) '${l.way.name} ${l.closes}'], ['Near 16:00']);
      // Not open yet: not waited for.
      SlopeStatus? notYet(MapWay w) => SlopeStatus(
          name: w.name, isLift: true, state: SlopeState.scheduled, area: 'les-menuires', checkedAt: 0,
          source: SlopeSource.openPiste, opens: '09:00');
      expect(go(only, (0, 0), (0, 2000), statusOf: notYet, nowMinutes: 8 * 60), isNull);
      expect(go(only, (0, 0), (0, 2000), statusOf: notYet, nowMinutes: 9 * 60), isNotNull);
    });

    test('nowhere near a line, or no lines: no way', () {
      final g = SkiGraph([run]);
      expect(go(g, (0, 2000), (5000, 5000)), isNull);
      expect(go(g, (5000, 5000), (0, 0)), isNull);
      expect(go(SkiGraph(const []), (0, 0), (10, 10)), isNull);
      // Pistes drawn as areas say nothing of which way is down: not used.
      final area = piste(2, 'Snow front', [(0, 0), (300, 0), (300, 300), (0, 300), (0, 0)]);
      expect(area.isArea, isTrue);
      expect(SkiGraph([area]).nodeCount, 0);
    });

    test('a short walk from the end of a piste to the next', () {
      final upper = piste(1, 'Upper', [(0, 3000), (0, 2000)]);
      SkiGraph with2(double gap) => SkiGraph([upper, piste(2, 'Lower', [(0, 2000 - gap), (0, 0)])]);
      final r = go(with2(90), (0, 3000), (0, 0))!;
      expect(kinds(r), ['piste:Upper', 'piste:Lower']);
      final walk = r.legs.firstWhere((l) => l.kind == LegKind.walk && l.lengthM > 0);
      expect(walk.lengthM, closeTo(90, 2));
      // Too far to walk across without the map saying so.
      expect(go(with2(200), (0, 3000), (0, 0)), isNull);
    });

    test('pistes that cross mid-way are joined there', () {
      // Two straight pistes with no point in common: they cross at (0, 1000).
      final g = SkiGraph([
        piste(1, 'North-south', [(0, 2000), (0, 0)]),
        piste(2, 'West-east', [(-1000, 1200), (1000, 800)], difficulty: Difficulty.intermediate),
      ]);
      final r = go(g, (0, 2000), (1000, 800))!;
      expect(kinds(r), ['piste:North-south', 'piste:West-east']);
      expect(r.summary, 'North-south → West-east');
    });

    test('cabins may be ridden down, chairs not', () {
      final down = go(SkiGraph([lift(10, 'Cabin', [(0, 0), (0, 2000)], type: LiftType.gondola)]), (0, 2000), (0, 0))!;
      expect(kinds(down), ['liftDown:Cabin']);
      expect(down.summary, 'Cabin gondola down');
      expect(go(SkiGraph([lift(10, 'Chair', [(0, 0), (0, 2000)])]), (0, 2000), (0, 0)), isNull);
    });

    test('riding a lift: on to its top, no queue', () {
      final g = SkiGraph([run, lift(10, 'Chair', [(100, 0), (100, 2000)])]);
      final r = go(g, (100, 1000), (0, 2000), onLift: true)!;
      expect(r.legs.first.kind, LegKind.lift);
      expect(r.seconds, closeTo(1000 / liftSpeed(LiftType.chairLift) + 100 / 2, 60));
      expect(r.seconds, lessThan(liftBoardS(LiftType.chairLift) + 1000 / liftSpeed(LiftType.chairLift)));
    });

    test('a faster skier is faster on the pistes, not on the lifts', () {
      final g = SkiGraph([run]);
      final ordinary = go(g, (0, 2000), (0, 0))!.seconds;
      final quick = go(g, (0, 2000), (0, 0), scale: 1.5)!.seconds;
      expect(quick, closeTo(ordinary / 1.5, 20));
      expect(speedScaleFrom(skiDistanceM: 30000, skiMs: 3600000, runCount: 10), closeTo(30000 / 3600 / typicalRunSpeed, 1e-9));
      expect(speedScaleFrom(skiDistanceM: 500, skiMs: 60000, runCount: 1), 1);
      expect(speedScaleFrom(skiDistanceM: 300000, skiMs: 3600000, runCount: 10), 1.6);
    });

    test('a long way is summed up by its ends', () {
      final ways = [
        for (var i = 0; i < 6; i++) piste(i, 'Run $i', [(0, 6000.0 - i * 1000), (0, 5000.0 - i * 1000)]),
      ];
      final r = go(SkiGraph(ways), (0, 6000), (0, 0))!;
      expect(r.steps, ['Run 0', 'Run 1', '…', 'Run 5']);
    });
  });

  group('Les Menuires and Val Thorens from OpenStreetMap', () {
    final ways = fixtureWays();
    final graph = SkiGraph(ways);

    SkiRoute? from(double a, double b, double c, double d, {StatusOf? statusOf}) =>
        graph.route(fromLat: a, fromLon: b, toLat: c, toLon: d, statusOf: statusOf);

    test('the map draws pistes from the top down and lifts from the bottom up', () {
      // Ground height at the ends of every line, from SRTM (see ATTRIBUTION).
      final ele = (jsonDecode(File('test/fixtures/les_menuires_line_ends_ele.json').readAsStringSync()) as Map)
          .map((k, v) => MapEntry(k as String, (v as num).toDouble()));
      double h(double lat, double lon) => ele['${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}'] ??
          ele['${(lat * 1e6).round() / 1e6},${(lon * 1e6).round() / 1e6}']!;
      var down = 0, level = 0, up = 0, liftsUp = 0, liftsDown = 0;
      for (final w in ways) {
        if (w.isArea) continue;
        final c = w.coords;
        final drop = h(c[0], c[1]) - h(c[c.length - 2], c.last);
        if (w.kind == MapWayKind.lift) {
          if (drop < -15) liftsUp++;
          if (drop > 15) liftsDown++;
          continue;
        }
        if (drop > 15) {
          down++;
        } else if (drop < -15) {
          up++;
        } else {
          level++;
        }
      }
      // 578 piste lines: none climbs by more than the 30 m data's noise, and
      // the ones that do not clearly fall are short links.
      expect(up, 0);
      expect(down, greaterThan(330));
      expect(down + level, 578);
      expect(liftsDown, 0);
      expect(liftsUp, greaterThan(55));
    });

    test('from the top of nearly every lift the pistes lead to another lift', () {
      int tops(List<MapWay> ws) {
        final g = SkiGraph([for (final w in ws) if (w.kind == MapWayKind.piste) w]);
        final lifts = [for (final w in ws) if (w.kind == MapWayKind.lift) w];
        var ok = 0;
        for (final l in lifts) {
          final start = g.nearestNode(l.coords[l.coords.length - 2], l.coords.last, radiusM: 120);
          if (start < 0) continue;
          final seen = {start};
          final queue = [start];
          while (queue.isNotEmpty) {
            for (final v in g.successors(queue.removeLast())) {
              if (seen.add(v)) queue.add(v);
            }
          }
          if (lifts.any((o) => o != l && seen.contains(g.nearestNode(o.coords[0], o.coords[1], radiusM: 120)))) ok++;
        }
        return ok;
      }

      List<MapWay> reversed(List<MapWay> ws) => [
            for (final w in ws)
              w.kind == MapWayKind.lift
                  ? w
                  : w.copyWith(coords: [
                      for (var i = w.pointCount - 1; i >= 0; i--) ...[w.coords[2 * i], w.coords[2 * i + 1]]
                    ]),
          ];
      // 70 of 71 as drawn; read the other way round, half of them strand you.
      expect(tops(ways), greaterThanOrEqualTo(68));
      expect(tops(reversed(ways)), lessThan(45));
    });

    test('real ways round the resort take believable times', () {
      // Les Menuires (Croisette) to Val Thorens (Péclet): up two chairlifts
      // and down the Traversée de Montaulever.
      final there = from(45.3194, 6.5349, 45.2955, 6.5759)!;
      expect(there.usesLift, isTrue);
      expect(there.seconds / 60, inInclusiveRange(25, 50));
      // Back is all downhill, along the valley.
      final back = from(45.2955, 6.5759, 45.3194, 6.5349)!;
      expect(back.usesLift, isFalse);
      expect(back.steps, contains('Boulevard Cumin'));
      expect(back.seconds / 60, inInclusiveRange(10, 30));
      // Cime Caron's top to the resort: skiing down only.
      final cime = from(45.2639, 6.5603, 45.2955, 6.5759)!;
      expect(cime.usesLift, isFalse);
      expect(cime.steps.first, 'Cime');
      // Up to the Pointe de la Masse, by its gondola.
      expect(from(45.3194, 6.5349, 45.2968, 6.5095)!.steps, ['Pointe de la Masse gondola']);
    });

    test('closed lifts are gone round on the real map', () {
      final open = from(45.3194, 6.5349, 45.2955, 6.5759)!;
      final used = {for (final l in open.legs) if (l.kind == LegKind.lift) l.name};
      expect(used, isNotEmpty);
      SlopeStatus? closed(MapWay w) => w.kind == MapWayKind.lift && used.contains(w.name)
          ? status(w.name, SlopeState.closed)
          : null;
      final round = from(45.3194, 6.5349, 45.2955, 6.5759, statusOf: closed)!;
      expect({for (final l in round.legs) if (l.kind == LegKind.lift) l.name}.intersection(used), isEmpty);
      expect(round.seconds, greaterThanOrEqualTo(open.seconds));
    });

    test('built once per piste index, quickly enough, and routes in milliseconds', () {
      final index = PisteIndex(ways);
      expect(SkiGraph.isBuilt(index), isFalse);
      final sw = Stopwatch()..start();
      final g = SkiGraph.of(index);
      final buildMs = sw.elapsedMilliseconds;
      expect(identical(SkiGraph.of(index), g), isTrue);
      expect(buildMs, lessThan(3000));
      sw.reset();
      for (var i = 0; i < 10; i++) {
        g.route(fromLat: 45.3194, fromLon: 6.5349, toLat: 45.2955, toLon: 6.5759);
      }
      expect(sw.elapsedMilliseconds / 10, lessThan(150));
      // Three times the area (about the size of the Three Valleys).
      sw.reset();
      final big = SkiGraph(manyResorts(3));
      expect(sw.elapsedMilliseconds, lessThan(8000));
      expect(big.nodeCount, greaterThan(3 * g.nodeCount - 10));
    });
  });
}

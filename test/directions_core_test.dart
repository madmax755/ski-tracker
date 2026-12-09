import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pace.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/route_places.dart';
import 'package:skitracker/core/ski_route.dart';
import 'package:skitracker/core/slope_status.dart';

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
    {StatusOf? statusOf, int? nowMinutes, Pace? pace}) {
  final a = at(from.$1, from.$2), b = at(to.$1, to.$2);
  return g.route(
      fromLat: a.$1, fromLon: a.$2, toLat: b.$1, toLon: b.$2, statusOf: statusOf, nowMinutes: nowMinutes, pace: pace);
}

SlopeStatus status(String name, SlopeState state, {String? closes, bool lift = true}) => SlopeStatus(
    name: name, isLift: lift, state: state, area: 'x', checkedAt: 0, source: SlopeSource.openPiste, closes: closes);

/// A run of [metres] at [speed] m/s on [difficulty].
Segment run(double metres, double speed, {Difficulty? difficulty}) => Segment(
      type: SegmentType.run,
      startIndex: 0,
      endIndex: 1,
      startTime: 0,
      endTime: (metres / speed * 1000).round(),
      distanceM: metres,
      movingMs: (metres / speed * 1000).round(),
      difficulty: difficulty,
    );

void main() {
  group('pace', () {
    test('too little skied: the ordinary pace', () {
      final t = tallyRuns([run(800, 10, difficulty: Difficulty.easy), run(800, 10, difficulty: Difficulty.easy)]);
      expect(paceFrom([t]), Pace.ordinary);
      expect(paceFrom([t]).personal, isFalse);
    });

    test('short runs and lifts are left out', () {
      final lift = Segment(type: SegmentType.lift, startIndex: 0, endIndex: 1, startTime: 0, endTime: 600000, distanceM: 2000);
      final t = tallyRuns([run(100, 10), run(1000, 100), lift]);
      expect(t, isEmpty);
    });

    test('twice as fast as ordinary on reds: as fast as is believed, 1.6 times', () {
      final v = referenceRunSpeed(3) * 2;
      final t = tallyRuns([for (var i = 0; i < 6; i++) run(1200, v, difficulty: Difficulty.intermediate)]);
      final p = paceFrom([t]);
      expect(p.personal, isTrue);
      // A speed factor: twice ordinary, but never past 1.6.
      expect(p.base, 1.6);
      expect(p.of(Difficulty.intermediate), closeTo(1.6, 0.001));
    });

    test('slower skier: factors below 1, never under 0.6', () {
      final slow = tallyRuns([for (var i = 0; i < 5; i++) run(1000, referenceRunSpeed(2) / 1.3, difficulty: Difficulty.easy)]);
      expect(paceFrom([slow]).base, closeTo(1 / 1.3, 0.01));
      final crawl = tallyRuns([for (var i = 0; i < 5; i++) run(1000, referenceRunSpeed(2) / 4, difficulty: Difficulty.easy)]);
      expect(paceFrom([crawl]).base, 0.6);
    });

    test('a colour skied little leans on the overall pace', () {
      final days = tallyRuns([
        for (var i = 0; i < 6; i++) run(1500, referenceRunSpeed(2), difficulty: Difficulty.easy),
        for (var i = 0; i < 3; i++) run(600, referenceRunSpeed(4) / 1.5, difficulty: Difficulty.advanced),
      ]);
      final p = paceFrom([days]);
      expect(p.byRank.containsKey(difficultyRank(Difficulty.advanced)), isTrue);
      // Its own factor is 1 / 1.5, pulled well towards the overall one.
      expect(p.of(Difficulty.advanced), greaterThan(1 / 1.5));
      expect(p.of(Difficulty.advanced), lessThan(p.base));
      // Nothing known of greens: the overall pace.
      expect(p.of(Difficulty.novice), p.base);
    });

    test('a faster pace makes the skiing quicker, never the lift', () {
      final g = SkiGraph([
        piste(1, 'Down', [(0, 2000), (0, 0)]),
        lift(10, 'Up', [(100, 0), (100, 2000)]),
      ]);
      final down = go(g, (0, 2000), (0, 0))!;
      final quick = go(g, (0, 2000), (0, 0), pace: const Pace(1.4, personal: true))!;
      expect(quick.seconds, closeTo(down.seconds / 1.4, down.seconds * 0.05));
      final up = go(g, (0, 0), (100, 2000))!;
      final upQuick = go(g, (0, 0), (100, 2000), pace: const Pace(1.4))!;
      expect(upQuick.seconds, closeTo(up.seconds, 1));
    });

    test('the log keeps 30 days and reads back what it wrote', () {
      var log = const PaceLog({});
      for (var d = 1; d <= 35; d++) {
        log = log.withDay(20260100 + d, {2: const PaceTally(1000, 100000, 2)});
      }
      expect(log.days.length, PaceLog.keepDays);
      expect(log.days.keys.reduce(math.min), 20260106);
      final back = PaceLog.decode(log.encode());
      expect(back.days.length, PaceLog.keepDays);
      expect(back.days[20260135]![2]!.runs, 2);
      expect(log.withDay(20260135, {}).days.containsKey(20260135), isFalse);
    });

    test('a damaged log is read as empty', () {
      expect(PaceLog.decode('nonsense').days, isEmpty);
      expect(PaceLog.decode('[1,2]').days, isEmpty);
      expect(PaceLog.decode('{"x":{"2":[1,2,3]},"20260101":{"2":"bad"}}').days, isEmpty);
      expect(PaceLog.decode(null).days, isEmpty);
    });

    test('today is not counted twice', () {
      final day = {3: PaceTally(4000, (4000 / referenceRunSpeed(3) * 1000 / 1.2).round(), 5)};
      final log = const PaceLog({}).withDay(20260110, day);
      expect(log.pace(except: 20260110, today: day).base, closeTo(1.2, 0.01));
      expect(log.pace(except: 20260110).personal, isFalse);
    });
  });

  group('lift hours on a route', () {
    final g = SkiGraph([
      lift(10, 'First', [(0, 0), (0, 1500)]),
      piste(1, 'Across', [(0, 1500), (2000, 1000)]),
      lift(11, 'Second', [(2000, 1000), (2000, 2500)], type: LiftType.gondola),
    ]);

    test('leave by: the latest start that still makes every lift', () {
      SlopeStatus? hours(MapWay w) => switch (w.name) {
            'First' => status('First', SlopeState.open, closes: '16:30'),
            'Second' => status('Second', SlopeState.open, closes: '16:30'),
            _ => null,
          };
      final r = go(g, (0, 0), (2000, 2500), statusOf: hours)!;
      final leave = latestDeparture(r, hours)!;
      // The second closes at the same time but is reached later: it decides.
      expect(leave.lift.name, 'Second');
      expect(leave.closes, '16:30');
      expect(leave.minutes, lessThan(16 * 60 + 30 - 5));
      expect(leave.minutes, greaterThan(16 * 60 + 30 - r.seconds / 60));
      expect(liftsWithoutHours(r, hours), 0);
    });

    test('an earlier closing on the first lift wins', () {
      SlopeStatus? hours(MapWay w) => switch (w.name) {
            'First' => status('First', SlopeState.open, closes: '15:00'),
            'Second' => status('Second', SlopeState.open, closes: '17:00'),
            _ => null,
          };
      final r = go(g, (0, 0), (2000, 2500), statusOf: hours)!;
      expect(latestDeparture(r, hours)!.lift.name, 'First');
    });

    test('no hours known: no leave-by, and the lifts are counted as unknown', () {
      final r = go(g, (0, 0), (2000, 2500))!;
      expect(latestDeparture(r, (_) => null), isNull);
      expect(liftsWithoutHours(r, (_) => null), 2);
      expect(closedOn(r, (_) => null), isEmpty);
    });

    test('closedOn names what is shut', () {
      final r = go(g, (0, 0), (2000, 2500))!;
      SlopeStatus? shut(MapWay w) => w.name == 'Second' ? status('Second', SlopeState.closed) : null;
      expect([for (final w in closedOn(r, shut)) w.name], ['Second']);
      expect(r.withClosed(closedOn(r, shut)).closedWays.single.name, 'Second');
      expect(r.lifts.map((w) => w.name), ['First', 'Second']);
    });
  });

  group('places', () {
    test('nodes, centres and outlines; one per name and kind nearby', () {
      final body = jsonEncode({
        'elements': [
          {'type': 'node', 'lat': 45.3, 'lon': 6.5, 'tags': {'place': 'village', 'name': 'Saint-Marcel'}},
          {'type': 'node', 'lat': 45.3001, 'lon': 6.5001, 'tags': {'place': 'village', 'name': 'Saint-Marcel'}},
          {'type': 'way', 'center': {'lat': 45.31, 'lon': 6.51}, 'tags': {'amenity': 'restaurant', 'name': 'La Bouitte'}},
          {
            'type': 'way',
            'geometry': [
              {'lat': 45.32, 'lon': 6.52},
              {'lat': 45.34, 'lon': 6.54},
            ],
            'tags': {'tourism': 'alpine_hut', 'name': 'Refuge'},
          },
          {'type': 'way', 'center': {'lat': 45.3, 'lon': 6.5}, 'tags': {'place': 'village', 'name': 'Area'}},
          {'type': 'node', 'lat': 45.3, 'lon': 6.5, 'tags': {'amenity': 'bench', 'name': 'Bench'}},
          {'type': 'node', 'lat': 45.3, 'lon': 6.5, 'tags': {'amenity': 'cafe'}},
        ],
      });
      final p = parsePlaces(body);
      expect([for (final x in p) '${x.kind.name}:${x.name}'], ['village:Saint-Marcel', 'food:La Bouitte', 'hut:Refuge']);
      expect(p[2].lat, closeTo(45.33, 1e-9));
    });

    test('a region file reads the same with or without places', () {
      final ways = [piste(1, 'A', [(0, 0), (0, 100)])];
      final old = encodeWays(ways);
      expect(jsonDecode(old) as Map, isNot(contains('places')));
      expect(decodePlaces(old), isNull);
      final now = encodeWays(ways, places: const [MapPlace('Hut', PlaceKind.hut, 45, 6)]);
      // What older code reads is unchanged.
      expect(decodeWays(now).single.name, 'A');
      expect(decodePlaces(now)!.single.name, 'Hut');
      expect(decodePlaces(encodeWays(ways, places: const []))!, isEmpty);
    });

    test('a saved place survives a round trip; damage is ignored', () {
      const home = SavedPlace(45.3, 6.5, 'Home', kind: 'pin');
      expect(SavedPlace.decode(jsonEncode(home.toJson()))!.sameAs(home), isTrue);
      expect(SavedPlace.decode('{"lat":"x"}'), isNull);
      expect(SavedPlace.decode('nope'), isNull);
      expect(SavedPlace.decodeList('[{"lat":1,"lon":2,"name":"a"},3]').single.name, 'a');
    });

    test('recents: newest first, no repeats, six at most', () {
      var list = <SavedPlace>[];
      for (var i = 0; i < 8; i++) {
        list = withRecent(list, SavedPlace(45 + i / 100, 6, 'P$i'));
      }
      expect(list.length, 6);
      expect(list.first.name, 'P7');
      list = withRecent(list, SavedPlace(45 + 4 / 100, 6, 'P4'));
      expect(list.first.name, 'P4');
      expect(list.where((p) => p.name == 'P4').length, 1);
    });
  });
}

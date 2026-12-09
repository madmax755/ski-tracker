import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/friends/leaderboard.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/core/friends/whereabouts.dart';
import 'package:skitracker/core/geo.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';

/// A small resort: a red piste running south along lon 6.5400, a blue one
/// branching off its foot, a chairlift 780 m to the east going back up, an
/// unnamed piste to the west and a freeride route with no difficulty tagged.
PisteIndex resort() => PisteIndex(const [
      MapWay(id: 1, kind: MapWayKind.piste, name: 'Jerusalem', detail: 'intermediate',
          coords: [45.3400, 6.5400, 45.3350, 6.5400, 45.3300, 6.5400]),
      MapWay(id: 2, kind: MapWayKind.piste, name: 'Biolley', detail: 'easy', coords: [45.3300, 6.5400, 45.3250, 6.5430]),
      MapWay(id: 3, kind: MapWayKind.lift, name: 'Masse 1', detail: 'chair_lift', coords: [45.3250, 6.5500, 45.3400, 6.5500]),
      MapWay(id: 4, kind: MapWayKind.piste, name: '', detail: 'advanced', coords: [45.3400, 6.5300, 45.3300, 6.5300]),
      MapWay(id: 5, kind: MapWayKind.piste, name: 'Combe', detail: '', coords: [45.3400, 6.5200, 45.3300, 6.5200]),
      MapWay(id: 6, kind: MapWayKind.lift, name: '', detail: 'drag_lift', coords: [45.3300, 6.5250, 45.3400, 6.5250]),
    ]);

/// [metres] east (positive) or west of longitude [lon] at this latitude.
double east(double lon, double metres, {double lat = 45.335}) => destination(lat, lon, 90, metres).lon;

GroupMember member(Activity activity, double lat, double lon, {double? alt}) => GroupMember(
    id: 'sam', name: 'Sam', activity: activity, position: SharedPosition(t: 1, lat: lat, lon: lon, alt: alt, activity: activity));

void main() {
  final index = resort();

  group('where is my friend', () {
    test('on a lift: the lift by name', () {
      final w = describeWhereabouts(index, lat: 45.3320, lon: east(6.5500, 20), activity: Activity.lift)!;
      expect(w.kind, WhereKind.lift);
      expect(w.name, 'Masse 1');
      expect(w.text, 'Masse 1');
      expect(w.detail, 'chair_lift');
      expect(w.difficulty, isNull);
      expect(w.colour, isNull);
      expect(w.distanceM, closeTo(20, 1));
      expect(w.phrase(Activity.lift), 'On Masse 1');
      expect('$w', 'Masse 1');
    });

    test('a lift is matched a little more generously than a piste, but not from anywhere', () {
      // GPS under a chairlift's cable wanders: 75 m still counts, 100 m does not.
      expect(describeWhereabouts(index, lat: 45.3320, lon: east(6.5500, 75), activity: Activity.lift)!.name, 'Masse 1');
      expect(describeWhereabouts(index, lat: 45.3320, lon: east(6.5500, 100), activity: Activity.lift), isNull);
      // On a lift never means a piste, even standing right on one.
      expect(describeWhereabouts(index, lat: 45.3350, lon: 6.5400, activity: Activity.lift), isNull);
      // A lift without a name tells nobody anything.
      expect(describeWhereabouts(index, lat: 45.3350, lon: 6.5250, activity: Activity.lift), isNull);
    });

    test('skiing or idle: the nearest named piste with its difficulty', () {
      final w = describeWhereabouts(index, lat: 45.3360, lon: east(6.5400, 15), activity: Activity.skiing)!;
      expect(w.kind, WhereKind.piste);
      expect(w.isPiste, isTrue);
      expect(w.name, 'Jerusalem');
      expect(w.difficulty, 'intermediate');
      expect(w.colour, 'red');
      expect(w.text, 'Jerusalem (red)');
      expect(w.distanceM, closeTo(15, 1));
      expect(w.phrase(Activity.skiing), 'Skiing Jerusalem (red)');

      final idle = describeWhereabouts(index, lat: 45.3275, lon: 6.5415, activity: Activity.idle)!;
      expect(idle.text, 'Biolley (blue)');
      expect(idle.phrase(Activity.idle), 'On Biolley (blue)');
      // No activity known (an old position): still the piste.
      expect(describeWhereabouts(index, lat: 45.3360, lon: 6.5400, activity: null)!.phrase(null), 'On Jerusalem (red)');
      // A piste the map gives no difficulty for: just the name.
      final combe = describeWhereabouts(index, lat: 45.3350, lon: 6.5200, activity: Activity.skiing)!;
      expect((combe.text, combe.difficulty, combe.colour), ('Combe', null, null));
    });

    test('where two pistes meet, the nearer one wins', () {
      // 30 m down the blue from the junction.
      final p = destination(45.3300, 6.5400, bearing(45.3300, 6.5400, 45.3250, 6.5430), 30);
      expect(describeWhereabouts(index, lat: p.lat, lon: p.lon, activity: Activity.skiing)!.name, 'Biolley');
      final q = destination(45.3300, 6.5400, 0, 30); // 30 m up the red
      expect(describeWhereabouts(index, lat: q.lat, lon: q.lon, activity: Activity.skiing)!.name, 'Jerusalem');
    });

    test('nothing when not near a named piste', () {
      // 150 m off the red, in the trees.
      expect(describeWhereabouts(index, lat: 45.3360, lon: east(6.5400, 150), activity: Activity.skiing), isNull);
      // Right on a piste that has no name.
      expect(describeWhereabouts(index, lat: 45.3350, lon: 6.5300, activity: Activity.skiing), isNull);
      // Skiing under the chairlift is not "on the lift".
      expect(describeWhereabouts(index, lat: 45.3320, lon: 6.5500, activity: Activity.skiing), isNull);
      // Somewhere else entirely, and with no map data at all.
      expect(describeWhereabouts(index, lat: 46.0, lon: 7.0, activity: Activity.skiing), isNull);
      expect(describeWhereabouts(PisteIndex(const []), lat: 45.3350, lon: 6.5400, activity: Activity.skiing), isNull);
      expect(describeWhereabouts(index, lat: double.nan, lon: 6.54, activity: Activity.skiing), isNull);
    });

    test('standing by a lift away from any piste (queue, top station): at that lift', () {
      final w = describeWhereabouts(index, lat: 45.3252, lon: east(6.5500, 10, lat: 45.3252), activity: Activity.idle)!;
      expect(w.kind, WhereKind.nearLift);
      expect(w.text, 'Masse 1');
      expect(w.phrase(Activity.idle), 'At Masse 1');
      // A piste nearby is the better description.
      expect(describeWhereabouts(index, lat: 45.3350, lon: 6.5400, activity: Activity.idle)!.kind, WhereKind.piste);
    });

    test('the ranges can be widened or narrowed', () {
      final lon = east(6.5400, 80);
      expect(describeWhereabouts(index, lat: 45.3360, lon: lon, activity: Activity.skiing), isNull);
      expect(describeWhereabouts(index, lat: 45.3360, lon: lon, activity: Activity.skiing, pisteRangeM: 100)!.name, 'Jerusalem');
      expect(describeWhereabouts(index, lat: 45.3320, lon: east(6.5500, 40), activity: Activity.lift, liftRangeM: 30), isNull);
    });

    test('for a group member: from their position and current state', () {
      expect(whereIs(index, member(Activity.lift, 45.3320, 6.5500))!.phrase(Activity.lift), 'On Masse 1');
      expect(whereIs(index, member(Activity.skiing, 45.3360, 6.5400))!.text, 'Jerusalem (red)');
      expect(whereIs(index, const GroupMember(id: 'new', name: 'Alex')), isNull);
      // The member's state counts, not the one stored with the (older) fix.
      const m = GroupMember(
          id: 'sam', name: 'Sam', activity: Activity.lift, position: SharedPosition(t: 1, lat: 45.3320, lon: 6.5500, activity: Activity.skiing));
      expect(whereIs(index, m)!.kind, WhereKind.lift);
    });

    test('piste colours', () {
      expect(pisteColourWord('novice'), 'green');
      expect(pisteColourWord('easy'), 'blue');
      expect(pisteColourWord('intermediate'), 'red');
      expect(pisteColourWord('advanced'), 'black');
      expect(pisteColourWord('expert'), 'expert');
      expect(pisteColourWord('freeride'), 'freeride');
      expect(pisteColourWord(''), isNull);
      expect(pisteColourWord('chair_lift'), isNull);
    });

    test('distance to a way follows its bends', () {
      final way = index.ways.first;
      expect(distanceToWay(45.3350, east(6.5400, 40), way), closeTo(40, 1));
      expect(distanceToWay(45.3400, 6.5400, way), closeTo(0, 0.1));
      // Beyond the end the distance is to the end point.
      expect(distanceToWay(45.3410, 6.5400, way), closeTo(111, 2));
    });
  });

  group('me and a friend', () {
    test('distance, compass direction and height difference', () {
      // The friend is 1 km north-east of me and 180 m higher.
      final there = destination(45.3300, 6.5400, 45, 1000);
      final r = relativePosition(
          fromLat: 45.3300, fromLon: 6.5400, fromAlt: 1850, toLat: there.lat, toLon: there.lon, toAlt: 2030);
      expect(r.distanceM, closeTo(1000, 1));
      expect(r.bearingDeg, closeTo(45, 0.5));
      expect(r.altitudeDiffM, 180);
      expect(r.compass, 'NE');
      expect(r.compassWord, 'north-east');
      expect(r.distanceText, '1.0 km');
      expect(r.altitudeText, '180 m above you');
      expect(r.summary, '1.0 km north-east, 180 m above you');

      // Seen from the friend it is the other way round.
      final back = relativePosition(
          fromLat: there.lat, fromLon: there.lon, fromAlt: 2030, toLat: 45.3300, toLon: 6.5400, toAlt: 1850);
      expect(back.compass, 'SW');
      expect(back.summary, '1.0 km south-west, 180 m below you');
    });

    test('altitude is optional; very near is "right here"', () {
      final there = destination(45.33, 6.54, 270, 340);
      final r = relativePosition(fromLat: 45.33, fromLon: 6.54, toLat: there.lat, toLon: there.lon, toAlt: 2000);
      expect(r.altitudeDiffM, isNull);
      expect(r.altitudeText, isNull);
      expect(r.summary, '340 m west');

      final near = destination(45.33, 6.54, 10, 8);
      expect(relativePosition(fromLat: 45.33, fromLon: 6.54, toLat: near.lat, toLon: near.lon).summary, 'Right here');
      expect(relativePosition(fromLat: 45.33, fromLon: 6.54, fromAlt: 2000, toLat: near.lat, toLon: near.lon, toAlt: 2004).summary,
          'Right here');
      // Same spot on the map, but a chairlift's height above.
      expect(relativePosition(fromLat: 45.33, fromLon: 6.54, fromAlt: 2000, toLat: near.lat, toLon: near.lon, toAlt: 2060).summary,
          'Right here, 60 m above you');
    });

    test('for a group member and for the meet-up point', () {
      final there = destination(45.33, 6.54, 180, 500);
      final r = relativeToFriend(myLat: 45.33, myLon: 6.54, myAlt: 2200, friend: member(Activity.skiing, there.lat, there.lon, alt: 2100))!;
      expect(r.summary, '500 m south, 100 m below you');
      expect(relativeToFriend(myLat: 45.33, myLon: 6.54, friend: const GroupMember(id: 'new', name: 'Alex')), isNull);
      // My altitude unknown: no height difference rather than a wrong one.
      expect(relativeToFriend(myLat: 45.33, myLon: 6.54, friend: member(Activity.skiing, there.lat, there.lon, alt: 2100))!.summary, '500 m south');

      final meet = MeetPoint(lat: there.lat, lon: there.lon, label: 'Bar', expiresAt: 1);
      final m = relativeToMeetup(myLat: 45.33, myLon: 6.54, meetup: meet);
      expect((m.distanceText, m.compass, m.altitudeDiffM), ('500 m', 'S', null));
    });

    test('eight compass points, each 45 degrees wide', () {
      expect([for (var d = 0; d < 360; d += 45) compassPoint(d.toDouble())], ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW']);
      expect([for (var d = 0; d < 360; d += 45) compassPointWord(d.toDouble())],
          ['north', 'north-east', 'east', 'south-east', 'south', 'south-west', 'west', 'north-west']);
      expect(compassPoint(22.4), 'N');
      expect(compassPoint(22.6), 'NE');
      expect(compassPoint(337.4), 'NW');
      expect(compassPoint(337.6), 'N');
      expect(compassPoint(359.9), 'N');
      // Any angle is understood.
      expect(compassPoint(360), 'N');
      expect(compassPoint(450), 'E');
      expect(compassPoint(-90), 'W');
      expect(compassPoint(double.nan), 'N');
    });

    test('distances read like a signpost', () {
      expect(formatDistance(0), '0 m');
      expect(formatDistance(42.4), '42 m');
      expect(formatDistance(99.4), '99 m');
      expect(formatDistance(104), '100 m');
      expect(formatDistance(347), '350 m');
      expect(formatDistance(994), '990 m');
      expect(formatDistance(996), '1.0 km');
      expect(formatDistance(1249), '1.2 km');
      expect(formatDistance(9940), '9.9 km');
      expect(formatDistance(9960), '10 km');
      expect(formatDistance(12400), '12 km');
      expect(formatDistance(-5), '?');
      expect(formatDistance(double.infinity), '?');
    });

    test('height differences: to the nearest 10 m, level within GPS noise', () {
      expect(formatAltitudeDiff(0), 'at your height');
      expect(formatAltitudeDiff(9.9), 'at your height');
      expect(formatAltitudeDiff(-9.9), 'at your height');
      expect(formatAltitudeDiff(12), '10 m above you');
      expect(formatAltitudeDiff(124), '120 m above you');
      expect(formatAltitudeDiff(-86), '90 m below you');
      expect(formatAltitudeDiff(double.nan), '?');
    });
  });

  group('leaderboard', () {
    GroupMember m(String id, {int day = 20261207, int? runs, double? vertical, double? distance, double? top}) => GroupMember(
        id: id, name: id, stats: SharedDayStats(day: day, runs: runs, verticalM: vertical, distanceM: distance, topSpeed: top));

    final crew = [
      m('max', runs: 7, vertical: 4210, distance: 23850, top: 21.4),
      m('sam', runs: 9, vertical: 3900, distance: 26000, top: 19.0),
      const GroupMember(id: 'alex', name: 'alex'), // old app or not recording: no stats
      m('jo', runs: 7, vertical: 5100, distance: 20000, top: 24.9),
      m('yesterday', day: 20261206, runs: 20, vertical: 9000, distance: 60000, top: 30),
    ];

    test('ranks by vertical by default, best first, today only', () {
      final board = leaderboard(crew, day: 20261207);
      expect(board.map((e) => (e.rank, e.member.id, e.value)), [(1, 'jo', 5100.0), (2, 'max', 4210.0), (3, 'sam', 3900.0)]);
      expect(board.first.stats.runs, 7);
    });

    test('by distance, runs and top speed; equal values share a rank', () {
      expect(leaderboard(crew, day: 20261207, metric: LeaderboardMetric.distance).map((e) => e.member.id), ['sam', 'max', 'jo']);
      expect(leaderboard(crew, day: 20261207, metric: LeaderboardMetric.topSpeed).map((e) => e.member.id), ['jo', 'max', 'sam']);
      final runs = leaderboard(crew, day: 20261207, metric: LeaderboardMetric.runs);
      // Max and Jo both did 7: same rank, in the group's own order; nobody is 3rd... the next would be 4th.
      expect(runs.map((e) => (e.rank, e.member.id)), [(1, 'sam'), (2, 'max'), (2, 'jo')]);
      final tied = leaderboard([...crew, m('late', runs: 1)], day: 20261207, metric: LeaderboardMetric.runs);
      expect(tied.last.rank, 4);
    });

    test('members without the number, without stats or from another day are left out, not ranked as zero', () {
      final some = [m('a', vertical: 100), m('b', runs: 3), m('c', vertical: double.nan), m('d', vertical: 0)];
      expect(leaderboard(some, day: 20261207).map((e) => e.member.id), ['a', 'd']);
      expect(leaderboard(some, day: 20261207, metric: LeaderboardMetric.runs).map((e) => e.member.id), ['b']);
      expect(leaderboard(crew, day: 20261206).single.member.id, 'yesterday');
      expect(leaderboard(crew, day: 20261208), isEmpty);
      expect(leaderboard(const [], day: 20261207), isEmpty);
    });
  });
}

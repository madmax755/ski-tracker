import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/friends/api.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/core/map_way.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/ui/friends/friend_map_layers.dart';
import 'package:skitracker/core/format.dart' as format;
import 'package:skitracker/core/friends/whereabouts.dart';
import 'package:skitracker/ui/friends/distance.dart';
import 'package:skitracker/ui/friends/friend_view.dart';
import 'package:skitracker/ui/friends/meetup_arrivals.dart';
import 'package:skitracker/ui/friends/places.dart';

import 'shots/friends_fixture.dart';

/// The parts of the Friends screens that decide what is said and in what
/// order, without any widgets.
void main() {
  const now = 1765000000000;

  List<FriendView> viewsOf(List<GroupMember> members, {MyPosition? me = const MyPosition(myLat, myLon, myAlt)}) =>
      buildFriendViews(
        members: members,
        ageOf: (m) => m.lastSeen == null ? null : now - m.lastSeen!,
        statusOf: (m) => m.status,
        myId: 'me',
        pistes: resortIndex(),
        me: me,
      );

  group('friend views', () {
    test('live, stale and never-shared are told apart', () {
      final views = {for (final v in viewsOf(crew(now: now))) v.id: v};
      expect(views['priya']!.freshness, Freshness.live);
      expect(views['tom']!.freshness, Freshness.stale);
      expect(views['alex']!.freshness, Freshness.never);
      expect(views['me']!.isMe, isTrue);
      expect(views['me']!.relative, isNull, reason: 'no distance to myself');
    });

    test('whereabouts and distance are put in words', () {
      final views = {for (final v in viewsOf(crew(now: now))) v.id: v};
      expect(views['priya']!.activityPhrase, 'Skiing Jerusalem (red)');
      expect(views['sam']!.activityPhrase, 'On Masse 1');
      expect(views['priya']!.relative!.distanceM, closeTo(370, 40));
      expect(views['priya']!.spoken, contains('Skiing Jerusalem (red)'));
      expect(views['jo']!.spoken, contains('says: Lunch at Chalet 2000'));
      expect(views['tom']!.spoken, contains('last seen 12 min ago'));
      expect(views['alex']!.spoken, contains('no position shared yet'));
    });

    test('battery is mentioned only when low and current', () {
      final views = {for (final v in viewsOf(crew(now: now))) v.id: v};
      expect(views['sam']!.lowBattery, isTrue);
      expect(views['priya']!.lowBattery, isFalse);
      final quiet = viewsOf([
        GroupMember(id: 'x', name: 'X', lastSeen: now - 20 * 60000, battery: 5,
            position: SharedPosition(t: now - 20 * 60000, lat: myLat, lon: myLon)),
      ]).single;
      expect(quiet.lowBattery, isFalse, reason: 'a 20-minute-old battery level says nothing');
    });

    test('order: live nearest first, then stale, then never; I am left out', () {
      final ordered = orderFriends(viewsOf(crew(now: now)));
      expect([for (final v in ordered) v.id], ['priya', 'sam', 'jo', 'tom', 'alex']);
    });

    test('order without my position: most recently heard from first', () {
      final ordered = orderFriends(viewsOf(crew(now: now), me: null));
      expect([for (final v in ordered) v.id], ['priya', 'sam', 'jo', 'tom', 'alex']);
      expect(ordered.first.relative, isNull);
    });
  });

  group('meet-up arrivals', () {
    test('everyone with a position, nearest first, me from my own fix', () {
      final views = viewsOf(crew(now: now));
      final meetup = crewMeetup(now: now);
      final list = arrivalsAt(meetup, views, myPosition: const MyPosition(myLat, myLon, myAlt));
      expect(list.map((a) => a.name), isNot(contains('Alex')), reason: 'never shared a position');
      expect(list.where((a) => a.isMe).single.name, 'You');
      for (var i = 1; i < list.length; i++) {
        expect(list[i - 1].distanceM, lessThanOrEqualTo(list[i].distanceM));
      }
      expect(list.first.name, 'Jo');
      expect(list.first.there, isTrue);
      expect(list.where((a) => a.there), hasLength(1));
      expect(list.firstWhere((a) => a.name == 'Tom Baker').stale, isTrue);
    });

    test('without my position I am left out', () {
      final list = arrivalsAt(crewMeetup(now: now), viewsOf(crew(now: now)));
      expect(list.any((a) => a.isMe), isFalse);
      expect(list, isNotEmpty);
    });
  });

  group('initials', () {
    Map<String, String> of(List<String> names) =>
        initialsFor([for (var i = 0; i < names.length; i++) GroupMember(id: '$i', name: names[i])]);

    test('two letters, from two words when there are two', () {
      expect(of(['Max', 'Tom Baker', 'jo', 'X']).values, ['MA', 'TB', 'JO', 'X']);
    });

    test('are unique within a group', () {
      final out = of(['Samantha', 'Sara', 'Sam', 'Sa', 'Sa']).values.toList();
      expect(out.take(3), ['SA', 'SR', 'SM']);
      expect(out.toSet().length, 5);
    });

    test('earlier members keep theirs when someone joins', () {
      expect(of(['Sara']).values.single, of(['Sara', 'Samantha']).values.first);
    });

    test('survive names with no letters', () {
      expect(of(['', '  ', '!!']).values.toSet().length, 3);
    });
  });

  group('wording', () {
    test('time left on a status', () {
      expect(formatTimeLeft(20000), 'under a minute left');
      expect(formatTimeLeft(24 * 60000), '24 min left');
      expect(formatTimeLeft(60 * 60000), '1 h left');
      expect(formatTimeLeft(70 * 60000), '1 h 10 min left');
    });

    test('how far off a meeting time is', () {
      final t = DateTime(2026, 2, 3, 12, 30);
      expect(formatTimeOfDay(t), '12:30');
      expect(formatUntil(t, t.subtract(const Duration(minutes: 25))), 'in 25 min');
      expect(formatUntil(t, t.add(const Duration(seconds: 10))), 'now');
      expect(formatUntil(t, t.add(const Duration(minutes: 10))), '10 min ago');
      expect(formatUntil(t, t.subtract(const Duration(minutes: 90))), 'in 1 h 30 min');
      expect(formatUntil(t, t.subtract(const Duration(hours: 2))), 'in 2 h');
    });

    test('distances follow the chosen unit, short ones in a short unit', () {
      addTearDown(() => format.useMiles = false);
      expect(friendDistance(40), '40 m');
      expect(friendDistance(370), '370 m');
      expect(friendDistance(1840), '1.8 km');
      const rel = RelativePosition(distanceM: 1840, bearingDeg: 45, altitudeDiffM: 120);
      expect(rel.sentence, '1.8 km north-east, 120 m above you');
      expect(rel.awayWord, '1.8 km north-east');
      format.useMiles = true;
      expect(friendDistance(50), '55 yd');
      expect(friendDistance(370), '400 yd');
      expect(friendDistance(1840), '1.1 mi');
      expect(friendDistance(30000), '19 mi');
      expect(rel.sentence, '1.1 mi north-east, 120 m above you', reason: 'heights stay in metres');
      expect(const RelativePosition(distanceM: 5, bearingDeg: 0).awayWord, 'Right here');
    });

    test('errors are said plainly, without codes', () {
      expect(friendlyFriendsError(const ApiException(null, 'network', 'SocketException')), contains('No connection'));
      expect(friendlyFriendsError(const ApiException(429, 'rate_limited', 'x')), contains('Wait a few minutes'));
      expect(friendlyFriendsError(const ApiException(404, 'unsupported', 'x')), contains('does not offer this yet'));
      expect(friendlyFriendsError(const ApiException(410, 'member_gone', 'x')), contains('no longer in this group'));
      expect(friendlyFriendsError(StateError('boom')), isNot(contains('boom')));
    });
  });

  group('named places', () {
    final index = resortIndex();

    test('nearest first when I have a position', () {
      final places = namedPlaces(index, me: const MyPosition(myLat, myLon));
      expect(places.first.name, 'Les 4 Vents');
      expect(places.first.distanceM, lessThan(30));
      final d = [for (final p in places) p.distanceM!];
      expect(d, [...d]..sort());
      expect(places.map((p) => p.name).toSet().length, places.length, reason: 'one entry per name');
    });

    test('a lift is met at the end nearer to me', () {
      final roc = namedPlaces(index, me: const MyPosition(myLat, myLon)).firstWhere((p) => p.name == 'Roc 1');
      expect(roc.lat, closeTo(45.3240, 1e-6));
      expect(roc.way, isA<Lift>());
    });

    test('alphabetical without a position', () {
      final names = [for (final p in namedPlaces(index)) foldForSearch(p.name)];
      expect(names, [...names]..sort());
    });

    test('search ignores accents and case, names starting with it first', () {
      final places = namedPlaces(index, me: const MyPosition(myLat, myLon));
      expect(searchPlaces(places, 'tele').single.name, 'Télésiège des Granges');
      expect(searchPlaces(places, 'LEO').single.name, 'Léo Lacroix');
      expect(searchPlaces(places, 'ro').first.name, 'Roc 1');
      expect(searchPlaces(places, 'zzz'), isEmpty);
      expect(searchPlaces(places, '  ').length, places.length);
    });
  });

  group('map layers', () {
    test('markers closer than the radius form one group', () {
      final groups = clusterOffsets(const [Offset(0, 0), Offset(30, 0), Offset(60, 0), Offset(300, 300)], 42);
      expect(groups.length, 2);
      expect(groups.firstWhere((g) => g.length == 3)..sort(), [0, 1, 2], reason: 'chained through the middle one');
      expect(clusterOffsets(const [], 42), isEmpty);
    });

    test('trails fade with age, skip me and break at gaps', () {
      final views = viewsOf(crew(now: now));
      final lines = friendTrailPolylines(views.where((v) => !v.isMe), nowMs: now);
      expect(lines, isNotEmpty);
      final alphas = {for (final l in lines) l.color.a};
      expect(alphas.length, greaterThan(2), reason: 'older parts are fainter');
      expect(friendTrailPolylines(views.where((v) => v.isMe), nowMs: now), isEmpty);

      final gappy = viewsOf([
        GroupMember(id: 'g', name: 'Gap', lastSeen: now, activity: Activity.skiing,
            position: SharedPosition(t: now, lat: 45.32, lon: 6.54),
            trail: [
              TrailPoint(t: now - 600000, lat: 45.300, lon: 6.50, activity: Activity.skiing),
              TrailPoint(t: now - 590000, lat: 45.301, lon: 6.50, activity: Activity.skiing),
              // Ten minutes of silence: no line may be drawn across it.
              TrailPoint(t: now - 10000, lat: 45.319, lon: 6.54, activity: Activity.skiing),
            ]),
      ]);
      for (final l in friendTrailPolylines(gappy, nowMs: now)) {
        final lats = [for (final p in l.points) p.latitude];
        expect(lats.any((x) => x < 45.31) && lats.any((x) => x > 45.31), isFalse);
      }
    });

    test('the meet-up caption names the place and the time', () {
      final m = MeetPoint(lat: 1, lon: 2, label: 'Top of Roc 1', time: DateTime(2026, 2, 3, 12, 30).millisecondsSinceEpoch, expiresAt: 0);
      expect(meetupCaption(m), 'Top of Roc 1 · 12:30');
      expect(meetupCaption(const MeetPoint(lat: 1, lon: 2, expiresAt: 0)), isNotEmpty);
    });
  });
}

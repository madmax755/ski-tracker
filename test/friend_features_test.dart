// Trails, day stats, meet-up point and quick status in the friends core:
// reading what an old and a new server send, and the sync engine against both.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/friends/api.dart';
import 'package:skitracker/core/friends/friend_sync.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/core/friends/position_queue.dart';
import 'package:skitracker/core/motion_classifier.dart';

const creds = GroupCredentials(
  serverUrl: 'https://example.invalid',
  code: 'ABCD-EFGH',
  groupName: 'Crew',
  groupToken: 'gt',
  memberId: 'me',
  memberSecret: 'ms',
);

const allFeatures = {'trail', 'stats', 'meetup', 'status', 'invite', 'groupname', 'statsalone'};

/// A member list exactly as the server from before these features sends it
/// (the example in its README, plus a trail as with ?trail=1).
const oldServerJson = '''
{
  "serverTime": 1796470000000,
  "group": {"code": "7KQ2-M4XD", "name": "Menuires crew"},
  "members": [
    {
      "id": "a1b2c3d4e5f6",
      "name": "Max",
      "lastSeen": 1796469990000,
      "state": "skiing",
      "battery": 71,
      "position": {"t": 1796469989000, "lat": 45.3212, "lon": 6.5412, "alt": 2104.5,
                   "speed": 13.2, "heading": 181, "accuracy": 6, "battery": 71, "state": "skiing"},
      "trail": [{"t": 1796469900000, "lat": 45.33, "lon": 6.54, "state": "lift"}]
    },
    {"id": "0f9e8d7c6b5a", "name": "Sam", "lastSeen": 1796469000000, "state": "unknown", "battery": null, "position": null}
  ]
}
''';

/// The same group from a current server, with everything in use.
const newServerJson = '''
{
  "ok": true,
  "serverTime": 1796470000000,
  "features": ["trail", "stats", "meetup", "status", "invite", "groupname", "statsalone", "something-from-the-future"],
  "group": {"code": "7KQ2-M4XD", "name": "Menuires crew"},
  "meetup": {"lat": 45.2936, "lon": 6.5106, "label": "Masse 1 top", "time": 1796472000000,
             "by": "0f9e8d7c6b5a", "byName": "Sam", "at": 1796469000000, "expiresAt": 1796479800000},
  "members": [
    {
      "id": "a1b2c3d4e5f6",
      "name": "Max",
      "lastSeen": 1796469990000,
      "state": "skiing",
      "battery": 71,
      "position": {"t": 1796469989000, "lat": 45.3212, "lon": 6.5412, "alt": 2104.5,
                   "speed": 13.2, "heading": 181, "accuracy": 6, "battery": 71, "state": "skiing"},
      "stats": {"day": 20261207, "runs": 7, "vertical": 4210, "distance": 23850, "topSpeed": 21.37,
                "at": 1796469990000},
      "status": {"text": "Lunch at Chalet 2000", "at": 1796469000000, "expiresAt": 1796470800000},
      "trail": [{"t": 1796469960000, "lat": 45.325, "lon": 6.541, "state": "skiing"},
                {"t": 1796469900000, "lat": 45.33, "lon": 6.54, "state": "lift"}],
      "futureField": {"anything": [1, 2, 3]}
    },
    {"id": "0f9e8d7c6b5a", "name": "Sam", "lastSeen": 1796469000000, "state": "unknown", "battery": null,
     "position": null, "stats": null, "status": null, "trail": []}
  ]
}
''';

MembersSnapshot parse(String json) => MembersSnapshot.fromJson(jsonDecode(json) as Map<String, dynamic>);

/// The api as it was before FriendsApiV2: what a test double written against
/// the first release looks like (the recorder's tests have one).
class FakeApiV1 implements FriendsApi {
  int attempts = 0;
  final List<List<SharedPosition>> posts = [];

  @override
  Future<MembersSnapshot> postPositions(GroupCredentials c, List<SharedPosition> positions) async {
    attempts++;
    posts.add(List.of(positions));
    return const MembersSnapshot(serverTime: 5000000, members: [GroupMember(id: 'me', name: 'Me')], groupName: 'Crew');
  }

  @override
  Future<MembersSnapshot> getMembers(GroupCredentials c) async {
    attempts++;
    return const MembersSnapshot(serverTime: 5000000, members: [GroupMember(id: 'me', name: 'Me')], groupName: 'Crew');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A little in-memory server speaking the current API. With [features] empty
/// and [legacy] set it behaves like the server from before these features:
/// it ignores stats and trailSince, lists no features and has no meet-up or
/// status routes.
class FakeServer implements FriendsApiV2 {
  bool legacy = false;
  bool offline = false;
  ApiException? failWith;
  int serverTime = 1796470000000;
  Set<String> get features => legacy ? const {} : allFeatures;

  List<GroupMember> members = const [GroupMember(id: 'me', name: 'Me'), GroupMember(id: 'sam', name: 'Sam')];

  /// Trail per member id, with the server time each point arrived at.
  final Map<String, List<(TrailPoint, int)>> trails = {};
  MeetPoint? meetup;
  String groupName = 'Crew';

  int attempts = 0;
  final List<List<SharedPosition>> posts = [];
  final List<SharedDayStats?> postedStats = [];
  final List<({bool trail, int? trailSince})> polls = [];
  final List<String> actions = [];

  /// When set, the next member-list answer waits for it (to overlap requests).
  Completer<void>? holdPoll;

  void addTrail(String id, int t, {int? arrivedAt, Activity activity = Activity.skiing}) {
    trails.putIfAbsent(id, () => []).add((TrailPoint(t: t, lat: 45.3 + t % 1000 / 1e5, lon: 6.5, activity: activity), arrivedAt ?? t));
  }

  void _maybeFail() {
    attempts++;
    if (failWith != null) throw failWith!;
    if (offline) throw const ApiException(null, 'offline', 'No connection');
  }

  MembersSnapshot _snapshot({bool trail = false, int? trailSince}) {
    final since = legacy ? null : trailSince;
    return MembersSnapshot(
      serverTime: serverTime,
      groupName: groupName,
      features: features,
      meetup: legacy || (meetup?.isExpired(serverTime) ?? true) ? null : meetup,
      members: [
        for (final m in members)
          GroupMember(
            id: m.id,
            name: m.name,
            lastSeen: m.lastSeen,
            activity: m.activity,
            battery: m.battery,
            position: m.position,
            stats: legacy ? null : m.stats,
            status: legacy || (m.status?.isExpired(serverTime) ?? true) ? null : m.status,
            trail: !trail
                ? const []
                : [
                    for (final (p, arrived) in trails[m.id] ?? const <(TrailPoint, int)>[])
                      if (since == null || arrived >= since) p,
                  ],
          ),
      ],
    );
  }

  void _update(String id, GroupMember Function(GroupMember m) change) {
    members = [for (final m in members) m.id == id ? change(m) : m];
  }

  @override
  Future<MembersSnapshot> postPositions(GroupCredentials c, List<SharedPosition> positions, {SharedDayStats? stats}) async {
    _maybeFail();
    posts.add(List.of(positions));
    postedStats.add(stats);
    if (stats != null && !legacy) {
      _update(c.memberId, (m) => GroupMember(id: m.id, name: m.name, stats: stats, status: m.status));
    }
    return _snapshot();
  }

  @override
  Future<MembersSnapshot> getMembers(GroupCredentials c, {bool trail = false, int? trailSince}) async {
    _maybeFail();
    polls.add((trail: trail, trailSince: trailSince));
    final snap = _snapshot(trail: trail, trailSince: trailSince);
    final hold = holdPoll;
    if (hold != null) {
      holdPoll = null;
      await hold.future;
    }
    return snap;
  }

  void _route(String name) {
    _maybeFail();
    if (legacy) throw const ApiException(404, 'not_found', 'no such endpoint');
    actions.add(name);
  }

  @override
  Future<MembersSnapshot> setMeetup(GroupCredentials c, {required double lat, required double lon, String? label, int? time}) async {
    _route('setMeetup');
    meetup = MeetPoint(
        lat: lat, lon: lon, label: label, time: time, setById: c.memberId, setByName: 'Me',
        setAt: serverTime, expiresAt: serverTime + 3 * 3600 * 1000);
    return _snapshot();
  }

  @override
  Future<MembersSnapshot> clearMeetup(GroupCredentials c) async {
    _route('clearMeetup');
    meetup = null;
    return _snapshot();
  }

  @override
  Future<MembersSnapshot> setStatus(GroupCredentials c, String text, {int? ttlMinutes}) async {
    _route('setStatus');
    final status = MemberStatus(text: text, setAt: serverTime, expiresAt: serverTime + (ttlMinutes ?? 30) * 60000);
    _update(c.memberId, (m) => GroupMember(id: m.id, name: m.name, stats: m.stats, status: status));
    return _snapshot();
  }

  @override
  Future<MembersSnapshot> clearStatus(GroupCredentials c) async {
    _route('clearStatus');
    _update(c.memberId, (m) => GroupMember(id: m.id, name: m.name, stats: m.stats));
    return _snapshot();
  }

  @override
  Future<MembersSnapshot> putStats(GroupCredentials c, SharedDayStats stats) async {
    _route('putStats');
    _update(c.memberId, (m) => GroupMember(id: m.id, name: m.name, stats: stats, status: m.status));
    return _snapshot();
  }

  @override
  Future<MembersSnapshot> renameGroup(GroupCredentials c, String name) async {
    _route('renameGroup');
    groupName = name.trim();
    return _snapshot();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FixedRandom implements math.Random {
  @override
  double nextDouble() => 0.5;
  @override
  bool nextBool() => false;
  @override
  int nextInt(int max) => 0;
}

void main() {
  group('reading member lists', () {
    test('from the server before these features: nothing is missing, nothing is invented', () {
      final snap = parse(oldServerJson);
      expect(snap.serverTime, 1796470000000);
      expect(snap.groupName, 'Menuires crew');
      expect(snap.features, isEmpty);
      expect(snap.meetup, isNull);
      expect(snap.members.map((m) => m.name), ['Max', 'Sam']);
      final max = snap.members.first;
      expect(max.position!.alt, 2104.5);
      expect(max.battery, 71);
      expect(max.stats, isNull);
      expect(max.status, isNull);
      // The old server did send trails when asked.
      expect(max.trail.single.activity, Activity.lift);
      expect(snap.members.last.position, isNull);
      expect(snap.members.last.trail, isEmpty);
    });

    test('from a current server: trail, stats, status, meet-up and features', () {
      final snap = parse(newServerJson);
      expect(snap.features, containsAll(allFeatures));
      final meet = snap.meetup!;
      expect((meet.lat, meet.lon), (45.2936, 6.5106));
      expect(meet.label, 'Masse 1 top');
      expect(meet.time, 1796472000000);
      expect(meet.timeLocal, DateTime.fromMillisecondsSinceEpoch(1796472000000));
      expect((meet.setById, meet.setByName), ('0f9e8d7c6b5a', 'Sam'));
      expect(meet.setAt, 1796469000000);
      expect(meet.isExpired(1796479799999), isFalse);
      expect(meet.isExpired(1796479800000), isTrue);

      final max = snap.members.first;
      // Trails come out oldest first whatever order they arrived in.
      expect(max.trail.map((p) => p.t), [1796469900000, 1796469960000]);
      expect(max.trail.first.activity, Activity.lift);
      final s = max.stats!;
      expect((s.day, s.runs, s.verticalM, s.distanceM, s.topSpeed, s.updatedAt),
          (20261207, 7, 4210.0, 23850.0, 21.37, 1796469990000));
      expect(max.status!.text, 'Lunch at Chalet 2000');
      expect(max.status!.isExpired(snap.serverTime), isFalse);
      expect(max.status!.isExpired(1796470800000), isTrue);
      final sam = snap.members.last;
      expect((sam.stats, sam.status), (null, null));
      expect(sam.trail, isEmpty);
    });

    test('a new field with an unexpected shape is left out; the rest still reads', () {
      final j = jsonDecode(newServerJson) as Map<String, dynamic>;
      j['features'] = 'all of them';
      j['meetup'] = {'lat': 'north', 'lon': 6.5, 'expiresAt': 1};
      final m = (j['members'] as List).first as Map<String, dynamic>;
      m['stats'] = {'day': 'today', 'runs': 3};
      m['status'] = ['Lunch'];
      m['trail'] = [
        {'t': 1, 'lat': 45.0},
        'nope',
        {'t': 2, 'lat': 45.0, 'lon': 6.0, 'state': 7},
        {'t': double.nan, 'lat': 45.0, 'lon': 6.0},
      ];
      final snap = MembersSnapshot.fromJson(j);
      expect(snap.features, isEmpty);
      expect(snap.meetup, isNull);
      final max = snap.members.first;
      expect(max.name, 'Max');
      expect(max.position, isNotNull);
      expect((max.stats, max.status), (null, null));
      expect(max.trail.map((p) => (p.t, p.activity)), [(2, null)]);

      // Partly filled objects keep what is usable.
      m['stats'] = {'day': 20261207, 'runs': '7', 'vertical': 1200.4};
      m['status'] = {'text': 'Hi', 'expiresAt': 99};
      j['meetup'] = {'lat': 45, 'lon': 6, 'expiresAt': 99, 'label': '', 'time': null};
      final again = MembersSnapshot.fromJson(j);
      final stats = again.members.first.stats!;
      expect((stats.runs, stats.verticalM, stats.distanceM, stats.topSpeed), (null, 1200.4, null, null));
      expect(again.members.first.status!.setAt, 0);
      expect((again.meetup!.label, again.meetup!.time, again.meetup!.setByName), (null, null, '?'));
    });

    test('day stats to send: from a recording, rounded and kept inside what the server accepts', () {
      const day = DayStats(runCount: 7, verticalDescentM: 4210.4, skiDistanceM: 23850.6, topSpeed: 21.3749);
      expect(SharedDayStats.fromDayStats(day, day: 20261207).toJson(),
          {'day': 20261207, 'runs': 7, 'vertical': 4210, 'distance': 23851, 'topSpeed': 21.37});
      expect(SharedDayStats.fromDayStats(DayStats.empty, day: 20261207).toJson(),
          {'day': 20261207, 'runs': 0, 'vertical': 0, 'distance': 0, 'topSpeed': 0.0});
      // Whatever a classifier bug might produce, the request stays valid.
      expect(
          const SharedDayStats(day: 20261207, runs: 5000, verticalM: -3, distanceM: double.infinity, topSpeed: 999).toJson(),
          {'day': 20261207, 'runs': 999, 'vertical': 0, 'topSpeed': 200.0});
      expect(const SharedDayStats(day: 20261207, topSpeed: double.nan).toJson(), {'day': 20261207});
      // What the server stores comes back as the same numbers.
      final back = SharedDayStats.fromJson(SharedDayStats.fromDayStats(day, day: 20261207).toJson())!;
      expect((back.day, back.runs, back.verticalM, back.distanceM, back.topSpeed), (20261207, 7, 4210.0, 23851.0, 21.37));
    });
  });

  group('FriendSyncEngine', () {
    late Directory dir;
    late DateTime now;
    late FakeServer server;

    Future<FriendSyncEngine> engineFor(FriendsApi api, {bool visible = true, bool tracking = false}) async {
      final e = FriendSyncEngine(
        api: api,
        queue: PositionQueue(File('${dir.path}/queue-${identityHashCode(api)}-$visible-$tracking.json')),
        now: () => now,
        random: _FixedRandom(),
      );
      await e.init(creds);
      e.visible = visible;
      e.tracking = tracking;
      return e;
    }

    /// Let time pass on the phone and on the server alike.
    void advance(Duration d) {
      now = now.add(d);
      server.serverTime += d.inMilliseconds;
    }

    SharedPosition fix() => SharedPosition(t: now.millisecondsSinceEpoch, lat: 45.32, lon: 6.54, alt: 2100, activity: Activity.skiing);

    setUp(() {
      dir = Directory.systemTemp.createTempSync('ski-friends-test-');
      now = DateTime.utc(2026, 12, 7, 10);
      server = FakeServer();
    });

    tearDown(() => dir.deleteSync(recursive: true));

    group('trails', () {
      test('are fetched while a screen is visible: all of it once, then only what is new', () async {
        final t0 = server.serverTime;
        server.addTrail('sam', t0 - 120000, activity: Activity.lift);
        server.addTrail('sam', t0 - 60000);
        final e = await engineFor(server);
        await e.tick();
        expect(server.polls.single, (trail: true, trailSince: null));
        final sam = e.members.firstWhere((m) => m.id == 'sam');
        expect(sam.trail.map((p) => p.t), [t0 - 120000, t0 - 60000]);
        expect(sam.trail.first.activity, Activity.lift);
        expect(e.members.first.trail, isEmpty);

        // Next poll: the server is asked for what arrived since the last answer.
        advance(const Duration(seconds: 20));
        server.addTrail('sam', t0 + 15000);
        await e.tick();
        expect(server.polls.last, (trail: true, trailSince: t0));
        expect(e.members.firstWhere((m) => m.id == 'sam').trail.map((p) => p.t), [t0 - 120000, t0 - 60000, t0 + 15000]);

        // Nothing new: the trail we hold stays.
        advance(const Duration(seconds: 20));
        await e.tick();
        expect(server.polls.last.trailSince, t0 + 20000);
        expect(e.members.firstWhere((m) => m.id == 'sam').trail.length, 3);
      });

      test('a backlog uploaded after a dead zone is merged in at the right place', () async {
        final t0 = server.serverTime;
        server.addTrail('sam', t0 - 300000);
        final e = await engineFor(server);
        await e.tick();
        advance(const Duration(seconds: 20));
        // Fixes from before our last poll, arriving only now.
        server.addTrail('sam', t0 - 200000, arrivedAt: server.serverTime);
        server.addTrail('sam', t0 - 100000, arrivedAt: server.serverTime);
        server.addTrail('sam', t0 + 10000, arrivedAt: server.serverTime);
        await e.tick();
        expect(e.members.firstWhere((m) => m.id == 'sam').trail.map((p) => p.t),
            [t0 - 300000, t0 - 200000, t0 - 100000, t0 + 10000]);
      });

      test('points older than 15 minutes age out; a member who left takes the trail along', () async {
        final t0 = server.serverTime;
        server.addTrail('sam', t0 - 14 * 60000);
        server.addTrail('sam', t0 - 60000);
        server.addTrail('me', t0 - 30000);
        final e = await engineFor(server);
        await e.tick();
        expect(e.members.firstWhere((m) => m.id == 'sam').trail.length, 2);
        expect(e.me!.trail.single.t, t0 - 30000);

        advance(const Duration(minutes: 2));
        await e.tick();
        expect(e.members.firstWhere((m) => m.id == 'sam').trail.map((p) => p.t), [t0 - 60000]);

        server.members = const [GroupMember(id: 'me', name: 'Me')];
        advance(const Duration(seconds: 20));
        await e.tick();
        expect(e.members.map((m) => m.id), ['me']);
        // Sam joins again under the same id: no ghost trail from before.
        server.members = const [GroupMember(id: 'me', name: 'Me'), GroupMember(id: 'sam', name: 'Sam')];
        server.trails.remove('sam');
        advance(const Duration(seconds: 20));
        await e.tick();
        expect(e.members.firstWhere((m) => m.id == 'sam').trail, isEmpty);
      });

      test('an old server sends the whole trail every time: merged without duplicates', () async {
        server.legacy = true;
        final t0 = server.serverTime;
        server.addTrail('sam', t0 - 60000);
        final e = await engineFor(server);
        await e.tick();
        advance(const Duration(seconds: 20));
        server.addTrail('sam', t0 + 10000);
        await e.tick();
        advance(const Duration(seconds: 20));
        await e.tick();
        expect(e.members.firstWhere((m) => m.id == 'sam').trail.map((p) => p.t), [t0 - 60000, t0 + 10000]);
        expect(e.online, isTrue);
      });

      test('are not asked for when no screen is visible, and survive answers without them', () async {
        final t0 = server.serverTime;
        server.addTrail('sam', t0 - 60000);
        final e = await engineFor(server, visible: true, tracking: true);
        await e.tick();
        expect(e.members.firstWhere((m) => m.id == 'sam').trail.length, 1);

        // The reply to a position post has no trails: the ones we hold stay on the members.
        advance(const Duration(seconds: 5));
        await e.onPosition(fix());
        expect(server.posts.length, 1);
        expect(e.members.firstWhere((m) => m.id == 'sam').trail.length, 1);

        // Screen closed: polling while tracking carries no trails.
        e.visible = false;
        e.sharingEnabled = false;
        advance(const Duration(seconds: 25));
        await e.tick();
        expect(server.polls.last.trail, isFalse);
        // Back on screen: we ask from where we left off, not from this last answer.
        e.visible = true;
        advance(const Duration(seconds: 25));
        server.addTrail('sam', server.serverTime - 30000, arrivedAt: server.serverTime - 30000);
        await e.tick();
        expect(server.polls.last, (trail: true, trailSince: t0));
        expect(e.members.firstWhere((m) => m.id == 'sam').trail.length, 2);
      });

      test('never more than the cap per member', () async {
        final t0 = server.serverTime;
        for (int i = 0; i < 300; i++) {
          server.addTrail('sam', t0 - 600000 + i * 1000);
        }
        final e = await engineFor(server);
        await e.tick();
        final trail = e.members.firstWhere((m) => m.id == 'sam').trail;
        expect(trail.length, 120);
        expect(trail.last.t, t0 - 600000 + 299000); // the newest are kept
      });
    });

    group('day stats', () {
      test('currentStats is attached to every position post and comes back on the member', () async {
        final e = await engineFor(server, visible: false, tracking: true);
        int runs = 3;
        e.currentStats = () => SharedDayStats(day: 20261207, runs: runs, verticalM: runs * 400.0);
        await e.onPosition(fix());
        expect(server.postedStats.single!.runs, 3);
        expect(e.me!.stats!.verticalM, 1200);

        runs = 4;
        advance(const Duration(seconds: 20));
        await e.onPosition(fix());
        expect(server.postedStats.last!.runs, 4);
        // Heartbeats while standing still carry the stats too.
        advance(const Duration(seconds: 20));
        await e.tick();
        expect(server.posts.length, 3);
        expect(server.postedStats.last!.runs, 4);
      });

      test('no callback, a null result or a throwing callback never stop a position', () async {
        final e = await engineFor(server, visible: false, tracking: true);
        await e.onPosition(fix());
        expect(server.postedStats.single, isNull);

        e.currentStats = () => null;
        advance(const Duration(seconds: 20));
        await e.onPosition(fix());
        e.currentStats = () => throw StateError('classifier exploded');
        advance(const Duration(seconds: 20));
        await e.onPosition(fix());
        expect(server.posts.length, 3);
        expect(server.postedStats, [null, null, null]);
        expect(e.online, isTrue);
      });

      test('if the server refuses the stats, the positions are kept and go out without them', () async {
        final e = await engineFor(server, visible: false, tracking: true);
        e.currentStats = () => const SharedDayStats(day: 20261207, runs: 1);
        server.failWith = const ApiException(400, 'bad_stats', 'day must be a date as yyyymmdd');
        await e.onPosition(fix());
        expect(e.pendingCount, 1, reason: 'a refused summary must not cost the position');

        server.failWith = null;
        advance(const Duration(seconds: 6));
        await e.tick();
        expect(server.posts.length, 1);
        expect(server.postedStats.single, isNull);
        expect(e.pendingCount, 0);
        expect(e.online, isTrue);
        // And it stays that way for this group: no flip-flopping.
        advance(const Duration(seconds: 20));
        await e.onPosition(fix());
        expect(server.postedStats.last, isNull);
      });

      test('an old server ignores the stats: sharing works, members just have none', () async {
        server.legacy = true;
        final e = await engineFor(server, visible: false, tracking: true);
        e.currentStats = () => const SharedDayStats(day: 20261207, runs: 2);
        await e.onPosition(fix());
        expect(server.posts.length, 1);
        expect(e.online, isTrue);
        expect(e.consecutiveFailures, 0);
        expect(e.me!.stats, isNull);
      });
    });

    group('meet-up point', () {
      test('set and clear: one request each, the answer updates the screen at once', () async {
        final e = await engineFor(server);
        await e.tick(); // first sync tells us what the server can do
        expect(e.supports(ServerFeature.meetup), isTrue);
        expect(e.meetup, isNull);
        final before = server.attempts;
        int notified = 0;
        final sub = e.changes.listen((_) => notified++);

        final at = now.add(const Duration(minutes: 30));
        await e.setMeetup(lat: 45.2936, lon: 6.5106, label: 'Masse 1 top', time: at);
        expect(server.attempts, before + 1);
        expect(server.actions, ['setMeetup']);
        final m = e.meetup!;
        expect((m.lat, m.lon, m.label, m.time), (45.2936, 6.5106, 'Masse 1 top', at.millisecondsSinceEpoch));
        expect(m.setById, 'me');
        await Future<void>.delayed(Duration.zero);
        expect(notified, greaterThan(0));

        await e.clearMeetup();
        expect(e.meetup, isNull);
        expect(server.actions, ['setMeetup', 'clearMeetup']);
        expect(server.attempts, before + 2);
        await sub.cancel();
      });

      test('disappears by itself when it expires, judged by the server clock', () async {
        final e = await engineFor(server);
        await e.tick();
        await e.setMeetup(lat: 45.3, lon: 6.5);
        expect(e.meetup, isNotNull);
        // No sync for three hours (phone in a pocket): still not shown past its time.
        now = now.add(const Duration(hours: 3) - const Duration(seconds: 1));
        expect(e.meetup, isNotNull);
        now = now.add(const Duration(seconds: 1));
        expect(e.meetup, isNull);
        expect(e.serverNowMs, server.serverTime + 3 * 3600 * 1000);
      });

      test('a meet-up set by somebody else arrives with the member list', () async {
        final e = await engineFor(server);
        await e.tick();
        server.meetup = MeetPoint(lat: 45.3, lon: 6.5, label: 'Lunch', setById: 'sam', setByName: 'Sam',
            setAt: server.serverTime, expiresAt: server.serverTime + 3600000);
        advance(const Duration(seconds: 20));
        await e.tick();
        expect(e.meetup!.label, 'Lunch');
        expect(e.meetup!.setByName, 'Sam');
        server.meetup = null;
        advance(const Duration(seconds: 20));
        await e.tick();
        expect(e.meetup, isNull);
      });

      test('a failure is thrown to the caller and leaves the sync status alone', () async {
        final e = await engineFor(server);
        await e.tick();
        server.offline = true;
        await expectLater(e.setMeetup(lat: 45.3, lon: 6.5), throwsA(isA<ApiException>().having((x) => x.isTransient, 'transient', isTrue)));
        expect(e.meetup, isNull);
        expect(e.consecutiveFailures, 0);
        expect(e.nextAttemptAt, isNull);
        expect(e.online, isTrue);

        server.offline = false;
        server.failWith = const ApiException(400, 'bad_meetup', 'lat/lon out of range');
        await expectLater(e.setMeetup(lat: 95, lon: 6.5), throwsA(isA<ApiException>().having((x) => x.code, 'code', 'bad_meetup')));
        server.failWith = const ApiException(429, 'rate_limited', 'too many changes');
        await expectLater(e.clearMeetup(), throwsA(isA<ApiException>()));
        expect(e.consecutiveFailures, 0);
        // Nothing was queued for later: the next tick is an ordinary poll.
        server.failWith = null;
        final actions = server.actions.length;
        advance(const Duration(seconds: 20));
        await e.tick();
        expect(server.actions.length, actions);
        expect(e.online, isTrue);
      });

      test('not in a group, or no longer a member: refused without a request', () async {
        final e = await engineFor(server);
        await e.setCredentials(null);
        await expectLater(e.setMeetup(lat: 45.3, lon: 6.5), throwsA(isA<ApiException>().having((x) => x.code, 'code', 'no_group')));
        expect(server.attempts, 0);

        await e.setCredentials(creds);
        await e.tick();
        server.failWith = const ApiException(403, 'member_gone', 'unknown member');
        await expectLater(e.setMeetup(lat: 45.3, lon: 6.5), throwsA(isA<ApiException>().having((x) => x.isMemberGone, 'gone', isTrue)));
        expect(e.membershipLost, isTrue);
        final attempts = server.attempts;
        await expectLater(e.clearMeetup(), throwsA(isA<ApiException>()));
        expect(server.attempts, attempts);
      });

      test('a member list that was requested before our change does not undo it on screen', () async {
        final e = await engineFor(server);
        await e.tick();
        advance(const Duration(seconds: 20));
        // A poll is under way (slow network)...
        final hold = Completer<void>();
        server.holdPoll = hold;
        final poll = e.tick();
        await Future<void>.delayed(Duration.zero);
        // ...when the user sets a meet-up, which is answered first.
        await e.setMeetup(lat: 45.3, lon: 6.5, label: 'Here');
        expect(e.meetup!.label, 'Here');
        hold.complete();
        await poll;
        expect(e.meetup?.label, 'Here', reason: 'the stale answer must not make the meet-up flicker away');
        expect(e.online, isTrue);
        // The next regular poll is authoritative again.
        advance(const Duration(seconds: 20));
        await e.tick();
        expect(e.meetup!.label, 'Here');
      });
    });

    group('quick status', () {
      test('set, shown on our member, expires by the server clock, clear', () async {
        final e = await engineFor(server);
        await e.tick();
        expect(e.supports(ServerFeature.status), isTrue);
        await e.setStatus('Lunch at Chalet 2000');
        expect(e.statusOf(e.me!)!.text, 'Lunch at Chalet 2000');
        expect(e.statusOf(e.members.last), isNull);

        now = now.add(const Duration(minutes: 30));
        expect(e.statusOf(e.me!), isNull, reason: 'expired, even though no sync has removed it yet');
        expect(e.me!.status, isNotNull);

        now = now.subtract(const Duration(minutes: 30));
        await e.setStatus('Heading down', ttl: const Duration(minutes: 5));
        expect(e.me!.status!.expiresAt - e.me!.status!.setAt, 5 * 60000);
        await e.clearStatus();
        expect(e.statusOf(e.me!), isNull);
        expect(server.actions, ['setStatus', 'setStatus', 'clearStatus']);
      });

      test('the lifetime is kept within what the server accepts', () async {
        final e = await engineFor(server);
        await e.tick();
        await e.setStatus('A', ttl: const Duration(seconds: 5));
        expect(e.me!.status!.expiresAt - e.me!.status!.setAt, 60000);
        await e.setStatus('B', ttl: const Duration(days: 2));
        expect(e.me!.status!.expiresAt - e.me!.status!.setAt, 240 * 60000);
      });
    });

    group('group name', () {
      test('a rename by anyone is adopted from the next answer and handed on to be stored', () async {
        final e = await engineFor(server);
        final stored = <GroupCredentials>[];
        e.onCredentialsChanged = stored.add;
        await e.tick();
        expect(e.groupName, 'Crew');
        expect(stored, isEmpty, reason: 'nothing changed');

        // Someone else renames it: nothing to do here but the usual poll.
        server.groupName = 'Val Thorens 2027';
        advance(const Duration(seconds: 20));
        await e.tick();
        expect(e.groupName, 'Val Thorens 2027');
        expect(e.credentials!.groupName, 'Val Thorens 2027');
        expect(stored.single.groupName, 'Val Thorens 2027');
        // Only the name: the membership is the same one.
        final c = stored.single;
        expect((c.serverUrl, c.code, c.groupToken, c.memberId, c.memberSecret),
            (creds.serverUrl, creds.code, creds.groupToken, creds.memberId, creds.memberSecret));
        expect(GroupCredentials.fromJson(c.toJson())!.groupName, 'Val Thorens 2027');
        expect(e.membershipLost, isFalse);
        expect(e.lastSyncAt, isNotNull);

        // The next answers repeat it: stored once.
        advance(const Duration(seconds: 20));
        await e.tick();
        expect(stored, hasLength(1));
      });

      test('not recording: the day goes on its own, once, and again when it changes', () async {
        final e = await engineFor(server);
        var runs = 0;
        e.currentStats = () => SharedDayStats(day: 20270115, runs: runs, verticalM: 700.0 * runs, topSpeed: 20);
        await e.tick();
        expect(server.actions.where((a) => a == 'putStats'), isEmpty, reason: 'nothing skied');

        runs = 6;
        advance(const Duration(seconds: 20));
        await e.tick();
        expect(server.actions.where((a) => a == 'putStats'), hasLength(1));
        expect(e.members.firstWhere((m) => m.id == creds.memberId).stats!.runs, 6);

        // The group has it: plain polls from here.
        advance(const Duration(seconds: 20));
        await e.tick();
        expect(server.actions.where((a) => a == 'putStats'), hasLength(1));

        runs = 7;
        advance(const Duration(seconds: 20));
        await e.tick();
        expect(server.actions.where((a) => a == 'putStats'), hasLength(2));

        // While recording the numbers ride with the positions, not alone.
        e.tracking = true;
        runs = 8;
        advance(const Duration(seconds: 20));
        await e.tick();
        expect(server.actions.where((a) => a == 'putStats'), hasLength(2));
      });

      test('renaming it ourselves: one request, and the answer brings the new name', () async {
        final e = await engineFor(server);
        final stored = <GroupCredentials>[];
        e.onCredentialsChanged = stored.add;
        await e.tick();
        expect(e.supports(ServerFeature.groupName), isTrue);
        await e.renameGroup('Les Menuires');
        expect(server.actions, ['renameGroup']);
        expect(e.groupName, 'Les Menuires');
        expect(stored.single.groupName, 'Les Menuires');
      });

      test('a blank name from the server is not adopted', () async {
        final e = await engineFor(server);
        await e.tick();
        server.groupName = '  ';
        advance(const Duration(seconds: 20));
        await e.tick();
        expect(e.credentials!.groupName, 'Crew');
      });

      test('an older server: not offered, and a try says so once', () async {
        server.legacy = true;
        final e = await engineFor(server);
        await e.tick();
        expect(e.supports(ServerFeature.groupName), isFalse);
        final before = server.attempts;
        await expectLater(e.renameGroup('X'), throwsA(isA<ApiException>().having((x) => x.code, 'code', 'unsupported')));
        await expectLater(e.renameGroup('X'), throwsA(isA<ApiException>().having((x) => x.code, 'code', 'unsupported')));
        expect(server.attempts, before + 1);
        expect(e.credentials!.groupName, 'Crew');
        expect(e.online, isTrue);
      });
    });

    group('against a server from before these features', () {
      setUp(() => server.legacy = true);

      test('features are quietly absent: nothing is supported, nothing is shown, nothing fails', () async {
        final e = await engineFor(server, tracking: true);
        e.currentStats = () => const SharedDayStats(day: 20261207, runs: 2);
        await e.onPosition(fix());
        for (int i = 0; i < 120; i++) {
          advance(const Duration(seconds: 1));
          await e.onPosition(fix());
          if (i % 5 == 0) await e.tick();
        }
        expect(e.online, isTrue);
        expect(e.consecutiveFailures, 0);
        expect(e.lastError, isNull);
        expect(e.serverFeatures, isEmpty);
        for (final f in allFeatures) {
          expect(e.supports(f), isFalse, reason: f);
        }
        expect(e.meetup, isNull);
        expect(e.members.every((m) => m.stats == null && m.status == null), isTrue);
        // The usual rhythm, no more: one request every 20 s.
        expect(server.attempts, inInclusiveRange(6, 8));
      });

      test('calling a missing route anyway: one clear error, remembered, no retry, sync unharmed', () async {
        final e = await engineFor(server);
        await e.tick();
        final before = server.attempts;
        Matcher unsupported() => throwsA(isA<ApiException>()
            .having((x) => x.code, 'code', 'unsupported')
            .having((x) => x.isUnsupported, 'isUnsupported', isTrue)
            .having((x) => x.isTransient, 'isTransient', isFalse)
            .having((x) => x.message, 'message', contains('does not support')));
        await expectLater(e.setMeetup(lat: 45.3, lon: 6.5), unsupported());
        expect(server.attempts, before + 1);
        // Asked once; after that the engine answers by itself.
        await expectLater(e.setMeetup(lat: 45.3, lon: 6.5), unsupported());
        await expectLater(e.clearMeetup(), unsupported());
        expect(server.attempts, before + 1);
        await expectLater(e.setStatus('Lunch'), unsupported());
        await expectLater(e.clearStatus(), unsupported());
        expect(server.attempts, before + 2);

        expect(e.online, isTrue);
        expect(e.consecutiveFailures, 0);
        expect(e.nextAttemptAt, isNull);
        expect(e.membershipLost, isFalse);
        // Polling goes on exactly as before: no storm, no backoff.
        final attempts = server.attempts;
        for (int i = 0; i < 60; i++) {
          advance(const Duration(seconds: 1));
          await e.tick();
        }
        expect(server.attempts - attempts, 3);
      });

      test('after the server is updated the features appear by themselves', () async {
        final e = await engineFor(server);
        await e.tick();
        expect(e.supports(ServerFeature.meetup), isFalse);
        server.legacy = false;
        advance(const Duration(seconds: 20));
        await e.tick();
        expect(e.supports(ServerFeature.meetup), isTrue);
        expect(e.supports(ServerFeature.invite), isTrue);
        await e.setMeetup(lat: 45.3, lon: 6.5);
        expect(e.meetup, isNotNull);
      });
    });

    test('an api written against the first release still drives the engine', () async {
      final api = FakeApiV1();
      final e = await engineFor(api, tracking: true);
      e.currentStats = () => const SharedDayStats(day: 20261207, runs: 2);
      await e.onPosition(fix());
      advance(const Duration(seconds: 25));
      await e.tick();
      expect(api.posts.length, 2);
      expect(e.online, isTrue);
      expect(e.supports(ServerFeature.meetup), isFalse);
      final attempts = api.attempts;
      await expectLater(e.setMeetup(lat: 45.3, lon: 6.5), throwsA(isA<ApiException>().having((x) => x.code, 'code', 'unsupported')));
      await expectLater(e.setStatus('Hi'), throwsA(isA<ApiException>()));
      expect(api.attempts, attempts);
      expect(e.online, isTrue);
    });

    test('nothing is supported before the first sync; leaving the group forgets everything', () async {
      final t0 = server.serverTime;
      server.addTrail('sam', t0 - 60000);
      final e = await engineFor(server);
      expect(e.supports(ServerFeature.meetup), isFalse);
      expect(e.serverNowMs, isNull);
      expect(e.me, isNull);
      await e.tick();
      await e.setMeetup(lat: 45.3, lon: 6.5);
      expect(e.supports(ServerFeature.invite), isTrue);
      expect(e.me!.name, 'Me');

      await e.setCredentials(null);
      expect(e.meetup, isNull);
      expect(e.members, isEmpty);
      expect(e.serverFeatures, isEmpty);
      expect(e.supports(ServerFeature.meetup), isFalse);

      // A different group: trails start from scratch (no trailSince from the old one).
      await e.setCredentials(const GroupCredentials(
          serverUrl: 'https://example.invalid', code: 'ZZZZ-ZZZZ', groupName: 'Other', groupToken: 'gt2', memberId: 'me', memberSecret: 'ms2'));
      server.meetup = null;
      server.trails.clear();
      advance(const Duration(seconds: 20));
      await e.tick();
      expect(server.polls.last, (trail: true, trailSince: null));
      // A member with the same id there does not inherit the trail from here.
      expect(e.members.firstWhere((m) => m.id == 'sam').trail, isEmpty);
    });

    test('an answer that arrives after we switched group is dropped', () async {
      final e = await engineFor(server);
      final hold = Completer<void>();
      server.holdPoll = hold;
      final poll = e.tick();
      await Future<void>.delayed(Duration.zero);
      await e.setCredentials(const GroupCredentials(
          serverUrl: 'https://example.invalid', code: 'ZZZZ-ZZZZ', groupName: 'Other', groupToken: 'gt2', memberId: 'me2', memberSecret: 'ms2'));
      hold.complete();
      await poll;
      expect(e.members, isEmpty, reason: "the old group's members must not show up in the new one");
      expect(e.lastSyncAt, isNull);
    });
  });
}

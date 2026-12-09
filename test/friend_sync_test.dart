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

class FakeApi implements FriendsApi {
  bool offline = false;
  ApiException? failWith;
  final List<List<SharedPosition>> posts = [];
  int polls = 0;
  int attempts = 0;
  int serverTime = 5000000;
  List<GroupMember> members = const [
    GroupMember(id: 'me', name: 'Me'),
    GroupMember(id: 'sam', name: 'Sam', lastSeen: 4940000, activity: Activity.lift),
  ];

  void _maybeFail() {
    attempts++;
    if (failWith != null) throw failWith!;
    if (offline) throw const ApiException(null, 'offline', 'No connection');
  }

  @override
  Future<MembersSnapshot> postPositions(GroupCredentials c, List<SharedPosition> positions) async {
    _maybeFail();
    posts.add(List.of(positions));
    return MembersSnapshot(serverTime: serverTime, members: members, groupName: 'Crew');
  }

  @override
  Future<MembersSnapshot> getMembers(GroupCredentials c) async {
    _maybeFail();
    polls++;
    return MembersSnapshot(serverTime: serverTime, members: members, groupName: 'Crew');
  }

  @override
  Future<GroupCredentials> createGroup({required String serverUrl, required String name, String? groupName}) async => creds;
  @override
  Future<GroupCredentials> joinGroup({required String serverUrl, required String code, required String name}) async => creds;
  @override
  Future<void> rename(GroupCredentials c, String name) async {}
  @override
  Future<void> leave(GroupCredentials c) async {}
}

class _FixedRandom implements math.Random {
  @override
  double nextDouble() => 0.5; // jitter factor exactly 1.0
  @override
  bool nextBool() => false;
  @override
  int nextInt(int max) => 0;
}

void main() {
  late Directory dir;
  late File file;
  late DateTime now;
  late FakeApi api;

  SharedPosition fix([int? t]) => SharedPosition(
        t: t ?? now.millisecondsSinceEpoch,
        lat: 45.32,
        lon: 6.54,
        alt: 2100,
        speed: 12,
        activity: Activity.skiing,
      );

  Future<FriendSyncEngine> engine({SyncConfig config = const SyncConfig()}) async {
    final e = FriendSyncEngine(
      api: api,
      queue: PositionQueue(file),
      config: config,
      now: () => now,
      random: _FixedRandom(),
    );
    await e.init(creds);
    e.tracking = true;
    return e;
  }

  void advance(Duration d) => now = now.add(d);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ski-sync-test-');
    file = File('${dir.path}/queue.json');
    now = DateTime.utc(2026, 12, 7, 10);
    api = FakeApi();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  group('PositionQueue', () {
    test('persists across instances, keeps order, de-duplicates and caps length', () async {
      final q = PositionQueue(file, maxLength: 5);
      await q.load();
      for (final t in [3000, 1000, 2000, 2000]) {
        await q.add(fix(t));
      }
      expect(q.items.map((p) => p.t), [1000, 2000, 3000]);

      final q2 = PositionQueue(file, maxLength: 5);
      await q2.load();
      expect(q2.items.map((p) => p.t), [1000, 2000, 3000]);
      expect(q2.items.first.activity, Activity.skiing);
      expect(q2.items.first.alt, 2100);

      for (int t = 4000; t <= 9000; t += 1000) {
        await q2.add(fix(t));
      }
      expect(q2.items.map((p) => p.t), [5000, 6000, 7000, 8000, 9000]);
      expect(q2.latest(2).map((p) => p.t), [8000, 9000]);
      await q2.removeUpTo(7000);
      expect(PositionQueue(file).length, 0); // not loaded yet
      final q3 = PositionQueue(file);
      await q3.load();
      expect(q3.items.map((p) => p.t), [8000, 9000]);
      await q3.dropOlderThan(100000);
      expect(q3.items.map((p) => p.t), [9000]); // newest always survives
      await q3.clear();
      final q4 = PositionQueue(file);
      await q4.load();
      expect(q4.isEmpty, isTrue);
    });

    test('a corrupt or foreign file is treated as empty', () async {
      file.writeAsStringSync('{"not": "a list"');
      final q = PositionQueue(file);
      await q.load();
      expect(q.isEmpty, isTrue);
      await q.add(fix(1));
      expect(jsonDecode(file.readAsStringSync()), isList);
    });
  });

  group('FriendSyncEngine', () {
    test('shares only when in a group, sharing is on and tracking', () async {
      final e = await engine();
      e.tracking = false;
      await e.onPosition(fix());
      expect(api.posts, isEmpty);

      e.tracking = true;
      await e.setSharingEnabled(false);
      await e.onPosition(fix());
      expect(api.posts, isEmpty);

      await e.setSharingEnabled(true);
      await e.setCredentials(null);
      await e.onPosition(fix());
      await e.tick();
      expect(api.attempts, 0);

      await e.setCredentials(creds);
      await e.onPosition(fix());
      expect(api.posts.length, 1);
      expect(e.online, isTrue);
      expect(e.members.length, 2);
    });

    test('throttles to one position per 20 s, 60 s on low battery', () async {
      final e = await engine();
      for (int i = 0; i < 60; i++) {
        await e.onPosition(fix());
        advance(const Duration(seconds: 1));
      }
      expect(api.posts.length, 3); // t = 0, 20, 40 s
      expect(api.posts.every((b) => b.length == 1), isTrue);

      e.batteryPercent = 15;
      api.posts.clear();
      for (int i = 0; i < 180; i++) {
        await e.onPosition(fix());
        advance(const Duration(seconds: 1));
      }
      expect(api.posts.length, 3); // every 60 s
      expect(api.posts.last.single.battery, 15);
      expect(e.currentShareInterval, const Duration(seconds: 60));
    });

    test('offline: queue persists, backs off, then flushes only the latest few', () async {
      var e = await engine();
      api.offline = true;
      // 10 minutes without signal, one fix per second.
      for (int i = 0; i < 600; i++) {
        await e.onPosition(fix());
        await e.tick();
        advance(const Duration(seconds: 1));
      }
      expect(api.posts, isEmpty);
      expect(e.online, isFalse);
      expect(e.lastError, contains('No connection'));
      expect(e.pendingCount, 30); // 600 s / 20 s
      // Backoff: 5, 10, 20, 40, 80, 160, 300 s ... not one attempt per fix.
      expect(api.attempts, inInclusiveRange(6, 9));
      expect(e.consecutiveFailures, api.attempts);

      // The app is killed while offline. A new engine picks the queue up from disk.
      final onDisk = jsonDecode(file.readAsStringSync()) as List;
      expect(onDisk.length, 30);
      e = await engine();
      expect(e.pendingCount, 30);

      // Signal returns.
      api.offline = false;
      api.attempts = 0;
      await e.tick();
      expect(api.attempts, 1);
      expect(api.posts.length, 1);
      // Only the newest 5 are sent, oldest first, and the rest are dropped: no flood.
      expect(api.posts.single.length, 5);
      final ts = api.posts.single.map((p) => p.t).toList();
      expect(ts, List.of(ts)..sort());
      expect(ts.last, (onDisk.last as Map)['t']);
      expect(e.pendingCount, 0);
      expect(jsonDecode(file.readAsStringSync()), isEmpty);
      expect(e.online, isTrue);
      expect(e.lastSyncAt, now);

      // Nothing more to send: further ticks only poll, at the poll interval.
      for (int i = 0; i < 60; i++) {
        advance(const Duration(seconds: 1));
        await e.tick();
      }
      expect(api.posts.length, 1); // no new fix since the restart, so nothing new to share
      expect(api.polls, 3);
    });

    test('backoff grows exponentially, is capped, and resets on success', () async {
      final e = await engine();
      api.offline = true;
      await e.onPosition(fix());
      final delays = <int>[];
      for (int i = 0; i < 9; i++) {
        delays.add(e.nextAttemptAt!.difference(now).inSeconds);
        // Ticking before the deadline does not hit the network.
        final before = api.attempts;
        advance(e.nextAttemptAt!.difference(now) - const Duration(seconds: 1));
        await e.tick();
        expect(api.attempts, before);
        advance(const Duration(seconds: 1));
        await e.tick();
        expect(api.attempts, before + 1);
      }
      expect(delays, [5, 10, 20, 40, 80, 160, 300, 300, 300]);

      // syncNow ignores the backoff, but not the floor between two requests.
      final before = api.attempts;
      await e.syncNow();
      expect(api.attempts, before);
      advance(const Duration(seconds: 3));
      await e.syncNow();
      expect(api.attempts, before + 1);

      api.offline = false;
      advance(const Duration(seconds: 3));
      await e.syncNow();
      expect(e.consecutiveFailures, 0);
      expect(e.nextAttemptAt, isNull);
      expect(e.online, isTrue);
    });

    test('stale queued positions are dropped but the newest is always sent', () async {
      final e = await engine();
      api.offline = true;
      await e.onPosition(fix());
      advance(const Duration(seconds: 30));
      await e.onPosition(fix());
      final newest = now.millisecondsSinceEpoch;
      // An hour in a tunnel-like dead zone with no new fixes and no ticks.
      advance(const Duration(hours: 1));
      api.offline = false;
      e.tracking = false; // recording was stopped meanwhile
      await e.syncNow();
      expect(api.posts.single.map((p) => p.t), [newest]);
      expect(e.pendingCount, 0);
    });

    test('heartbeat while stationary re-sends the last fix with the current state', () async {
      final e = await engine();
      e.currentActivity = () => Activity.idle;
      e.batteryPercent = 64;
      await e.onPosition(fix());
      final t = api.posts.single.single.t;
      // No more GPS fixes (standing still): only ticks.
      for (int i = 0; i < 65; i++) {
        advance(const Duration(seconds: 1));
        await e.tick();
      }
      expect(api.posts.length, 4); // initial + heartbeats at 20, 40, 60 s
      final hb = api.posts.last.single;
      expect(hb.t, t); // same fix time: the server keeps the position, refreshes last-seen
      expect(hb.activity, Activity.idle);
      expect(hb.battery, 64);
    });

    test('polls members every 20 s while visible and not tracking; not at all when hidden', () async {
      final e = await engine();
      e.tracking = false;
      e.visible = false;
      for (int i = 0; i < 60; i++) {
        await e.tick();
        advance(const Duration(seconds: 1));
      }
      expect(api.attempts, 0);

      e.visible = true;
      for (int i = 0; i < 60; i++) {
        await e.tick();
        advance(const Duration(seconds: 1));
      }
      expect(api.polls, 3);
      expect(api.posts, isEmpty);
      expect(e.members.map((m) => m.name), ['Me', 'Sam']);
    });

    test('last-seen age uses the server clock plus local time since the sync', () async {
      final e = await engine();
      e.visible = true;
      await e.tick();
      final sam = e.members.firstWhere((m) => m.id == 'sam');
      expect(e.lastSeenAgeMs(sam), 60000); // serverTime 5,000,000 - lastSeen 4,940,000
      advance(const Duration(seconds: 45));
      expect(e.lastSeenAgeMs(sam), 105000);
      expect(e.lastSeenAgeMs(e.members.first), isNull); // never seen
    });

    test('member_gone stops syncing until the user re-joins', () async {
      final e = await engine();
      api.failWith = const ApiException(403, 'member_gone', 'unknown member');
      await e.onPosition(fix());
      expect(e.membershipLost, isTrue);
      expect(e.pendingCount, 0);
      final attempts = api.attempts;
      advance(const Duration(minutes: 10));
      await e.onPosition(fix());
      await e.tick();
      await e.syncNow();
      expect(api.attempts, attempts);

      api.failWith = null;
      await e.setCredentials(const GroupCredentials(
        serverUrl: 'https://example.invalid',
        code: 'ABCD-EFGH',
        groupName: 'Crew',
        groupToken: 'gt',
        memberId: 'me2',
        memberSecret: 'ms2',
      ));
      expect(e.membershipLost, isFalse);
      await e.onPosition(fix());
      expect(api.posts.length, 1);
    });

    test('a rejected batch (400) is dropped instead of retried forever; 429/5xx are retried', () async {
      final e = await engine();
      api.failWith = const ApiException(400, 'bad_position', 'lat/lon out of range');
      await e.onPosition(fix());
      expect(e.pendingCount, 0);

      api.failWith = const ApiException(429, 'rate_limited', 'slow down');
      advance(const Duration(minutes: 6));
      await e.onPosition(fix());
      expect(e.pendingCount, 1);
      api.failWith = const ApiException(503, 'http_503', 'bad gateway');
      advance(const Duration(minutes: 6));
      await e.tick();
      expect(e.pendingCount, greaterThanOrEqualTo(1));
      api.failWith = null;
      advance(const Duration(minutes: 6));
      await e.tick();
      expect(e.pendingCount, 0);
      expect(e.online, isTrue);
    });

    test('changes stream fires on updates', () async {
      final e = await engine();
      int events = 0;
      final sub = e.changes.listen((_) => events++);
      await e.onPosition(fix());
      await Future<void>.delayed(Duration.zero);
      expect(events, greaterThan(0));
      await sub.cancel();
      e.dispose();
    });
  });

  test('server URL normalisation', () {
    expect(normaliseServerUrl(' ski-tracker.maxkendall.com/ '), 'https://ski-tracker.maxkendall.com');
    expect(normaliseServerUrl('http://127.0.0.1:3077//'), 'http://127.0.0.1:3077');
    expect(normaliseServerUrl('https://ski-tracker.maxkendall.com'), 'https://ski-tracker.maxkendall.com');
  });

  test('request rate stays tiny: never two requests within 3 s, even flushing after an hour offline', () async {
    final times = <DateTime>[];
    final e = await engine();
    e.visible = true; // worst case: sharing and the member list on screen
    Future<void> second() async {
      final before = api.attempts;
      await e.onPosition(fix()); // a fix every second
      if (now.second % 5 == 0) await e.tick();
      if (api.attempts > before) {
        expect(api.attempts, before + 1, reason: 'more than one request in one second');
        times.add(now);
      }
      advance(const Duration(seconds: 1));
    }

    for (int i = 0; i < 300; i++) {
      await second();
    }
    api.offline = true;
    for (int i = 0; i < 3600; i++) {
      await second();
    }
    final offlineAttempts = times.length;
    api.offline = false;
    final back = now;
    for (int i = 0; i < 600; i++) {
      await second();
    }
    for (int i = 1; i < times.length; i++) {
      expect(times[i].difference(times[i - 1]), greaterThanOrEqualTo(const Duration(seconds: 3)));
    }
    // Coming back online: the backlog goes out as one small request, then the
    // normal rhythm (one every 20 s) resumes.
    final after = times.where((t) => !t.isBefore(back)).length;
    expect(after, lessThanOrEqualTo(600 ~/ 20 + 2));
    expect(api.posts.every((p) => p.length <= 5), isTrue);
    expect(e.pendingCount, lessThanOrEqualTo(1));
    // Offline for an hour costs a handful of attempts thanks to the backoff.
    expect(offlineAttempts, lessThan(300 ~/ 20 + 40));
  });
}

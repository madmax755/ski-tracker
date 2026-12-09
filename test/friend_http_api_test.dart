// What HttpFriendsApi puts on the wire for the newer calls, and how it reads
// the answers of an old and a new server.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:skitracker/core/friends/api.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/core/motion_classifier.dart';

const creds = GroupCredentials(
  serverUrl: 'https://ski.example',
  code: '7KQ2-M4XD',
  groupName: 'Crew',
  groupToken: 'group-token',
  memberId: 'a1b2c3d4e5f6',
  memberSecret: 'member-secret',
);

const membersJson = '{"ok":true,"serverTime":1796470000000,"features":["trail","stats","meetup","status","invite"],'
    '"group":{"code":"7KQ2-M4XD","name":"Crew"},"meetup":null,"members":[]}';

void main() {
  late List<http.Request> requests;
  late http.Response Function(http.Request) answer;
  late HttpFriendsApi api;

  setUp(() {
    requests = [];
    answer = (_) => http.Response(membersJson, 200, headers: {'content-type': 'application/json; charset=utf-8'});
    api = HttpFriendsApi(client: MockClient((r) async {
      requests.add(r);
      return answer(r);
    }));
  });

  Map<String, dynamic> body(http.Request r) => jsonDecode(r.body) as Map<String, dynamic>;

  const member = 'https://ski.example/api/groups/7KQ2-M4XD/members/a1b2c3d4e5f6';

  test('positions: unchanged without stats, one extra "stats" object with them', () async {
    const p = SharedPosition(t: 1796469989000, lat: 45.3212, lon: 6.5412, alt: 2104.5, activity: Activity.skiing, battery: 71);
    await api.postPositions(creds, [p]);
    final plain = requests.single;
    expect(plain.method, 'POST');
    expect(plain.url.toString(), '$member/positions');
    expect(plain.headers['Authorization'], 'Bearer group-token');
    expect(plain.headers['X-Member-Secret'], 'member-secret');
    // Exactly what the first release sent: one key, nothing new.
    expect(body(plain), {
      'positions': [
        {'t': 1796469989000, 'lat': 45.3212, 'lon': 6.5412, 'alt': 2104.5, 'state': 'skiing', 'battery': 71},
      ],
    });

    await api.postPositions(creds, [p], stats: const SharedDayStats(day: 20261207, runs: 7, verticalM: 4210, distanceM: 23850, topSpeed: 21.37));
    expect(body(requests.last)['stats'], {'day': 20261207, 'runs': 7, 'vertical': 4210, 'distance': 23850, 'topSpeed': 21.37});
    expect(body(requests.last)['positions'], body(plain)['positions']);
  });

  test('member list: plain, with trails, with trails since', () async {
    final snap = await api.getMembers(creds);
    expect(requests.last.method, 'GET');
    expect(requests.last.url.toString(), 'https://ski.example/api/groups/7KQ2-M4XD/members');
    expect(requests.last.headers.containsKey('X-Member-Secret'), isFalse);
    expect(snap.features, contains('meetup'));

    await api.getMembers(creds, trail: true);
    expect(requests.last.url.toString(), 'https://ski.example/api/groups/7KQ2-M4XD/members?trail=1');
    await api.getMembers(creds, trail: true, trailSince: 1796470000000);
    expect(requests.last.url.query, 'trail=1&trailSince=1796470000000');
    // "since" without trails means nothing, so it is not sent.
    await api.getMembers(creds, trailSince: 5);
    expect(requests.last.url.hasQuery, isFalse);
  });

  test('group name: PUT as this member, and the answer is a member list', () async {
    final snap = await api.renameGroup(creds, '  Val Thorens 2027 ');
    expect(requests.last.method, 'PUT');
    expect(requests.last.url.toString(), '$member/groupname');
    expect(requests.last.headers['Authorization'], 'Bearer group-token');
    expect(requests.last.headers['X-Member-Secret'], 'member-secret');
    expect(body(requests.last), {'groupName': 'Val Thorens 2027'});
    expect(snap.groupName, 'Crew');

    // An older server has no such route: told apart as "not supported here".
    answer = (_) => http.Response('{"error":"not_found","message":"no such endpoint"}', 404);
    await expectLater(api.renameGroup(creds, 'X'), throwsA(isA<ApiException>().having((e) => e.isUnsupported, 'isUnsupported', isTrue)));
  });

  test('meet-up: PUT with lat/lon and only the optional parts that were given; DELETE to clear', () async {
    await api.setMeetup(creds, lat: 45.2936, lon: 6.5106, label: '  Masse 1 top ', time: 1796472000000);
    expect(requests.last.method, 'PUT');
    expect(requests.last.url.toString(), '$member/meetup');
    expect(requests.last.headers['X-Member-Secret'], 'member-secret');
    expect(body(requests.last), {'lat': 45.2936, 'lon': 6.5106, 'label': 'Masse 1 top', 'time': 1796472000000});

    await api.setMeetup(creds, lat: 45.3, lon: 6.5, label: '   ');
    expect(body(requests.last), {'lat': 45.3, 'lon': 6.5});

    await api.clearMeetup(creds);
    expect(requests.last.method, 'DELETE');
    expect(requests.last.url.toString(), '$member/meetup');
    expect(requests.last.body, isEmpty);
    expect(requests.last.headers['Authorization'], 'Bearer group-token');
  });

  test('status: PUT text with an optional lifetime; DELETE to clear', () async {
    await api.setStatus(creds, 'Lunch at Chalet 2000');
    expect(requests.last.method, 'PUT');
    expect(requests.last.url.toString(), '$member/status');
    expect(body(requests.last), {'text': 'Lunch at Chalet 2000'});
    await api.setStatus(creds, 'Heading down', ttlMinutes: 10);
    expect(body(requests.last), {'text': 'Heading down', 'ttlMin': 10});
    await api.clearStatus(creds);
    expect((requests.last.method, requests.last.url.toString()), ('DELETE', '$member/status'));
  });

  test('the answer to a write is read as a member list, meet-up included', () async {
    answer = (_) => http.Response(
        '{"ok":true,"serverTime":5,"features":["meetup"],"group":{"code":"7KQ2-M4XD","name":"Crew"},'
        '"meetup":{"lat":45.3,"lon":6.5,"label":"Bar","time":null,"by":"a1b2c3d4e5f6","byName":"Max","at":5,"expiresAt":10800005},'
        '"members":[{"id":"a1b2c3d4e5f6","name":"Max","lastSeen":5,"state":"idle","battery":null,"position":null,"stats":null,'
        '"status":{"text":"Hi","at":5,"expiresAt":1800005}}]}',
        200);
    final snap = await api.setMeetup(creds, lat: 45.3, lon: 6.5, label: 'Bar');
    expect(snap.meetup!.label, 'Bar');
    expect(snap.meetup!.setByName, 'Max');
    expect(snap.members.single.status!.text, 'Hi');
  });

  group('errors', () {
    Future<ApiException> failure(Future<void> Function() call) async {
      try {
        await call();
      } on ApiException catch (e) {
        return e;
      }
      fail('no ApiException');
    }

    test('an old server has no such route: recognised as unsupported, not worth a retry', () async {
      // What the server from before these features answers, byte for byte.
      answer = (_) => http.Response('{"error":"not_found","message":"no such endpoint"}', 404);
      for (final call in <Future<void> Function()>[
        () => api.setMeetup(creds, lat: 45.3, lon: 6.5),
        () => api.clearMeetup(creds),
        () => api.setStatus(creds, 'Hi'),
        () => api.clearStatus(creds),
      ]) {
        final e = await failure(call);
        expect(e.isUnsupported, isTrue);
        expect(e.isTransient, isFalse);
        expect(e.isMemberGone, isFalse);
      }
      // A proxy in front of it that answers by itself, without JSON.
      answer = (_) => http.Response('<html>404 Not Found</html>', 404);
      expect((await failure(() => api.clearMeetup(creds))).isUnsupported, isTrue);
      answer = (_) => http.Response('<html>405 Not Allowed</html>', 405);
      expect((await failure(() => api.setStatus(creds, 'Hi'))).isUnsupported, isTrue);
    });

    test('other refusals are not mistaken for an old server', () async {
      final cases = {
        '{"error":"member_gone","message":"unknown member or wrong member secret"}': 403,
        '{"error":"forbidden","message":"unknown group or wrong group token"}': 403,
        '{"error":"bad_meetup","message":"lat/lon out of range"}': 400,
        '{"error":"rate_limited","message":"too many changes"}': 429,
        '{"error":"no_such_group","message":"no group with that code"}': 404,
        '{"error":"internal","message":"internal error"}': 500,
      };
      for (final entry in cases.entries) {
        answer = (_) => http.Response(entry.key, entry.value);
        final e = await failure(() => api.setMeetup(creds, lat: 45.3, lon: 6.5));
        expect(e.isUnsupported, isFalse, reason: entry.key);
        expect(e.status, entry.value);
      }
      answer = (_) => http.Response('{"error":"member_gone","message":"x"}', 403);
      expect((await failure(() => api.setStatus(creds, 'Hi'))).isMemberGone, isTrue);
      answer = (_) => http.Response('{"error":"rate_limited","message":"x"}', 429);
      expect((await failure(() => api.setStatus(creds, 'Hi'))).isTransient, isTrue);
      answer = (_) => http.Response('{"error":"bad_stats","message":"runs out of range"}', 400);
      final e = await failure(() => api.postPositions(creds, const [SharedPosition(t: 1, lat: 0, lon: 0)]));
      expect((e.status, e.code, e.isTransient), (400, 'bad_stats', false));
    });

    test('no network: transient, as for every other call', () async {
      api = HttpFriendsApi(client: MockClient((r) async => throw http.ClientException('Connection refused')));
      final e = await failure(() => api.setMeetup(creds, lat: 45.3, lon: 6.5));
      expect(e.status, isNull);
      expect(e.isTransient, isTrue);
      expect(e.isUnsupported, isFalse);
    });
  });
}

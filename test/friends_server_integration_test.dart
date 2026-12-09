// The real client against real servers: `node server/server.js` (current) and
// `node server/test/fixtures/server-v1.js` (a frozen copy of the server as it
// was before trails-since, stats, meet-up, status and the invite page).
//
// This is the "new app, old server" half of the compatibility promise, tested
// with nothing faked in between. Skipped when Node 20+ is not installed.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/friends/api.dart';
import 'package:skitracker/core/friends/friend_sync.dart';
import 'package:skitracker/core/friends/invite.dart';
import 'package:skitracker/core/friends/leaderboard.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/core/friends/position_queue.dart';
import 'package:skitracker/core/motion_classifier.dart';

String? nodeProblem() {
  try {
    final r = Process.runSync('node', ['--version']);
    final major = int.tryParse(RegExp(r'v(\d+)').firstMatch('${r.stdout}')?.group(1) ?? '');
    if (r.exitCode != 0 || major == null) return 'node is not installed';
    if (major < 20) return 'node ${r.stdout.toString().trim()} is too old (20+ needed)';
    if (!File('server/server.js').existsSync()) return 'not run from the repository root';
    return null;
  } on ProcessException {
    return 'node is not installed';
  }
}

class Server {
  final Process process;
  final String base;
  final Directory dataDir;
  Server(this.process, this.base, this.dataDir);

  static Future<Server> start(String script) async {
    final dataDir = Directory.systemTemp.createTempSync('ski-integration-');
    final process = await Process.start('node', [script],
        environment: {'HOST': '127.0.0.1', 'PORT': '0', 'DATA_DIR': dataDir.path, 'TRUST_PROXY': '0'});
    final port = Completer<int>();
    final log = StringBuffer();
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
      log.writeln(line);
      final m = RegExp(r'listening on 127\.0\.0\.1:(\d+)').firstMatch(line);
      if (m != null && !port.isCompleted) port.complete(int.parse(m.group(1)!));
    });
    process.stderr.transform(utf8.decoder).listen(log.write);
    unawaited(process.exitCode.then((code) {
      if (!port.isCompleted) port.completeError(StateError('$script exited with $code before listening:\n$log'));
    }));
    final p = await port.future.timeout(const Duration(seconds: 15));
    return Server(process, 'http://127.0.0.1:$p', dataDir);
  }

  Future<void> stop() async {
    process.kill();
    await process.exitCode.timeout(const Duration(seconds: 10), onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      return -1;
    });
    try {
      dataDir.deleteSync(recursive: true);
    } catch (_) {}
  }
}

/// Counts and remembers what actually goes over the wire.
class RecordingClient extends http.BaseClient {
  final http.Client _inner = http.Client();
  final List<String> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    requests.add('${request.method} ${request.url.path}${request.url.hasQuery ? '?${request.url.query}' : ''}');
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}

void main() {
  final skip = nodeProblem();
  late Directory dir;
  late RecordingClient wire;
  late HttpFriendsApi api;
  late DateTime clock; // the phones' clock, moved by hand so nothing has to wait
  Server? server;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ski-integration-queue-');
    wire = RecordingClient();
    api = HttpFriendsApi(client: wire);
    clock = DateTime.now();
  });

  tearDown(() async {
    api.close();
    await server?.stop();
    server = null;
    dir.deleteSync(recursive: true);
  });

  int n = 0;
  Future<FriendSyncEngine> engineFor(GroupCredentials c, {bool recorder = false}) async {
    final e = FriendSyncEngine(api: api, queue: PositionQueue(File('${dir.path}/q${n++}.json')), now: () => clock);
    await e.init(c);
    if (recorder) {
      // As the Recorder sets its engine up.
      e.tracking = true;
      e.pollEnabled = false;
    } else {
      e.visible = true;
    }
    return e;
  }

  final today = dayKey(DateTime.now());

  /// Three fixes down a piste, 20 s apart on the phone's clock.
  Future<void> skiABit(FriendSyncEngine recorder, {int from = 0}) async {
    final t0 = DateTime.now().millisecondsSinceEpoch - 10000;
    for (int i = from; i < from + 3; i++) {
      clock = clock.add(const Duration(seconds: 20));
      await recorder.onPosition(SharedPosition(
          t: t0 + i * 1000, lat: 45.3300 - i * 0.0005, lon: 6.5400, alt: 2300.0 - i * 20, speed: 14, activity: Activity.skiing));
    }
  }

  GroupMember named(FriendSyncEngine e, String name) => e.members.firstWhere((m) => m.name == name);

  test('current server: trails, stats, meet-up, status and the invite link, end to end', () async {
    final s = server = await Server.start('server/server.js');
    final max = await api.createGroup(serverUrl: s.base, name: 'Max', groupName: 'Menuires crew');
    // Sam joins by pasting the whole invitation Max shared.
    final invitation = inviteShareText(max);
    final sam = await api.joinGroup(serverUrl: s.base, code: extractInviteCode(invitation)!, name: 'Sam');
    expect(sam.code, max.code);

    // Sam is recording: his recorder shares positions and his day so far.
    final samRecorder = await engineFor(sam, recorder: true);
    int runs = 3;
    samRecorder.currentStats = () => SharedDayStats(day: today, runs: runs, verticalM: runs * 410.0, distanceM: 9000, topSpeed: 19.5);
    await skiABit(samRecorder);
    expect(samRecorder.online, isTrue);
    expect(samRecorder.pendingCount, 0);

    // Max has the map open.
    final maxView = await engineFor(max);
    await maxView.tick();
    expect(maxView.serverFeatures, containsAll(['trail', 'stats', 'meetup', 'status', 'invite']));
    var friend = named(maxView, 'Sam');
    expect(friend.activity, Activity.skiing);
    expect(friend.position!.alt, 2260);
    expect(friend.trail.length, 3);
    expect(friend.trail.map((p) => p.t), orderedEquals(friend.trail.map((p) => p.t).toList()..sort()));
    expect((friend.stats!.day, friend.stats!.runs, friend.stats!.verticalM, friend.stats!.topSpeed), (today, 3, 1230.0, 19.5));
    expect(leaderboard(maxView.members, day: today).single.member.name, 'Sam');
    expect(wire.requests.last, endsWith('/members?trail=1'));

    // Sam skis on; Max's next poll fetches only the new trail points and merges them.
    runs = 4;
    await skiABit(samRecorder, from: 3);
    clock = clock.add(const Duration(seconds: 20));
    await maxView.tick();
    expect(wire.requests.last, matches(RegExp(r'/members\?trail=1&trailSince=\d{13}$')));
    friend = named(maxView, 'Sam');
    expect(friend.trail.length, 6);
    expect(friend.stats!.runs, 4);

    // Max sets a meet-up point; it is on his screen at once and on Sam's at his next poll.
    final when = DateTime.now().add(const Duration(minutes: 45));
    await maxView.setMeetup(lat: 45.2936, lon: 6.5106, label: 'Masse 1 top', time: when);
    expect(maxView.meetup!.label, 'Masse 1 top');
    expect(maxView.meetup!.setByName, 'Max');
    final samView = await engineFor(sam);
    await samView.tick();
    expect(samView.meetup!.label, 'Masse 1 top');
    expect(samView.meetup!.time, when.millisecondsSinceEpoch);
    expect(samView.meetup!.setById, max.memberId);

    // Sam answers with a quick status, then clears the meet-up when they have met.
    await samView.setStatus('On my way, 10 min');
    clock = clock.add(const Duration(seconds: 20));
    await maxView.tick();
    expect(maxView.statusOf(named(maxView, 'Sam'))!.text, 'On my way, 10 min');
    await samView.clearMeetup();
    clock = clock.add(const Duration(seconds: 20));
    await maxView.tick();
    expect(maxView.meetup, isNull);

    // The server refuses nonsense and the engine passes that on without falling over.
    await expectLater(maxView.setMeetup(lat: 95, lon: 6.5), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'bad_meetup')));
    expect(maxView.online, isTrue);
    expect(maxView.consecutiveFailures, 0);

    // The invite link Max shared opens a page that shows the code and nothing else.
    expect(maxView.supports(ServerFeature.invite), isTrue);
    expect(invitation, contains(inviteUrl(max)));
    final page = await http.get(Uri.parse(inviteUrl(max)));
    expect(page.statusCode, 200);
    expect(page.headers['content-type'], startsWith('text/html'));
    expect(page.body, contains(max.code.substring(0, 4)));
    expect(page.body, isNot(contains('Menuires')));
    expect(page.headers['content-security-policy'], contains("default-src 'none'"));

    // Sam renames the group; Max's next poll brings the new name, with nothing to do on his side.
    expect(samView.supports(ServerFeature.groupName), isTrue);
    final renamed = <GroupCredentials>[];
    maxView.onCredentialsChanged = renamed.add;
    await samView.renameGroup('Val Thorens 2027');
    expect(samView.groupName, 'Val Thorens 2027');
    clock = clock.add(const Duration(seconds: 20));
    await maxView.tick();
    expect(maxView.groupName, 'Val Thorens 2027');
    expect(renamed.single.groupName, 'Val Thorens 2027');
    expect(inviteShareText(maxView.credentials!), contains('Val Thorens 2027'));
    await expectLater(maxView.renameGroup('  '), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'bad_group_name')));
    expect(maxView.groupName, 'Val Thorens 2027');
  }, skip: skip);

  test('server from before these features: sharing works, the rest is quietly absent, nothing retries', () async {
    final s = server = await Server.start('server/test/fixtures/server-v1.js');
    final max = await api.createGroup(serverUrl: s.base, name: 'Max', groupName: 'Menuires crew');
    final sam = await api.joinGroup(serverUrl: s.base, code: max.code, name: 'Sam');

    // The recorder attaches stats; the old server takes the positions and ignores the rest.
    final samRecorder = await engineFor(sam, recorder: true);
    samRecorder.currentStats = () => SharedDayStats(day: today, runs: 3, verticalM: 1230);
    await skiABit(samRecorder);
    expect(samRecorder.online, isTrue);
    expect(samRecorder.consecutiveFailures, 0);
    expect(samRecorder.lastError, isNull);
    expect(samRecorder.pendingCount, 0);
    expect(wire.requests.where((r) => r.endsWith('/positions')).length, 3);

    // The map: friends, positions and trails as always (the old server did trails).
    final maxView = await engineFor(max);
    await maxView.tick();
    var friend = named(maxView, 'Sam');
    expect(friend.activity, Activity.skiing);
    expect(friend.position!.alt, 2260);
    expect(friend.trail.length, 3);
    // Nothing of the new things, and no claim that they exist.
    expect(friend.stats, isNull);
    expect(friend.status, isNull);
    expect(maxView.meetup, isNull);
    expect(maxView.serverFeatures, isEmpty);
    for (final f in [ServerFeature.stats, ServerFeature.meetup, ServerFeature.status, ServerFeature.invite]) {
      expect(maxView.supports(f), isFalse, reason: f);
    }
    expect(leaderboard(maxView.members, day: today), isEmpty);
    // So the share text carries the code only: no link to a page that is not there.
    expect(inviteShareText(max, withLink: maxView.supports(ServerFeature.invite)), isNot(contains('http')));

    // The old server answers every poll with the whole trail: no duplicates pile up.
    await skiABit(samRecorder, from: 3);
    for (int i = 0; i < 3; i++) {
      clock = clock.add(const Duration(seconds: 20));
      await maxView.tick();
    }
    friend = named(maxView, 'Sam');
    expect(friend.trail.length, 6);
    expect(friend.trail.map((p) => p.t).toSet().length, 6);

    // If a screen calls a new feature anyway: one request, one clear error, remembered.
    final before = wire.requests.length;
    Matcher unsupported() => throwsA(isA<ApiException>().having((e) => e.code, 'code', 'unsupported'));
    await expectLater(maxView.setMeetup(lat: 45.2936, lon: 6.5106, label: 'Masse 1 top'), unsupported());
    await expectLater(maxView.setMeetup(lat: 45.2936, lon: 6.5106), unsupported());
    await expectLater(maxView.clearMeetup(), unsupported());
    await expectLater(maxView.setStatus('Lunch'), unsupported());
    await expectLater(maxView.clearStatus(), unsupported());
    await expectLater(maxView.renameGroup('Val Thorens'), unsupported());
    await expectLater(maxView.renameGroup('Val Thorens'), unsupported());
    expect(wire.requests.length, before + 3, reason: 'one probe per feature, then no more');
    expect(maxView.groupName, 'Menuires crew');

    // No error state, no backoff, no storm: a minute of ticking is three polls.
    expect(maxView.online, isTrue);
    expect(maxView.consecutiveFailures, 0);
    expect(maxView.nextAttemptAt, isNull);
    expect(maxView.membershipLost, isFalse);
    final quiet = wire.requests.length;
    for (int i = 0; i < 60; i++) {
      clock = clock.add(const Duration(seconds: 1));
      await maxView.tick();
    }
    expect(wire.requests.length - quiet, 3);
    expect(maxView.online, isTrue);
    // And the recorder keeps sharing as if nothing had happened.
    await skiABit(samRecorder, from: 6);
    expect(samRecorder.online, isTrue);
    expect(samRecorder.pendingCount, 0);
  }, skip: skip);
}

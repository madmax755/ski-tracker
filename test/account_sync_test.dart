// The rules of the backup (what goes up, what comes down, what is deleted)
// and the engine that carries them out, against the in-memory server.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/account/models.dart';
import 'package:skitracker/core/account/sync.dart';

import 'support/fake_account_server.dart';

const d1 = 20261203, d2 = 20261204, d3 = 20261205, d4 = 20261206;

AccountSnapshot remote(Map<int, String> days, {int maxDays = 0, int maxDayBytes = 0}) => AccountSnapshot(
      accountId: 'acc',
      days: {for (final e in days.entries) e.key: RemoteDay(day: e.key, sha256: e.value)},
      maxDays: maxDays,
      maxDayBytes: maxDayBytes,
    );

/// A phone that holds days as their fingerprints. A "file" is two gzip magic
/// bytes and the fingerprint.
class FakePhone implements SyncPhone {
  final days = <int, String>{};
  final open = <int>{};
  final bin = <int>{};
  final packed = <int>[];
  final restored = <int>[];

  /// Extra bytes per file, to make one too large.
  final padding = <int, int>{};

  /// Delete [day] the way the app does: it goes to recently deleted.
  void delete(int day) {
    days.remove(day);
    bin.add(day);
  }

  @override
  Future<LocalDays> localDays() async => LocalDays(days: {...days}, open: {...open}, recentlyDeleted: {...bin});

  @override
  Future<DayFile?> packDay(int day) async {
    final print = days[day];
    if (print == null) return null;
    packed.add(day);
    return DayFile(Uint8List.fromList([0x1f, 0x8b, ...utf8.encode(print), ...List.filled(padding[day] ?? 0, 0)]), print);
  }

  @override
  Future<RestoreOutcome> restoreDay(int day, Uint8List gzip) async {
    final print = utf8.decode(gzip.sublist(2));
    if (print.startsWith('junk')) return const RestoreOutcome.unreadable();
    if (days.containsKey(day)) return const RestoreOutcome.later();
    days[day] = print;
    restored.add(day);
    return RestoreOutcome.stored(print);
  }
}

/// One phone signed in to the account: its days, what it remembers, its engine.
class Device {
  final FakePhone phone = FakePhone();
  AccountSyncState state;
  final AccountCredentials creds;
  late final AccountSyncEngine engine;
  final saves = <AccountSyncState>[];

  Device(FakeAccountServer server, this.creds, {DateTime Function()? now})
      : state = AccountSyncState(accountId: creds.accountId) {
    engine = AccountSyncEngine(
      api: server.api,
      phone: phone,
      load: () => state,
      save: (s) async {
        state = s;
        saves.add(s);
      },
      now: now,
      requestGap: Duration.zero,
    );
  }

  Future<SyncResult> sync({bool Function()? pause}) => engine.run(creds, pause: pause);
}

void main() {
  group('the plan', () {
    const none = AccountSyncState(accountId: 'acc');

    test('up: a stored day this phone has not uploaded as it is now', () {
      const local = LocalDays(days: {d1: 'a', d2: 'b', d3: 'c'});
      final state = none.copyWith(uploaded: {d1: 'a', d2: 'old'});
      final plan = planSync(state, local, remote({d1: 'x', d2: 'y'}));
      // d1 is as uploaded, d2 has changed since, d3 was never sent. Newest first.
      expect(plan.upload, [d3, d2]);
      expect(plan.download, isEmpty);
      expect(plan.delete, isEmpty);
    });

    test('up: never because the server has another copy, or none', () {
      const local = LocalDays(days: {d1: 'a', d2: 'b'});
      final state = none.copyWith(uploaded: {d1: 'a', d2: 'b'});
      // Another phone replaced d1 and deleted d2: this one leaves both alone.
      final plan = planSync(state, local, remote({d1: 'someone-elses'}));
      expect(plan.isEmpty, isTrue);
    });

    test('up: not a day a recording is still open on', () {
      const local = LocalDays(days: {d1: 'a', d2: 'b'}, open: {d2});
      expect(planSync(none, local, remote({})).upload, [d1]);
    });

    test('down: a day the server lists and this phone has no points for', () {
      const local = LocalDays(days: {d1: 'a'});
      final state = none.copyWith(uploaded: {d1: 'a'});
      final plan = planSync(state, local, remote({d1: 'x', d2: 'y', d3: 'z'}));
      expect(plan.download, [d3, d2]);
      expect(plan.upload, isEmpty);
    });

    test('down: never over what is stored, deleted here or being recorded', () {
      const local = LocalDays(days: {d1: 'mine'}, open: {d3}, recentlyDeleted: {d2});
      final plan = planSync(none, local, remote({d1: 'theirs', d2: 'y', d3: 'z', d4: 'w'}));
      expect(plan.download, [d4]);
      // d1 differs on the server and was never uploaded from here: it goes
      // up, it is not fetched.
      expect(plan.upload, [d1]);
    });

    test('delete: a day deleted here after this phone uploaded it', () {
      final state = none.copyWith(uploaded: {d1: 'a', d2: 'b'});
      const local = LocalDays(days: {d1: 'a'}, recentlyDeleted: {d2});
      final settled = settleLocal(state, local);
      expect(settled.uploaded, {d1: 'a'});
      expect(settled.deletes, {d2});
      final plan = planSync(settled, local, remote({d1: 'x', d2: 'y'}));
      expect(plan.delete, [d2]);
      expect(plan.download, isEmpty, reason: 'what was deleted here is not fetched back');
      // The deletion is remembered after the day has been deleted for good.
      const purged = LocalDays(days: {d1: 'a'});
      expect(settleLocal(settled, purged).deletes, {d2});
      expect(planSync(settleLocal(settled, purged), purged, remote({d1: 'x', d2: 'y'})).download, isEmpty);
      // Another phone got there first: nothing left to ask for.
      final gone = planSync(settled, local, remote({d1: 'x'}));
      expect(gone.delete, isEmpty);
      expect(gone.forget, [d2]);
    });

    test('delete: undone by restoring the day, which then goes up again', () {
      final deleted = settleLocal(none.copyWith(uploaded: {d1: 'a'}), const LocalDays(recentlyDeleted: {d1}));
      expect(deleted.deletes, {d1});
      const back = LocalDays(days: {d1: 'a'});
      final settled = settleLocal(deleted, back);
      expect(settled.deletes, isEmpty);
      final plan = planSync(settled, back, remote({d1: 'x'}));
      expect(plan.delete, isEmpty);
      expect(plan.upload, [d1]);
    });

    test('a day that is missing without a trace of a deletion is not deleted on the server', () {
      // The settings came over from another phone, the days did not: every
      // uploaded day is "missing". The backup must survive that.
      final state = none.copyWith(uploaded: {d1: 'a', d2: 'b'});
      const empty = LocalDays();
      final settled = settleLocal(state, empty);
      expect(settled.deletes, isEmpty);
      expect(settled.uploaded, isEmpty);
      final plan = planSync(settled, empty, remote({d1: 'x', d2: 'y'}));
      expect(plan.delete, isEmpty);
      expect(plan.download, [d2, d1]);
    });

    test('size and room: a day too large is not planned again, new days only while there is room', () {
      const local = LocalDays(days: {d1: 'a', d2: 'b', d3: 'c', d4: 'd'});
      final state = none.copyWith(tooLarge: {d1: 'a'}, tooLargeCap: 1000);
      // Room for one more day; d2 is on the server already and takes none.
      final plan = planSync(state, local, remote({d2: 'y', 20250101: 'q'}, maxDays: 3, maxDayBytes: 1000));
      expect(plan.tooLarge, [d1]);
      expect(plan.upload, [d4, d2]);
      expect(plan.noRoom, [d3]);
      // The day has changed, or the limit has: worth another try.
      expect(planSync(state, const LocalDays(days: {d1: 'a2'}), remote({}, maxDayBytes: 1000)).upload, [d1]);
      expect(planSync(state, const LocalDays(days: {d1: 'a'}), remote({}, maxDayBytes: 2000)).upload, [d1]);
      // A day about to be deleted there makes room.
      final freeing = planSync(state.copyWith(deletes: {20250101}), local, remote({d2: 'y', 20250101: 'q'}, maxDays: 2, maxDayBytes: 1000));
      expect(freeing.upload, [d4, d2]);
    });

    test('a server copy that could not be read is not fetched until it is another', () {
      final state = none.copyWith(unreadable: {d1: 'bad'});
      expect(planSync(state, const LocalDays(), remote({d1: 'bad'})).download, isEmpty);
      expect(planSync(state, const LocalDays(), remote({d1: 'better'})).download, [d1]);
    });

    test('what is remembered survives being written down and read back', () {
      final state = AccountSyncState(
        accountId: 'acc-1',
        uploaded: const {d1: '10:1:2'},
        deletes: const {d2},
        tooLarge: const {d3: '9:9:9'},
        tooLargeCap: 4096,
        unreadable: const {d4: 'abc'},
        lastBackupAt: 1796470000000,
      );
      final back = AccountSyncState.fromJson(jsonDecode(jsonEncode(state.toJson())));
      expect(back.toJson(), state.toJson());
      expect(back.uploaded, {d1: '10:1:2'});
      expect(back.deletes, {d2});
      expect(AccountSyncState.fromJson('nonsense').uploaded, isEmpty);
      expect(AccountSyncState.fromJson({'uploaded': {'x': 1, '20261203': 'ok', '99': 'not a day'}}).uploaded, {d1: 'ok'});
    });
  });

  group('the engine', () {
    late FakeAccountServer server;
    late DateTime now;

    Future<AccountCredentials> signIn() async {
      await server.api.requestCode(serverUrl: FakeAccountServer.base, email: 'skier@example.com');
      return server.api.signIn(serverUrl: FakeAccountServer.base, email: 'skier@example.com', code: server.nextCode);
    }

    int count(String what) => server.log.where((r) => r.startsWith(what)).length;

    setUp(() {
      server = FakeAccountServer();
      now = DateTime(2026, 12, 9, 16);
    });

    test('backs up what is stored, once', () async {
      final a = Device(server, await signIn(), now: () => now);
      a.phone.days.addAll({d1: 'a', d2: 'b', d3: 'c'});
      a.phone.open.add(d3);
      final first = await a.sync();
      expect(first.end, SyncEnd.done);
      expect(first.uploaded, 2);
      expect(server.onlyDays.keys, unorderedEquals([d1, d2]));
      expect(a.state.uploaded, {d1: 'a', d2: 'b'});
      expect(a.state.lastBackupAt, now.millisecondsSinceEpoch);
      expect(first.remoteDays, {d1, d2});

      // Again: one question, nothing sent.
      server.log.clear();
      final second = await a.sync();
      expect(second.uploaded, 0);
      expect(server.log, ['GET /api/account']);

      // The recording is stopped, and one of yesterday's is deleted.
      a.phone.open.clear();
      a.phone.days[d2] = 'b-shorter';
      server.log.clear();
      expect((await a.sync()).uploaded, 2);
      expect(server.log, ['GET /api/account', 'PUT /api/account/days/$d3', 'PUT /api/account/days/$d2']);
      expect(utf8.decode(server.onlyDays[d2]!.sublist(2)), 'b-shorter');
    });

    test('a new phone gets every day, and sends none of them back', () async {
      final a = Device(server, await signIn(), now: () => now);
      a.phone.days.addAll({d1: 'a', d2: 'b', d3: 'c'});
      await a.sync();

      final b = Device(server, await signIn(), now: () => now);
      final steps = <String>[];
      final got = await b.engine.run(b.creds, onStep: (step, done, total) => steps.add('${step.name} $done/$total'));
      expect(got.end, SyncEnd.done);
      expect(got.restored, 3);
      expect(b.phone.days, a.phone.days);
      expect(b.phone.restored, [d3, d2, d1], reason: 'newest first');
      expect(steps, ['checking 0/0', 'restoring 0/3', 'restoring 1/3', 'restoring 2/3']);

      // From here on neither phone has anything to do, whoever runs: two
      // phones with the same days never take turns uploading them.
      server.log.clear();
      for (int round = 0; round < 3; round++) {
        await a.sync();
        await b.sync();
      }
      expect(count('PUT'), 0);
      expect(count('GET /api/account/days'), 0);
      expect(b.phone.packed, isEmpty);
    });

    test('two phones with the same day recorded differently: each uploads once, then both rest', () async {
      final c = await signIn();
      final a = Device(server, c, now: () => now), b = Device(server, c, now: () => now);
      a.phone.days[d1] = 'from-a';
      b.phone.days[d1] = 'from-b';
      for (int round = 0; round < 4; round++) {
        await a.sync();
        await b.sync();
      }
      expect(count('PUT'), 2);
      // Each keeps its own; the server has the one sent last.
      expect(a.phone.days[d1], 'from-a');
      expect(b.phone.days[d1], 'from-b');
      expect(utf8.decode(server.onlyDays[d1]!.sublist(2)), 'from-b');
    });

    test('a day deleted on one phone is deleted on the server, not on the other phone', () async {
      final c = await signIn();
      final a = Device(server, c, now: () => now), b = Device(server, c, now: () => now);
      a.phone.days.addAll({d1: 'a', d2: 'b'});
      await a.sync();
      await b.sync();
      expect(b.phone.days.keys, unorderedEquals([d1, d2]));

      a.phone.delete(d2);
      final r = await a.sync();
      expect(r.deleted, 1);
      expect(server.onlyDays.keys, [d1]);
      expect(a.state.deletes, isEmpty);
      expect(a.state.uploaded.keys, [d1]);

      // The other phone keeps its day, and does not put it back either.
      server.log.clear();
      await b.sync();
      await a.sync();
      await b.sync();
      expect(b.phone.days.keys, unorderedEquals([d1, d2]));
      expect(count('PUT'), 0);
      expect(server.onlyDays.keys, [d1]);
      expect(a.phone.days.keys, [d1]);

      // Restored from recently deleted, it is a day like any other again.
      a.phone.days[d2] = 'b';
      a.phone.bin.clear();
      expect((await a.sync()).uploaded, 1);
      expect(server.onlyDays.keys, unorderedEquals([d1, d2]));
    });

    test('a deletion made without signal reaches the server later, even after it was deleted for good', () async {
      final a = Device(server, await signIn(), now: () => now);
      a.phone.days.addAll({d1: 'a', d2: 'b'});
      await a.sync();
      a.phone.delete(d1);
      server.offline = true;
      expect((await a.sync()).end, SyncEnd.failed);
      expect(a.state.deletes, {d1}, reason: 'written down before the server was asked');
      a.phone.bin.clear(); // deleted for good
      server.offline = false;
      now = now.add(const Duration(hours: 2));
      final r = await a.sync();
      expect(r.deleted, 1);
      expect(server.onlyDays.keys, [d2]);
      expect(a.phone.days.keys, [d2], reason: 'and it does not come back');
    });

    test('a phone that lost its days but not its settings restores; it deletes nothing', () async {
      final a = Device(server, await signIn(), now: () => now);
      a.phone.days.addAll({d1: 'a', d2: 'b'});
      await a.sync();
      a.phone.days.clear(); // no trace in recently deleted
      final r = await a.sync();
      expect(r.deleted, 0);
      expect(count('DELETE'), 0);
      expect(r.restored, 2);
      expect(a.phone.days, {d1: 'a', d2: 'b'});
    });

    test('cut off half-way, the next run carries on where it stopped', () async {
      final a = Device(server, await signIn(), now: () => now);
      a.phone.days.addAll({d1: 'a', d2: 'b', d3: 'c', d4: 'd'});
      // Signal for the list and two days, then none.
      int puts = 0;
      server.before = (r) {
        if (r.startsWith('PUT') && ++puts == 3) server.offline = true;
      };
      final first = await a.sync();
      expect(first.end, SyncEnd.failed);
      expect(first.error!.status, isNull);
      expect(first.uploaded, 2);
      expect(a.state.uploaded.keys, unorderedEquals([d4, d3]));
      expect(a.state.lastBackupAt, isNull);

      server.before = null;
      server.offline = false;
      server.log.clear();
      a.phone.packed.clear();
      final second = await a.sync();
      expect(second.end, SyncEnd.done);
      expect(second.uploaded, 2);
      expect(a.phone.packed, [d2, d1], reason: 'only what was still to do');
      expect(server.onlyDays.length, 4);
    });

    test('failures back off, a minute doubling to an hour, and a success clears it', () async {
      final a = Device(server, await signIn(), now: () => now);
      a.phone.days[d1] = 'a';
      server.offline = true;
      expect(a.engine.isDue, isTrue);
      final waits = <int>[];
      for (int i = 0; i < 8; i++) {
        expect((await a.sync()).end, SyncEnd.failed);
        expect(a.engine.isDue, isFalse);
        waits.add(a.engine.nextAttemptAt!.difference(now).inMinutes);
        now = a.engine.nextAttemptAt!;
        expect(a.engine.isDue, isTrue);
      }
      expect(waits, [1, 2, 4, 8, 16, 32, 60, 60]);
      // Server trouble counts the same.
      server.offline = false;
      server.failStatus = 503;
      expect((await a.sync()).error!.status, 503);
      expect(a.engine.consecutiveFailures, 9);
      server.failStatus = null;
      expect((await a.sync()).end, SyncEnd.done);
      expect(a.engine.consecutiveFailures, 0);
      expect(a.engine.nextAttemptAt, isNull);
      expect(server.onlyDays.keys, [d1]);
    });

    test('pauses when asked (a recording began) and picks up afterwards', () async {
      final a = Device(server, await signIn(), now: () => now);
      a.phone.days.addAll({d1: 'a', d2: 'b', d3: 'c'});
      bool recording = false;
      server.before = (r) {
        if (r.startsWith('PUT')) recording = true;
      };
      final r = await a.sync(pause: () => recording);
      expect(r.end, SyncEnd.paused);
      expect(r.uploaded, 1);
      expect(a.engine.isDue, isTrue, reason: 'a pause is not a failure');
      // Asked while recording: nothing is read from the server or sent.
      server.log.clear();
      expect((await a.sync(pause: () => true)).end, SyncEnd.paused);
      expect(server.log, isEmpty);
      server.before = null;
      expect((await a.sync()).uploaded, 2);
    });

    test('one run at a time', () async {
      final a = Device(server, await signIn(), now: () => now);
      a.phone.days.addAll({d1: 'a', d2: 'b'});
      final both = await Future.wait([a.sync(), a.sync()]);
      expect(identical(both[0], both[1]), isTrue);
      expect(count('PUT'), 2);
      expect(count('GET /api/account'), 1);
      expect(a.engine.isRunning, isFalse);
    });

    test('a day over the size limit is said to be too large, and not tried again as it is', () async {
      server.maxDayBytes = 64;
      final a = Device(server, await signIn(), now: () => now);
      a.phone.days.addAll({d1: 'a', d2: 'b'});
      a.phone.padding[d2] = 500;
      final first = await a.sync();
      expect(first.end, SyncEnd.done);
      expect(first.tooLarge, [d2]);
      expect(first.uploaded, 1);
      expect(count('PUT'), 1, reason: 'not even sent: the limit is known');
      a.phone.packed.clear();
      final second = await a.sync();
      expect(second.tooLarge, [d2]);
      expect(a.phone.packed, isEmpty);
      // The server refusing it (a limit the list did not tell) reads the same.
      server.maxDayBytes = 4096;
      final b = Device(server, a.creds, now: () => now);
      b.phone.days[d3] = 'c';
      b.phone.padding[d3] = 600;
      server.before = (r) {
        if (r.startsWith('PUT')) server.maxDayBytes = 100;
      };
      expect((await b.sync()).tooLarge, [d3]);
      expect(b.state.tooLarge.keys, [d3]);
      // A deleted recording later, the day is smaller and goes up.
      server.before = null;
      server.maxDayBytes = 64;
      a.phone.days[d2] = 'b2';
      a.phone.padding.remove(d2);
      expect((await a.sync()).uploaded, 1);
    });

    test('a full account: the newest days are kept, the rest are said to have no room', () async {
      server.maxDays = 2;
      final a = Device(server, await signIn(), now: () => now);
      a.phone.days.addAll({d1: 'a', d2: 'b', d3: 'c'});
      final r = await a.sync();
      expect(r.end, SyncEnd.done);
      expect(r.noRoom, [d1]);
      expect(r.maxDays, 2);
      expect(server.onlyDays.keys, unorderedEquals([d2, d3]));
      expect(count('PUT'), 2, reason: 'the one that cannot fit is not sent');
      // The server saying so itself (another phone filled it meanwhile).
      final b = Device(server, a.creds, now: () => now);
      b.phone.days.addAll({d2: 'b', d3: 'c', d4: 'd', 20261207: 'e'});
      server.maxDays = 3;
      server.before = (r) {
        if (r.startsWith('PUT')) server.maxDays = 2;
      };
      final full = await b.sync();
      expect(full.end, SyncEnd.done);
      expect(full.noRoom, isNotEmpty);
      expect(server.onlyDays.length, 2);
    });

    test('a proxy in front of the server answering in HTML: too large is too large, busy is try later', () async {
      final a = Device(server, await signIn(), now: () => now);
      a.phone.days.addAll({d1: 'a', d2: 'b', d3: 'c'});
      a.phone.padding[d2] = 300;
      // Bodies over 200 bytes never reach the server, whatever limit it names.
      server.front = (r, body) => body.length > 200 ? FakeAccountServer.page(413) : null;
      final first = await a.sync();
      expect(first.end, SyncEnd.done);
      expect(first.tooLarge, [d2]);
      expect(first.uploaded, 2);
      // Too many requests: the run stops there and waits, nothing is lost.
      a.phone.days.addAll({d4: 'd', 20261207: 'e'});
      int puts = 0;
      server.front = (r, body) => r.startsWith('PUT') && ++puts > 1 ? FakeAccountServer.page(429) : null;
      final busy = await a.sync();
      expect(busy.end, SyncEnd.failed);
      expect(busy.error!.status, 429);
      expect(busy.uploaded, 1);
      expect(a.engine.isDue, isFalse);
      server.front = null;
      now = now.add(const Duration(minutes: 2));
      expect((await a.sync()).uploaded, 1);
    });

    test('day files go one after the other with a pause between them', () async {
      final a = Device(server, await signIn(), now: () => now);
      a.engine.requestGap = const Duration(milliseconds: 40);
      a.phone.days.addAll({d1: 'a', d2: 'b', d3: 'c', d4: 'd'});
      final times = <int>[];
      final clock = Stopwatch()..start();
      server.before = (r) {
        if (r.startsWith('PUT')) times.add(clock.elapsedMilliseconds);
      };
      expect((await a.sync()).uploaded, 4);
      for (int i = 1; i < times.length; i++) {
        expect(times[i] - times[i - 1], greaterThanOrEqualTo(35));
      }
    });

    test('an upload cut off on the way (400) is simply tried again next time', () async {
      final a = Device(server, await signIn(), now: () => now);
      a.phone.days.addAll({d1: 'a', d2: 'b'});
      bool cut = true;
      server.front = (r, body) {
        if (!cut || !r.endsWith('$d2')) return null;
        cut = false;
        return FakeAnswer(400, utf8.encode('{"error":"bad_request","message":"cut off"}'), const {});
      };
      final first = await a.sync();
      expect(first.end, SyncEnd.done);
      expect(first.refused, [d2]);
      expect(first.uploaded, 1, reason: 'the other day is not held up');
      expect((await a.sync()).uploaded, 1);
      expect(server.onlyDays.length, 2);
    });

    test('a listed day whose file is gone is nothing to restore', () async {
      final a = Device(server, await signIn(), now: () => now);
      a.phone.days.addAll({d1: 'a', d2: 'b'});
      await a.sync();
      final b = Device(server, a.creds, now: () => now);
      server.before = (r) {
        if (r == 'GET /api/account/days/$d1') server.onlyDays.remove(d1);
      };
      final r = await b.sync();
      expect(r.end, SyncEnd.done);
      expect(r.restored, 1);
      expect(r.remoteDays, {d2});
      expect(b.phone.days.keys, [d2]);
    });

    test('signed out elsewhere: says so and touches nothing', () async {
      final a = Device(server, await signIn(), now: () => now);
      a.phone.days[d1] = 'a';
      server.sessions.clear();
      final r = await a.sync();
      expect(r.end, SyncEnd.signedOut);
      expect(a.phone.days, {d1: 'a'});
      expect(a.engine.isDue, isTrue);
      expect(count('GET /api/account'), 1, reason: 'the token is not tried a second time');
    });

    test('a file that cannot be read is left alone until the server has another', () async {
      final a = Device(server, await signIn(), now: () => now);
      a.phone.days[d1] = 'junk-from-somewhere';
      await a.sync();
      final b = Device(server, a.creds, now: () => now);
      final r = await b.sync();
      expect(r.end, SyncEnd.done);
      expect(r.restored, 0);
      expect(r.refused, [d1]);
      server.log.clear();
      await b.sync();
      expect(count('GET /api/account/days'), 0);
      a.phone.days[d1] = 'good';
      await a.sync();
      expect((await b.sync()).restored, 1);
      expect(b.phone.days, {d1: 'good'});
    });
  });
}

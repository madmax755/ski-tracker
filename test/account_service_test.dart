// The account service end to end: a real SQLite database, real settings, the
// app's own HTTP client, and the in-memory server at the other end.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/core/account/day_file.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/account_service.dart';
import 'package:skitracker/services/export.dart';
import 'package:skitracker/ui/settings/account_row.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_account_server.dart';
import 'support/synthetic_day.dart';

const email = 'skier@example.com';

/// One phone: its database, its settings and its account service.
class Phone {
  final AppDatabase db;
  final AppSettings settings;
  final AccountService account;
  bool recording = false;
  int restoredCalls = 0;
  Phone(this.db, this.settings, this.account);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory dir;
  late FakeAccountServer server;
  late DateTime now;
  final phones = <Phone>[];
  int n = 0;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ski-account-test-');
    server = FakeAccountServer();
    now = DateTime(2026, 12, 9, 16, 4);
  });

  tearDown(() async {
    for (final ph in phones) {
      ph.account.dispose();
      await ph.db.close();
    }
    phones.clear();
    dir.deleteSync(recursive: true);
  });

  /// A phone out of the box: empty database, nothing in its settings.
  Future<Phone> newPhone() async {
    SharedPreferences.setMockInitialValues({'serverUrl': FakeAccountServer.base});
    final settings = AppSettings();
    await settings.load();
    final db = AppDatabase();
    await db.open(factory: databaseFactoryFfi, path: p.join(dir.path, 'phone-${++n}.db'));
    late final Phone phone;
    final account = AccountService(settings, db, api: server.api, isRecording: () => phone.recording, now: () => now, device: 'Android');
    account.engine.requestGap = Duration.zero;
    phone = Phone(db, settings, account);
    account.onRestored = () => phone.restoredCalls++;
    phones.add(phone);
    return phone;
  }

  Future<int> record(AppDatabase db, DateTime start, int fixes, {bool end = true, double lat = 45.3}) async {
    final id = await db.createSession(start.millisecondsSinceEpoch);
    await db.db.transaction((txn) async {
      final batch = txn.batch();
      for (int i = 0; i < fixes; i++) {
        final t = start.millisecondsSinceEpoch + i * 1000 + 13;
        batch.insert('points', {
          'session_id': id,
          'day': dayKey(DateTime.fromMillisecondsSinceEpoch(t)),
          't': t,
          'lat': lat + i * 0.0001,
          'lon': 6.58,
          'alt': 2800.0 - i * 0.5,
          'speed': 11.25,
          'accuracy': 5.5,
          'heading': 180,
          'pressure': 720 + i * 0.01,
        });
      }
      await batch.commit(noResult: true);
    });
    if (end) await db.endSession(id, start.millisecondsSinceEpoch + fixes * 1000);
    return id;
  }

  Future<void> signIn(Phone ph) async {
    await ph.account.check();
    await ph.account.requestCode(email);
    await ph.account.signIn(email, server.mails.last.$2);
    // Signing in starts the first run; this waits for that very run.
    await ph.account.syncNow();
  }

  Future<List<Map<String, Object?>>> points(AppDatabase db) =>
      db.db.rawQuery('SELECT day, t, lat, lon, alt, speed, accuracy, heading, pressure FROM points ORDER BY t');

  int count(String what) => server.log.where((r) => r.startsWith(what)).length;

  final day1 = DateTime(2026, 12, 3, 9), day2 = DateTime(2026, 12, 4, 9), day3 = DateTime(2026, 12, 5, 9);
  final keys = [dayKey(day1), dayKey(day2), dayKey(day3)];

  test('three days backed up; a new phone signs in and has the same days and points', () async {
    final old = await newPhone();
    // A real-sized day and two short ones, one of them in two recordings.
    final full = SyntheticDayGenerator.fullDay(seed: 4).points;
    final shift = day1.millisecondsSinceEpoch - full.first.t;
    await old.db.importRecordings([
      [for (final q in full) TrackPoint(t: q.t + shift, lat: q.lat, lon: q.lon, alt: q.alt, speed: q.speed, accuracy: q.accuracy, heading: q.heading, pressure: q.pressure)],
    ]);
    await record(old.db, day2, 300);
    await record(old.db, day2.add(const Duration(hours: 4)), 200, lat: 45.4);
    await record(old.db, day3, 250);
    expect((await old.db.listDays()).map((d) => d.day), keys.reversed);

    expect(old.account.available, isFalse, reason: 'nothing is known of the server yet');
    await signIn(old);
    expect(old.account.available, isTrue);
    expect(old.account.account!.email, email);
    expect(old.settings.account!.token, isNotEmpty);
    expect(server.onlyDays.keys, unorderedEquals(keys));
    expect([old.account.daysStored, old.account.daysBackedUp], [3, 3]);
    expect(old.account.lastBackupAt, now);
    expect(old.account.problem, isNull);
    expect(old.account.activity, AccountActivity.idle);
    expect(
        backupSummary(stored: old.account.daysStored, backedUp: old.account.daysBackedUp, lastBackupAt: old.account.lastBackupAt, now: now),
        '3 of 3 days backed up · today 16:04');
    // What went up is the app's own export of the day, gzipped.
    expect(server.onlyDays[keys[1]], packDayFile((await buildDayGpx(old.db, keys[1])).gpx));
    expect(old.restoredCalls, 0);

    // The phone is lost. A new one, with nothing on it:
    final fresh = await newPhone();
    expect(await fresh.db.listDays(), isEmpty);
    expect(fresh.settings.account, isNull);
    final seen = <String>[];
    fresh.account.addListener(() {
      final text = backupActivityText(fresh.account);
      if (text != null && (seen.isEmpty || seen.last != text)) seen.add(text);
    });
    server.log.clear();
    await signIn(fresh);
    expect(seen, ['Checking the backup…', 'Restoring 3 days…']);
    expect(fresh.restoredCalls, 1, reason: 'History is told once, when the days are there');
    expect((await fresh.db.listDays()).map((d) => (d.day, d.pointCount)),
        (await old.db.listDays()).map((d) => (d.day, d.pointCount)));
    // Every fix of every day, to what the file prints (see account_day_file_test).
    final was = await points(old.db), got = await points(fresh.db);
    expect(got.length, was.length);
    expect(got.length, full.length + 750);
    for (int i = 0; i < was.length; i++) {
      expect(got[i]['day'], was[i]['day']);
      expect(got[i]['t'], was[i]['t']);
      expect(got[i]['lat'], closeTo(was[i]['lat'] as double, 5e-8));
      expect(got[i]['lon'], closeTo(was[i]['lon'] as double, 5e-8));
      expect(got[i]['alt'], closeTo(was[i]['alt'] as double, 0.05));
      expect(got[i]['speed'], closeTo(was[i]['speed'] as double, 0.005));
      expect(got[i]['accuracy'], closeTo(was[i]['accuracy'] as double, 0.05));
      expect(got[i]['pressure'], closeTo(was[i]['pressure'] as double, 0.005));
    }
    // Recordings stay apart: the day in two parts has two again.
    expect((await fresh.db.recordingSpans(keys[1])).map((s) => s.pointCount), [300, 200]);
    expect([fresh.account.daysStored, fresh.account.daysBackedUp], [3, 3]);
    expect(count('PUT'), 0, reason: 'what was just restored is not sent back');

    // Afterwards neither phone has anything to send or fetch.
    server.log.clear();
    await old.account.syncNow();
    await fresh.account.syncNow();
    expect(server.log, ['GET /api/account', 'GET /api/account']);
  });

  test('a phone with days of its own gets the others and adds its own', () async {
    final a = await newPhone();
    await record(a.db, day1, 120);
    await signIn(a);
    final b = await newPhone();
    await record(b.db, day2, 150);
    await signIn(b);
    expect((await b.db.listDays()).map((d) => d.day), [keys[1], keys[0]]);
    expect(server.onlyDays.keys, unorderedEquals([keys[0], keys[1]]));
    await a.account.syncNow();
    expect((await a.db.listDays()).map((d) => (d.day, d.pointCount)), [(keys[1], 150), (keys[0], 120)]);
  });

  test('a server without accounts: nothing is offered, nothing is asked again', () async {
    server.accounts = false;
    final ph = await newPhone();
    await ph.account.check();
    expect(ph.account.available, isFalse);
    await ph.account.start();
    await ph.account.appResumed();
    await ph.account.syncNow();
    expect(server.log, ['GET /api/account/config']);

    // A server that could not be reached is asked again, and may have them.
    final other = await newPhone();
    server.accounts = true;
    server.offline = true;
    await other.account.check();
    expect(other.account.available, isFalse);
    server.offline = false;
    await other.account.check();
    expect(other.account.available, isTrue);
    expect(other.account.codeLength, 6);
  });

  test('signed out elsewhere: the phone forgets the account, says so, and keeps its days', () async {
    final ph = await newPhone();
    await record(ph.db, day1, 100);
    await signIn(ph);
    final before = await points(ph.db);
    server.sessions.clear();
    await ph.account.syncNow();
    expect(ph.account.account, isNull);
    expect(ph.settings.account, isNull);
    expect(ph.settings.accountSync.uploaded, isEmpty);
    expect(ph.account.notice, contains('signed out'));
    expect(ph.account.notice, contains('still on this phone'));
    expect(ph.account.problem, isNull);
    expect(await points(ph.db), before);
    // The stored settings agree after a restart.
    final again = AppSettings();
    await again.load();
    expect(again.account, isNull);
    // Signed out, nothing is asked of the server.
    server.log.clear();
    await ph.account.syncNow();
    await ph.account.recordingStopped();
    expect(server.log, isEmpty);
  });

  test('no signal: quiet, backed off, and carried on when it is back', () async {
    final ph = await newPhone();
    await record(ph.db, day1, 100);
    await signIn(ph);
    await record(ph.db, day2, 100);
    server.offline = true;
    server.log.clear();
    await ph.account.recordingStopped();
    expect(ph.account.problem, 'No connection. The backup carries on by itself.');
    expect(ph.account.notice, isNull);
    expect(ph.account.account, isNotNull);
    expect([ph.account.daysStored, ph.account.daysBackedUp], [2, 1]);
    expect(ph.account.lastBackupAt, now, reason: 'the last time it did work');
    expect(ph.account.engine.isDue, isFalse);
    // The app coming to the front does not hammer on.
    server.offline = false;
    await ph.account.appResumed();
    expect(server.onlyDays.length, 1);
    // Six minutes later it does.
    now = now.add(const Duration(minutes: 6));
    await ph.account.appResumed();
    expect(server.onlyDays.length, 2);
    expect(ph.account.problem, isNull);
    expect([ph.account.daysStored, ph.account.daysBackedUp], [2, 2]);
    expect(ph.account.lastBackupAt, now);
    // And then not more than once every few minutes.
    server.log.clear();
    await ph.account.appResumed();
    now = now.add(const Duration(minutes: 2));
    await ph.account.appResumed();
    expect(server.log, isEmpty);
    now = now.add(const Duration(minutes: 4));
    await ph.account.appResumed();
    expect(server.log, ['GET /api/account']);
    // By hand is never held back.
    server.offline = true;
    await ph.account.syncNow();
    server.offline = false;
    await ph.account.syncNow();
    expect(ph.account.problem, isNull);
  });

  test('server trouble is told apart from no signal', () async {
    final ph = await newPhone();
    await signIn(ph);
    server.failStatus = 502;
    await ph.account.syncNow();
    expect(ph.account.problem, 'The server had a problem (502). The backup carries on by itself.');
  });

  test('while recording nothing is read or sent; the day goes up after STOP', () async {
    final ph = await newPhone();
    await record(ph.db, day1, 100);
    await signIn(ph);
    // START: a recording that is still open on a new day.
    ph.recording = true;
    final id = await record(ph.db, day2, 60, end: false);
    server.log.clear();
    await ph.account.syncNow();
    await ph.account.appResumed();
    expect(server.log, isEmpty);
    expect(ph.account.waitingForRecording, isTrue);
    expect(ph.account.activity, AccountActivity.idle);
    // The UI lost track of the recorder, but the recording is still open in
    // the database: its day is left alone.
    ph.recording = false;
    await ph.account.syncNow();
    expect(server.onlyDays.keys, [keys[0]]);
    expect(ph.account.waitingForRecording, isFalse);
    // STOP.
    await ph.db.endSession(id, day2.millisecondsSinceEpoch + 60000);
    await ph.account.recordingStopped();
    expect(server.onlyDays.keys, unorderedEquals([keys[0], keys[1]]));
  });

  test('a day deleted here is deleted there; deleted for good at once, it still is', () async {
    final ph = await newPhone();
    await record(ph.db, day1, 100);
    await record(ph.db, day2, 100);
    await signIn(ph);
    // Deleted with no signal, then emptied from Recently deleted.
    server.offline = true;
    final deletion = await ph.db.deleteDay(keys[0]);
    await ph.account.noteDeletions();
    expect(ph.settings.accountSync.deletes, {keys[0]});
    await ph.db.forgetDeleted(deletion!);
    server.offline = false;
    await ph.account.syncNow();
    expect(server.onlyDays.keys, [keys[1]]);
    expect((await ph.db.listDays()).map((d) => d.day), [keys[1]]);
    expect([ph.account.daysStored, ph.account.daysBackedUp], [1, 1]);

    // One recording of a day deleted: the day goes up again, smaller.
    final second = await record(ph.db, day2.add(const Duration(hours: 3)), 50);
    await ph.account.syncNow();
    final withBoth = server.onlyDays[keys[1]]!.length;
    final gone = await ph.db.deleteSession(second);
    await ph.account.syncNow();
    expect(server.onlyDays[keys[1]]!.length, lessThan(withBoth));
    // And undone, it goes up once more.
    await ph.db.restoreDeleted(gone!);
    await ph.account.syncNow();
    expect(server.onlyDays[keys[1]]!.length, withBoth);
  });

  test('a restored day deleted on the new phone is deleted on the server; the old phone keeps its own', () async {
    final a = await newPhone();
    await record(a.db, day1, 100);
    await signIn(a);
    final b = await newPhone();
    await signIn(b);
    expect((await b.db.listDays()).length, 1);
    await b.db.deleteDay(keys[0]);
    await b.account.syncNow();
    // It was restored from the server, which counts as this phone's copy:
    // deleting it here deletes it there.
    expect(server.onlyDays, isEmpty);
    expect(await b.db.listDays(), isEmpty);
    await a.account.syncNow();
    expect((await a.db.listDays()).length, 1, reason: 'the other phone keeps what it has');
    expect(server.onlyDays, isEmpty, reason: 'and does not put it back');
  });

  test('told of a change, the server hears of it a moment later', () async {
    final ph = await newPhone();
    ph.account.changeDelay = const Duration(milliseconds: 20);
    await record(ph.db, day1, 100);
    await signIn(ph);
    // Signed in, a day is deleted in History; then the deletion is undone.
    final deletion = await ph.db.deleteDay(keys[0]);
    await ph.account.daysChanged();
    expect(ph.settings.accountSync.deletes, {keys[0]}, reason: 'written down at once');
    expect(server.onlyDays.keys, [keys[0]], reason: 'time for an Undo');
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await ph.account.syncNow();
    expect(server.onlyDays, isEmpty);
    await ph.db.restoreDeleted(deletion!);
    await ph.account.daysChanged();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await ph.account.syncNow();
    expect(server.onlyDays.keys, [keys[0]]);
    // Signed out, a change is nobody's business.
    await ph.account.signOut();
    server.log.clear();
    await ph.account.daysChanged();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(server.log, isEmpty);
  });

  test('signing out keeps the days on the phone and on the server', () async {
    final ph = await newPhone();
    await record(ph.db, day1, 100);
    await signIn(ph);
    final token = ph.settings.account!.token;
    await ph.account.signOut();
    expect(ph.account.account, isNull);
    expect(ph.account.notice, isNull);
    expect(ph.account.available, isTrue, reason: 'the row stays, to sign in again');
    expect(server.sessions.containsKey(token), isFalse);
    expect(server.onlyDays.keys, [keys[0]]);
    expect((await ph.db.listDays()).length, 1);
    // Days deleted while signed out stay on the server, and come back with
    // the next sign-in once they are out of Recently deleted.
    final deletion = await ph.db.deleteDay(keys[0]);
    await ph.db.forgetDeleted(deletion!);
    await signIn(ph);
    expect(server.onlyDays.keys, [keys[0]]);
    expect((await ph.db.listDays()).single.pointCount, 100);

    // Without signal the phone signs out all the same.
    server.offline = true;
    await ph.account.signOut();
    expect(ph.settings.account, isNull);
  });

  test('deleting the account empties the server and leaves the phone as it is', () async {
    final ph = await newPhone();
    await record(ph.db, day1, 100);
    await signIn(ph);
    final before = await points(ph.db);
    // Not without telling the server.
    server.offline = true;
    await expectLater(ph.account.deleteAccount(), throwsA(anything));
    expect(ph.account.account, isNotNull);
    server.offline = false;
    await ph.account.deleteAccount();
    expect(ph.account.account, isNull);
    expect(server.days, isEmpty);
    expect(server.ids, isEmpty);
    expect(await points(ph.db), before);
    expect(ph.settings.accountSync.uploaded, isEmpty);
  });

  test('a day too large and a full account are said in plain words', () async {
    final ph = await newPhone();
    await record(ph.db, day1, 50);
    await record(ph.db, day2, 2000);
    await signIn(ph);
    expect(ph.account.problem, isNull);
    final sizes = [server.onlyDays[keys[0]]!.length, server.onlyDays[keys[1]]!.length];
    expect(sizes[1], greaterThan(sizes[0] * 4));
    // A limit between the two, and room for one day only.
    await ph.account.deleteAccount();
    server.maxDayBytes = sizes[0] * 2;
    await record(ph.db, day3, 40);
    await signIn(ph);
    expect(ph.account.problem, '1 day too large to back up.');
    expect([ph.account.daysStored, ph.account.daysBackedUp], [3, 2]);
    server.log.clear();
    await ph.account.syncNow();
    expect(count('PUT'), 0, reason: 'not tried again as it is');
    expect(ph.account.problem, '1 day too large to back up.');

    await ph.account.deleteAccount();
    server.maxDayBytes = 4 * 1024 * 1024;
    server.maxDays = 2;
    await signIn(ph);
    expect(ph.account.problem, 'The account is full (2 days): 1 day not backed up.');
    expect(server.onlyDays.keys, unorderedEquals([keys[1], keys[2]]), reason: 'the newest are kept');
  });

  test('the account and what was uploaded survive a restart of the app', () async {
    final ph = await newPhone();
    await record(ph.db, day1, 100);
    await signIn(ph);
    final settings = AppSettings();
    await settings.load();
    expect(settings.account!.email, email);
    expect(settings.account!.serverUrl, FakeAccountServer.base);
    expect(settings.accountSync.uploaded.keys, [keys[0]]);
    final restarted = AccountService(settings, ph.db, api: server.api, now: () => now);
    addTearDown(restarted.dispose);
    expect(restarted.available, isTrue, reason: 'signed in: shown before the server has answered');
    server.log.clear();
    await restarted.start();
    expect(server.log, ['GET /api/account/config', 'GET /api/account']);
    expect([restarted.daysStored, restarted.daysBackedUp], [1, 1]);
  });

  test('how the backup reads in one line', () {
    final at = DateTime(2026, 12, 9, 16, 4);
    expect(backupSummary(stored: 12, backedUp: 12, lastBackupAt: at, now: at.add(const Duration(hours: 2))), '12 of 12 days backed up · today 16:04');
    expect(backupSummary(stored: 1, backedUp: 0), '0 of 1 day backed up');
    expect(backupSummary(stored: 0, backedUp: 0), 'No days recorded yet');
    expect(backupSummary(stored: null, backedUp: null), 'Signed in');
    expect(backupTimeText(at, now: DateTime(2026, 12, 10, 8)), 'yesterday 16:04');
    expect(backupTimeText(at, now: DateTime(2026, 12, 20)), '9 Dec');
    expect(backupTimeText(at, now: DateTime(2027, 1, 20)), '9 Dec 2026');
    expect(accountProblemText(StateError('x')), 'That did not work. Please try again.');
  });
}

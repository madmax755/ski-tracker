// Runs the real schema and migrations against SQLite on the host.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:skitracker/core/analysis_version.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/data/database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The schema exactly as version 1 of the app created it (what is on the
/// phones that will be upgraded). Never edit: it is the migration's input.
Future<void> createV1(Database db) async {
  await db.execute('''
          CREATE TABLE sessions(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            started_at INTEGER NOT NULL,
            ended_at INTEGER
          )''');
  await db.execute('''
          CREATE TABLE points(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id INTEGER NOT NULL,
            day INTEGER NOT NULL,
            t INTEGER NOT NULL,
            lat REAL NOT NULL,
            lon REAL NOT NULL,
            alt REAL NOT NULL,
            speed REAL NOT NULL,
            accuracy REAL NOT NULL,
            heading REAL NOT NULL
          )''');
  await db.execute('CREATE INDEX idx_points_day ON points(day, session_id, t)');
  await db.execute('CREATE INDEX idx_points_session ON points(session_id, t)');
  await db.execute('''
          CREATE TABLE day_summaries(
            day INTEGER PRIMARY KEY,
            point_count INTEGER NOT NULL,
            stats TEXT NOT NULL
          )''');
}

const statsA = DayStats(
  topSpeed: 21.5,
  verticalDescentM: 6240,
  skiDistanceM: 48200,
  runCount: 14,
  liftCount: 13,
  skiMs: 9000000,
  liftMs: 6000000,
  idleMs: 3000000,
  maxAltitudeM: 3190,
  minAltitudeM: 1420,
  liftVerticalM: 6100,
  liftDistanceM: 21000,
);

/// Everything in the tables a version-1 app wrote, as plain rows.
Future<Map<String, List<Map<String, Object?>>>> dump(Database db) async => {
      'sessions': await db.rawQuery('SELECT id, started_at, ended_at FROM sessions ORDER BY id'),
      'points': await db.rawQuery(
          'SELECT id, session_id, day, t, lat, lon, alt, speed, accuracy, heading FROM points ORDER BY id'),
      'day_summaries': await db.rawQuery('SELECT day, point_count, stats FROM day_summaries ORDER BY day'),
    };

Future<List<String>> columns(Database db, String table) async =>
    [for (final r in await db.rawQuery('PRAGMA table_info($table)')) r['name'] as String];

void main() {
  sqfliteFfiInit();
  final factory = databaseFactoryFfi;
  late Directory dir;
  late String path;

  // Two ski days, the second with two recordings, one of them still open
  // (the app was updated mid-recording).
  final day1 = DateTime(2026, 12, 3, 9);
  final day2 = DateTime(2026, 12, 4, 9);

  TrackPoint pt(DateTime start, int i) => TrackPoint(
        t: start.millisecondsSinceEpoch + i * 1000,
        lat: 45.3 + i * 0.00003,
        lon: 6.58 - i * 0.00002,
        alt: 2800.25 - i * 0.5,
        speed: i.isEven ? 12.5 : -1,
        accuracy: 4.5 + (i % 7),
        heading: i % 360,
      );

  /// Build a version-1 database with data, the way the old app left it.
  Future<void> writeV1() async {
    final db = await factory.openDatabase(path,
        options: OpenDatabaseOptions(
          version: 1,
          onConfigure: (db) async => db.rawQuery('PRAGMA journal_mode=WAL'),
          onCreate: (db, _) => createV1(db),
        ));
    // One batch per recording: a thousand separate inserts time out on a
    // busy machine.
    var batch = db.batch();
    void add(int sid, TrackPoint q) => batch.insert('points', {
          'session_id': sid,
          'day': dayKey(DateTime.fromMillisecondsSinceEpoch(q.t)),
          't': q.t,
          'lat': q.lat,
          'lon': q.lon,
          'alt': q.alt,
          'speed': q.speed,
          'accuracy': q.accuracy,
          'heading': q.heading,
        });
    final s1 = await db.insert('sessions', {'started_at': day1.millisecondsSinceEpoch});
    for (int i = 0; i < 500; i++) {
      add(s1, pt(day1, i));
    }
    await batch.commit(noResult: true);
    batch = db.batch();
    await db.update('sessions', {'ended_at': day1.millisecondsSinceEpoch + 500000}, where: 'id = ?', whereArgs: [s1]);
    final s2 = await db.insert('sessions', {'started_at': day2.millisecondsSinceEpoch});
    for (int i = 0; i < 300; i++) {
      add(s2, pt(day2, i));
    }
    await batch.commit(noResult: true);
    batch = db.batch();
    await db.update('sessions', {'ended_at': day2.millisecondsSinceEpoch + 300000}, where: 'id = ?', whereArgs: [s2]);
    final s3 = await db.insert('sessions', {'started_at': day2.millisecondsSinceEpoch + 3600000});
    for (int i = 0; i < 200; i++) {
      add(s3, pt(day2.add(const Duration(hours: 1)), i));
    }
    await batch.commit(noResult: true);
    await db.insert('day_summaries', {'day': dayKey(day1), 'point_count': 500, 'stats': jsonEncode(statsA.toJson())});
    await db.close();
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ski-db-test-');
    path = p.join(dir.path, 'ski_tracker.db');
  });

  tearDown(() => dir.deleteSync(recursive: true));

  group('deleting one recording', () {
    TrackPoint at(DateTime t) => TrackPoint(
        t: t.millisecondsSinceEpoch, lat: 45.3, lon: 6.5, alt: 2000, speed: 5, accuracy: 5, heading: 0, pressure: -1);

    Future<int> record(AppDatabase db, DateTime start, int minutes, {bool end = true}) async {
      final id = await db.createSession(start.millisecondsSinceEpoch);
      for (int i = 0; i <= minutes; i++) {
        await db.insertPoint(id, at(start.add(Duration(minutes: i))));
      }
      if (end) await db.endSession(id, start.add(Duration(minutes: minutes)).millisecondsSinceEpoch);
      return id;
    }

    Future<List<Map<String, Object?>>> pointsOf(AppDatabase db, int id) =>
        db.db.query('points', where: 'session_id = ?', whereArgs: [id], orderBy: 'id');

    test('removes that recording alone; the others are untouched', () async {
      final db = AppDatabase();
      await db.open(factory: factory, path: path);
      final day = DateTime(2026, 12, 6);
      final morning = await record(db, day.add(const Duration(hours: 9)), 30);
      final stray = await record(db, day.add(const Duration(hours: 13)), 2);
      final afternoon = await record(db, day.add(const Duration(hours: 14)), 20);
      await db.saveDaySummary(dayKey(day), 55, DayStats.empty);
      final keepA = await pointsOf(db, morning), keepB = await pointsOf(db, afternoon);

      expect(await db.deleteSession(stray), isNotNull);
      expect(await pointsOf(db, stray), isEmpty);
      expect(await pointsOf(db, morning), keepA);
      expect(await pointsOf(db, afternoon), keepB);
      expect((await db.recordingSpans(dayKey(day))).map((s) => s.sessionId), [morning, afternoon]);
      expect(await db.db.query('sessions', where: 'id = ?', whereArgs: [stray]), isEmpty);
      // The day is still there; its stale summary is recomputed when looked at.
      final row = (await db.listDays()).single;
      expect(row.pointCount, 52);
      expect(row.stats, isNull);
      // Again: nothing to do, nothing harmed.
      expect(await db.deleteSession(stray), isNull);
      expect(await pointsOf(db, morning), keepA);
      expect((await db.db.rawQuery('PRAGMA integrity_check')).single.values.single, 'ok');
      await db.close();
    });

    test('the only recording of a day takes the day and its summary with it', () async {
      final db = AppDatabase();
      await db.open(factory: factory, path: path);
      final other = await record(db, DateTime(2026, 12, 5, 10), 10);
      final only = await record(db, DateTime(2026, 12, 6, 10), 10);
      await db.saveDaySummary(20261205, 11, DayStats.empty);
      await db.saveDaySummary(20261206, 11, DayStats.empty);
      expect(await db.deleteSession(only), isNotNull);
      expect((await db.listDays()).map((d) => d.day), [20261205]);
      expect(await db.db.query('day_summaries', where: 'day = ?', whereArgs: [20261206]), isEmpty);
      expect(await db.db.query('day_summaries', where: 'day = ?', whereArgs: [20261205]), hasLength(1));
      expect(await pointsOf(db, other), hasLength(11));
      await db.close();
    });

    test('one that runs past midnight goes from both days', () async {
      final db = AppDatabase();
      await db.open(factory: factory, path: path);
      final late = await record(db, DateTime(2026, 12, 5, 23, 50), 20);
      final next = await record(db, DateTime(2026, 12, 6, 9), 10);
      expect(await db.dayKeys(), containsAll([20261205, 20261206]));
      expect(await db.deleteSession(late), isNotNull);
      expect(await db.dayKeys(), [20261206]);
      expect(await pointsOf(db, next), hasLength(11));
      await db.close();
    });

    test('the recording that is running is refused', () async {
      final db = AppDatabase();
      await db.open(factory: factory, path: path);
      final live = await record(db, DateTime(2026, 12, 6, 9), 5, end: false);
      expect(await db.deleteSession(live), isNull);
      expect(await pointsOf(db, live), hasLength(6));
      expect((await db.activeSession())?.id, live);
      await db.close();
    });
  });

  group('recently deleted', () {
    TrackPoint at(DateTime t, {double pressure = -1}) => TrackPoint(
        t: t.millisecondsSinceEpoch, lat: 45.3, lon: 6.5, alt: 2000, speed: 5, accuracy: 5, heading: 0, pressure: pressure);

    Future<int> record(AppDatabase db, DateTime start, int minutes) async {
      final id = await db.createSession(start.millisecondsSinceEpoch);
      for (int i = 0; i <= minutes; i++) {
        await db.insertPoint(id, at(start.add(Duration(minutes: i)), pressure: 800.0 + i));
      }
      await db.endSession(id, start.add(Duration(minutes: minutes)).millisecondsSinceEpoch);
      return id;
    }

    Future<Map<String, List<Map<String, Object?>>>> live(AppDatabase db) async => {
          'sessions': await db.db.rawQuery('SELECT * FROM sessions ORDER BY id'),
          'points': await db.db.rawQuery('SELECT * FROM points ORDER BY id'),
        };

    test('a deleted recording is listed and restored exactly as it was', () async {
      final db = AppDatabase();
      await db.open(factory: factory, path: path);
      final day = DateTime(2026, 12, 6);
      await record(db, day.add(const Duration(hours: 9)), 30);
      final big = await record(db, day.add(const Duration(hours: 11)), 120);
      await db.setSessionAltOffset(big, 51.5);
      final before = await live(db);

      final now = DateTime(2026, 12, 6, 18).millisecondsSinceEpoch;
      final deletion = await db.deleteSession(big, now: now);
      expect(deletion, isNotNull);
      expect(await db.pointsForSession(big), isEmpty);
      final listed = (await db.listDeleted()).single;
      expect([listed.id, listed.wholeDay, listed.day, listed.pointCount, listed.deletedAt],
          [deletion, false, dayKey(day), 121, now]);
      expect(listed.firstTime, day.add(const Duration(hours: 11)).millisecondsSinceEpoch);
      expect(listed.lastTime, day.add(const Duration(hours: 13)).millisecondsSinceEpoch);
      expect(await db.deletedCount(), 1);

      // Meanwhile another recording is made: ids move on.
      final later = await record(db, day.add(const Duration(hours: 15)), 5);
      expect(later, greaterThan(big));

      expect(await db.restoreDeleted(deletion!), [dayKey(day)]);
      final after = await live(db);
      expect(after['sessions']!.where((r) => r['id'] != later).toList(), before['sessions']);
      expect(after['points']!.where((r) => r['session_id'] != later).toList(), before['points']);
      expect(await db.listDeleted(), isEmpty);
      expect(await db.db.query('deleted_points'), isEmpty);
      expect(await db.db.query('deleted_sessions'), isEmpty);
      // Restoring again does nothing.
      expect(await db.restoreDeleted(deletion), isEmpty);
      expect((await db.db.rawQuery('PRAGMA integrity_check')).single.values.single, 'ok');
      await db.close();
    });

    test('a deleted day comes back, its summary recomputed', () async {
      final db = AppDatabase();
      await db.open(factory: factory, path: path);
      await record(db, DateTime(2026, 12, 5, 10), 10);
      await record(db, DateTime(2026, 12, 6, 9), 10);
      await record(db, DateTime(2026, 12, 6, 13), 10);
      await db.saveDaySummary(20261206, 22, DayStats.empty);
      final before = await live(db);

      final deletion = await db.deleteDay(20261206);
      expect(deletion, isNotNull);
      expect((await db.listDays()).map((d) => d.day), [20261205]);
      expect((await db.listDeleted()).single.wholeDay, isTrue);
      expect((await db.listDeleted()).single.pointCount, 22);

      expect(await db.restoreDeleted(deletion!), [20261206]);
      expect(await live(db), before);
      final days = await db.listDays();
      expect(days.map((d) => d.day), [20261206, 20261205]);
      expect(days.first.stats, isNull);
      await db.close();
    });

    test('deleting a day a recording runs past keeps its row, and restoring adds the points back', () async {
      final db = AppDatabase();
      await db.open(factory: factory, path: path);
      final late = await record(db, DateTime(2026, 12, 5, 23, 50), 20);
      final before = await live(db);
      final deletion = await db.deleteDay(20261206);
      expect(await db.db.query('sessions', where: 'id = ?', whereArgs: [late]), hasLength(1));
      expect(await db.dayKeys(), [20261205]);
      await db.restoreDeleted(deletion!);
      expect(await live(db), before);
      await db.close();
    });

    test('a day with nothing on it leaves nothing to restore', () async {
      final db = AppDatabase();
      await db.open(factory: factory, path: path);
      expect(await db.deleteDay(20261206), isNull);
      expect(await db.listDeleted(), isEmpty);
      await db.close();
    });

    test('what was deleted more than 30 days ago is purged, the rest kept', () async {
      final db = AppDatabase();
      await db.open(factory: factory, path: path);
      final a = await record(db, DateTime(2026, 11, 1, 10), 10);
      final b = await record(db, DateTime(2026, 11, 2, 10), 10);
      final t0 = DateTime(2026, 11, 3).millisecondsSinceEpoch;
      await db.deleteSession(a, now: t0);
      final kept = await db.deleteSession(b, now: t0 + const Duration(days: 10).inMilliseconds);
      expect(await db.purgeDeleted(now: t0 + const Duration(days: 30).inMilliseconds), 0);
      expect(await db.purgeDeleted(now: t0 + const Duration(days: 31).inMilliseconds), 1);
      expect((await db.listDeleted()).map((r) => r.id), [kept]);
      expect(await db.db.rawQuery('SELECT DISTINCT deletion_id FROM deleted_points'), [
        {'deletion_id': kept}
      ]);
      expect(await db.db.rawQuery('SELECT id FROM deleted_sessions'), [
        {'id': b}
      ]);
      await db.close();
    });

    test('one can be deleted for good at once', () async {
      final db = AppDatabase();
      await db.open(factory: factory, path: path);
      final a = await record(db, DateTime(2026, 12, 1, 10), 2);
      final b = await record(db, DateTime(2026, 12, 2, 10), 2);
      final gone = await db.deleteSession(a);
      final kept = await db.deleteSession(b);
      await db.forgetDeleted(gone!);
      expect((await db.listDeleted()).map((r) => r.id), [kept]);
      expect(await db.db.rawQuery('SELECT COUNT(*) AS n FROM deleted_points WHERE deletion_id = ?', [gone]), [
        {'n': 0}
      ]);
      expect(await db.restoreDeleted(gone), isEmpty);
      expect(await db.pointsForSession(a), isEmpty);
      await db.close();
    });

    test('newest deletion first', () async {
      final db = AppDatabase();
      await db.open(factory: factory, path: path);
      final a = await record(db, DateTime(2026, 12, 1, 10), 2);
      final b = await record(db, DateTime(2026, 12, 2, 10), 2);
      final first = await db.deleteSession(b, now: 1000);
      final second = await db.deleteDay(20261201, now: 2000);
      expect((await db.listDeleted()).map((r) => r.id), [second, first]);
      expect(a, isNot(b));
      await db.close();
    });
  });

  group('upgrade from version 1', () {
    test('keeps every stored row byte for byte and adds the new columns and table', () async {
      await writeV1();
      final raw = await factory.openDatabase(path);
      expect(await raw.getVersion(), 1);
      final before = await dump(raw);
      await raw.close();
      expect(before['points'], hasLength(1000));

      final db = AppDatabase();
      await db.open(factory: factory, path: path);
      expect(await db.db.getVersion(), AppDatabase.schemaVersion);
      expect(await dump(db.db), before);
      expect(await columns(db.db, 'points'), contains('pressure'));
      expect(await columns(db.db, 'day_summaries'), contains('analysis_version'));
      expect(await columns(db.db, 'sessions'), contains('alt_offset'));
      // Old recordings do not claim an altitude correction they never noted.
      expect(await db.db.rawQuery('SELECT COUNT(*) AS n FROM sessions WHERE alt_offset IS NOT NULL'), [
        {'n': 0}
      ]);
      expect(await db.events(), isEmpty);
      // Nothing recorded before the upgrade has a pressure.
      expect(await db.db.rawQuery('SELECT COUNT(*) AS n FROM points WHERE pressure <> -1'), [
        {'n': 0}
      ]);
      expect((await db.db.rawQuery('PRAGMA integrity_check')).single.values.single, 'ok');
      expect((await db.db.rawQuery('PRAGMA journal_mode')).single.values.single, 'wal');
      await db.close();
    });

    test('old days read back unchanged through the app and the open recording continues', () async {
      await writeV1();
      final db = AppDatabase();
      await db.open(factory: factory, path: path);

      final tracks1 = await db.tracksForDay(dayKey(day1));
      expect(tracks1, hasLength(1));
      expect(tracks1.single.points, hasLength(500));
      final a = tracks1.single.points[123];
      final b = pt(day1, 123);
      expect([a.t, a.lat, a.lon, a.alt, a.speed, a.accuracy, a.heading], [b.t, b.lat, b.lon, b.alt, b.speed, b.accuracy, b.heading]);
      expect(a.pressure, -1);
      expect((await db.tracksForDay(dayKey(day2))).map((t) => t.points.length), [300, 200]);

      // The recording that was open during the update is still the active one
      // and takes new points, now with pressure.
      final active = await db.activeSession();
      expect(active!.id, 3);
      expect(active.altOffset, isNull);
      await db.setSessionAltOffset(3, 52.5);
      expect((await db.activeSession())!.altOffset, 52.5);
      expect((await db.sessionSummaries()).map((s) => s.altOffset), [52.5, null, null]);
      final last = (await db.lastPointTime(3))!;
      await db.insertPoint(
          3, TrackPoint(t: last + 1000, lat: 45.31, lon: 6.57, alt: 2700, speed: 9, accuracy: 5, heading: 90, pressure: 742.31));
      final cont = await db.pointsForSession(3, afterT: last);
      expect(cont.single.pressure, 742.31);
      expect(await db.pointsForSession(3), hasLength(201));
      await db.close();
    });

    test('summaries cached by the old build are recomputed once, then reused', () async {
      await writeV1();
      final db = AppDatabase();
      await db.open(factory: factory, path: path);
      var days = await db.listDays();
      expect(days.map((d) => d.day), [dayKey(day2), dayKey(day1)]);
      expect(days.map((d) => d.pointCount), [500, 500]);
      // Day 1 had a summary for the right point count, but from an unknown classifier.
      expect(days.every((d) => d.stats == null), isTrue);

      await db.saveDaySummary(dayKey(day1), 500, statsA);
      days = await db.listDays();
      expect(days.last.stats!.runCount, 14);
      expect(days.last.stats!.verticalDescentM, 6240);
      await db.close();
    });

    test('running the upgrade again after an older build reset the version is harmless', () async {
      await writeV1();
      var db = AppDatabase();
      await db.open(factory: factory, path: path);
      await db.insertPoint(1, TrackPoint(t: 5, lat: 1, lon: 2, alt: 3, pressure: 800));
      await db.insertEvent(1, 'app', 'test', 'kept');
      final before = await dump(db.db);
      await db.close();

      // What sqflite does when a version-1 build opens this file.
      final old = await factory.openDatabase(path, options: OpenDatabaseOptions(version: 1));
      expect(await old.getVersion(), 1);
      // The old build's own statements still work on the new schema.
      await old.insert('points',
          {'session_id': 1, 'day': 20261203, 't': 6, 'lat': 1.0, 'lon': 2.0, 'alt': 3.0, 'speed': 1.0, 'accuracy': 1.0, 'heading': 1.0});
      await old.close();

      db = AppDatabase();
      await db.open(factory: factory, path: path);
      expect(await db.db.getVersion(), AppDatabase.schemaVersion);
      final after = await dump(db.db);
      expect(after['points']!.length, before['points']!.length + 1);
      expect(after['points']!.sublist(0, before['points']!.length), before['points']);
      expect((await db.events()).single.message, 'kept');
      final pressures = await db.db.rawQuery('SELECT t, pressure FROM points WHERE t IN (5, 6) ORDER BY t');
      expect(pressures.map((r) => r['pressure']), [800.0, -1.0]);
      await db.close();
    });

    test('a database already at version 2 only gains what version 3 adds', () async {
      await writeV1();
      // Version 2 as an earlier build of this release created it.
      final v2 = await factory.openDatabase(path);
      await v2.execute('ALTER TABLE points ADD COLUMN pressure REAL NOT NULL DEFAULT -1');
      await v2.execute('ALTER TABLE day_summaries ADD COLUMN analysis_version INTEGER NOT NULL DEFAULT 0');
      await v2.execute(
          'CREATE TABLE events(id INTEGER PRIMARY KEY AUTOINCREMENT, t INTEGER NOT NULL, src TEXT NOT NULL, kind TEXT NOT NULL, msg TEXT NOT NULL)');
      await v2.insert('events', {'t': 1, 'src': 'app', 'kind': 'k', 'msg': 'from v2'});
      await v2.update('points', {'pressure': 801.5}, where: 'id = 7');
      await v2.setVersion(2);
      final before = await v2.rawQuery('SELECT * FROM points ORDER BY id');
      await v2.close();

      final db = AppDatabase();
      await db.open(factory: factory, path: path);
      expect(await db.db.getVersion(), AppDatabase.schemaVersion);
      expect(await db.db.rawQuery('SELECT * FROM points ORDER BY id'), before);
      expect((await db.events()).single.message, 'from v2');
      expect(await columns(db.db, 'sessions'), contains('alt_offset'));
      await db.close();
    });

    test('a failed upgrade leaves the version-1 database as it was', () async {
      await writeV1();
      // Without this table the second step fails, after the first one has
      // already altered `points`.
      final raw = await factory.openDatabase(path);
      await raw.execute('DROP TABLE day_summaries');
      final before = await raw.rawQuery('SELECT * FROM points ORDER BY id');
      await raw.close();

      final db = AppDatabase();
      await expectLater(db.open(factory: factory, path: path), throwsA(anything));
      expect(() => db.db, throwsStateError);

      final again = await factory.openDatabase(path);
      expect(await again.getVersion(), 1);
      expect(await columns(again, 'points'), isNot(contains('pressure')));
      expect(await again.rawQuery('SELECT * FROM points ORDER BY id'), before);
      expect(await again.rawQuery("SELECT name FROM sqlite_master WHERE name = 'events'"), isEmpty);
      await again.close();
    });
  });

  group('fresh install', () {
    test('has the same schema as an upgraded database', () async {
      await writeV1();
      final upgraded = AppDatabase();
      await upgraded.open(factory: factory, path: path);
      final fresh = AppDatabase();
      await fresh.open(factory: factory, path: p.join(dir.path, 'fresh.db'));
      for (final table in ['sessions', 'points', 'day_summaries', 'events', 'deleted', 'deleted_sessions', 'deleted_points']) {
        expect(await fresh.db.rawQuery('PRAGMA table_info($table)'), await upgraded.db.rawQuery('PRAGMA table_info($table)'),
            reason: table);
      }
      expect(await fresh.db.getVersion(), AppDatabase.schemaVersion);
      await upgraded.close();
      await fresh.close();
    });

    test('stores and returns pressure with every point', () async {
      final db = AppDatabase();
      await db.open(factory: factory, path: path);
      final sid = await db.createSession(day1.millisecondsSinceEpoch);
      await db.insertPoint(sid, TrackPoint(t: day1.millisecondsSinceEpoch, lat: 45, lon: 6, alt: 2000, pressure: 795.4));
      await db.insertPoint(sid, TrackPoint(t: day1.millisecondsSinceEpoch + 1000, lat: 45, lon: 6, alt: 2000));
      expect((await db.pointsForSession(sid)).map((q) => q.pressure), [795.4, -1]);
      expect((await db.tracksForDay(dayKey(day1))).single.points.map((q) => q.pressure), [795.4, -1]);
      final s = (await db.sessionSummaries()).single;
      expect([s.pointCount, s.withPressure, s.endedAt], [2, 1, null]);
      expect(await db.dayKeys(), [dayKey(day1)]);
      await db.close();
    });
  });

  group('day summaries', () {
    test('are invalid when the point count or the analysis version differs', () async {
      final db = AppDatabase();
      await db.open(factory: factory, path: path);
      final sid = await db.createSession(day1.millisecondsSinceEpoch);
      for (int i = 0; i < 3; i++) {
        await db.insertPoint(sid, pt(day1, i));
      }
      await db.saveDaySummary(dayKey(day1), 3, statsA);
      expect((await db.listDays()).single.stats, isNotNull);

      // The classifier changed since the summary was written.
      await db.db.update('day_summaries', {'analysis_version': analysisVersion - 1});
      expect((await db.listDays()).single.stats, isNull);
      await db.saveDaySummary(dayKey(day1), 3, statsA);
      expect((await db.listDays()).single.stats, isNotNull);

      // A point was added since.
      await db.insertPoint(sid, pt(day1, 3));
      expect((await db.listDays()).single.stats, isNull);

      // Stats written with fields this build cannot read are recomputed, not fatal.
      await db.db.update('day_summaries', {'point_count': 4, 'stats': '{"runCount":"many"}'});
      expect((await db.listDays()).single.stats, isNull);
      await db.close();
    });
  });

  group('diagnostics log', () {
    test('keeps order, is shared between two connections and is pruned to the newest lines', () async {
      final a = AppDatabase();
      await a.open(factory: factory, path: path);
      // The recording service has its own isolate; here, a second connection.
      final other = await factory.openDatabase(path, options: OpenDatabaseOptions(singleInstance: false));
      for (int i = 0; i < 30; i++) {
        if (i.isEven) {
          await a.insertEvent(1000 + i, 'app', 'k', 'line $i');
        } else {
          await other.insert('events', {'t': 1000 + i, 'src': 'service', 'kind': 'k', 'msg': 'line $i'});
        }
      }
      final all = await a.events();
      expect(all.map((e) => e.message), [for (int i = 0; i < 30; i++) 'line $i']);
      expect(all.map((e) => e.source).toSet(), {'app', 'service'});
      expect((await a.events(limit: 5)).map((e) => e.message), [for (int i = 25; i < 30; i++) 'line $i']);

      await a.pruneEvents(keep: 10);
      expect((await a.events()).map((e) => e.message), [for (int i = 20; i < 30; i++) 'line $i']);
      await a.pruneEvents(keep: 10);
      expect(await a.events(), hasLength(10));
      await other.close();
      await a.close();
    });

    test('pruning an empty log does nothing', () async {
      final db = AppDatabase();
      await db.open(factory: factory, path: path);
      await db.pruneEvents();
      expect(await db.events(), isEmpty);
      await db.close();
    });
  });
}

import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../core/analysis_version.dart';
import '../core/day_import.dart';
import '../core/format.dart';
import '../core/gnss_fix.dart';
import '../core/motion_classifier.dart';
import '../core/track_point.dart';

class SessionRow {
  final int id;
  final int startedAt;
  final int? endedAt;

  /// Metres subtracted from the platform's altitude for every point of this
  /// recording; null if not decided yet or recorded before this was stored.
  final double? altOffset;
  const SessionRow(this.id, this.startedAt, this.endedAt, {this.altOffset});
  bool get isActive => endedAt == null;
}

class DayRow {
  final int day; // yyyymmdd local
  final int pointCount;
  final int firstTime;
  final int lastTime;

  /// Cached summary; null if it was not computed for exactly these points
  /// with the current classifier.
  final DayStats? stats;
  const DayRow(this.day, this.pointCount, this.firstTime, this.lastTime, this.stats);
}

/// One recording's points for a given day.
class SessionTrack {
  final int sessionId;
  final List<TrackPoint> points;
  const SessionTrack(this.sessionId, this.points);
}

/// One line of the diagnostics log.
class EventRow {
  final int t;

  /// Which isolate wrote it: `app` (the UI) or `service` (the recorder).
  final String source;
  final String kind;
  final String message;
  const EventRow(this.t, this.source, this.kind, this.message);
}

/// A recording with what is stored for it (diagnostics report).
class SessionSummary {
  final int id;
  final int startedAt;
  final int? endedAt;
  final int pointCount;
  final int? firstTime;
  final int? lastTime;
  final int withPressure;
  final double? altOffset;
  const SessionSummary(
      this.id, this.startedAt, this.endedAt, this.pointCount, this.firstTime, this.lastTime, this.withPressure,
      {this.altOffset});
}

/// What a deletion took away, kept in the recently deleted tables until it is
/// restored or [AppDatabase.keepDeleted] has passed.
class DeletedRow {
  final int id;

  /// When it was deleted.
  final int deletedAt;

  /// A whole day ([day]) rather than one recording on it.
  final bool wholeDay;

  /// The day it was deleted from (the first, for a recording past midnight).
  final int day;
  final int firstTime;
  final int lastTime;
  final int pointCount;
  const DeletedRow(this.id, this.deletedAt, this.wholeDay, this.day, this.firstTime, this.lastTime, this.pointCount);

  /// When it is deleted for good.
  int get expiresAt => deletedAt + AppDatabase.keepDeleted.inMilliseconds;
}

/// What [AppDatabase.importRecordings] did with one file.
class ImportWrite {
  /// Every day the file has fixes on, and whether they were stored.
  final Map<int, ImportDayStatus> days;

  /// Recordings and fixes added.
  final int sessions;
  final int points;
  const ImportWrite(this.days, {this.sessions = 0, this.points = 0});

  List<int> get imported => [
        for (final e in days.entries)
          if (e.value == ImportDayStatus.ok) e.key,
      ];
}

/// SQLite storage. Every GPS fix is written as soon as it arrives so a crash
/// or the OS killing the app loses nothing.
class AppDatabase {
  /// 1: sessions, points, day_summaries.
  /// 2: points.pressure, day_summaries.analysis_version, events.
  /// 3: sessions.alt_offset.
  /// 4: deleted, deleted_sessions, deleted_points (recently deleted).
  /// 5: gnss_fixes (fixes as each source delivered them, while Android
  ///    recordings were made of the fused provider's and the receiver's were
  ///    kept beside them; no longer written).
  static const int schemaVersion = 5;

  /// How long a deleted recording or day can still be restored.
  static const Duration keepDeleted = Duration(days: 30);

  /// How long those fixes stay (`gnss_fixes`).
  static const Duration keepGnssFixes = Duration(days: 30);

  /// The diagnostics log is cut back to this many lines.
  static const int maxEvents = 4000;

  Database? _db;

  Database get db => _db ?? (throw StateError('database not open'));

  /// [factory] and [path] are for tests; the app uses the platform database
  /// in its default location.
  Future<void> open({DatabaseFactory? factory, String? path}) async {
    if (_db != null) return;
    final f = factory ?? databaseFactory;
    _db = await f.openDatabase(
      path ?? p.join(await f.getDatabasesPath(), 'ski_tracker.db'),
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onConfigure: (db) async {
          // WAL keeps single-row inserts cheap and durable across a kill.
          await db.rawQuery('PRAGMA journal_mode=WAL');
        },
        onCreate: (db, version) async {
          await _createV1(db);
          await _upgrade(db, 1);
        },
        onUpgrade: (db, oldVersion, newVersion) => _upgrade(db, oldVersion),
      ),
    );
  }

  /// [open], tried again after a short wait if it fails: on Android the UI and
  /// the recording service may both be opening (and upgrading) the file at
  /// the same moment.
  Future<void> openRetrying({int attempts = 3}) async {
    for (int attempt = 1;; attempt++) {
      try {
        await open();
        return;
      } catch (_) {
        if (attempt >= attempts) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 700));
      }
    }
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    await db?.close();
  }

  static Future<void> _createV1(Database db) async {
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

  /// Bring a database from [oldVersion] to [schemaVersion].
  ///
  /// Only ever adds columns and tables: recorded days are never rewritten.
  /// Each step first checks what is already there, so running it twice (an
  /// older build was installed in between and reset the version number) is
  /// harmless. sqflite runs this in one transaction; if it fails, the database
  /// is left exactly as it was.
  static Future<void> _upgrade(Database db, int oldVersion) async {
    if (oldVersion < 2) {
      if (!await _hasColumn(db, 'points', 'pressure')) {
        // Barometric pressure in hPa; -1 for everything recorded before.
        await db.execute('ALTER TABLE points ADD COLUMN pressure REAL NOT NULL DEFAULT -1');
      }
      if (!await _hasColumn(db, 'day_summaries', 'analysis_version')) {
        // 0 never matches a real version, so existing summaries are recomputed once.
        await db.execute('ALTER TABLE day_summaries ADD COLUMN analysis_version INTEGER NOT NULL DEFAULT 0');
      }
      await db.execute('''
        CREATE TABLE IF NOT EXISTS events(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          t INTEGER NOT NULL,
          src TEXT NOT NULL,
          kind TEXT NOT NULL,
          msg TEXT NOT NULL
        )''');
    }
    if (oldVersion < 3) {
      if (!await _hasColumn(db, 'sessions', 'alt_offset')) {
        // NULL for recordings made before the offset was written down.
        await db.execute('ALTER TABLE sessions ADD COLUMN alt_offset REAL');
      }
    }
    if (oldVersion < 4) {
      // Recently deleted: what a deletion took, row for row with its original
      // ids, so that restoring it puts back exactly what was there.
      await db.execute('''
        CREATE TABLE IF NOT EXISTS deleted(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          deleted_at INTEGER NOT NULL,
          whole_day INTEGER NOT NULL,
          day INTEGER NOT NULL,
          first_t INTEGER NOT NULL,
          last_t INTEGER NOT NULL,
          point_count INTEGER NOT NULL
        )''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS deleted_sessions(
          deletion_id INTEGER NOT NULL,
          id INTEGER NOT NULL,
          started_at INTEGER NOT NULL,
          ended_at INTEGER,
          alt_offset REAL
        )''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS deleted_points(
          deletion_id INTEGER NOT NULL,
          id INTEGER NOT NULL,
          session_id INTEGER NOT NULL,
          day INTEGER NOT NULL,
          t INTEGER NOT NULL,
          lat REAL NOT NULL,
          lon REAL NOT NULL,
          alt REAL NOT NULL,
          speed REAL NOT NULL,
          accuracy REAL NOT NULL,
          heading REAL NOT NULL,
          pressure REAL NOT NULL
        )''');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_deleted_points ON deleted_points(deletion_id)');
    }
    if (oldVersion < 5) {
      // Fixes as a source delivered them, beside the recording they were
      // taken during. NULL is "the source did not say"; `alt` is above the
      // ellipsoid, uncorrected. Nothing reads these but the comparison export.
      await db.execute('''
        CREATE TABLE IF NOT EXISTS gnss_fixes(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          session_id INTEGER NOT NULL,
          day INTEGER NOT NULL,
          source TEXT NOT NULL,
          t INTEGER NOT NULL,
          received_at INTEGER NOT NULL,
          lat REAL NOT NULL,
          lon REAL NOT NULL,
          alt REAL,
          accuracy REAL,
          v_accuracy REAL,
          speed REAL,
          speed_accuracy REAL,
          bearing REAL,
          bearing_accuracy REAL,
          msl_alt REAL,
          msl_accuracy REAL,
          satellites INTEGER,
          cn0_mean INTEGER,
          cn0_max INTEGER,
          elapsed_ms INTEGER,
          provider TEXT
        )''');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_gnss_fixes ON gnss_fixes(session_id, day, source)');
    }
  }

  static Future<bool> _hasColumn(Database db, String table, String column) async {
    final rows = await db.rawQuery('PRAGMA table_info($table)');
    return rows.any((r) => r['name'] == column);
  }

  Future<int> createSession(int startedAt) => db.insert('sessions', {'started_at': startedAt});

  Future<void> endSession(int id, int endedAt) =>
      db.update('sessions', {'ended_at': endedAt}, where: 'id = ?', whereArgs: [id]);

  /// The recording that was running when the app last died, if any.
  Future<SessionRow?> activeSession() async {
    final rows = await db.query('sessions', where: 'ended_at IS NULL', orderBy: 'id DESC');
    if (rows.isEmpty) return null;
    // Only one recording can be live; close any older strays.
    for (final r in rows.skip(1)) {
      await endSession(r['id'] as int, await lastPointTime(r['id'] as int) ?? r['started_at'] as int);
    }
    final r = rows.first;
    return SessionRow(r['id'] as int, r['started_at'] as int, null, altOffset: (r['alt_offset'] as num?)?.toDouble());
  }

  /// Write down what is subtracted from the platform's altitude in recording [id].
  Future<void> setSessionAltOffset(int id, double metres) =>
      db.update('sessions', {'alt_offset': metres}, where: 'id = ?', whereArgs: [id]);

  Future<int?> lastPointTime(int sessionId) async {
    final rows = await db.rawQuery('SELECT MAX(t) AS t FROM points WHERE session_id = ?', [sessionId]);
    return rows.first['t'] as int?;
  }

  Future<void> insertPoint(int sessionId, TrackPoint pt) {
    return db.insert('points', {
      'session_id': sessionId,
      'day': dayKey(DateTime.fromMillisecondsSinceEpoch(pt.t)),
      't': pt.t,
      'lat': pt.lat,
      'lon': pt.lon,
      'alt': pt.alt,
      'speed': pt.speed,
      'accuracy': pt.accuracy,
      'heading': pt.heading,
      'pressure': pt.pressure,
    });
  }

  static const _pointColumns = ['t', 'lat', 'lon', 'alt', 'speed', 'accuracy', 'heading', 'pressure'];

  static TrackPoint _point(Map<String, Object?> r) => TrackPoint(
        t: r['t'] as int,
        lat: (r['lat'] as num).toDouble(),
        lon: (r['lon'] as num).toDouble(),
        alt: (r['alt'] as num).toDouble(),
        speed: (r['speed'] as num).toDouble(),
        accuracy: (r['accuracy'] as num).toDouble(),
        heading: (r['heading'] as num).toDouble(),
        pressure: (r['pressure'] as num?)?.toDouble() ?? -1,
      );

  /// All points recorded on [day], grouped by recording, in time order.
  Future<List<SessionTrack>> tracksForDay(int day) async {
    final rows = await db.query('points',
        columns: ['session_id', ..._pointColumns], where: 'day = ?', whereArgs: [day], orderBy: 'session_id, t, id');
    final out = <SessionTrack>[];
    int? current;
    List<TrackPoint> list = [];
    for (final r in rows) {
      final sid = r['session_id'] as int;
      if (sid != current) {
        current = sid;
        list = [];
        out.add(SessionTrack(sid, list));
      }
      list.add(_point(r));
    }
    return out;
  }

  /// The points of one recording (those after [afterT]), in time order.
  Future<List<TrackPoint>> pointsForSession(int sessionId, {int afterT = -1}) async {
    final rows = await db.query('points',
        columns: _pointColumns, where: 'session_id = ? AND t > ?', whereArgs: [sessionId, afterT], orderBy: 't, id');
    return [for (final r in rows) _point(r)];
  }

  /// Days that have data, newest first, with cached stats where still valid.
  Future<List<DayRow>> listDays() async {
    final rows = await db.rawQuery('''
      SELECT p.day AS day, COUNT(*) AS n, MIN(p.t) AS t0, MAX(p.t) AS t1,
             s.point_count AS sn, s.analysis_version AS sv, s.stats AS stats
      FROM points p LEFT JOIN day_summaries s ON s.day = p.day
      GROUP BY p.day ORDER BY p.day DESC''');
    return [
      for (final r in rows)
        DayRow(
          r['day'] as int,
          r['n'] as int,
          r['t0'] as int,
          r['t1'] as int,
          (r['sn'] == r['n'] && r['sv'] == analysisVersion) ? _stats(r['stats']) : null,
        ),
    ];
  }

  static DayStats? _stats(Object? json) {
    if (json is! String) return null;
    try {
      return DayStats.fromJson(jsonDecode(json) as Map<String, dynamic>);
    } catch (_) {
      // Written by a build with other fields: recompute rather than fail.
      return null;
    }
  }

  /// Cache the stats of [day]. [listDays] trusts them only while the day still
  /// has [rawPointCount] rows in `points` and the classifier is the one that
  /// produced them ([analysisVersion]).
  Future<void> saveDaySummary(int day, int rawPointCount, DayStats stats) => db.insert(
        'day_summaries',
        {
          'day': day,
          'point_count': rawPointCount,
          'stats': jsonEncode(stats.toJson()),
          'analysis_version': analysisVersion,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  static const _pointRowColumns =
      'id, session_id, day, t, lat, lon, alt, speed, accuracy, heading, pressure';

  /// Move the points matching [where] (and the sessions in [sessions]) to the
  /// recently deleted tables as one deletion. The caller deletes them from
  /// `points` and `sessions`. Null, and nothing written, when there are no
  /// such points.
  static Future<int?> _keepDeleted(Transaction txn,
      {required bool wholeDay, required String where, required List<Object?> args, required List<int> sessions, required int now}) async {
    final r = (await txn.rawQuery(
            'SELECT MIN(day) AS day, MIN(t) AS t0, MAX(t) AS t1, COUNT(*) AS n FROM points WHERE $where', args))
        .first;
    if ((r['n'] as int) == 0) return null;
    final id = await txn.insert('deleted', {
      'deleted_at': now,
      'whole_day': wholeDay ? 1 : 0,
      'day': r['day'],
      'first_t': r['t0'],
      'last_t': r['t1'],
      'point_count': r['n'],
    });
    await txn.rawInsert(
        'INSERT INTO deleted_points(deletion_id, $_pointRowColumns) SELECT ?, $_pointRowColumns FROM points WHERE $where',
        [id, ...args]);
    for (final s in sessions) {
      await txn.rawInsert(
          'INSERT INTO deleted_sessions(deletion_id, id, started_at, ended_at, alt_offset) '
          'SELECT ?, id, started_at, ended_at, alt_offset FROM sessions WHERE id = ?',
          [id, s]);
    }
    return id;
  }

  /// Remove the points of [day] and the finished recordings left with none.
  /// They are kept as recently deleted ([restoreDeleted]); returns that
  /// deletion's id, or null if the day had no points. [now] is for tests.
  Future<int?> deleteDay(int day, {int? now}) => db.transaction((txn) async {
        // The finished recordings that have points on this day and nowhere else.
        final gone = await txn.rawQuery('''
          SELECT s.id AS id FROM sessions s
          WHERE s.ended_at IS NOT NULL
            AND EXISTS (SELECT 1 FROM points p WHERE p.session_id = s.id AND p.day = ?)
            AND NOT EXISTS (SELECT 1 FROM points p WHERE p.session_id = s.id AND p.day != ?)''', [day, day]);
        final id = await _keepDeleted(txn,
            wholeDay: true,
            where: 'day = ?',
            args: [day],
            sessions: [for (final r in gone) r['id'] as int],
            now: now ?? DateTime.now().millisecondsSinceEpoch);
        await txn.delete('points', where: 'day = ?', whereArgs: [day]);
        await txn.delete('day_summaries', where: 'day = ?', whereArgs: [day]);
        await txn.rawDelete(
            'DELETE FROM sessions WHERE ended_at IS NOT NULL AND id NOT IN (SELECT DISTINCT session_id FROM points)');
        return id;
      });

  /// Remove one finished recording: its points and its row, nothing else.
  /// A day left with no points loses its summary too (a day that keeps some
  /// is recomputed when next looked at). It is kept as recently deleted
  /// ([restoreDeleted]); returns that deletion's id. Null, and nothing done,
  /// for a recording that is still running or is not there. [now] is for tests.
  Future<int?> deleteSession(int id, {int? now}) => db.transaction((txn) async {
        final rows = await txn.query('sessions', columns: ['ended_at'], where: 'id = ?', whereArgs: [id]);
        if (rows.isEmpty || rows.first['ended_at'] == null) return null;
        final days = await txn.rawQuery('SELECT DISTINCT day FROM points WHERE session_id = ?', [id]);
        final kept = await _keepDeleted(txn,
            wholeDay: false,
            where: 'session_id = ?',
            args: [id],
            sessions: [id],
            now: now ?? DateTime.now().millisecondsSinceEpoch);
        if (kept == null) {
          // A recording without a single fix: nothing worth keeping.
          await txn.delete('sessions', where: 'id = ?', whereArgs: [id]);
          await txn.delete('gnss_fixes', where: 'session_id = ?', whereArgs: [id]);
          return null;
        }
        await txn.delete('points', where: 'session_id = ?', whereArgs: [id]);
        await txn.delete('sessions', where: 'id = ?', whereArgs: [id]);
        for (final d in days) {
          final left = await txn.rawQuery('SELECT COUNT(*) AS n FROM points WHERE day = ?', [d['day']]);
          if ((left.first['n'] as int) == 0) {
            await txn.delete('day_summaries', where: 'day = ?', whereArgs: [d['day']]);
          }
        }
        return kept;
      });

  /// What can still be restored, most recently deleted first.
  Future<List<DeletedRow>> listDeleted() async {
    final rows = await db.query('deleted', orderBy: 'deleted_at DESC, id DESC');
    return [
      for (final r in rows)
        DeletedRow(r['id'] as int, r['deleted_at'] as int, r['whole_day'] == 1, r['day'] as int, r['first_t'] as int,
            r['last_t'] as int, r['point_count'] as int),
    ];
  }

  /// How many deletions can still be restored.
  Future<int> deletedCount() async =>
      (await db.rawQuery('SELECT COUNT(*) AS n FROM deleted')).first['n'] as int;

  /// Put deletion [id] back exactly as it was, with its original ids. The
  /// days it touches are recomputed when next looked at. Returns those days
  /// (empty if [id] is not there, e.g. already restored).
  Future<List<int>> restoreDeleted(int id) => db.transaction((txn) async {
        final days = [
          for (final r in await txn.rawQuery(
              'SELECT DISTINCT day FROM deleted_points WHERE deletion_id = ? ORDER BY day', [id]))
            r['day'] as int,
        ];
        // A recording that also has points on another day kept its row.
        await txn.rawInsert(
            'INSERT OR IGNORE INTO sessions(id, started_at, ended_at, alt_offset) '
            'SELECT id, started_at, ended_at, alt_offset FROM deleted_sessions WHERE deletion_id = ?',
            [id]);
        await txn.rawInsert(
            'INSERT OR IGNORE INTO points($_pointRowColumns) '
            'SELECT $_pointRowColumns FROM deleted_points WHERE deletion_id = ?',
            [id]);
        for (final d in days) {
          await txn.delete('day_summaries', where: 'day = ?', whereArgs: [d]);
        }
        await _dropDeleted(txn, 'id = ?', [id]);
        return days;
      });

  /// Delete deletion [id] for good, without waiting for [purgeDeleted].
  Future<void> forgetDeleted(int id) => db.transaction((txn) async {
        await _dropGnssOfDeleted(txn, 'id = ?', [id]);
        await _dropDeleted(txn, 'id = ?', [id]);
      });

  /// Delete for good what was deleted more than [keepDeleted] before [now].
  /// Returns how many deletions went.
  Future<int> purgeDeleted({int? now}) => db.transaction((txn) async {
        final cutoff = (now ?? DateTime.now().millisecondsSinceEpoch) - keepDeleted.inMilliseconds;
        await _dropGnssOfDeleted(txn, 'deleted_at < ?', [cutoff]);
        return _dropDeleted(txn, 'deleted_at < ?', [cutoff]);
      });

  /// The fixes kept for comparing sources stay while what they were recorded
  /// beside can still be restored. They go with it when it goes for good.
  static Future<void> _dropGnssOfDeleted(Transaction txn, String where, List<Object?> args) async {
    final gone = await txn.rawQuery(
        'SELECT DISTINCT session_id, day FROM deleted_points WHERE deletion_id IN (SELECT id FROM deleted WHERE $where)',
        args);
    for (final r in gone) {
      await txn.rawDelete(
          'DELETE FROM gnss_fixes WHERE session_id = ? AND day = ? '
          'AND NOT EXISTS (SELECT 1 FROM points p WHERE p.session_id = ? AND p.day = ?)',
          [r['session_id'], r['day'], r['session_id'], r['day']]);
    }
  }

  static Future<int> _dropDeleted(Transaction txn, String where, List<Object?> args) async {
    await txn.rawDelete('DELETE FROM deleted_points WHERE deletion_id IN (SELECT id FROM deleted WHERE $where)', args);
    await txn.rawDelete('DELETE FROM deleted_sessions WHERE deletion_id IN (SELECT id FROM deleted WHERE $where)', args);
    return txn.rawDelete('DELETE FROM deleted WHERE $where', args);
  }

  /// Append a line to the diagnostics log.
  Future<void> insertEvent(int t, String source, String kind, String message) =>
      db.insert('events', {'t': t, 'src': source, 'kind': kind, 'msg': message});

  /// The newest [limit] lines of the diagnostics log, oldest first.
  Future<List<EventRow>> events({int limit = maxEvents}) async {
    final rows = await db.query('events', orderBy: 'id DESC', limit: limit);
    return [
      for (final r in rows.reversed)
        EventRow(r['t'] as int, r['src'] as String, r['kind'] as String, r['msg'] as String),
    ];
  }

  /// Keep only the newest [keep] lines of the diagnostics log.
  Future<void> pruneEvents({int keep = maxEvents}) =>
      db.rawDelete('DELETE FROM events WHERE id <= (SELECT MAX(id) FROM events) - ?', [keep]);

  /// The newest [limit] recordings with their point counts, newest first.
  Future<List<SessionSummary>> sessionSummaries({int limit = 30}) async {
    final rows = await db.rawQuery('''
      SELECT s.id AS id, s.started_at AS t0, s.ended_at AS t1, s.alt_offset AS off,
             (SELECT COUNT(*) FROM points p WHERE p.session_id = s.id) AS n,
             (SELECT MIN(t) FROM points p WHERE p.session_id = s.id) AS first,
             (SELECT MAX(t) FROM points p WHERE p.session_id = s.id) AS last,
             (SELECT COUNT(*) FROM points p WHERE p.session_id = s.id AND p.pressure >= 0) AS np
      FROM sessions s ORDER BY s.id DESC LIMIT ?''', [limit]);
    return [
      for (final r in rows)
        SessionSummary(r['id'] as int, r['t0'] as int, r['t1'] as int?, r['n'] as int, r['first'] as int?,
            r['last'] as int?, r['np'] as int,
            altOffset: (r['off'] as num?)?.toDouble()),
    ];
  }

  /// Keep [f] as its source delivered it, beside recording [sessionId]. The
  /// app wrote these while recordings were made of the fused provider's fixes;
  /// nothing does now but the tests of what is done with them.
  Future<void> insertGnssFix(int sessionId, GnssFix f) {
    return db.insert('gnss_fixes', {
      'session_id': sessionId,
      'day': dayKey(DateTime.fromMillisecondsSinceEpoch(f.receivedAt)),
      'source': f.source,
      't': f.t,
      'received_at': f.receivedAt,
      'lat': f.lat,
      'lon': f.lon,
      'alt': f.alt,
      'accuracy': f.accuracy,
      'v_accuracy': f.verticalAccuracy,
      'speed': f.speed,
      'speed_accuracy': f.speedAccuracy,
      'bearing': f.bearing,
      'bearing_accuracy': f.bearingAccuracy,
      'msl_alt': f.mslAlt,
      'msl_accuracy': f.mslAccuracy,
      'satellites': f.satellites,
      'cn0_mean': f.cn0Mean,
      'cn0_max': f.cn0Max,
      'elapsed_ms': f.elapsedMs,
      'provider': f.provider,
    });
  }

  /// The recordings that have fixes of the satellite receiver kept beside
  /// them.
  Future<List<int>> sessionsWithReceiverFixes() async {
    final rows = await db.rawQuery(
        'SELECT DISTINCT session_id AS id FROM gnss_fixes WHERE source = ? ORDER BY session_id', [GnssSource.gps]);
    return [for (final r in rows) r['id'] as int];
  }

  /// The fixes kept beside recording [sessionId], both sources, in the order
  /// they arrived.
  Future<List<GnssFix>> gnssFixesForSession(int sessionId) async {
    final rows = await db.query('gnss_fixes',
        where: 'session_id = ?', whereArgs: [sessionId], orderBy: 'received_at, id');
    return [
      for (final r in rows)
        GnssFix(
          source: r['source'] as String,
          t: r['t'] as int,
          receivedAt: r['received_at'] as int,
          lat: (r['lat'] as num).toDouble(),
          lon: (r['lon'] as num).toDouble(),
          alt: (r['alt'] as num?)?.toDouble(),
          accuracy: (r['accuracy'] as num?)?.toDouble(),
          verticalAccuracy: (r['v_accuracy'] as num?)?.toDouble(),
          speed: (r['speed'] as num?)?.toDouble(),
          speedAccuracy: (r['speed_accuracy'] as num?)?.toDouble(),
          bearing: (r['bearing'] as num?)?.toDouble(),
          bearingAccuracy: (r['bearing_accuracy'] as num?)?.toDouble(),
          mslAlt: (r['msl_alt'] as num?)?.toDouble(),
          mslAccuracy: (r['msl_accuracy'] as num?)?.toDouble(),
          satellites: r['satellites'] as int?,
          cn0Mean: r['cn0_mean'] as int?,
          cn0Max: r['cn0_max'] as int?,
          elapsedMs: r['elapsed_ms'] as int?,
          provider: r['provider'] as String?,
        ),
    ];
  }

  /// The altitude correction recording [sessionId] was made with, if it was
  /// written down.
  Future<double?> altOffsetOfSession(int sessionId) async {
    final rows = await db.query('sessions', columns: ['alt_offset'], where: 'id = ?', whereArgs: [sessionId]);
    return rows.isEmpty ? null : (rows.first['alt_offset'] as num?)?.toDouble();
  }

  /// The stored altitude of each point of recording [sessionId], by its time.
  Future<Map<int, double>> altitudesOfSession(int sessionId) async {
    final rows = await db.query('points', columns: ['t', 'alt'], where: 'session_id = ?', whereArgs: [sessionId]);
    return {for (final r in rows) r['t'] as int: (r['alt'] as num).toDouble()};
  }

  /// The days recording [sessionId] has points on.
  Future<List<int>> daysOfSession(int sessionId) async {
    final rows =
        await db.rawQuery('SELECT DISTINCT day FROM points WHERE session_id = ? ORDER BY day', [sessionId]);
    return [for (final r in rows) r['day'] as int];
  }

  /// Give the points of recording [sessionId] at the times in [altitudes]
  /// those altitudes, and have the days they are on summarised afresh.
  /// Returns how many points changed.
  Future<int> setAltitudes(int sessionId, Map<int, double> altitudes) async {
    if (altitudes.isEmpty) return 0;
    int changed = 0;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final e in altitudes.entries) {
        batch.update('points', {'alt': e.value}, where: 'session_id = ? AND t = ?', whereArgs: [sessionId, e.key]);
      }
      for (final n in await batch.commit()) {
        if (n is int) changed += n;
      }
      await txn.rawDelete(
          'DELETE FROM day_summaries WHERE day IN (SELECT DISTINCT day FROM points WHERE session_id = ?)', [sessionId]);
    });
    return changed;
  }

  /// Delete the fixes kept beside recordings that arrived more than
  /// [keepGnssFixes] before [now]. Returns how many went.
  Future<int> pruneGnssFixes({int? now}) => db.rawDelete('DELETE FROM gnss_fixes WHERE received_at < ?',
      [(now ?? DateTime.now().millisecondsSinceEpoch) - keepGnssFixes.inMilliseconds]);

  /// What each recording has stored on [day], oldest first.
  Future<List<StoredSpan>> recordingSpans(int day) => _recordingSpans(db, day);

  static Future<List<StoredSpan>> _recordingSpans(DatabaseExecutor on, int day) async {
    final rows = await on.rawQuery('''
      SELECT p.session_id AS id, MIN(p.t) AS t0, MAX(p.t) AS t1, COUNT(*) AS n,
             (SELECT COUNT(*) FROM sessions s WHERE s.id = p.session_id AND s.ended_at IS NULL) AS live
      FROM points p WHERE p.day = ? GROUP BY p.session_id ORDER BY t0''', [day]);
    return [
      for (final r in rows)
        StoredSpan(r['id'] as int, r['t0'] as int, r['t1'] as int, r['n'] as int, active: (r['live'] as int) > 0),
    ];
  }

  /// Start times of the recordings that are still running (normally none or one).
  Future<List<int>> activeSessionStarts() => _activeStarts(db);

  static Future<List<int>> _activeStarts(DatabaseExecutor on) async {
    final rows = await on.query('sessions', columns: ['started_at'], where: 'ended_at IS NULL');
    return [for (final r in rows) r['started_at'] as int];
  }

  /// Add the recordings of one imported file, in a single transaction: all
  /// of it is stored or, if anything fails, none of it.
  ///
  /// Only ever inserts. Each recording becomes an ordinary ended session with
  /// its fixes; no existing row is changed or deleted (a day's cached summary
  /// goes stale by its point count and is recomputed when next listed). Day
  /// by day, the file's fixes are left out where [importDayStatus] says they
  /// would land on top of a stored recording or on a day being recorded, so
  /// importing the same file again adds nothing. Fixes without a finite
  /// altitude are not stored: the column cannot hold them.
  Future<ImportWrite> importRecordings(List<List<TrackPoint>> recordings) => _import(recordings);

  /// [importRecordings] for a day brought back from the account's backup:
  /// every fix is stored under [day], the day it was recorded on, as it was
  /// before. (Its time may fall on another day in the time zone this phone is
  /// in now.) The same rule holds: a day that has a recording in the way, or
  /// is being recorded, is left as it is.
  Future<ImportWrite> importBackedUpDay(int day, List<List<TrackPoint>> recordings) => _import(recordings, as: day);

  Future<ImportWrite> _import(List<List<TrackPoint>> recordings, {int? as}) {
    int dayOf(TrackPoint pt) => as ?? dayKey(DateTime.fromMillisecondsSinceEpoch(pt.t));
    return db.transaction((txn) async {
      final sorted = [
        for (final r in recordings) r.where(isStorable).toList()..sort((a, b) => a.t.compareTo(b.t)),
      ];
      final byRecording = [
        for (final r in sorted)
          if (as == null) splitByDay(r) else <int, List<TrackPoint>>{if (r.isNotEmpty) as: r},
      ];
      final days = <int>{for (final r in byRecording) ...r.keys}.toList()..sort();
      final active = await _activeStarts(txn);
      final status = <int, ImportDayStatus>{};
      for (final day in days) {
        status[day] = importDayStatus(
          day: day,
          parts: [for (final r in byRecording) r[day] ?? const <TrackPoint>[]],
          stored: await _recordingSpans(txn, day),
          activeStarts: active,
        );
      }
      int sessions = 0, points = 0;
      for (final r in byRecording) {
        final keep = [
          for (final e in r.entries)
            if (status[e.key] == ImportDayStatus.ok) ...e.value,
        ];
        if (keep.isEmpty) continue;
        final id = await txn.insert('sessions', {'started_at': keep.first.t, 'ended_at': keep.last.t});
        sessions++;
        final batch = txn.batch();
        for (final pt in keep) {
          batch.insert('points', {
            'session_id': id,
            'day': dayOf(pt),
            't': pt.t,
            'lat': pt.lat,
            'lon': pt.lon,
            'alt': pt.alt,
            'speed': pt.speed,
            'accuracy': pt.accuracy,
            'heading': pt.heading,
            'pressure': pt.pressure,
          });
        }
        await batch.commit(noResult: true);
        points += keep.length;
      }
      return ImportWrite(status, sessions: sessions, points: points);
    });
  }

  /// Days that have something in the recently deleted tables.
  Future<Set<int>> recentlyDeletedDays() async {
    final rows = await db.rawQuery('SELECT DISTINCT day FROM deleted_points');
    return {for (final r in rows) r['day'] as int};
  }

  /// Days a recording that is still running has fixes on, and the days such
  /// recordings began (normally none, or today).
  Future<Set<int>> openRecordingDays() async {
    final rows = await db.rawQuery(
        'SELECT DISTINCT p.day AS day FROM points p JOIN sessions s ON s.id = p.session_id WHERE s.ended_at IS NULL');
    return {
      for (final r in rows) r['day'] as int,
      for (final start in await activeSessionStarts()) dayKey(DateTime.fromMillisecondsSinceEpoch(start)),
    };
  }

  /// Days that have data, oldest first.
  Future<List<int>> dayKeys() async {
    final rows = await db.rawQuery('SELECT DISTINCT day FROM points ORDER BY day');
    return [for (final r in rows) r['day'] as int];
  }
}

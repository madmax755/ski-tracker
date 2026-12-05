import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../core/format.dart';
import '../core/motion_classifier.dart';
import '../core/track_point.dart';

class SessionRow {
  final int id;
  final int startedAt;
  final int? endedAt;
  const SessionRow(this.id, this.startedAt, this.endedAt);
  bool get isActive => endedAt == null;
}

class DayRow {
  final int day; // yyyymmdd local
  final int pointCount;
  final int firstTime;
  final int lastTime;
  final DayStats? stats; // cached summary, null if not computed for this point count
  const DayRow(this.day, this.pointCount, this.firstTime, this.lastTime, this.stats);
}

/// One recording's points for a given day.
class SessionTrack {
  final int sessionId;
  final List<TrackPoint> points;
  const SessionTrack(this.sessionId, this.points);
}

/// SQLite storage. Every GPS fix is written as soon as it arrives so a crash
/// or the OS killing the app loses nothing.
class AppDatabase {
  Database? _db;

  Database get db => _db ?? (throw StateError('database not open'));

  Future<void> open() async {
    if (_db != null) return;
    final dir = await getDatabasesPath();
    _db = await openDatabase(
      p.join(dir, 'ski_tracker.db'),
      version: 1,
      onConfigure: (db) async {
        // WAL keeps single-row inserts cheap and durable across a kill.
        await db.rawQuery('PRAGMA journal_mode=WAL');
      },
      onCreate: (db, version) async {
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
      },
    );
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
    return SessionRow(r['id'] as int, r['started_at'] as int, null);
  }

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
    });
  }

  static TrackPoint _point(Map<String, Object?> r) => TrackPoint(
        t: r['t'] as int,
        lat: (r['lat'] as num).toDouble(),
        lon: (r['lon'] as num).toDouble(),
        alt: (r['alt'] as num).toDouble(),
        speed: (r['speed'] as num).toDouble(),
        accuracy: (r['accuracy'] as num).toDouble(),
        heading: (r['heading'] as num).toDouble(),
      );

  /// All points recorded on [day], grouped by recording, in time order.
  Future<List<SessionTrack>> tracksForDay(int day) async {
    final rows = await db.query('points',
        columns: ['session_id', 't', 'lat', 'lon', 'alt', 'speed', 'accuracy', 'heading'],
        where: 'day = ?',
        whereArgs: [day],
        orderBy: 'session_id, t, id');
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
        columns: ['t', 'lat', 'lon', 'alt', 'speed', 'accuracy', 'heading'],
        where: 'session_id = ? AND t > ?',
        whereArgs: [sessionId, afterT],
        orderBy: 't, id');
    return [for (final r in rows) _point(r)];
  }

  /// Days that have data, newest first, with cached stats where still valid.
  Future<List<DayRow>> listDays() async {
    final rows = await db.rawQuery('''
      SELECT p.day AS day, COUNT(*) AS n, MIN(p.t) AS t0, MAX(p.t) AS t1,
             s.point_count AS sn, s.stats AS stats
      FROM points p LEFT JOIN day_summaries s ON s.day = p.day
      GROUP BY p.day ORDER BY p.day DESC''');
    return [
      for (final r in rows)
        DayRow(
          r['day'] as int,
          r['n'] as int,
          r['t0'] as int,
          r['t1'] as int,
          (r['stats'] != null && r['sn'] == r['n'])
              ? DayStats.fromJson(jsonDecode(r['stats'] as String) as Map<String, dynamic>)
              : null,
        ),
    ];
  }

  /// Cache the stats of [day]; [rawPointCount] (rows in `points`) is what
  /// [listDays] compares against to know whether the cache is still current.
  Future<void> saveDaySummary(int day, int rawPointCount, DayStats stats) => db.insert(
        'day_summaries',
        {'day': day, 'point_count': rawPointCount, 'stats': jsonEncode(stats.toJson())},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  Future<void> deleteDay(int day) async {
    await db.transaction((txn) async {
      await txn.delete('points', where: 'day = ?', whereArgs: [day]);
      await txn.delete('day_summaries', where: 'day = ?', whereArgs: [day]);
      await txn.rawDelete(
          'DELETE FROM sessions WHERE ended_at IS NOT NULL AND id NOT IN (SELECT DISTINCT session_id FROM points)');
    });
  }
}

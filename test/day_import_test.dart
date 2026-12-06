// Importing GPX files as days, against real SQLite on the host.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:skitracker/core/day_import.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/gpx.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/services/export.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/synthetic_day.dart';

/// A GPX as other apps write it: positions, elevation and time only, the
/// track cut into segments, local time with an offset.
String foreignGpx(List<TrackPoint> points, {bool times = true, bool elevation = true, int segmentEvery = 700}) {
  final b = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<gpx version="1.1" creator="Slopes" xmlns="http://www.topografix.com/GPX/1/1">')
    ..writeln('<trk><name>Les Menuires</name><trkseg>');
  for (int i = 0; i < points.length; i++) {
    final q = points[i];
    if (i > 0 && i % segmentEvery == 0) b.writeln('</trkseg><trkseg>');
    b.write('<trkpt lat="${q.lat.toStringAsFixed(6)}" lon="${q.lon.toStringAsFixed(6)}">');
    if (elevation) b.write('<ele>${q.alt.toStringAsFixed(1)}</ele>');
    if (times) b.write('<time>${DateTime.fromMillisecondsSinceEpoch(q.t, isUtc: true).toIso8601String()}</time>');
    b.writeln('</trkpt>');
  }
  b.writeln('</trkseg></trk></gpx>');
  return b.toString();
}

/// Everything in the tables that hold recordings, as plain rows.
Future<Map<String, List<Map<String, Object?>>>> dump(AppDatabase db) async => {
      'sessions': await db.db.rawQuery('SELECT * FROM sessions ORDER BY id'),
      'points': await db.db.rawQuery('SELECT * FROM points ORDER BY id'),
      'day_summaries': await db.db.rawQuery('SELECT * FROM day_summaries ORDER BY day'),
    };

void main() {
  sqfliteFfiInit();
  late Directory dir;
  late AppDatabase db;

  final points = SyntheticDayGenerator.fullDay(seed: 3).points;
  final day = dayKey(DateTime.fromMillisecondsSinceEpoch(points.first.t));
  final original = const MotionClassifier().analyze(points).stats;
  final ownGpx = utf8.encode(buildGpx([GpxTrack('Recording 1', points)], name: 'Ski day'));

  /// A short stored recording starting [minutes] after the synthetic day begins.
  Future<int> storeRecording(int minutes, {int fixes = 120, bool ended = true}) async {
    final t0 = points.first.t + minutes * 60000;
    final id = await db.createSession(t0);
    for (int i = 0; i < fixes; i++) {
      await db.insertPoint(id, TrackPoint(t: t0 + i * 1000, lat: 45.3 + i * 1e-5, lon: 6.5, alt: 2000.0 - i, speed: 8, accuracy: 5));
    }
    if (ended) await db.endSession(id, t0 + fixes * 1000);
    return id;
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('ski-import-test-');
    db = AppDatabase();
    await db.open(factory: databaseFactoryFfi, path: p.join(dir.path, 'ski_tracker.db'));
  });

  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  group('reading a file', () {
    test('our own export: one day, classified as the app classifies it', () {
      final file = readImport('ski-2026-12-07.gpx', ownGpx).single;
      expect(file.rejection, isNull);
      expect(file.notes, isEmpty);
      expect(file.recordings.single.length, points.length);
      final d = file.days.single;
      expect(d.day, day);
      expect(d.points, points.length);
      expect(d.firstTime, points.first.t);
      expect(d.lastTime, points.last.t);
      expect(d.stats.runCount, original.runCount);
      expect(d.stats.liftCount, original.liftCount);
      expect(d.stats.verticalDescentM, closeTo(original.verticalDescentM, original.verticalDescentM * 0.02));
      expect(d.stats.topSpeed, closeTo(original.topSpeed, 0.5));
    });

    test('another app\'s file without speed or accuracy still gives runs and vertical', () {
      final file = readImportFile('slopes.gpx', utf8.encode(foreignGpx(points)));
      expect(file.rejection, isNull);
      // Its segments are one recording.
      expect(file.recordings.single.length, points.length);
      expect(file.recordings.single.every((q) => q.speed < 0 && q.accuracy < 0), isTrue);
      final d = file.days.single;
      expect(d.stats.runCount, inInclusiveRange(original.runCount - 1, original.runCount + 1));
      expect(d.stats.verticalDescentM, closeTo(original.verticalDescentM, original.verticalDescentM * 0.15));
      expect(d.stats.topSpeed, greaterThan(10));
    });

    test('what cannot be used is rejected with the reason', () {
      expect(readImport('notes.txt', utf8.encode('just some text')).single.rejection, 'Not a GPX file');
      expect(readImport('page.gpx', utf8.encode('<html><body>404</body></html>')).single.rejection, 'Not a GPX file');
      expect(readImport('empty.gpx', const []).single.rejection, 'Not a GPX file');
      expect(
          readImportFile('route.gpx', utf8.encode('<gpx version="1.1" creator="x"><wpt lat="45" lon="6"/></gpx>')).rejection,
          startsWith('No track'));
      expect(readImportFile('planned.gpx', utf8.encode(foreignGpx(points.sublist(0, 400), times: false))).rejection,
          startsWith('No timestamps'));
      expect(readImportFile('flat.gpx', utf8.encode(foreignGpx(points.sublist(0, 400), elevation: false))).rejection,
          startsWith('No elevation'));
      expect(readImportFile('short.gpx', utf8.encode(foreignGpx(points.sublist(0, 5)))).rejection, 'Too short: only 5 usable points');
      expect(readImport('broken.zip', [0x50, 0x4B, 0x03, 0x04, 1, 2, 3]).single.rejection, contains('zip'));
    });

    test('a file cut off mid-way is used up to there, and says so', () {
      final whole = foreignGpx(points);
      final file = readImportFile('cut.gpx', utf8.encode(whole.substring(0, whole.length ~/ 2)));
      expect(file.rejection, isNull);
      expect(file.notes.single, contains('cut off'));
      expect(file.days.single.points, inInclusiveRange(points.length ~/ 2 - 2, points.length ~/ 2 + 2));
    });

    test('points without elevation are left out and counted', () {
      final text = foreignGpx(points).replaceFirst(RegExp('<ele>[^<]*</ele>'), '');
      final file = readImportFile('gap.gpx', utf8.encode(text));
      expect(file.rejection, isNull);
      expect(file.recordings.single.length, points.length - 1);
      expect(file.notes.single, '1 point without elevation left out');
    });
  });

  group('writing to the database', () {
    test('round trip: export a day, import it into an empty database, the stats match', () async {
      final file = readImport('day.gpx', ownGpx).single;
      final write = await db.importRecordings(file.recordings);
      expect(write.days, {day: ImportDayStatus.ok});
      expect(write.sessions, 1);
      expect(write.points, points.length);

      final listed = (await db.listDays()).single;
      expect(listed.day, day);
      expect(listed.pointCount, points.length);
      expect(listed.stats, isNull); // computed by the app when History lists it
      final track = (await db.tracksForDay(day)).single;
      final stats = const MotionClassifier().analyze(track.points).stats;
      final preview = file.days.single.stats;
      expect(stats.runCount, preview.runCount);
      expect(stats.liftCount, preview.liftCount);
      expect(stats.verticalDescentM, preview.verticalDescentM);
      expect(stats.topSpeed, preview.topSpeed);
      expect(stats.skiDistanceM, preview.skiDistanceM);
      expect(stats.runCount, original.runCount);

      // An ordinary ended recording: nothing is left "running".
      final session = (await db.sessionSummaries()).single;
      expect(session.startedAt, points.first.t);
      expect(session.endedAt, points.last.t);
      expect(await db.activeSession(), isNull);
      // Pressure and accuracy of our own export survive.
      expect(track.points.first.accuracy, closeTo(points.first.accuracy, 0.06));
    });

    test('importing the same file again adds nothing', () async {
      final file = readImport('day.gpx', ownGpx).single;
      await db.importRecordings(file.recordings);
      final before = await dump(db);
      final again = await db.importRecordings(readImport('day copy.gpx', ownGpx).single.recordings);
      expect(again.days, {day: ImportDayStatus.alreadyStored});
      expect(again.sessions, 0);
      expect(again.points, 0);
      expect(await dump(db), before);
    });

    test('a file that overlaps a stored recording is refused and nothing is touched', () async {
      await storeRecording(30); // 08:30, inside the file's 08:00 to 09:55
      await db.saveDaySummary(day, 120, original);
      final before = await dump(db);
      final write = await db.importRecordings(readImport('day.gpx', ownGpx).single.recordings);
      expect(write.days, {day: ImportDayStatus.alreadyStored});
      expect(write.imported, isEmpty);
      expect(await dump(db), before);
    });

    test('beside a stored recording at another time of the day it is added; the old rows stay as they were', () async {
      final old = await storeRecording(300); // five hours later
      await db.saveDaySummary(day, 120, original);
      final before = await dump(db);
      final write = await db.importRecordings(readImport('day.gpx', ownGpx).single.recordings);
      expect(write.days, {day: ImportDayStatus.ok});

      final after = await dump(db);
      expect(after['sessions']!.where((r) => r['id'] == old), before['sessions']);
      expect(after['points']!.where((r) => r['session_id'] == old), before['points']);
      expect(after['day_summaries'], before['day_summaries']);
      expect(after['points']!.length, before['points']!.length + points.length);
      // The cached summary no longer matches the day and is recomputed.
      final listed = (await db.listDays()).single;
      expect(listed.pointCount, 120 + points.length);
      expect(listed.stats, isNull);
      expect((await db.tracksForDay(day)).length, 2);
    });

    test('never into a day that is being recorded', () async {
      await storeRecording(300, ended: false);
      final before = await dump(db);
      final write = await db.importRecordings(readImport('day.gpx', ownGpx).single.recordings);
      expect(write.days, {day: ImportDayStatus.recordingNow});
      expect(await dump(db), before);

      // Also when the running recording has no fix yet.
      await db.close();
      File(p.join(dir.path, 'ski_tracker.db')).deleteSync();
      db = AppDatabase();
      await db.open(factory: databaseFactoryFfi, path: p.join(dir.path, 'ski_tracker.db'));
      await db.createSession(points.first.t + 3600000);
      final second = await db.importRecordings(readImport('day.gpx', ownGpx).single.recordings);
      expect(second.days, {day: ImportDayStatus.recordingNow});
      expect(await db.dayKeys(), isEmpty);
    });

    test('a recording over two days: the day that is free is added, the taken one is not', () async {
      // The synthetic day again, shifted to run over midnight.
      final start = DateTime.fromMillisecondsSinceEpoch(points.first.t);
      final shift = DateTime(start.year, start.month, start.day, 23, 20).millisecondsSinceEpoch - points.first.t;
      final late = [
        for (final q in points)
          TrackPoint(t: q.t + shift, lat: q.lat, lon: q.lon, alt: q.alt, speed: q.speed, accuracy: q.accuracy, heading: q.heading),
      ];
      final next = dayKey(DateTime(start.year, start.month, start.day + 1));
      final file = readImportFile('night.gpx', utf8.encode(buildGpx([GpxTrack('Night', late)])));
      expect([for (final d in file.days) d.day], [day, next]);

      // Something already stored on the second day, at the same time.
      final t0 = DateTime(start.year, start.month, start.day + 1, 0, 10).millisecondsSinceEpoch;
      final id = await db.createSession(t0);
      await db.insertPoint(id, TrackPoint(t: t0, lat: 45.3, lon: 6.5, alt: 2000));
      await db.endSession(id, t0 + 1000);

      final write = await db.importRecordings(file.recordings);
      expect(write.days, {day: ImportDayStatus.ok, next: ImportDayStatus.alreadyStored});
      final firstDay = late.where((q) => dayKey(DateTime.fromMillisecondsSinceEpoch(q.t)) == day).toList();
      expect(write.points, firstDay.length);
      expect((await db.tracksForDay(next)).single.points.length, 1);
      final imported = (await db.sessionSummaries()).first;
      expect(imported.pointCount, firstDay.length);
      expect(imported.endedAt, firstDay.last.t);
    });

    test('the zip of "Export all days" brings every day back', () async {
      // A phone with two days stored exports them...
      final first = readImport('day.gpx', ownGpx).single;
      await db.importRecordings(first.recordings);
      final other = SyntheticDayGenerator.fullDay(seed: 5).points;
      final shift = 3 * 86400000;
      await db.importRecordings([
        [for (final q in other) TrackPoint(t: q.t + shift, lat: q.lat, lon: q.lon, alt: q.alt, speed: q.speed, accuracy: q.accuracy)],
      ]);
      final export = await writeExportArchive(db: db, dir: dir, diagnostics: 'not a day');
      expect(export.days, 2);
      final before = await db.listDays();

      // ...and after a reinstall imports the zip into an empty database.
      await db.close();
      File(p.join(dir.path, 'ski_tracker.db')).deleteSync();
      db = AppDatabase();
      await db.open(factory: databaseFactoryFfi, path: p.join(dir.path, 'ski_tracker.db'));
      final files = readImport(export.name, export.file.readAsBytesSync());
      expect(files.length, 2);
      expect(files.every((f) => !f.isRejected && f.name.endsWith('.gpx')), isTrue);
      await planImport(files, storedOn: db.recordingSpans, activeStarts: await db.activeSessionStarts());
      for (final f in files) {
        expect(f.days.single.status, ImportDayStatus.ok);
        await db.importRecordings(f.recordings);
      }
      final after = await db.listDays();
      expect([for (final d in after) (d.day, d.pointCount, d.firstTime, d.lastTime)],
          [for (final d in before) (d.day, d.pointCount, d.firstTime, d.lastTime)]);
    });
  });

  group('planning an import', () {
    test('says per day what is in the way: a stored recording, the same file, a live recording', () async {
      final files = [
        readImportFile('a.gpx', ownGpx),
        readImportFile('a again.gpx', ownGpx),
        readImportFile('bad.gpx', utf8.encode('nope')),
      ];
      await planImport(files, storedOn: db.recordingSpans);
      expect(files[0].days.single.status, ImportDayStatus.ok);
      // The same file twice in one go: the second is already covered.
      expect(files[1].days.single.status, ImportDayStatus.alreadyStored);
      expect(files[1].days.single.isDuplicate, isTrue);
      expect(files[1].importable, isEmpty);
      expect(files[2].isRejected, isTrue);

      // The app is recording that day.
      await planImport(files, storedOn: db.recordingSpans, liveDay: day);
      expect(files[0].days.single.status, ImportDayStatus.recordingNow);

      // Something else is stored at that time.
      await storeRecording(30);
      await planImport(files, storedOn: db.recordingSpans, activeStarts: await db.activeSessionStarts());
      final d = files[0].days.single;
      expect(d.status, ImportDayStatus.alreadyStored);
      expect(d.isDuplicate, isFalse);
      expect(d.clash!.pointCount, 120);
    });
  });
}

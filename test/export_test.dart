import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/gnss_fix.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/services/diagnostics.dart';
import 'package:skitracker/services/export.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xml/xml.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory dir;
  late AppDatabase db;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('ski-export-test-');
    db = AppDatabase();
    await db.open(factory: databaseFactoryFfi, path: p.join(dir.path, 'ski_tracker.db'));
  });

  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  final day1 = DateTime(2026, 12, 3, 9);
  final day2 = DateTime(2026, 12, 4, 9);

  Future<void> record(DateTime start, int n, {bool end = true}) async {
    final sid = await db.createSession(start.millisecondsSinceEpoch);
    // One transaction for the whole recording: 2000 individual inserts timed
    // out under a 30-second test budget on the action-runner.
    await db.db.transaction((txn) async {
      final batch = txn.batch();
      for (int i = 0; i < n; i++) {
        final t = start.millisecondsSinceEpoch + i * 1000;
        batch.insert('points', {
          'session_id': sid,
          'day': dayKey(DateTime.fromMillisecondsSinceEpoch(t)),
          't': t,
          'lat': 45.3 + i * 0.0001,
          'lon': 6.58,
          'alt': 2800.0 - i,
          'speed': 11,
          'accuracy': 5,
          'heading': 180,
          'pressure': 720 + i * 0.1,
        });
      }
      await batch.commit(noResult: true);
    });
    if (end) await db.endSession(sid, start.millisecondsSinceEpoch + n * 1000);
  }

  test('one zip with a GPX file per day and the diagnostics text', () async {
    await record(day1, 40);
    await record(day2, 25);
    await record(day2.add(const Duration(hours: 3)), 10, end: false); // still recording
    final out = Directory(p.join(dir.path, 'out'))..createSync();
    File(p.join(out.path, 'ski-tracker-export-2020-01-01-0000.zip')).writeAsStringSync('old');
    final progress = <String>[];

    final f = await writeExportArchive(
      db: db,
      dir: out,
      diagnostics: 'Fall Line: Ski Tracker diagnostics\nhello',
      now: DateTime(2026, 12, 5, 18, 30),
      onProgress: (done, total) => progress.add('$done/$total'),
    );
    expect(f.name, 'ski-tracker-export-2026-12-05-1830.zip');
    expect([f.days, f.points], [2, 75]);
    expect(progress, ['0/2', '1/2', '2/2']);
    // The previous export was replaced, nothing else is left behind.
    expect(out.listSync().map((e) => p.basename(e.path)), [f.name]);

    final zip = ZipDecoder().decodeBytes(f.file.readAsBytesSync());
    expect(zip.files.map((e) => e.name), ['ski-2026-12-03.gpx', 'ski-2026-12-04.gpx', 'diagnostics.txt']);
    expect(utf8.decode(zip.files.last.content), 'Fall Line: Ski Tracker diagnostics\nhello');

    final gpx1 = XmlDocument.parse(utf8.decode(zip.files[0].content));
    expect(gpx1.findAllElements('trk'), hasLength(1));
    expect(gpx1.findAllElements('trkpt'), hasLength(40));
    final gpx2 = XmlDocument.parse(utf8.decode(zip.files[1].content));
    expect(gpx2.findAllElements('trk').map((t) => t.findAllElements('trkpt').length), [25, 10]);
    expect(gpx2.findAllElements('trkpt').first.getAttribute('lat'), '45.3000000');
    // Exactly what the single-day export produces.
    expect(utf8.decode(zip.files[1].content), (await buildDayGpx(db, dayKey(day2))).gpx);
  });

  test('the zip opens with the system unzip', () async {
    await record(day1, 2000);
    final f = await writeExportArchive(db: db, dir: dir, diagnostics: 'd');
    final r = await Process.run('unzip', ['-t', f.file.path]);
    expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
    expect(r.stdout, contains('No errors detected'));
    // GPX is text: it should shrink a lot.
    final raw = (await buildDayGpx(db, dayKey(day1))).gpx.length;
    expect(f.file.lengthSync(), lessThan(raw ~/ 4));
  }, skip: Process.runSync('which', ['unzip']).exitCode != 0 ? 'no unzip on this machine' : null);

  test('with nothing recorded the zip holds only the diagnostics', () async {
    final f = await writeExportArchive(db: db, dir: dir, diagnostics: 'd');
    expect(f.days, 0);
    expect(ZipDecoder().decodeBytes(f.file.readAsBytesSync()).files.single.name, 'diagnostics.txt');
  });

  group('fixes kept beside a recording', () {
    /// The receiver's and the fused fixes as an earlier build kept them beside recording [sid].
    Future<void> keep(int sid, DateTime start, int n) async {
      for (int i = 0; i < n; i++) {
        final t = start.millisecondsSinceEpoch + i * 1000;
        await db.insertGnssFix(
            sid,
            GnssFix(
              source: GnssSource.gps,
              t: t,
              receivedAt: t + 60,
              lat: 45.3 + i * 0.0001,
              lon: 6.58,
              alt: 2851.25 - i,
              accuracy: 3.8,
              verticalAccuracy: 6,
              satellites: 21,
              provider: 'gps',
            ));
        if (i.isEven) {
          await db.insertGnssFix(
              sid, GnssFix(source: GnssSource.fused, t: t, receivedAt: t + 400, lat: 45.3 + i * 0.0001, lon: 6.58, alt: 2851.0));
        }
      }
    }

    test('they never reach an export', () async {
      await record(day1, 40);
      final gpx = (await buildDayGpx(db, dayKey(day1))).gpx;
      final all = await writeExportArchive(db: db, dir: dir, diagnostics: 'd', now: DateTime(2026, 12, 5, 18, 30));
      final before = ZipDecoder().decodeBytes(all.file.readAsBytesSync());
      await keep(1, day1, 30);

      // One track, the same points: a second one would come back as a second recording.
      final after = await buildDayGpx(db, dayKey(day1));
      expect(after.gpx, gpx);
      expect(after.points, 40);
      expect(XmlDocument.parse(after.gpx).findAllElements('trk'), hasLength(1));
      final again = await writeExportArchive(db: db, dir: dir, diagnostics: 'd', now: DateTime(2026, 12, 5, 18, 30));
      final zip = ZipDecoder().decodeBytes(again.file.readAsBytesSync());
      expect(zip.files.map((e) => e.name), before.files.map((e) => e.name));
      expect(utf8.decode(zip.files.first.content), utf8.decode(before.files.first.content));
      expect([again.days, again.points], [1, 40]);
    });
  });

  test('the diagnostics file is plain text and replaces the previous one', () async {
    final a = await writeDiagnosticsFile(dir, 'first', now: DateTime(2026, 12, 5, 8, 1));
    final b = await writeDiagnosticsFile(dir, 'second', now: DateTime(2026, 12, 5, 18, 30));
    expect(b.name, 'ski-tracker-diagnostics-2026-12-05-1830.txt');
    expect(a.file.existsSync(), isFalse);
    expect(b.file.readAsStringSync(), 'second');
  });

  test('the full report can be built from a real database', () async {
    await record(day1, 5);
    Diagnostics(db, source: 'service').log(DiagKind.recStart, 'Recording #1 started by the app');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final text = await buildDiagnosticsReport(db, extra: ['Settings: altitude correction 51 m']);
    expect(text, contains('database v${AppDatabase.schemaVersion}'));
    expect(text, contains('Settings: altitude correction 51 m'));
    expect(text, contains('  #1  2026-12-03 09:00:00 to 2026-12-03 09:00:05  5 points, first 09:00:00, last 09:00:04, 100 % with pressure'));
    expect(text, contains('rec-start        Recording #1 started by the app'));
    // Positions stay out of the diagnostics.
    expect(text, isNot(contains('45.3')));
  });
}

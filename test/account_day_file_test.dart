// What a day keeps on its way to the account's server and back: exported,
// gzipped, gunzipped and imported into an empty database, on real SQLite.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:skitracker/core/account/day_file.dart';
import 'package:skitracker/core/account/models.dart';
import 'package:skitracker/core/day_import.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/services/export.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/synthetic_day.dart';

void main() {
  sqfliteFfiInit();
  late Directory dir;
  late AppDatabase phone, fresh;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('ski-day-file-test-');
    phone = AppDatabase();
    await phone.open(factory: databaseFactoryFfi, path: p.join(dir.path, 'old.db'));
    fresh = AppDatabase();
    await fresh.open(factory: databaseFactoryFfi, path: p.join(dir.path, 'new.db'));
  });

  tearDown(() async {
    await phone.close();
    await fresh.close();
    dir.deleteSync(recursive: true);
  });

  /// Store [points] as one finished recording, the way the recorder does.
  Future<int> record(AppDatabase db, List<TrackPoint> points, {int startedBefore = 4200, int stoppedAfter = 9000}) async {
    final id = await db.createSession(points.first.t - startedBefore);
    await db.db.transaction((txn) async {
      final batch = txn.batch();
      for (final pt in points) {
        batch.insert('points', {
          'session_id': id,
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
      await batch.commit(noResult: true);
    });
    await db.endSession(id, points.last.t + stoppedAfter);
    await db.setSessionAltOffset(id, 51.3);
    return id;
  }

  double r(double v, int digits) => double.parse(v.toStringAsFixed(digits));

  test('a day comes back with every fix: count, times, position, altitude, speed, accuracy, pressure', () async {
    // A whole synthetic ski day as the morning, with the values a phone
    // really reports: odd milliseconds, more decimals than the file prints,
    // and here and there nothing for speed, course, accuracy or pressure.
    final rnd = math.Random(7);
    final morning = [
      for (final (i, q) in SyntheticDayGenerator.fullDay(seed: 5).points.indexed)
        TrackPoint(
          t: q.t + rnd.nextInt(900),
          lat: q.lat + rnd.nextDouble() * 1e-9,
          lon: q.lon,
          alt: q.alt + rnd.nextDouble() * 0.04,
          speed: i % 97 == 0 ? -1 : (i % 53 == 0 ? 0 : q.speed + rnd.nextDouble() * 0.004),
          accuracy: i % 89 == 0 ? -1 : 3 + rnd.nextDouble() * 20,
          heading: i % 71 == 0 ? -1 : rnd.nextDouble() * 359.9,
          pressure: i % 5 == 0 ? -1 : 790 + rnd.nextDouble() * 30,
        ),
    ];
    final day = dayKey(DateTime.fromMillisecondsSinceEpoch(morning.first.t));
    final t1 = morning.last.t + 3600000;
    final afternoon = [
      for (int i = 0; i < 300; i++)
        TrackPoint(t: t1 + i * 1000 + 7, lat: 45.3101234 + i * 1e-5, lon: 6.5812345, alt: 2300.04 - i * 0.37, speed: 9.876, accuracy: 4.44, heading: 181.26, pressure: 765.432),
    ];
    expect(dayKey(DateTime.fromMillisecondsSinceEpoch(afternoon.last.t)), day, reason: 'both recordings are on one day');
    await record(phone, morning);
    await record(phone, afternoon);

    final exported = await buildDayGpx(phone, day);
    final gz = packDayFile(exported.gpx);
    expect(gz.length, lessThan(exported.gpx.length ~/ 5), reason: 'GPX compresses well');
    final recordings = unpackDayFile(gz);
    final write = await fresh.importBackedUpDay(day, recordings);
    expect(write.days, {day: ImportDayStatus.ok});
    expect([write.sessions, write.points], [2, morning.length + afternoon.length]);

    final before = await phone.tracksForDay(day);
    final after = await fresh.tracksForDay(day);
    expect(after.map((t) => t.points.length), before.map((t) => t.points.length));
    final lost = <String>{};
    for (int s = 0; s < before.length; s++) {
      for (int i = 0; i < before[s].points.length; i++) {
        final a = before[s].points[i], b = after[s].points[i];
        // Kept exactly.
        expect(b.t, a.t);
        // Kept to what the file prints: 1 cm, 0.1 m, 0.01 m/s, 0.1 m, 0.01 hPa.
        expect(b.lat, r(a.lat, 7));
        expect(b.lon, r(a.lon, 7));
        expect(b.alt, r(a.alt, 1));
        expect(b.speed, a.speed < 0 ? -1 : r(a.speed, 2));
        expect(b.accuracy, a.accuracy < 0 ? -1 : r(a.accuracy, 1));
        expect(b.pressure, a.pressure < 0 ? -1 : r(a.pressure, 2));
        expect(b.heading, a.heading < 0 ? -1 : r(a.heading, 1) % 360);
        if (b.lat != a.lat || b.alt != a.alt || b.speed != a.speed) lost.add('decimals beyond the printed ones');
      }
    }
    expect(lost, {'decimals beyond the printed ones'});

    // The day's fingerprint is the same on both phones, so a restored day is
    // not taken for a changed one.
    String print(DayRow d) => dayFingerprint(points: d.pointCount, firstTime: d.firstTime, lastTime: d.lastTime);
    final was = (await phone.listDays()).single, now = (await fresh.listDays()).single;
    expect(now.day, was.day);
    expect(print(now), print(was));
    expect(fingerprintOf(recordings), print(was));

    // What does not survive: when START and STOP were pressed (a restored
    // recording runs from its first fix to its last) and the altitude
    // correction written down for the recording, which only diagnostics read.
    final old = (await phone.sessionSummaries()).reversed.toList(), back = (await fresh.sessionSummaries()).reversed.toList();
    expect(old.first.startedAt, morning.first.t - 4200);
    expect(back.first.startedAt, morning.first.t);
    expect(old.first.endedAt, morning.last.t + 9000);
    expect(back.first.endedAt, morning.last.t);
    expect(old.first.altOffset, 51.3);
    expect(back.first.altOffset, isNull);
    expect(await fresh.activeSession(), isNull);

    // A second trip changes nothing more: what was restored exports to the
    // very same file.
    expect((await buildDayGpx(fresh, day)).gpx, exported.gpx);
    // And restoring on top of it adds nothing.
    final again = await fresh.importBackedUpDay(day, recordings);
    expect(again.days, {day: ImportDayStatus.alreadyStored});
    expect(again.points, 0);
  });

  test('the ordinary import of the same file stores the same points', () async {
    final points = SyntheticDayGenerator.fullDay(seed: 3).points;
    final day = dayKey(DateTime.fromMillisecondsSinceEpoch(points.first.t));
    await record(phone, points);
    final recordings = unpackDayFile(packDayFile((await buildDayGpx(phone, day)).gpx));
    await fresh.importRecordings(recordings);
    final other = AppDatabase();
    await other.open(factory: databaseFactoryFfi, path: p.join(dir.path, 'other.db'));
    addTearDown(other.close);
    await other.importBackedUpDay(day, recordings);
    Future<List<Map<String, Object?>>> rows(AppDatabase db) =>
        db.db.rawQuery('SELECT day, t, lat, lon, alt, speed, accuracy, heading, pressure FROM points ORDER BY t');
    expect(await rows(other), await rows(fresh));
  });

  test('a day recorded in another time zone comes back as the day it was', () async {
    // Skied late in a zone west of this phone: the last fixes are past
    // midnight by this phone's clock, yet they were stored under the day
    // before, and that is the day the server holds them as.
    final midnight = DateTime(2026, 2, 11);
    final day = dayKey(midnight.subtract(const Duration(hours: 1)));
    final points = [
      for (int i = 0; i < 240; i++)
        TrackPoint(t: midnight.millisecondsSinceEpoch - 120000 + i * 1000, lat: 39.6 + i * 1e-5, lon: -106.35, alt: 3000.0 - i, speed: 7),
    ];
    final id = await phone.createSession(points.first.t);
    await phone.db.transaction((txn) async {
      for (final pt in points) {
        await txn.insert('points',
            {'session_id': id, 'day': day, 't': pt.t, 'lat': pt.lat, 'lon': pt.lon, 'alt': pt.alt, 'speed': pt.speed, 'accuracy': -1, 'heading': -1, 'pressure': -1});
      }
    });
    await phone.endSession(id, points.last.t);
    expect((await phone.listDays()).single.pointCount, 240);

    final recordings = unpackDayFile(packDayFile((await buildDayGpx(phone, day)).gpx));
    expect(recordings.single.every((pt) => fixBelongsToDay(day, pt.t)), isTrue);
    final write = await fresh.importBackedUpDay(day, recordings);
    expect(write.days, {day: ImportDayStatus.ok});
    final listed = await fresh.listDays();
    expect(listed.map((d) => (d.day, d.pointCount)), [(day, 240)]);
    expect((await fresh.sessionSummaries()).length, 1);
  });

  test('what is not a day file is refused, and a far-away date is not that day', () {
    expect(() => unpackDayFile([1, 2, 3]), throwsFormatException);
    expect(() => unpackDayFile(packDayFile('hello')), throwsFormatException);
    expect(unpackDayFile(packDayFile('<gpx creator="x"></gpx>')), isEmpty);
    expect(fingerprintOf(const []), isNull);
    final noon = DateTime.utc(2026, 12, 9, 12).millisecondsSinceEpoch;
    expect(fixBelongsToDay(20261209, noon + 25 * 3600000), isTrue); // late evening on a Pacific island
    expect(fixBelongsToDay(20261209, noon - 25 * 3600000), isTrue);
    expect(fixBelongsToDay(20261209, noon + 3 * 86400000), isFalse);
  });
}

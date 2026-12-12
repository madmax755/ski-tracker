// Days recorded with a stuck fused altitude get the receiver's, once.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/core/account/models.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/gnss_fix.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/altitude_mending.dart';
import 'package:skitracker/services/diagnostics.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  const correction = 51.2;

  /// Both sources for [seconds] of a lift from [t0], as they were kept: the
  /// receiver climbs 2.5 m a second from 1786.2 m and reaches the recorder
  /// 10 ms before the fused fix of that second, whose altitude is [fused]'s.
  List<GnssFix> lift(int t0, int seconds, double Function(int i, double receiver) fused) => [
        for (int i = 0; i < seconds; i++) ...[
          GnssFix(
            source: GnssSource.gps,
            t: t0 + i * 1000 + 405,
            receivedAt: t0 + i * 1000 - 10,
            lat: 45.3 + i * 0.00004,
            lon: 6.5,
            alt: 1786.2 + i * 2.5,
            verticalAccuracy: 2.5,
          ),
          GnssFix(
            source: GnssSource.fused,
            t: t0 + i * 1000,
            receivedAt: t0 + i * 1000,
            lat: 45.3 + i * 0.00004,
            lon: 6.5,
            alt: fused(i, 1786.2 + i * 2.5),
          ),
        ],
      ];

  double stuck(int i, double receiver) => 1786.2;
  double moving(int i, double receiver) => receiver + 0.3;

  /// What a recording made of the fused fixes of [fixes] stored.
  Map<int, double> storedOf(List<GnssFix> fixes, {double? less = correction}) => {
        for (final f in fixes)
          if (f.source == GnssSource.fused) f.t: f.alt! - (less ?? 0),
      };

  group('which points get another altitude', () {
    const t0 = 1797064440000;

    test('from the fix that proves the fused altitude stuck, every point has the receiver\'s', () {
      final fixes = lift(t0, 60, stuck);
      final mended = mendedAltitudes(fixes, storedOf(fixes), correction: correction);
      // 8 m of climbing are the proof: the fifth second. The four before it
      // could not be told from standing still and stay as they are.
      expect(mended.keys, [for (int i = 4; i < 60; i++) t0 + i * 1000]);
      for (int i = 4; i < 60; i++) {
        expect(mended[t0 + i * 1000], closeTo(1786.2 + i * 2.5 - correction, 1e-9));
      }
    });

    test('a fused altitude that moves is left alone', () {
      final fixes = lift(t0, 600, moving);
      expect(mendedAltitudes(fixes, storedOf(fixes), correction: correction), isEmpty);
    });

    test('a recording whose altitude was chosen while it was made needs nothing', () {
      final fixes = lift(t0, 60, stuck);
      final stored = storedOf(fixes);
      mendedAltitudes(fixes, stored, correction: correction).forEach((t, alt) => stored[t] = alt);
      expect(mendedAltitudes(fixes, stored, correction: correction), isEmpty);
    });

    test('only fixes that were stored are points', () {
      final fixes = lift(t0, 60, stuck);
      final stored = storedOf(fixes)..removeWhere((t, _) => (t - t0) % 3000 != 0);
      final mended = mendedAltitudes(fixes, stored, correction: correction);
      expect(mended.keys, [for (int i = 6; i < 60; i += 3) t0 + i * 1000]);
    });

    test('with no correction written down, a point moves by what the two altitudes differ', () {
      final fixes = lift(t0, 20, stuck);
      // Stored with a correction nobody noted.
      final stored = storedOf(fixes, less: 48);
      final mended = mendedAltitudes(fixes, stored);
      expect(mended[t0 + 10000], closeTo(1786.2 + 25 - 48, 1e-9));
    });

    test('without the receiver\'s fixes there is nothing to mend from', () {
      final fixes = lift(t0, 60, stuck).where((f) => f.source == GnssSource.fused).toList();
      expect(mendedAltitudes(fixes, storedOf(fixes), correction: correction), isEmpty);
      expect(mendedAltitudes(const [], {t0: 1735.0}, correction: correction), isEmpty);
    });
  });

  group('on the phone', () {
    late Directory dir;
    late AppDatabase db;
    late AppSettings settings;
    final friday = DateTime(2026, 12, 11, 9), saturday = DateTime(2026, 12, 12, 9);

    setUpAll(sqfliteFfiInit);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = AppSettings();
      await settings.load();
      dir = Directory.systemTemp.createTempSync('ski-mending-test-');
      db = AppDatabase();
      await db.open(factory: databaseFactoryFfi, path: p.join(dir.path, 'ski_tracker.db'));
    });

    tearDown(() async {
      await db.close();
      dir.deleteSync(recursive: true);
    });

    /// A recording of [seconds] of the lift from [start], with what was kept
    /// beside it ([kept] false: nothing, as before fixes were kept).
    Future<int> record(DateTime start, int seconds, double Function(int, double) fused, {bool kept = true}) async {
      final t0 = start.millisecondsSinceEpoch;
      final fixes = lift(t0, seconds, fused);
      final sid = await db.createSession(t0);
      await db.setSessionAltOffset(sid, correction);
      for (final f in fixes.where((f) => f.source == GnssSource.fused)) {
        await db.insertPoint(
            sid, TrackPoint(t: f.t, lat: f.lat, lon: f.lon, alt: f.alt! - correction, speed: 2.5, accuracy: 4, heading: 0));
      }
      if (kept) {
        for (final f in fixes) {
          await db.insertGnssFix(sid, f);
        }
      }
      await db.endSession(sid, t0 + seconds * 1000);
      await db.db.insert('day_summaries', {'day': dayKey(start), 'point_count': seconds, 'stats': '{}'});
      return sid;
    }

    Future<List<double>> altitudes(int sid) async => [for (final pt in await db.pointsForSession(sid)) pt.alt];

    Future<List<Object?>> summarised() async => [
          for (final r in await db.db.query('day_summaries', orderBy: 'day')) r['day'],
        ];

    test('a stuck recording is mended, the others are not touched, and it is done once', () async {
      final good = await record(friday, 120, moving);
      final bad = await record(saturday, 120, stuck);
      final before = await altitudes(good);
      await settings.setAccountSync(
          const AccountSyncState(accountId: 'a1', uploaded: {20261211: '120-a-b', 20261212: '120-c-d'}));

      final changed = await mendStuckAltitudes(db, settings, diagnostics: Diagnostics(db, source: 'app'));
      expect(changed, 116);
      final after = await altitudes(bad);
      expect(after.take(4), everyElement(closeTo(1786.2 - correction, 1e-9)));
      for (int i = 4; i < 120; i++) {
        expect(after[i], closeTo(1786.2 + i * 2.5 - correction, 1e-9));
      }
      expect(await altitudes(good), before);
      // Nothing else of a point changed.
      final pt = (await db.pointsForSession(bad))[50];
      expect([pt.t, pt.speed, pt.accuracy], [saturday.millisecondsSinceEpoch + 50000, 2.5, 4]);
      expect(pt.lat, closeTo(45.3 + 50 * 0.00004, 1e-12));
      // Its day is summarised afresh and backed up again; the other day is as it was.
      expect(await summarised(), [20261211]);
      expect(settings.accountSync.uploaded, {20261211: '120-a-b'});
      expect(settings.accountSync.accountId, 'a1');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final said = [for (final e in await db.events()) if (e.kind == DiagKind.altitude) e.message];
      expect(said, ['Recording #$bad: fused altitude was stuck, 116 of 120 points given the GPS receiver\'s']);

      // The fixes stay for their thirty days, and it is never gone through again.
      expect(await db.gnssFixesForSession(bad), hasLength(240));
      expect(settings.altitudesMended, isTrue);
      await db.setAltitudes(bad, {saturday.millisecondsSinceEpoch + 50000: 9.0});
      expect(await mendStuckAltitudes(db, settings), 0);
      expect((await altitudes(bad))[50], 9.0);
      final again = AppSettings();
      await again.load();
      expect(again.altitudesMended, isTrue);
    });

    test('with nothing kept beside any recording it is simply done', () async {
      final old = await record(friday, 60, stuck, kept: false);
      final before = await altitudes(old);
      expect(await mendStuckAltitudes(db, settings), 0);
      expect(await altitudes(old), before);
      expect(await summarised(), [20261211]);
      expect(settings.altitudesMended, isTrue);
    });

    test('a recording made by a build that chose while recording is found right', () async {
      final sid = await record(saturday, 120, stuck);
      expect(await mendStuckAltitudes(db, settings), 116);
      final mended = await altitudes(sid);
      // The same phone a second time (settings restored from before).
      SharedPreferences.setMockInitialValues({});
      final fresh = AppSettings();
      await fresh.load();
      await db.db.insert('day_summaries', {'day': 20261212, 'point_count': 120, 'stats': '{}'});
      expect(await mendStuckAltitudes(db, fresh), 0);
      expect(await altitudes(sid), mended);
      expect(await summarised(), [20261212]);
    });
  });
}

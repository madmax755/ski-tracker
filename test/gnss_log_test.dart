import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/gnss_fix.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/services/gnss_log.dart';

/// Only the one table the log writes to.
class _Db implements AppDatabase {
  final List<(int, GnssFix)> rows = [];
  bool fail = false;

  @override
  Future<void> insertGnssFix(int sessionId, GnssFix f) async {
    if (fail) throw StateError('disk full');
    rows.add((sessionId, f));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Db db;
  late List<String> said;

  GnssFix fix(int i, {String source = GnssSource.gps}) =>
      GnssFix(source: source, t: 1000 + i, receivedAt: 1000 + i, lat: 45.3, lon: 6.5, alt: 2400.0 + i, accuracy: 3.8);

  Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  /// Waits, a few milliseconds at a time, until [done]: no test here depends
  /// on how fast the machine is.
  Future<void> until(bool Function() done) async {
    for (int i = 0; i < 1000 && !done(); i++) {
      await wait(5);
    }
    expect(done(), isTrue);
  }

  /// A log with the retries of a day on the mountain cut down to
  /// milliseconds. Silence is only looked for when [quiet] says after how long.
  GnssLog log(RawGnssSource source, {Duration quiet = const Duration(hours: 1)}) => GnssLog(
        db,
        source,
        onStatus: said.add,
        retryAfter: const Duration(milliseconds: 10),
        slowRetryAfter: const Duration(milliseconds: 30),
        quietAfter: quiet,
        restartAfter: quiet * 2,
        checkEvery: const Duration(milliseconds: 10),
      );

  setUp(() {
    db = _Db();
    said = [];
  });

  group('GnssLog', () {
    test('writes each fix as it arrives and says once that the receiver works', () async {
      final c = StreamController<GnssFix>.broadcast();
      final l = log(() => c.stream)..start(7);
      c
        ..add(fix(0))
        ..add(fix(1))
        ..add(fix(2));
      await wait(5);
      expect(db.rows.map((r) => (r.$1, r.$2.t)), [(7, 1000), (7, 1001), (7, 1002)]);
      expect([l.stored, l.failed, l.fusedStored], [3, 0, 0]);
      expect(said, ['working, first fix at 4 m accuracy']);
      await l.stop();
      expect(c.hasListener, isFalse);
      // After the end nothing is written, by either way in.
      l.keep(fix(3));
      await wait(5);
      expect(db.rows, hasLength(3));
    });

    test('fused fixes handed to it go into the same table, counted apart', () async {
      final c = StreamController<GnssFix>.broadcast();
      final l = log(() => c.stream)..start(1);
      l.keep(fix(0, source: GnssSource.fused));
      c.add(fix(1));
      await wait(5);
      expect(db.rows.map((r) => r.$2.source), ['fused', 'gps']);
      expect([l.stored, l.fusedStored], [1, 1]);
      expect(l.summary, matches(RegExp(r'^1 raw GPS fixes stored, the last \d s ago, 1 fused fixes kept as delivered$')));
      await l.stop();
    });

    test('a stream that fails is started again and again, and it says so twice at most', () async {
      int starts = 0;
      final l = log(() {
        starts++;
        return Stream<GnssFix>.error(Exception('PERMISSION_DENIED'));
      })
        ..start(1);
      // The first try, the quick retries and on into the slow ones.
      await until(() => starts >= 8);
      expect(said, [
        'unavailable: Exception: PERMISSION_DENIED',
        'still unavailable, now tried every 0 s: Exception: PERMISSION_DENIED',
      ]);
      await l.stop();
      final after = starts;
      await wait(100);
      expect(starts, after);
    });

    test('once it works again, it says so and a later failure is retried afresh', () async {
      int starts = 0;
      StreamController<GnssFix>? c;
      final l = log(() {
        starts++;
        if (starts == 1) throw StateError('no plugin yet');
        return (c = StreamController<GnssFix>.broadcast()).stream;
      })
        ..start(1);
      await until(() => starts == 2);
      c!.add(fix(0));
      await wait(5);
      expect(said, ['unavailable: Bad state: no plugin yet', 'working, first fix at 4 m accuracy']);
      c!.addError(Exception('lost'));
      await until(() => starts == 3);
      c!.add(fix(1));
      await wait(5);
      expect(said.sublist(2), ['unavailable: Exception: lost', 'working, first fix at 4 m accuracy']);
      expect(l.stored, 2);
      await l.stop();
      expect(c!.hasListener, isFalse);
    });

    test('silence is reported once, the request is made afresh while it lasts, and the return is noted', () async {
      final made = <StreamController<GnssFix>>[];
      final l = log(() {
        final c = StreamController<GnssFix>.broadcast();
        made.add(c);
        return c.stream;
      }, quiet: const Duration(milliseconds: 40))
        ..start(1);
      // Quiet from the start: said once, however long it lasts, and the
      // request made again, the old one given up.
      await until(() => made.length >= 3 && made.last.hasListener);
      expect(said.single, startsWith('no fix '));
      expect(said.single, endsWith('after starting'));
      expect(made.where((c) => c.hasListener), [made.last]);

      made.last.add(fix(0));
      await wait(1);
      expect(said[1], 'delivering again');
      expect(l.stored, 1);

      // Quiet again, after having delivered.
      await until(() => said.length >= 3);
      expect(said[2], startsWith('no fix for '));
      await until(() => made.last.hasListener);
      made.last.add(fix(1));
      await wait(1);
      expect(said[3], startsWith('delivering again after '));
      await l.stop();
      expect(made.any((c) => c.hasListener), isFalse);
    });

    test('writes that fail are counted and said once; twenty in a row end it', () async {
      final c = StreamController<GnssFix>.broadcast();
      final l = log(() => c.stream)..start(1);
      c.add(fix(0));
      await wait(5);
      db.fail = true;
      c
        ..add(fix(1))
        ..add(fix(2));
      await wait(5);
      db.fail = false;
      c.add(fix(3));
      await wait(5);
      expect([l.stored, l.failed, l.isRunning], [2, 2, true]);
      expect(said, ['working, first fix at 4 m accuracy', 'fixes cannot be saved: Bad state: disk full']);

      db.fail = true;
      for (int i = 0; i < 25; i++) {
        c.add(fix(10 + i));
      }
      await wait(10);
      expect([l.stored, l.failed, l.isRunning], [2, 22, false]);
      expect(said.last, 'given up: 20 fixes in a row could not be saved');
      expect(said, hasLength(3));
      expect(c.hasListener, isFalse);
      expect(l.summary, endsWith('22 COULD NOT BE SAVED, given up'));
    });

    test('a status listener that throws, or a source that throws every time, never gets out', () async {
      final l = GnssLog(db, () => throw StateError('boom'),
          onStatus: (_) => throw StateError('log gone'), retryAfter: const Duration(milliseconds: 5));
      expect(() => l.start(1), returnsNormally);
      await wait(30);
      l.keep(fix(0));
      await wait(5);
      expect(db.rows, hasLength(1));
      await expectLater(l.stop(), completes);
    });
  });

  group('a fix from the platform', () {
    test('carries everything the receiver reported', () {
      final f = GnssFix.fromPlatform({
        't': 1796900000123,
        'elapsedMs': 86400123,
        'lat': 45.3212345,
        'lon': 6.5398765,
        'provider': 'gps',
        'alt': 2412.337890625,
        'acc': 3.7899999618530273,
        'vAcc': 5.5,
        'speed': 12.25,
        'speedAcc': 0.4000000059604645,
        'bearing': 181.5,
        'bearingAcc': 2.5,
        'mslAlt': 2361.1,
        'mslAcc': 5.6,
        'sats': 23,
        'cn0Mean': 31,
        'cn0Max': 44,
      }, receivedAt: 1796900000200)!;
      expect([f.source, f.t, f.receivedAt, f.elapsedMs, f.lat, f.lon, f.provider], //
          ['gps', 1796900000123, 1796900000200, 86400123, 45.3212345, 6.5398765, 'gps']);
      expect([f.alt, f.accuracy, f.verticalAccuracy, f.speed, f.speedAccuracy, f.bearing, f.bearingAccuracy], //
          [2412.337890625, 3.7899999618530273, 5.5, 12.25, 0.4000000059604645, 181.5, 2.5]);
      expect([f.mslAlt, f.mslAccuracy, f.satellites, f.cn0Mean, f.cn0Max], [2361.1, 5.6, 23, 31, 44]);
    });

    test('what the receiver did not report is unknown, not 0', () {
      final f = GnssFix.fromPlatform({'t': 5, 'lat': 45.0, 'lon': 6.0, 'provider': 'gps', 'alt': double.nan}, receivedAt: 9)!;
      expect([
        f.alt, f.accuracy, f.verticalAccuracy, f.speed, f.speedAccuracy, f.bearing, f.bearingAccuracy, //
        f.mslAlt, f.mslAccuracy, f.satellites, f.cn0Mean, f.cn0Max, f.elapsedMs,
      ], List<Object?>.filled(13, null));
      // A real zero stays a zero.
      final still = GnssFix.fromPlatform({'t': 5, 'lat': 45.0, 'lon': 6.0, 'speed': 0.0, 'alt': 0.0, 'sats': 0}, receivedAt: 9)!;
      expect([still.speed, still.alt, still.satellites, still.provider], [0.0, 0.0, 0, null]);
    });

    test('without a time or a position it is no fix', () {
      expect(GnssFix.fromPlatform({'lat': 45.0, 'lon': 6.0}, receivedAt: 1), isNull);
      expect(GnssFix.fromPlatform({'t': 5, 'lat': 45.0}, receivedAt: 1), isNull);
      expect(GnssFix.fromPlatform({'t': 5, 'lat': double.nan, 'lon': 6.0}, receivedAt: 1), isNull);
      expect(GnssFix.fromPlatform({'t': '5', 'lat': 45.0, 'lon': 6.0}, receivedAt: 1), isNull);
      expect(GnssFix.fromPlatform(const {}, receivedAt: 1), isNull);
    });
  });

  group('the comparison file', () {
    test('has one line per fix under a header, empty where a value is unknown', () {
      final t = DateTime.utc(2026, 12, 10, 8, 30, 15, 250).millisecondsSinceEpoch;
      final csv = gnssFixesCsv([
        (
          sessionId: 12,
          fix: GnssFix(
            source: GnssSource.gps,
            t: t,
            receivedAt: t + 85,
            lat: 45.3212345678,
            lon: 6.5398765432,
            alt: 2412.337890625,
            accuracy: 3.7899999618530273,
            verticalAccuracy: 5.5,
            speed: 12.25,
            speedAccuracy: 0.4000000059604645,
            bearing: 181.5,
            bearingAccuracy: 2,
            mslAlt: 2361.1,
            mslAccuracy: 5.599999904632568,
            satellites: 23,
            cn0Mean: 31,
            cn0Max: 44,
            elapsedMs: 86400123,
            provider: 'gps',
          ),
        ),
        (sessionId: 12, fix: GnssFix(source: GnssSource.fused, t: t + 1000, receivedAt: t + 1300, lat: 45.33, lon: 6.5, speed: 0)),
      ]);
      final lines = csv.trimRight().split('\n');
      expect(lines, hasLength(3));
      expect(lines[0], gnssCsvColumns.join(','));
      expect(
          lines[0],
          'source,session,time_utc,t_ms,received_ms,lat,lon,alt_ellipsoid_m,alt_msl_m,h_acc_m,v_acc_m,msl_acc_m,'
          'speed_mps,speed_acc_mps,bearing_deg,bearing_acc_deg,satellites,cn0_mean_dbhz,cn0_max_dbhz,elapsed_ms,provider');
      expect(
          lines[1],
          'gps,12,2026-12-10T08:30:15.250Z,$t,${t + 85},45.3212345678,6.5398765432,2412.337890625,2361.1,'
          '3.79,5.5,5.6,12.25,0.4,181.5,2,23,31,44,86400123,gps');
      expect(lines[2], 'fused,12,2026-12-10T08:30:16.250Z,${t + 1000},${t + 1300},45.33,6.5,,,,,,0,,,,,,,,');
      for (final line in lines) {
        expect(line.split(','), hasLength(gnssCsvColumns.length), reason: line);
      }
    });

    test('a height repeated exactly reads exactly the same, one a hair apart does not', () {
      GnssFix at(double alt) => GnssFix(source: GnssSource.gps, t: 1, receivedAt: 1, lat: 45, lon: 6, alt: alt);
      final lines = gnssFixesCsv([
        (sessionId: 1, fix: at(2412.337890625)),
        (sessionId: 1, fix: at(2412.337890625)),
        (sessionId: 1, fix: at(2412.3378906250005)),
      ]).trimRight().split('\n');
      String alt(String line) => line.split(',')[gnssCsvColumns.indexOf('alt_ellipsoid_m')];
      expect(alt(lines[1]), alt(lines[2]));
      expect(alt(lines[3]), isNot(alt(lines[2])));
    });

    test('with no fixes it is the header alone', () {
      expect(gnssFixesCsv(const []).trim(), gnssCsvColumns.join(','));
    });
  });
}

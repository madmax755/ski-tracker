import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:skitracker/data/database.dart';
import 'package:skitracker/services/diagnostics.dart';
import 'package:skitracker/services/permissions.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory dir;
  late AppDatabase db;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('ski-diag-test-');
    db = AppDatabase();
    await db.open(factory: databaseFactoryFfi, path: p.join(dir.path, 'ski_tracker.db'));
  });

  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));

  group('Diagnostics', () {
    test('lines from both sides land in the one table, in order', () async {
      final app = Diagnostics(db, source: 'app');
      final service = Diagnostics(db, source: 'service');
      app.log(DiagKind.appStart, 'App opened');
      service.log(DiagKind.recStart, 'Recording #1 started by the app');
      app.log(DiagKind.request, 'STOP pressed');
      await settle();
      final events = await db.events();
      expect(events.map((e) => '${e.source} ${e.kind} ${e.message}'), [
        'app app-start App opened',
        'service rec-start Recording #1 started by the app',
        'app request STOP pressed',
      ]);
    });

    test('repeats inside the throttle time are counted, not written', () async {
      final d = Diagnostics(db, source: 'service');
      for (int i = 0; i < 500; i++) {
        d.log(DiagKind.gpsError, 'Location stream failed', atMostEvery: const Duration(milliseconds: 300));
      }
      d.log(DiagKind.gap, 'another kind is not held back', atMostEvery: const Duration(minutes: 5));
      await Future<void>.delayed(const Duration(milliseconds: 350));
      d.log(DiagKind.gpsError, 'Location stream failed', atMostEvery: const Duration(milliseconds: 300));
      await settle();
      expect((await db.events()).map((e) => e.message), [
        'Location stream failed',
        'another kind is not held back',
        'Location stream failed (499 more like this not logged)',
      ]);
    });

    test('never throws: closed database, oversized message', () async {
      final closed = AppDatabase();
      final d = Diagnostics(closed, source: 'app');
      d.log(DiagKind.error, 'nowhere to go');
      await d.prune();
      await d.logEnvironment();

      Diagnostics(db, source: 'app').log(DiagKind.error, 'x' * 5000);
      await settle();
      expect((await db.events()).single.message.length, 601);
    });

    test('the device line can be gathered where no plugin answers', () async {
      final d = Diagnostics(db, source: 'app');
      await d.logEnvironment();
      await settle();
      final line = (await db.events()).single;
      expect(line.kind, DiagKind.device);
      expect(line.message, contains('unknown device'));
      expect(line.message, contains('location service OFF'));
    });

    test('prune keeps the log bounded', () async {
      final d = Diagnostics(db, source: 'app');
      // In one go: four thousand separate writes took over 30 s on a busy
      // build machine.
      final batch = db.db.batch();
      for (int i = 0; i < AppDatabase.maxEvents + 50; i++) {
        batch.insert('events', {'t': i, 'src': 'app', 'kind': 'k', 'msg': '$i'});
      }
      await batch.commit(noResult: true);
      await d.prune();
      final events = await db.events();
      expect(events, hasLength(AppDatabase.maxEvents));
      expect(events.first.message, '50');
    });
  });

  test('describeReliability spells out what is wrong', () {
    expect(
      describeReliability(const ReliabilityStatus(
        locationServiceOn: true,
        locationGranted: true,
        locationAlways: false,
        preciseLocation: true,
        notificationsGranted: true,
        batteryUnrestricted: false,
      )),
      'location service on, location permission while in use, notifications allowed, '
      'battery optimisation ON (Android may stop recording)',
    );
  });

  test('formatSpan', () {
    expect(formatSpan(45000), '45 s');
    expect(formatSpan(252000), '4 min 12 s');
    expect(formatSpan(3780000), '1 h 03 min');
  });

  test('the report is readable text with recordings and the log, and no positions', () async {
    final day = DateTime(2026, 12, 4, 9, 2, 11);
    final t0 = day.millisecondsSinceEpoch;
    final text = formatDiagnosticsReport(
      now: DateTime(2026, 12, 5, 18, 30),
      header: ['App 1.0.1+2', 'Phone: OnePlus CPH2449 · Android 14 (API 34)'],
      sessions: [
        SessionSummary(3, t0 + 90000000, null, 10, t0 + 90000000, t0 + 90009000, 0),
        SessionSummary(2, t0 + 86400000, null, 0, null, null, 0),
        SessionSummary(1, t0, t0 + 6 * 3600000, 18000, t0 + 4000, t0 + 6 * 3600000 - 2000, 17990),
      ],
      events: [
        EventRow(t0, 'app', DiagKind.request, 'START pressed'),
        EventRow(t0 + 1000, 'service', DiagKind.recStart, 'Recording #1 started by the app'),
        EventRow(t0 + 86400000, 'service', DiagKind.gap, 'No stored fix for 4 min 12 s, moved 1840 m'),
      ],
    );
    expect(text, startsWith('Fall Line: Ski Tracker diagnostics\nWritten 2026-12-05 18:30:00 (phone time, UTC'));
    expect(text, contains('Phone: OnePlus CPH2449'));
    expect(text, contains('  #2  2026-12-05 09:02:11 to STILL OPEN  0 points\n'));
    expect(text, contains('0 % with pressure (altitude: GPS only, no barometer readings)\n'));
    expect(
        text,
        contains('  #1  2026-12-04 09:02:11 to 2026-12-04 15:02:11  18000 points, '
            'first 09:02:15, last 15:02:09, 100 % with pressure (altitude: barometer + GPS)\n'));
    expect(text, contains('  --- 2026-12-04 ---\n  09:02:11  app      request          START pressed\n'));
    expect(text, contains('  09:02:12  service  rec-start        Recording #1 started by the app\n'));
    expect(text, contains('  --- 2026-12-05 ---\n  09:02:11  service  gap              No stored fix for 4 min 12 s'));
    // Nothing about raw GPS where there is none to keep (an iPhone).
    expect(text, isNot(contains('raw GPS')));
  });

  test('the report says how many raw GPS fixes each recording has, and says none where there could be some', () {
    final t0 = DateTime(2026, 12, 10, 9).millisecondsSinceEpoch;
    String report({required bool rawGps}) => formatDiagnosticsReport(
          now: DateTime(2026, 12, 10, 18),
          header: const [],
          sessions: [
            SessionSummary(2, t0 + 3600000, null, 10, t0 + 3600000, t0 + 3609000, 0, altOffset: 51.2),
            SessionSummary(1, t0, t0 + 3000000, 2400, t0, t0 + 3000000, 0, rawFixes: 2987),
          ],
          events: const [],
          rawGps: rawGps,
        );
    final android = report(rawGps: true);
    expect(android, contains('altitude correction 51.2 m, 0 raw GPS fixes\n'));
    expect(android, contains('no barometer readings), 2987 raw GPS fixes\n'));
    final other = report(rawGps: false);
    expect(other, contains('altitude correction 51.2 m\n'));
    expect(other, contains(', 2987 raw GPS fixes\n'));
  });
}

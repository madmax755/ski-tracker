import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/core/device_guidance.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/services/diagnostics.dart';
import 'package:skitracker/services/permissions.dart';
import 'package:skitracker/ui/setup/check_card.dart';
import 'package:skitracker/ui/setup/checklist.dart';
import 'package:skitracker/ui/setup/interruptions.dart';
import 'package:skitracker/ui/setup_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_phone.dart';
import 'support/settings_app.dart';

void main() {
  RecordingChecklist build(PermissionsFake phone, {Set<String> confirmed = const {}}) =>
      RecordingChecklist.build(status: phone.status, device: phone.device, confirmed: confirmed);

  group('checklist summary', () {
    test('everything set on a phone with nothing to do by hand', () {
      final list = build(fakePhone(manufacturer: 'Google'));
      expect(list.checks.map((c) => c.id), ['location-on', 'location-permission', 'notifications', 'battery', 'location-always']);
      expect(list.checks.every((c) => c.state == CheckState.done), isTrue);
      expect(list.manual, isEmpty);
      final s = list.summary;
      expect((s.toFix, s.toCheck, s.outstanding), (0, 0, 0));
      expect(s.ready, isTrue);
      expect(s.complete, isTrue);
      expect(s.label, 'Ready');
      expect(s.verdict, 'READY');
      expect(s.headline, 'Ready to record all day');
    });

    test('counts what needs fixing, singular and plural', () {
      final two = build(fakePhone(manufacturer: 'Google', battery: false, notifications: false)).summary;
      expect(two.toFix, 2);
      expect(two.ready, isFalse);
      expect(two.label, '2 things to fix');
      expect(two.headline, '2 things to fix');
      final one = build(fakePhone(manufacturer: 'Google', battery: false)).summary;
      expect(one.label, '1 thing to fix');
      final all = build(fakePhone(serviceOn: false, granted: false, battery: false, notifications: false)).summary;
      expect(all.toFix, 4);
    });

    test('"all the time" is only recommended and never counted', () {
      final list = build(fakePhone(manufacturer: 'Google', always: false));
      final always = list.checks.singleWhere((c) => c.id == 'location-always');
      expect(always.state, CheckState.recommended);
      expect(always.optional, isTrue);
      expect(always.fix, FixAction.requestAlwaysLocation);
      expect(list.summary.label, 'Ready');
    });

    test('by-hand steps of the maker count until they are ticked off', () {
      final phone = fakePhone(manufacturer: 'OnePlus');
      final open = build(phone);
      expect(open.manual.map((c) => c.id), ['background-activity', 'lock-recents']);
      expect(open.manual.every((c) => c.state == CheckState.cantTell && c.manual), isTrue);
      expect(open.manual.first.fix, FixAction.openAppSettings);
      expect(open.manual.last.fix, isNull);
      expect(open.summary.toFix, 0);
      expect(open.summary.toCheck, 2);
      expect(open.summary.ready, isTrue);
      expect(open.summary.complete, isFalse);
      expect(open.summary.label, '2 settings to check');
      expect(open.summary.headline, '2 phone settings to check by hand');

      final half = build(phone, confirmed: {'lock-recents'});
      expect(half.summary.label, '1 setting to check');
      expect(half.manual.last.state, CheckState.done);

      final done = build(phone, confirmed: {'lock-recents', 'background-activity', 'something-else'});
      expect(done.summary.label, 'Ready');
      expect(done.summary.complete, isTrue);
    });

    test('things to fix come before things to check', () {
      final s = build(fakePhone(manufacturer: 'OnePlus', battery: false)).summary;
      expect((s.toFix, s.toCheck), (1, 2));
      expect(s.label, '1 thing to fix');
      expect(s.outstanding, 3);
    });

    test('approximate location is something to fix, with its own fix', () {
      final item = build(fakePhone(precise: false)).checks.singleWhere((c) => c.id == 'location-permission');
      expect(item.state, CheckState.needsAction);
      expect(item.fix, FixAction.requestPreciseLocation);
      final denied = build(fakePhone(granted: false)).checks.singleWhere((c) => c.id == 'location-permission');
      expect(denied.fix, FixAction.requestLocation);
    });

    test('the battery check says where the setting is on this make of phone', () {
      final onePlus = build(fakePhone(manufacturer: 'OnePlus', battery: false)).checks.singleWhere((c) => c.id == 'battery');
      expect(onePlus.fix, FixAction.requestBatteryExemption);
      expect(onePlus.note, contains('Optimise battery use'));
      final xiaomi = build(fakePhone(manufacturer: 'Xiaomi', battery: false)).checks.singleWhere((c) => c.id == 'battery');
      expect(xiaomi.note, isNull);
    });

    test('an iPhone has no notification or battery check', () {
      final list = build(fakePhone(ios: true, always: false));
      expect(list.checks.map((c) => c.id), ['location-on', 'location-permission', 'location-always']);
      expect(list.guidance.maker, 'iPhone');
      expect(list.manual.single.id, 'ios-background-refresh');
      expect(list.summary.label, '1 setting to check');
    });

    test('every check that is not done says what it protects against and how to fix it', () {
      for (final maker in ['', ...androidGuidanceByManufacturer.keys]) {
        final list = build(fakePhone(
            manufacturer: maker, serviceOn: false, granted: false, battery: false, notifications: false));
        for (final c in [...list.checks, ...list.manual]) {
          expect(c.protects.trim(), isNotEmpty, reason: '$maker ${c.id}');
          if (!c.manual) {
            expect(c.fix, isNotNull, reason: '$maker ${c.id}');
            expect(c.fixLabel, isNotNull, reason: '$maker ${c.id}');
          }
        }
      }
    });

    testWidgets('ChecklistSummary.load asks the phone and uses what was ticked off', (tester) async {
      final app = await makeTestApp(tester, prefs: {
        'setupConfirmed': ['background-activity'],
      });
      usePhone(fakePhone(manufacturer: 'OnePlus'));
      final s = await ChecklistSummary.load(app.settings);
      expect((s.toFix, s.toCheck), (0, 1));
    });
  });

  group('interruptions in the diagnostics log', () {
    final day = DateTime(2026, 12, 4);
    int at(int hour, [int minute = 0, int addDays = 0]) =>
        DateTime(day.year, day.month, day.day + addDays, hour, minute).millisecondsSinceEpoch;
    String gap(int gapMs, int ranMs, {int moved = 420}) =>
        'No stored fix for ${formatSpan(gapMs)}, moved $moved m; meanwhile 0 fixes rejected, '
        'recorder ran about ${formatSpan(ranMs)} of it';

    test('reads the spans the recorder writes', () {
      for (final ms in [45000, 252000, 3780000, 60000, 3600000]) {
        expect(parseSpan(formatSpan(ms)), ms, reason: formatSpan(ms));
      }
      expect(parseSpan('soon'), isNull);
      expect(parseSpan(''), isNull);
    });

    test('a freeze is a long hole during which the recorder barely ran', () {
      expect(isFreeze(gap(600000, 20000)), isTrue);
      // The recorder was running all along: no GPS (indoors), not a freeze.
      expect(isFreeze(gap(600000, 590000)), isFalse);
      // Too short to matter.
      expect(isFreeze(gap(90000, 5000)), isFalse);
      // The restart is counted as such, not twice.
      expect(isFreeze('No stored fix for 12 min 00 s, moved 900 m; the recorder was restarted in between'), isFalse);
      expect(isFreeze('something else entirely'), isFalse);
    });

    test('the messages parsed here are the ones the recorder writes', () {
      final recorder = File('lib/services/recorder.dart').readAsStringSync();
      expect(recorder, contains("'No stored fix for \${formatSpan(pt.t - prev.t)}, moved "));
      expect(recorder, contains('the recorder was restarted in between'));
      expect(recorder, contains("recorder ran about \${formatSpan(_ticksSinceStored * 5000)} of it"));
    });

    test('a clean day has nothing to report', () {
      expect(summariseInterruptions([]), isNull);
      expect(
        summariseInterruptions([
          EventRow(at(9), 'service', DiagKind.recStart, 'Recording #1 started by the app'),
          EventRow(at(12), 'service', DiagKind.gap, gap(2400000, 2390000, moved: 4)),
          EventRow(at(16), 'service', DiagKind.recStop, 'Recording #1 stopped'),
        ]),
        isNull,
      );
    });

    test('restarts and freezes of the most recent recorded day are counted', () {
      final found = summariseInterruptions([
        // An older day with trouble that no longer matters.
        EventRow(at(10, 0, -1), 'service', DiagKind.recStart, 'Recording #1 started by the app'),
        EventRow(at(11, 0, -1), 'service', DiagKind.recResume, 'Recording #1 continued by Android (service restart)'),
        // The day in question.
        EventRow(at(9), 'service', DiagKind.recStart, 'Recording #2 started by the app'),
        EventRow(at(10), 'service', DiagKind.recResume, 'Recording #2 continued by Android (service restart)'),
        EventRow(at(10, 1), 'service', DiagKind.gap, 'No stored fix for 9 min 00 s, moved 800 m; the recorder was restarted in between'),
        EventRow(at(13), 'service', DiagKind.recResume, 'Recording #2 continued by the app'),
        EventRow(at(14), 'service', DiagKind.gap, gap(480000, 15000)),
      ])!;
      expect((found.restarts, found.freezes, found.count), (2, 1, 3));
      expect(found.title(DateTime(2026, 12, 5, 8)), "Yesterday's recording was interrupted 3 times");
      expect(found.title(DateTime(2026, 12, 4, 20)), "Today's recording was interrupted 3 times");
      expect(found.title(DateTime(2026, 12, 7, 8)), "Friday's recording was interrupted 3 times");
      expect(found.title(DateTime(2026, 12, 15, 8)), 'Your 4 Dec recording was interrupted 3 times');
      expect(found.message(android: true), startsWith('Android closed the recorder 2 times and paused it once'));
      expect(found.message(android: false), startsWith('The phone closed'));
    });

    test('a clean day after a bad one clears the warning', () {
      expect(
        summariseInterruptions([
          EventRow(at(9, 0, -1), 'service', DiagKind.recStart, 'Recording #1 started by the app'),
          EventRow(at(10, 0, -1), 'service', DiagKind.recResume, 'Recording #1 continued by the app'),
          EventRow(at(9), 'service', DiagKind.recStart, 'Recording #2 started by the app'),
        ]),
        isNull,
      );
    });

    test('once is "once"', () {
      final found = summariseInterruptions([
        EventRow(at(9), 'service', DiagKind.recStart, 'Recording #2 started by the app'),
        EventRow(at(10), 'service', DiagKind.recResume, 'Recording #2 continued by the app'),
      ])!;
      expect(found.title(DateTime(2026, 12, 5, 8)), "Yesterday's recording was interrupted once");
    });

    group('from the database', () {
      late Directory dir;
      late AppDatabase db;

      setUp(() async {
        sqfliteFfiInit();
        dir = Directory.systemTemp.createTempSync('ski-interruptions-');
        db = AppDatabase();
        await db.open(factory: databaseFactoryFfi, path: p.join(dir.path, 'ski_tracker.db'));
      });

      tearDown(() async {
        await db.close();
        dir.deleteSync(recursive: true);
      });

      test('reads only the recent, relevant lines', () async {
        final now = DateTime(2026, 12, 5, 8);
        await db.insertEvent(at(9, 0, -30), 'service', DiagKind.recStart, 'Recording #1 started by the app');
        await db.insertEvent(at(10, 0, -30), 'service', DiagKind.recResume, 'Recording #1 continued by the app');
        expect(await loadRecentInterruptions(db, now: now), isNull, reason: 'a month ago is not recent');
        await db.insertEvent(at(9), 'app', DiagKind.appStart, 'App opened');
        await db.insertEvent(at(9), 'service', DiagKind.recStart, 'Recording #2 started by the app');
        await db.insertEvent(at(11), 'service', DiagKind.recResume, 'Recording #2 continued by Android (service restart)');
        final found = await loadRecentInterruptions(db, now: now);
        expect(found!.restarts, 1);
        expect(found.title(now), "Yesterday's recording was interrupted once");
      });

      test('a database that cannot be read means nothing to report', () async {
        expect(await loadRecentInterruptions(AppDatabase()), isNull);
        await db.close();
        expect(await loadRecentInterruptions(db), isNull);
      });
    });
  });

  group('checklist screen', () {
    testWidgets('two things to fix on a OnePlus: summary, guidance, and each button fixes its check', (tester) async {
      usePhoneSize(tester);
      await makeTestApp(tester);
      final phone = usePhone(fakePhone(manufacturer: 'OnePlus', battery: false, notifications: false));
      phone.onPerform = (action) {
        if (action == FixAction.requestNotifications) phone.status = withStatus(phone.status, notifications: true);
        if (action == FixAction.requestBatteryExemption) phone.status = withStatus(phone.status, battery: true);
      };
      await pumpScreen(tester, const SetupScreen());
      expect(tester.takeException(), isNull);
      expect(find.text('Background recording'), findsOneWidget);
      expect(find.text('NOT READY YET'), findsOneWidget);
      expect(find.text('2 things to fix'), findsOneWidget);
      expect(find.text('2 OF 4'), findsOneWidget);
      // The bar's colours are named, with how many of each.
      expect(find.text('2 SET'), findsOneWidget);
      expect(find.text('2 TO FIX'), findsOneWidget);
      expect(find.text('2 BY HAND'), findsOneWidget);
      // What is left to do comes before what is already set.
      final cards = tester.widgetList<CheckCard>(find.byType(CheckCard, skipOffstage: false)).map((c) => c.item.id);
      expect(cards.take(2), ['notifications', 'battery']);

      await reveal(tester, find.text('Allow notifications'));
      await tester.tap(find.text('Allow notifications'));
      await settle(tester);
      expect(phone.performed, [FixAction.requestNotifications]);
      await reveal(tester, find.text('Recording notification allowed'), up: true);
      await reveal(tester, find.text('1 thing to fix'), up: true);

      await reveal(tester, find.text('Turn off for Ski Tracker'));
      await tester.tap(find.text('Turn off for Ski Tracker'));
      await settle(tester);
      expect(phone.performed, [FixAction.requestNotifications, FixAction.requestBatteryExemption]);
      await reveal(tester, find.text('NEARLY READY'), up: true);
      expect(find.text('2 phone settings to check by hand'), findsOneWidget);

      await reveal(tester, find.text('ON YOUR ONEPLUS'));
      await reveal(tester, find.text('Open app settings'));
      expect(find.text('Allow background activity'), findsOneWidget);
      expect(find.text('Settings › Apps › App management › Ski Tracker › Battery usage'), findsOneWidget);
      await tester.tap(find.text('Open app settings'));
      await settle(tester);
      expect(phone.performed.last, FixAction.openAppSettings);
    });

    testWidgets('by-hand steps are ticked off, stored, and can be un-ticked', (tester) async {
      usePhoneSize(tester);
      final app = await makeTestApp(tester);
      usePhone(fakePhone(manufacturer: 'OnePlus'));
      await pumpScreen(tester, const SetupScreen());
      expect(find.text('NEARLY READY'), findsOneWidget);

      for (int i = 0; i < 2; i++) {
        await reveal(tester, find.text("I've done this"));
        await tester.tap(find.text("I've done this").first);
        await settle(tester);
      }
      expect(app.settings.setupConfirmed, {'background-activity', 'lock-recents'});
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('setupConfirmed'), ['background-activity', 'lock-recents']);
      await reveal(tester, find.text('READY'), up: true);
      expect(find.text('Ready to record all day'), findsOneWidget);

      await reveal(tester, find.text('2 OF 2'));
      await reveal(tester, find.byTooltip('Mark as not done'));
      await tester.tap(find.byTooltip('Mark as not done').first);
      await settle(tester);
      expect(app.settings.setupConfirmed, {'lock-recents'});
    });

    testWidgets('checks again when the app comes back to the front', (tester) async {
      usePhoneSize(tester);
      await makeTestApp(tester);
      final phone = usePhone(fakePhone(manufacturer: 'Google', battery: false));
      await pumpScreen(tester, const SetupScreen());
      expect(find.text('1 thing to fix'), findsOneWidget);
      // Fixed in the system's settings, then back to the app.
      phone.status = withStatus(phone.status, battery: true);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(find.text('Ready to record all day'), findsOneWidget);
      expect(find.text('READY'), findsOneWidget);
      await reveal(tester, find.text('ON THIS PHONE'));
    });

    testWidgets('an iPhone gets the iPhone variant', (tester) async {
      usePhoneSize(tester);
      await makeTestApp(tester);
      usePhone(fakePhone(ios: true, always: false));
      await pumpScreen(tester, const SetupScreen());
      expect(find.text('2 OF 2'), findsOneWidget);
      expect(find.textContaining('battery optimisation'), findsNothing);
      expect(find.textContaining('notification'), findsNothing);
      await tester.scrollUntilVisible(find.text('ON YOUR IPHONE'), 120);
      await tester.scrollUntilVisible(find.text('Keep Background App Refresh on'), 120);
      await tester.scrollUntilVisible(find.textContaining('Do not swipe Ski Tracker away in the app switcher'), 120);
      expect(tester.takeException(), isNull);
    });

    testWidgets('says so when a recent recording was interrupted', (tester) async {
      usePhoneSize(tester);
      sqfliteFfiInit();
      final dir = Directory.systemTemp.createTempSync('ski-setup-db-');
      final db = AppDatabase();
      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day - 1, 10).millisecondsSinceEpoch;
      await tester.runAsync(() async {
        await db.open(factory: databaseFactoryFfi, path: p.join(dir.path, 'ski_tracker.db'));
        await db.insertEvent(yesterday, 'service', DiagKind.recStart, 'Recording #1 started by the app');
        await db.insertEvent(yesterday + 3600000, 'service', DiagKind.recResume, 'Recording #1 continued by Android');
        await db.insertEvent(yesterday + 7200000, 'service', DiagKind.recResume, 'Recording #1 continued by the app');
      });
      addTearDown(() async {
        await tester.runAsync(db.close);
        dir.deleteSync(recursive: true);
      });
      await makeTestApp(tester, db: db);
      usePhone(fakePhone(manufacturer: 'Google'));
      await pumpScreen(tester, const SetupScreen());
      await settle(tester);
      expect(find.text("Yesterday's recording was interrupted 2 times"), findsOneWidget);
      // Everything checks out, but that is not called ready.
      expect(find.text('CHECK AGAIN'), findsOneWidget);
      expect(find.text('Everything looks set'), findsOneWidget);
      expect(find.text('Ready to record all day'), findsNothing);
    });

    for (final maker in ['OnePlus', 'Xiaomi', 'samsung', 'HUAWEI', 'Google', 'iphone']) {
      testWidgets('fits a small phone with large text ($maker)', (tester) async {
        usePhoneSize(tester, size: const Size(320, 568), textScale: 1.3);
        await makeTestApp(tester);
        usePhone(maker == 'iphone'
            ? fakePhone(ios: true, granted: false)
            : fakePhone(manufacturer: maker, model: 'A long model name', os: 'Android 15', granted: false, battery: false, notifications: false));
        await pumpScreen(tester, const SetupScreen());
        expect(tester.takeException(), isNull);
        for (int i = 0; i < 20; i++) {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeException(), isNull, reason: 'after scroll $i');
        }
        expect(find.textContaining('carries on with the same recording'), findsOneWidget);
      });
    }
  });
}

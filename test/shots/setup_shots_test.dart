import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:skitracker/data/database.dart';
import 'package:skitracker/services/diagnostics.dart';
import 'package:skitracker/services/permissions.dart';
import 'package:skitracker/ui/setup/location_disclosure.dart';
import 'package:skitracker/ui/setup_screen.dart';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/fake_phone.dart';
import '../support/settings_app.dart';
import 'support.dart';

/// The background checklist on different phones and in different states.
void main() {
  Future<void> render(WidgetTester tester, String name, PermissionsFake phone,
      {Set<String> confirmed = const {}, List<double> scrolls = const []}) async {
    shotPhone(tester);
    final app = await makeShotApp(tester);
    usePhone(phone);
    for (final id in confirmed) {
      await tester.runAsync(() => app.app.settings.setSetupConfirmed(id, true));
    }
    await pumpShot(tester, const SetupScreen());
    await shot(tester, name);
    for (int i = 0; i < scrolls.length; i++) {
      await tester.drag(find.byType(Scrollable).first, Offset(0, -scrolls[i]));
      await shot(tester, '${name}_${i + 2}');
    }
  }

  testWidgets('checklist: all good on a OnePlus', (tester) async {
    await render(tester, 'setup_all_good', fakePhone(manufacturer: 'OnePlus', model: 'CPH2581', os: 'Android 15'),
        confirmed: {'background-activity', 'lock-recents'}, scrolls: [640]);
  }, skip: skipShots != null);

  testWidgets('checklist: two things to fix on a OnePlus, with its guidance', (tester) async {
    await render(
      tester,
      'setup_two_to_fix',
      fakePhone(manufacturer: 'OnePlus', model: 'CPH2581', os: 'Android 15', battery: false, notifications: false),
      scrolls: [620, 700, 700],
    );
  }, skip: skipShots != null);

  testWidgets('checklist: iPhone', (tester) async {
    await render(tester, 'setup_iphone', fakePhone(ios: true, model: 'iPhone16,1', os: 'iOS 18.1', always: false),
        scrolls: [640]);
  }, skip: skipShots != null);

  testWidgets('checklist: Samsung, nothing granted yet', (tester) async {
    await render(
      tester,
      'setup_samsung_fresh',
      fakePhone(
          manufacturer: 'samsung', model: 'SM-S921B', os: 'Android 14', granted: false, battery: false, notifications: false),
      scrolls: [700],
    );
  }, skip: skipShots != null);

  testWidgets('checklist: all set, but yesterday was interrupted', (tester) async {
    shotPhone(tester);
    await tester.runAsync(loadShotFonts);
    // A real database: the banner is read from the diagnostics log.
    sqfliteFfiInit();
    final dir = Directory.systemTemp.createTempSync('ski-setup-shot-');
    final db = AppDatabase();
    final now = DateTime.now();
    final t = DateTime(now.year, now.month, now.day - 1, 10).millisecondsSinceEpoch;
    await tester.runAsync(() async {
      await db.open(factory: databaseFactoryFfi, path: p.join(dir.path, 'ski_tracker.db'));
      await db.insertEvent(t, 'service', DiagKind.recStart, 'Recording #1 started by the app');
      for (int i = 1; i <= 3; i++) {
        await db.insertEvent(t + i * 3600000, 'service', DiagKind.recResume, 'Recording #1 continued by Android');
      }
    });
    addTearDown(() async {
      await tester.runAsync(db.close);
      dir.deleteSync(recursive: true);
    });
    await makeTestApp(tester, db: db);
    usePhone(fakePhone(manufacturer: 'OnePlus', model: 'CPH2581', os: 'Android 15'));
    await pumpShot(tester, const SetupScreen());
    await shot(tester, 'setup_interrupted');
  }, skip: skipShots != null);

  testWidgets('checklist: small phone, large text', (tester) async {
    shotPhone(tester, size: const Size(320, 568));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await makeShotApp(tester);
    usePhone(fakePhone(manufacturer: 'OnePlus', model: 'CPH2581', os: 'Android 15', battery: false));
    await pumpShot(tester, const SetupScreen());
    await shot(tester, 'setup_small');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
    await shot(tester, 'setup_small_2');
  }, skip: skipShots != null);

  for (final (name, size, scale) in [
    ('location_disclosure', const Size(412, 892), 1.0),
    ('location_disclosure_small', const Size(320, 568), 1.3),
  ]) {
    testWidgets('the location disclosure ($name)', (tester) async {
      shotPhone(tester, size: size);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await makeShotApp(tester);
      await pumpShot(tester, const SizedBox.expand());
      unawaited(discloseLocation(tester.element(find.byType(SizedBox).last)));
      await shot(tester, name);
    }, skip: skipShots != null);
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/account/day_file.dart';
import 'package:skitracker/core/gpx.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/services/account_service.dart';
import 'package:skitracker/ui/settings/advanced_screen.dart';

import '../support/fake_account_server.dart';
import '../support/fake_phone.dart';
import 'support.dart';

void main() {
  setUp(() => PackageInfo.setMockInitialValues(
      appName: 'Fall Line',
      packageName: 'skitracker',
      version: '1.0.1',
      buildNumber: '2',
      buildSignature: ''));

  testWidgets('settings: top, scrolled, credits', (tester) async {
    shotPhone(tester);
    final app = await makeShotApp(tester, group: shotCreds);
    usePhone(fakePhone(
        manufacturer: 'OnePlus', model: 'CPH2581', os: 'Android 15', battery: false, notifications: false));
    await tester.runAsync(() => app.app.settings.setSetupConfirmed('background-activity', true));
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('Settings'));
    await shot(tester, 'settings');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await shot(tester, 'settings_lift');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -320));
    await shot(tester, 'settings_scrolled');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
    await shot(tester, 'settings_scrolled_2');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
    await shot(tester, 'settings_scrolled_3');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
    await settleShot(tester);
    await tester.tap(find.text('Map and data credits'));
    await shot(tester, 'settings_credits');
    await tester.tapAt(const Offset(200, 20));
    await settleShot(tester);
    await tester.tap(find.text('What leaves this phone'));
    await shot(tester, 'settings_data_flows');
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -500));
    await shot(tester, 'settings_data_flows_2');
  }, skip: skipShots != null);

  testWidgets('settings: small phone, large text', (tester) async {
    shotPhone(tester, size: const Size(320, 568));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await makeShotApp(tester, group: shotCreds);
    usePhone(fakePhone(manufacturer: 'OnePlus', battery: false, notifications: false));
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('Settings'));
    await shot(tester, 'settings_small');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -420));
    await shot(tester, 'settings_small_2');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -420));
    await shot(tester, 'settings_small_3');
  }, skip: skipShots != null);

  testWidgets('settings: all set, no group', (tester) async {
    shotPhone(tester);
    final app = await makeShotApp(tester);
    usePhone(fakePhone(manufacturer: 'Google', model: 'Pixel 9', os: 'Android 15'));
    await tester.runAsync(() => app.app.settings.setGeoidOffset(51));
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('Settings'));
    await shot(tester, 'settings_all_set');
    // Vibration off: the step tick under Directions says it needs it.
    await tester.tap(find.text('Vibration'));
    await settleShot(tester);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -1000));
    await shot(tester, 'settings_vibration_off');
  }, skip: skipShots != null);

  testWidgets('settings: health on, maximum heart rate', (tester) async {
    shotPhone(tester);
    final app = await makeShotApp(tester);
    usePhone(fakePhone(manufacturer: 'Google', model: 'Pixel 9', os: 'Android 15'));
    await tester.runAsync(() => app.app.settings.setHealthEnabled(true));
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('Settings'));
    await settleShot(tester);
    await tester.scrollUntilVisible(find.text('Maximum heart rate'), 300, scrollable: find.byType(Scrollable).first);
    await tester.runAsync(() => Scrollable.ensureVisible(tester.element(find.text('Maximum heart rate')), alignment: 0.4));
    await shot(tester, 'settings_heart_unset');
    await tester.runAsync(() => app.app.settings.setHeartAge(40));
    await settleShot(tester);
    await shot(tester, 'settings_heart_estimated');
    await tester.tap(find.text('Maximum heart rate'));
    await shot(tester, 'settings_heart_sheet');
  }, skip: skipShots != null);

  testWidgets('settings: account, signing in, days restored, signed in', (tester) async {
    shotPhone(tester);
    const email = 'skier@example.com';
    final server = FakeAccountServer();
    final today = DateTime.now();
    final app = await makeShotApp(tester,
        account: (settings, db) => AccountService(settings, db,
            api: server.api, now: () => DateTime(today.year, today.month, today.day, 16, 4)));
    usePhone(fakePhone(manufacturer: 'Google', model: 'Pixel 9', os: 'Android 15'));
    await tester.runAsync(() async {
      await app.app.settings.setServerUrl(FakeAccountServer.base);
      // Another phone of the same skier backed up fourteen days before.
      await server.api.requestCode(serverUrl: FakeAccountServer.base, email: email);
      final other = await server.api.signIn(serverUrl: FakeAccountServer.base, email: email, code: server.nextCode);
      for (int d = 5; d < 19; d++) {
        final start = DateTime(2026, 1, d, 10).millisecondsSinceEpoch;
        await server.api.putDay(
            other,
            20260100 + d,
            packDayFile(buildGpx([
              GpxTrack('Recording 1', [
                for (int i = 0; i < 30; i++)
                  TrackPoint(t: start + i * 1000, lat: 45.3 + i * 1e-4, lon: 6.58, alt: 2500.0 - i, speed: 9),
              ]),
            ])));
      }
    });
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('Settings'));
    await settleShot(tester);
    await tester.scrollUntilVisible(find.text('Account'), 300, scrollable: find.byType(Scrollable).first);
    await tester.runAsync(() => Scrollable.ensureVisible(tester.element(find.text('Account')), alignment: 0.3));
    await shot(tester, 'settings_account');
    await tester.tap(find.text('Account'));
    await shot(tester, 'account_signed_out');
    await tester.enterText(find.byType(TextField), email);
    await tester.pump();
    await tester.tap(find.text('Send me a code'));
    await shot(tester, 'account_code');
    // Slow enough for the restore to be seen on the way.
    app.app.account.engine.requestGap = const Duration(seconds: 1);
    await tester.enterText(find.byType(TextField), server.nextCode);
    await tester.pump(const Duration(seconds: 2));
    await shot(tester, 'account_restoring');
    for (int i = 0; i < 60 && app.app.account.busy; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await shot(tester, 'account_signed_in');
    await tester.scrollUntilVisible(find.text('Delete account'), 300, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('Delete account'));
    await shot(tester, 'account_delete_confirm');
    await tester.tap(find.text('Cancel'));
    await settleShot(tester);
    await tester.pageBack();
    await shot(tester, 'settings_account_signed_in');
    await tester.scrollUntilVisible(find.text('What leaves this phone'), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('What leaves this phone'));
    await settleShot(tester);
    await tester.scrollUntilVisible(find.text('Account and backup'), 300, scrollable: find.byType(Scrollable).last);
    await tester.runAsync(
        () => Scrollable.ensureVisible(tester.element(find.text('Account and backup')), alignment: 0.1));
    await shot(tester, 'settings_data_flows_account');
  }, skip: skipShots != null);

  testWidgets('settings: advanced', (tester) async {
    shotPhone(tester);
    final app = await makeShotApp(tester);
    await tester.runAsync(() => app.app.settings.setGeoidOffset(51));
    await pumpShot(tester, const AdvancedSettingsScreen());
    await shot(tester, 'settings_advanced');
    // The raw GPS switch is below the three cards.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -1000));
    await shot(tester, 'settings_advanced_end');
  }, skip: skipShots != null);
}

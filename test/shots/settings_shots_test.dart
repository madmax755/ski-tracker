import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/ui/settings/advanced_screen.dart';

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
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -620));
    await shot(tester, 'settings_scrolled');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
    await shot(tester, 'settings_scrolled_2');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
    await shot(tester, 'settings_scrolled_3');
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

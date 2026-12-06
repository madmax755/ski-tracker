import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/services/permissions.dart';
import 'package:skitracker/ui/onboarding/onboarding_screen.dart';

import '../support/fake_phone.dart';
import 'support.dart';

/// Every page of the first-run introduction, on a fresh OnePlus and an iPhone.
void main() {
  final next = find.byKey(const ValueKey('onboarding-next'));

  Future<void> walk(WidgetTester tester, String prefix, PermissionsFake phone) async {
    shotPhone(tester);
    final app = await makeShotApp(tester);
    await tester.runAsync(() => app.app.settings.setDisplayName(''));
    usePhone(phone);
    await pumpShot(tester, OnboardingScreen(onDone: () {}));
    await shot(tester, '${prefix}_1_welcome');
    await tester.tap(next);
    await shot(tester, '${prefix}_2_name');
    await tester.tap(next);
    await shot(tester, '${prefix}_3_permissions');
    await tester.tap(next);
    await shot(tester, '${prefix}_4_background');
  }

  testWidgets('onboarding on a fresh OnePlus', (tester) async {
    await walk(
      tester,
      'onboarding',
      fakePhone(
          manufacturer: 'OnePlus',
          model: 'CPH2581',
          os: 'Android 15',
          granted: false,
          notifications: false,
          battery: false),
    );
  }, skip: skipShots != null);

  testWidgets('onboarding on a OnePlus, everything allowed along the way', (tester) async {
    final phone = fakePhone(
        manufacturer: 'OnePlus', model: 'CPH2581', os: 'Android 15', granted: false, notifications: false, battery: false);
    // The phone says yes to whatever is asked.
    phone.onPerform = (action) => phone.status = switch (action) {
          FixAction.requestLocation => withStatus(phone.status, granted: true),
          FixAction.requestNotifications => withStatus(phone.status, notifications: true),
          FixAction.requestBatteryExemption => withStatus(phone.status, battery: true),
          _ => phone.status,
        };
    shotPhone(tester);
    final app = await makeShotApp(tester);
    await tester.runAsync(() => app.app.settings.setDisplayName(''));
    usePhone(phone);
    await pumpShot(tester, OnboardingScreen(onDone: () {}));
    await tester.tap(next);
    await settleShot(tester);
    await tester.enterText(find.byType(EditableText), 'Max');
    await shot(tester, 'onboarding_allowed_2_name');
    await tester.tap(next);
    await settleShot(tester);
    await tester.tap(find.text('Allow location').last);
    await settleShot(tester);
    await tester.tap(find.text('Allow notifications'));
    await shot(tester, 'onboarding_allowed_3_permissions');
    await tester.tap(next);
    await settleShot(tester);
    await tester.tap(find.text('Turn off for Ski Tracker'));
    await shot(tester, 'onboarding_allowed_4_background');
  }, skip: skipShots != null);

  testWidgets('onboarding on an iPhone', (tester) async {
    await walk(tester, 'onboarding_iphone', fakePhone(ios: true, granted: false));
  }, skip: skipShots != null);

  testWidgets('onboarding on a small phone with large text', (tester) async {
    shotPhone(tester, size: const Size(320, 568));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await makeShotApp(tester);
    await tester.runAsync(() => app.app.settings.setDisplayName(''));
    usePhone(fakePhone(manufacturer: 'OnePlus', granted: false, notifications: false, battery: false));
    await pumpShot(tester, OnboardingScreen(onDone: () {}));
    await shot(tester, 'onboarding_small_1');
    await tester.tap(next);
    await settleShot(tester);
    await tester.tap(next);
    await shot(tester, 'onboarding_small_3');
    await tester.tap(next);
    await shot(tester, 'onboarding_small_4');
  }, skip: skipShots != null);
}

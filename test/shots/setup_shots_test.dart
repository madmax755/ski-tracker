import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/services/permissions.dart';
import 'package:skitracker/ui/setup_screen.dart';

import '../support/fake_phone.dart';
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
}

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/ui/setup_screen.dart';

import 'support.dart';

void main() {
  testWidgets('settings and background checklist', (tester) async {
    shotPhone(tester);
    await makeShotApp(tester, group: shotCreds);
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('Settings'));
    await shot(tester, 'settings');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -700));
    await shot(tester, 'settings_scrolled');

    await pumpShot(tester, const SetupScreen());
    await shot(tester, 'setup');
  }, skip: skipShots != null);
}

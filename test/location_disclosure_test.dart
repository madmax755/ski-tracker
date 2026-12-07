import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/ui/setup/location_disclosure.dart';

import 'support/settings_app.dart';

void main() {
  Future<BuildContext> host(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
    return tester.element(find.byType(SizedBox));
  }

  testWidgets('says what location is for before it is asked for, once', (tester) async {
    await makeTestApp(tester);
    final ctx = await host(tester);
    final first = discloseLocation(ctx);
    await tester.pumpAndSettle();
    expect(find.textContaining('even when the app is closed or not in use'), findsOneWidget);
    expect(find.textContaining('friend'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(await first, isTrue);
    expect(App.instance.settings.locationDisclosed, isTrue);
    // Agreed: not shown again.
    expect(await discloseLocation(ctx), isTrue);
    await tester.pump();
    expect(find.text('Continue'), findsNothing);
  });

  testWidgets('declining leaves the system unasked and asks again next time', (tester) async {
    await makeTestApp(tester);
    final ctx = await host(tester);
    final first = discloseLocation(ctx);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(await first, isFalse);
    expect(App.instance.settings.locationDisclosed, isFalse);
  });
}

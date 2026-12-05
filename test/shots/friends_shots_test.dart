import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/main.dart';

import 'support.dart';

void main() {
  testWidgets('friends: no group', (tester) async {
    shotPhone(tester);
    await makeShotApp(tester);
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('Friends'));
    await shot(tester, 'friends_empty');
  }, skip: skipShots != null);

  testWidgets('friends: in a group', (tester) async {
    shotPhone(tester);
    final s = await makeShotApp(tester, group: shotCreds);
    await pumpShot(tester, const HomeShell());
    startFakeRecording(s, syntheticDayAnalysis());
    fakeFriends(s);
    await tester.tap(find.text('Friends'));
    await shot(tester, 'friends');
  }, skip: skipShots != null);
}

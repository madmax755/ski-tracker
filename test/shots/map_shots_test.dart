import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/main.dart';

import 'support.dart';

void main() {
  testWidgets('map: empty, then recording with friends', (tester) async {
    shotPhone(tester);
    final s = await makeShotApp(tester, group: shotCreds);
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('Map'));
    await shot(tester, 'map_empty');

    startFakeRecording(s, syntheticDayAnalysis());
    fakeFriends(s);
    await shot(tester, 'map_recording');
  }, skip: skipShots != null);
}

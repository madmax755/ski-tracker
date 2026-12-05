import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/main.dart';

import 'support.dart';

void main() {
  testWidgets('track screen: idle and recording', (tester) async {
    shotPhone(tester);
    final s = await makeShotApp(tester, group: shotCreds);
    await pumpShot(tester, const HomeShell());
    await shot(tester, 'track_idle');

    startFakeRecording(s, syntheticDayAnalysis());
    await shot(tester, 'track_recording');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await shot(tester, 'track_recording_scrolled');
  }, skip: skipShots != null);
}

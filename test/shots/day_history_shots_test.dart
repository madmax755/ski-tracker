import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/ui/day_screen.dart';

import 'support.dart';

void main() {
  testWidgets('history: empty and with days', (tester) async {
    shotPhone(tester);
    final s = await makeShotApp(tester);
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('History'));
    await shot(tester, 'history_empty');

    final day = syntheticDayAnalysis();
    s.db.days = [
      DayRow(20261207, 1000, 0, 0, day.stats),
      DayRow(20261206, 1000, 0, 0, syntheticDayAnalysis(seed: 5).stats),
      DayRow(20261205, 1000, 0, 0, syntheticDayAnalysis(seed: 8).stats),
    ];
    await tester.tap(find.text('Track'));
    await tester.pump();
    await tester.tap(find.text('History'));
    await shot(tester, 'history');
  }, skip: skipShots != null);

  testWidgets('day screen', (tester) async {
    shotPhone(tester);
    final s = await makeShotApp(tester);
    s.tracking.day = syntheticDayAnalysis();
    await pumpShot(tester, DayScreen(day: s.tracking.day.day));
    await shot(tester, 'day_top');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
    await shot(tester, 'day_runs');
  }, skip: skipShots != null);
}

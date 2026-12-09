// The day's time breakdown, closed and with Stopped opened out.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/ui/day/time_split.dart';
import 'package:skitracker/ui/design/panel.dart';
import 'package:skitracker/ui/design/tokens.dart';

import 'support.dart';

void main() {
  testWidgets('time split: closed and opened', (tester) async {
    await tester.runAsync(loadShotFonts);
    shotPhone(tester, size: const Size(412, 420));
    const min = 60000;
    final stats = DayStats.fromJson({
      ...const DayStats().toJson(),
      'skiMs': 96 * min,
      'liftMs': 118 * min,
      'idleMs': 166 * min,
      'queueMs': 19 * min,
      'pauseMs': 63 * min,
    });
    await pumpShot(
      tester,
      Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(Space.gutter),
          child: Column(children: [
            SurfaceCard(padding: const EdgeInsets.all(Space.lg), child: TimeSplit(stats: stats)),
          ]),
        ),
      ),
    );
    await shot(tester, 'time_split_closed');
    await tester.tap(find.text('STOPPED'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Queues'), findsOneWidget);
    await shot(tester, 'time_split_open');
  }, skip: skipShots != null);
}

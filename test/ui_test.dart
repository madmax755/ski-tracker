import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/ui/ski_map.dart';
import 'package:skitracker/ui/theme.dart';
import 'package:skitracker/ui/widgets.dart';

import 'support/synthetic_day.dart';

void main() {
  test('formatting helpers', () {
    expect(formatDuration(0), '0s');
    expect(formatDuration(45 * 1000), '45s');
    expect(formatDuration(5 * 60 * 1000), '5m');
    expect(formatDuration((2 * 60 + 7) * 60 * 1000), '2h 07m');
    expect(formatKmh(10), '36.0');
    expect(formatKm(12345), '12.3');
    expect(formatMetres(2204.6), '2,205');
    expect(formatMetres(950), '950');
    expect(formatMetres(1234567), '1,234,567');
    expect(formatAgo(3000), 'just now');
    expect(formatAgo(45 * 1000), '45 s ago');
    expect(formatAgo(125 * 1000), '2 min ago');
    expect(formatAgo(3 * 3600 * 1000), '3 h ago');
    expect(formatAgo(72 * 3600 * 1000), '3 d ago');
    expect(dayKey(DateTime(2026, 12, 7, 23, 59)), 20261207);
    expect(dayFromKey(20261207), DateTime(2026, 12, 7));
  });

  test('speed colour scale runs blue to red and clamps', () {
    expect(speedColor(0), speedGradientColors.first);
    expect(speedColor(speedScaleMax), speedGradientColors.last);
    expect(speedColor(100), speedGradientColors.last);
    expect(speedColor(-5), speedGradientColors.first);
  });

  test('track polylines: lifts dashed grey, runs split into speed-coloured pieces', () {
    final a = const MotionClassifier().analyze(SyntheticDayGenerator.fullDay(seed: 1).points);
    final lines = trackPolylines([a]);
    final lifts = lines.where((l) => l.color == AppColors.liftLine).toList();
    final runs = lines.where((l) => l.color != AppColors.liftLine).toList();
    expect(lifts.length, 4);
    expect(lifts.every((l) => l.pattern.segments != null), isTrue);
    expect(runs.length, greaterThan(20));
    expect(runs.every((l) => l.pattern.segments == null && l.points.length >= 2), isTrue);
    // More than one colour is used across a day with slow and fast runs.
    expect(runs.map((l) => l.color).toSet().length, greaterThan(4));
    // Pieces of a run join up: each piece starts where the previous one ended.
    final firstRun = a.runs.first;
    final pieces = runs.take(3).toList();
    expect(pieces[0].points.first.latitude, a.points[firstRun.startIndex].lat);
    expect(pieces[1].points.first, pieces[0].points.last);

    final b = boundsOf([a])!;
    expect(b.south, lessThan(b.north));
    expect(boundsOf(const []), isNull);
  });

  testWidgets('stat tiles and legend lay out without overflow on a small phone', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: const Scaffold(
        body: SingleChildScrollView(
          child: Column(
            children: [
              StatGrid(tiles: [
                StatTile(label: 'Vertical', value: '12,345', unit: 'm', icon: Icons.south_east),
                StatTile(label: 'Ski distance', value: '123.4', unit: 'km'),
                StatTile(label: 'Top speed', value: '112.3', unit: 'km/h'),
                StatTile(label: 'Skiing', value: '12h 34m'),
              ]),
              SpeedLegend(),
            ],
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('12,345'), findsOneWidget);
    expect(find.text('80+ km/h'), findsOneWidget);
  });
}

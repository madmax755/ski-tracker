import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/ui/map/track_layer.dart';
import 'package:skitracker/ui/ski_map.dart';
import 'package:skitracker/ui/theme.dart';
import 'package:skitracker/ui/widgets.dart';

import 'support/synthetic_day.dart';
import 'support/app_host.dart';

void main() {
  test('formatting helpers', () {
    expect(formatDuration(0), '0s');
    expect(formatDuration(45 * 1000), '45s');
    expect(formatDuration(5 * 60 * 1000), '5 min');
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

  test('track geometry: one cached shape per run and lift, speed levels, simplification, bounds', () {
    final a = const MotionClassifier().analyze(SyntheticDayGenerator.fullDay(seed: 1).points);
    expect(a.lifts.length, 4);
    final run = a.runs.first;
    final g = SegmentGeometry.of(a, run);
    // Built once and kept with the segment.
    expect(identical(SegmentGeometry.of(a, run), g), isTrue);
    expect(g.pointCount, run.endIndex - run.startIndex + 1);
    expect(g.latLng(0).latitude, closeTo(a.points[run.startIndex].lat, 1e-9));
    expect(g.latLng(0).longitude, closeTo(a.points[run.startIndex].lon, 1e-9));
    // Zoomed out, far fewer points are drawn than were recorded; both ends stay.
    final coarse = g.lod(12), fine = g.lod(18);
    expect(coarse.length, lessThan(fine.length ~/ 3));
    expect(coarse.first, 0);
    expect(coarse.last, g.pointCount - 1);
    // More than a handful of speed colours are used across a day with slow and fast runs.
    final levels = <int>{};
    for (final r in a.runs) {
      final rg = SegmentGeometry.of(a, r);
      final idx = rg.lod(15);
      for (int k = 1; k < idx.length; k++) {
        final level = rg.level(idx[k - 1], idx[k]);
        expect(level, inInclusiveRange(0, speedLevels - 1));
        levels.add(level);
      }
    }
    expect(levels.length, greaterThan(6));
    expect(speedLevelColors.first, speedGradientColors.first);
    expect(speedLevelColors.last, speedGradientColors.last);

    final b = boundsOf([a])!;
    expect(b.south, lessThan(b.north));
    expect(boundsOf(const []), isNull);
  });

  testWidgets('stat tiles and legend lay out without overflow on a small phone', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(inApp(MaterialApp(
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
    )));
    expect(tester.takeException(), isNull);
    expect(find.text('12,345'), findsOneWidget);
    expect(find.text('80+ km/h'), findsOneWidget);
  });
}

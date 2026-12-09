import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/ui/day/day_chart.dart';
import 'package:skitracker/ui/day/day_map_screen.dart';
import 'package:skitracker/ui/day_screen.dart';
import 'package:skitracker/ui/map/chrome.dart';
import 'package:skitracker/ui/map/map_style.dart';
import 'package:skitracker/ui/map/me_layer.dart';
import 'package:skitracker/ui/map/piste_layer.dart';
import 'package:skitracker/ui/ski_map.dart';
import 'package:skitracker/ui/theme.dart';
import 'package:skitracker/ui/widgets.dart';

import 'shots/support.dart';
import 'support/day_fixtures.dart';
import 'support/piste_fixture.dart';
import 'support/app_host.dart';

/// The map's point marker and its preview mode, and how the Day screen uses
/// them.
void main() {
  Future<ShotApp> makeApp(WidgetTester tester, {Size size = const Size(412, 892)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = await makeShotApp(tester);
    await MapPrefs.instance.reset();
    s.app.pistes.setRegionForTesting('fixture', fixtureWays(), fixtureBounds);
    return s;
  }

  Future<void> show(WidgetTester tester, Widget home) async {
    await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: home)));
    await tester.pump(const Duration(milliseconds: 300));
  }

  final day = named(syntheticDay());
  final points = day.sessions.single.points;

  testWidgets('a marker sits on its point, above the track and apart from my position', (tester) async {
    await makeApp(tester);
    final controller = MapController();
    addTearDown(controller.dispose);
    final a = points[points.length ~/ 3], b = points[points.length ~/ 2];
    Widget map(LatLng? marker, {LatLng? me}) => Scaffold(
          body: SkiMap(
            controller: controller,
            analyses: day.sessions,
            initialBounds: boundsOf(day.sessions),
            marker: marker,
            myPosition: me,
          ),
        );
    await show(tester, map(null));
    expect(find.byType(TrackMarker), findsNothing);

    Offset onScreen(LatLng p) => controller.camera.latLngToScreenOffset(p);

    await show(tester, map(LatLng(a.lat, a.lon)));
    expect(find.byType(TrackMarker), findsOneWidget);
    expect((tester.getCenter(find.byType(TrackMarker)) - onScreen(LatLng(a.lat, a.lon))).distance, lessThan(1.5));
    // Not a position: no accuracy disc, no heading, and it does not take taps.
    expect(find.byType(MeLayer), findsNothing);

    // It moves at once (no glide), and my own position is drawn as before.
    await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: map(LatLng(b.lat, b.lon), me: LatLng(a.lat, a.lon)))));
    await tester.pump();
    expect((tester.getCenter(find.byType(TrackMarker)) - onScreen(LatLng(b.lat, b.lon))).distance, lessThan(1.5));
    expect(find.byType(MeLayer), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a preview leaves out the relief and the names, and credits only what it draws', (tester) async {
    await makeApp(tester);
    final controller = MapController();
    addTearDown(controller.dispose);
    Widget map({required bool preview}) => Scaffold(
          body: SkiMap(
            key: ValueKey(preview),
            controller: controller,
            analyses: day.sessions,
            initialBounds: boundsOf(day.sessions),
            preview: preview,
          ),
        );
    await show(tester, map(preview: false));
    expect(find.byType(PisteLayer), findsOneWidget);
    expect(find.byType(PisteLabelLayer), findsOneWidget);
    expect(find.byType(TileLayer), findsNWidgets(2));
    expect(find.textContaining('relief: Mapzen terrain'), findsOneWidget);

    await show(tester, map(preview: true));
    expect(find.byType(PisteLayer), findsOneWidget);
    expect(find.byType(PisteLabelLayer), findsNothing);
    expect(find.byType(TileLayer), findsOneWidget);
    expect(find.textContaining('OpenStreetMap contributors'), findsOneWidget);
    expect(find.textContaining('relief'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the Day screen marks the scrubbed moment on its preview', (tester) async {
    final s = await makeApp(tester);
    s.tracking.day = day;
    await show(tester, DayScreen(day: day.day));
    final preview = tester.widget<SkiMap>(find.byType(SkiMap));
    expect(preview.preview, isTrue);
    expect(preview.marker, isNull);
    expect(preview.myPosition, isNull);

    await tester.ensureVisible(find.byType(DayChart));
    await tester.pump();
    final chart = tester.getRect(find.byType(DayChart));
    final g = await tester.startGesture(chart.centerLeft + const Offset(40, 0));
    await g.moveBy(const Offset(30, 0));
    await g.moveBy(const Offset(60, 0));
    await tester.pump(const Duration(milliseconds: 100));
    final first = tester.widget<SkiMap>(find.byType(SkiMap)).marker;
    expect(first, isNotNull);
    expect(points.any((p) => p.lat == first!.latitude && p.lon == first.longitude), isTrue);
    expect(find.byType(TrackMarker), findsOneWidget);
    expect(find.byType(MeLayer), findsNothing);

    await g.moveBy(const Offset(120, 0));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<SkiMap>(find.byType(SkiMap)).marker, isNot(first));
    await g.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(320, 568), Size(412, 892)]) {
    testWidgets('full-screen day map keeps the map\'s legend and credits clear of its bar (${size.width.round()} wide)',
        (tester) async {
      final s = await makeApp(tester, size: size);
      s.tracking.day = day;
      await show(tester, DayScreen(day: day.day));
      // Under the day's card, which on a small phone fills the screen.
      await tester.scrollUntilVisible(find.bySemanticsLabel('Map of the day'), 120, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.bySemanticsLabel('Map of the day'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      await tester.tap(find.byTooltip('Next run or lift'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));

      final map = find.descendant(of: find.byType(DayMapScreen), matching: find.byType(SkiMap));
      expect(tester.widget<SkiMap>(map).preview, isFalse);
      final bar = tester.getRect(find.ancestor(of: find.byTooltip('Next run or lift'), matching: find.byType(SurfaceCard)));
      final legend = tester.getRect(find.byKey(MapLegend.tapKey));
      final credits = tester.getRect(find.byType(MapAttribution));
      expect(legend.bottom, lessThanOrEqualTo(credits.top));
      expect(credits.bottom, lessThanOrEqualTo(bar.top));
      expect(legend.overlaps(tester.getRect(find.byTooltip('Back'))), isFalse);
      expect(tester.takeException(), isNull);
    });
  }
}

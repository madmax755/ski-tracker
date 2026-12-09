import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/ui/friends/friend_map_layers.dart';
import 'package:skitracker/ui/map/chrome.dart';
import 'package:skitracker/ui/map/geometry.dart';
import 'package:skitracker/ui/map/map_style.dart';
import 'package:skitracker/ui/map/me_layer.dart';
import 'package:skitracker/ui/map/piste_layer.dart';
import 'package:skitracker/ui/map/slope_view.dart';
import 'package:skitracker/ui/map/track_layer.dart';
import 'package:skitracker/ui/map_screen.dart';
import 'package:skitracker/ui/offline_maps_screen.dart';
import 'package:skitracker/ui/ski_map.dart';
import 'package:skitracker/ui/widgets.dart';
import 'package:skitracker/ui/theme.dart';

import 'shots/support.dart';
import 'support/piste_fixture.dart';
import 'support/app_host.dart';

const _menuires = LatLng(45.3215, 6.5375);

/// Distance in pixels from a screen point to a segment's line at [zoom].
double _distancePx(SegmentGeometry g, double zoom, Offset origin, Offset point) {
  final scale = worldScale(zoom);
  final wx = (point.dx + origin.dx) / scale, wy = (point.dy + origin.dy) / scale;
  double best = double.infinity;
  for (int i = 1; i < g.pointCount; i++) {
    best = math.min(best, distanceSqToSegment(wx, wy, g.xy[2 * i - 2], g.xy[2 * i - 1], g.xy[2 * i], g.xy[2 * i + 1]));
  }
  return math.sqrt(best) * scale;
}

void main() {
  final day = syntheticDayAnalysis();
  final analysis = day.sessions.single;

  group('my track', () {
    test('a tap finds the run or lift under the finger, and nothing where there is none', () {
      const zoom = 15.0;
      final scale = worldScale(zoom);
      // The map's top-left corner in world pixels: a screen of 400 x 800 around the day.
      final g0 = SegmentGeometry.of(analysis, analysis.runs.first);
      final origin = Offset(g0.xy[0] * scale - 200, g0.xy[1] * scale - 400);
      for (final seg in [...analysis.runs, ...analysis.lifts]) {
        final g = SegmentGeometry.of(analysis, seg);
        final mid = g.pointCount ~/ 2;
        final on = Offset(g.xy[2 * mid] * scale - origin.dx, g.xy[2 * mid + 1] * scale - origin.dy);
        final hit = hitTestTrack(day.sessions, zoom, origin, on + const Offset(5, -4));
        expect(hit, isNotNull);
        // Where a lift ride and a run cross, the nearer one is taken.
        final hitDistance = _distancePx(geometryOf(day.sessions, hit!)!, zoom, origin, on + const Offset(5, -4));
        expect(hitDistance, lessThanOrEqualTo(_distancePx(g, zoom, origin, on + const Offset(5, -4)) + 0.5));
        expect(hit.type, isNot(SegmentType.idle));
      }
      // A finger's width off the line still counts; a thumb's length does not.
      final run = analysis.runs.last;
      final g = SegmentGeometry.of(analysis, run);
      expect(hitTestTrack(day.sessions, zoom, origin, const Offset(-5000, -5000)), isNull);
      final bounds = boundsOfAnalyses(day.sessions)!;
      final outside = Offset(mercatorXPx(bounds.east + 0.02, scale) - origin.dx, g.xy[1] * scale - origin.dy);
      expect(hitTestTrack(day.sessions, zoom, origin, outside), isNull);
      expect(hitTestTrack(const [], zoom, origin, Offset.zero), isNull);
    });

    test('markers: start, end and the fastest moment; the end is me while recording', () {
      final marks = TrackMarks.of(day.sessions);
      expect(marks.start, LatLng(analysis.points.first.lat, analysis.points.first.lon));
      expect(marks.end, LatLng(analysis.points.last.lat, analysis.points.last.lon));
      final fastestRun = analysis.runs.reduce((a, b) => a.maxSpeed >= b.maxSpeed ? a : b);
      expect(marks.topSpeed, fastestRun.maxSpeed);
      final g = SegmentGeometry.of(analysis, fastestRun);
      expect(marks.fastest, g.latLng(g.fastest));
      expect(g.fastest, inInclusiveRange(0, g.pointCount - 1));

      final live = TrackMarks.of(day.sessions, live: true);
      expect(live.end, isNull);
      expect(live.start, marks.start);

      // A highlighted run brings its own start, end and top speed.
      final run = analysis.runs.elementAt(1);
      final one = TrackMarks.of(day.sessions, highlight: run);
      expect(one.start!.latitude, closeTo(analysis.points[run.startIndex].lat, 1e-9));
      expect(one.end!.longitude, closeTo(analysis.points[run.endIndex].lon, 1e-9));
      expect(one.topSpeed, run.maxSpeed);
      expect(one.fastest, isNotNull);
      expect(TrackMarks.of(day.sessions, highlight: analysis.lifts.first).fastest, isNull);
      expect(TrackMarks.of(const []).start, isNull);

      expect(currentSegment(day.sessions)!.type, isNot(SegmentType.idle));
      expect(currentSegment(const []), isNull);
      expect(trackWidth(11), lessThan(trackWidth(16)));
    });
  });

  Future<ShotApp> makeApp(WidgetTester tester, Size size, {bool pistes = true}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = await makeShotApp(tester, group: shotCreds);
    await MapPrefs.instance.reset();
    MapPrefs.instance
      ..lastCenter = _menuires
      ..lastZoom = 14;
    if (pistes) s.app.pistes.setRegionForTesting('fixture', fixtureWays(), fixtureBounds);
    return s;
  }

  Future<void> show(WidgetTester tester, Widget home) async {
    await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: home)));
    await tester.pump(const Duration(milliseconds: 300));
  }

  group('SkiMap', () {
    testWidgets('draws pistes, track and position, and reports the run that is tapped', (tester) async {
      await makeApp(tester, const Size(412, 892));
      final controller = MapController();
      addTearDown(controller.dispose);
      final tapped = <Segment>[];
      int mapTaps = 0;
      await show(
        tester,
        Scaffold(
          body: SkiMap(
            controller: controller,
            analyses: day.sessions,
            initialBounds: boundsOf(day.sessions),
            myPosition: _menuires,
            myHeading: 120,
            myAccuracyM: 12,
            showLegend: true,
            onSegmentTap: tapped.add,
            onMapTap: () => mapTaps++,
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(PisteLayer), findsOneWidget);
      expect(find.byType(PisteLabelLayer), findsOneWidget);
      expect(find.byType(TrackLayer), findsOneWidget);
      expect(find.byType(MeLayer), findsOneWidget);
      expect(find.byType(MapAttribution), findsOneWidget);
      expect(find.textContaining('OpenStreetMap contributors'), findsOneWidget);
      // The legend starts folded: the speed scale on one line.
      expect(find.text('SPEED'), findsNothing);
      expect(find.text('80+'), findsOneWidget);

      // A tap on a run, away from the legend.
      final camera = controller.camera;
      final mapTopLeft = tester.getTopLeft(find.byType(SkiMap));
      final legend = tester.getRect(find.byType(MapLegend));
      Segment? expected;
      late Offset at;
      for (final run in analysis.runs) {
        final g = SegmentGeometry.of(analysis, run);
        for (final i in [g.pointCount ~/ 2, g.pointCount ~/ 3, g.pointCount ~/ 4]) {
          final p = camera.latLngToScreenOffset(g.latLng(i));
          if (legend.inflate(30).contains(p + mapTopLeft) || p.dx < 30 || p.dy < 30 || p.dx > 380 || p.dy > 860) continue;
          expected = hitTestTrack(day.sessions, camera.zoom, camera.pixelOrigin, p);
          at = p + mapTopLeft;
          break;
        }
        if (expected != null) break;
      }
      expect(expected, isNotNull);
      await tester.tapAt(at);
      // flutter_map waits to see whether the tap becomes a double tap.
      await tester.pump(const Duration(milliseconds: 400));
      expect(tapped, [expected]);
      expect(mapTaps, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a turned map: taps still find the run, and the compass puts north back up', (tester) async {
      await makeApp(tester, const Size(412, 892));
      final controller = MapController();
      addTearDown(controller.dispose);
      final tapped = <Segment>[];
      await show(
        tester,
        Scaffold(
          body: Stack(
            children: [
              SkiMap(
                controller: controller,
                rotatable: true,
                analyses: day.sessions,
                initialBounds: boundsOf(day.sessions),
                onSegmentTap: tapped.add,
              ),
              Positioned(right: 8, top: 40, child: MapCompass(controller: controller)),
            ],
          ),
        ),
      );
      expect(find.byTooltip('North up'), findsNothing);
      controller.rotate(130);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('North up'), findsOneWidget);

      final camera = controller.camera;
      final mapTopLeft = tester.getTopLeft(find.byType(SkiMap));
      Segment? expected;
      late Offset at;
      for (final run in analysis.runs) {
        final g = SegmentGeometry.of(analysis, run);
        final where = g.latLng(g.pointCount ~/ 2);
        final p = camera.latLngToScreenOffset(where);
        if (p.dx < 30 || p.dy < 120 || p.dx > 340 || p.dy > 860) continue;
        expected = hitTestTrack(day.sessions, camera.zoom, camera.pixelOrigin, camera.getOffsetFromOrigin(where));
        at = p + mapTopLeft;
        if (expected != null) break;
      }
      expect(expected, isNotNull);
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tapped, [expected]);

      await tester.tap(find.byTooltip('North up'));
      await tester.pump();
      expect(controller.camera.rotation, 0);
      expect(find.byTooltip('North up'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a tap on a piste or lift of the map says what it is', (tester) async {
      final s = await makeApp(tester, const Size(412, 892));
      final controller = MapController();
      addTearDown(controller.dispose);
      int mapTaps = 0;
      await show(
        tester,
        Scaffold(body: SkiMap(controller: controller, initialCenter: _menuires, initialZoom: 15, onMapTap: () => mapTaps++)),
      );
      final camera = controller.camera;
      final mapTopLeft = tester.getTopLeft(find.byType(SkiMap));
      // The longest named lift on screen: its middle is far from anything else's label.
      Lift? lift;
      Offset? where;
      for (final w in s.app.pistes.index!.ways.whereType<Lift>().where((w) => w.name.isNotEmpty)) {
        final mid = (w.pointCount ~/ 2) * 2;
        // Halfway along the middle stretch.
        final lat = (w.coords[mid] + w.coords[mid - 2]) / 2, lon = (w.coords[mid + 1] + w.coords[mid - 1]) / 2;
        final p = camera.latLngToScreenOffset(LatLng(lat, lon));
        if (p.dx < 40 || p.dy < 120 || p.dx > 370 || p.dy > 800) continue;
        if (!identical(s.app.pistes.index!.nearest(lat, lon, MapWayKind.lift, maxDistanceM: 5), w)) continue;
        lift = w;
        where = p + mapTopLeft;
        break;
      }
      expect(lift, isNotNull);
      await tester.tapAt(where!);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(MapInfoCard), findsOneWidget);
      expect(find.descendant(of: find.byType(MapInfoCard), matching: find.text(lift!.name)), findsOneWidget);
      // What it is and how long, along the ground.
      final card = tester.widget<MapInfoCard>(find.byType(MapInfoCard));
      expect(card.kind, lift.type.label);
      expect(card.facts.join(' · '), 'Length ${formatDistance(wayLengthM(lift))} $distanceUnit');
      expect(wayLengthM(lift), greaterThan(100));
      expect(mapTaps, 1);
      // Lifts are not rated.
      expect(find.byType(StarRating), findsNothing);
      await tester.tap(find.byTooltip('Close'));
      await tester.pump();

      // A named piste can be: four stars, kept by name and place.
      MapWay? piste;
      for (final w in s.app.pistes.index!.ways.where((w) => w is Piste && w.name.isNotEmpty && !w.isArea)) {
        final mid = (w.pointCount ~/ 2) * 2;
        final lat = (w.coords[mid] + w.coords[mid - 2]) / 2, lon = (w.coords[mid + 1] + w.coords[mid - 1]) / 2;
        final p = camera.latLngToScreenOffset(LatLng(lat, lon));
        if (p.dx < 40 || p.dy < 120 || p.dx > 370 || p.dy > 700) continue;
        if (s.app.pistes.index!.nearest(lat, lon, MapWayKind.lift, maxDistanceM: 60) != null) continue;
        if (!identical(s.app.pistes.index!.nearest(lat, lon, MapWayKind.piste, maxDistanceM: 5, namedOnly: false), w)) continue;
        piste = w;
        where = p + mapTopLeft;
        break;
      }
      expect(piste, isNotNull);
      await tester.tapAt(where!);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.descendant(of: find.byType(MapInfoCard), matching: find.text(piste!.name)), findsOneWidget);
      final mid = (piste.pointCount ~/ 2) * 2;
      await tester.tap(find.descendant(of: find.byType(StarRating), matching: find.byType(InkResponse)).at(3));
      await tester.pump();
      expect(s.app.ratings.starsFor(piste.name, piste.coords[mid], piste.coords[mid + 1]), 4);
      // The same star again takes it away.
      await tester.tap(find.descendant(of: find.byType(StarRating), matching: find.byType(InkResponse)).at(3));
      await tester.pump();
      expect(s.app.ratings.isEmpty, isTrue);
      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      expect(find.byType(MapInfoCard), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a highlighted run is brought into view', (tester) async {
      await makeApp(tester, const Size(412, 892));
      final controller = MapController();
      addTearDown(controller.dispose);
      Widget map(Segment? highlight) => Scaffold(
            body: Column(
              children: [
                SizedBox(
                  height: 420,
                  child: SkiMap(
                    controller: controller,
                    analyses: day.sessions,
                    initialCenter: const LatLng(45.40, 6.70), // somewhere else
                    initialZoom: 12,
                    showLegend: true,
                    highlight: highlight,
                  ),
                ),
              ],
            ),
          );
      await show(tester, map(null));
      final before = controller.camera.center;
      final run = analysis.runs.elementAt(1);
      await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: map(run))));
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final camera = controller.camera;
      expect(camera.center, isNot(before));
      final bounds = SegmentGeometry.of(analysis, run).bounds;
      // The whole run is on screen, clear of the legend at the bottom.
      final legend = tester.getRect(find.byType(MapLegend));
      for (final corner in [bounds.northWest, bounds.southEast, bounds.northEast, bounds.southWest]) {
        final p = camera.latLngToScreenOffset(corner);
        expect(p.dx, inInclusiveRange(0, 412));
        expect(p.dy, inInclusiveRange(0, legend.top + 2));
      }
      expect(camera.zoom, greaterThan(12.5));

      // The same highlight again does not move a map the user has since panned.
      controller.move(const LatLng(45.40, 6.70), 12);
      await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: map(run))));
      await tester.pump(const Duration(milliseconds: 600));
      expect(controller.camera.center.latitude, closeTo(45.40, 1e-6));
      expect(tester.takeException(), isNull);
    });

    testWidgets('with nothing to go on the map opens on the last position, then a neutral view', (tester) async {
      await makeApp(tester, const Size(412, 892), pistes: false);
      MapPrefs.instance
        ..lastCenter = null
        ..lastZoom = null
        ..lastFix = const LatLng(46.02, 7.75);
      final controller = MapController();
      addTearDown(controller.dispose);
      await show(tester, Scaffold(body: SkiMap(controller: controller)));
      expect(controller.camera.center.latitude, closeTo(46.02, 1e-6));
      expect(controller.camera.zoom, 14);
      expect(find.byType(PisteLayer), findsNothing);

      MapPrefs.instance.lastFix = null;
      final other = MapController();
      addTearDown(other.dispose);
      await show(tester, Scaffold(body: SkiMap(key: UniqueKey(), controller: other)));
      expect(other.camera.center, fallbackMapCenter);
      expect(other.camera.zoom, fallbackMapZoom);
      expect(tester.takeException(), isNull);
    });
  });

  for (final size in const [Size(320, 568), Size(412, 915)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('map screen: nothing overlaps, legend open or shut ($label)', (tester) async {
      final s = await makeApp(tester, size);
      startFakeRecording(s, day);
      fakeFriends(s);
      await show(tester, const HomeShell());
      await tester.tap(find.text('Map'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);

      void expectApart() {
        final legend = tester.getRect(find.byType(MapLegend));
        final buttons = tester.getRect(find.byType(MapButtonColumn));
        final credit = tester.getRect(find.byType(MapAttribution));
        final screen = tester.getRect(find.byType(MapScreen));
        final pills = [for (final e in find.byType(MapPill).evaluate()) tester.getRect(find.byWidget(e.widget))];
        expect(legend.overlaps(buttons), isFalse, reason: 'legend $legend under buttons $buttons');
        expect(credit.overlaps(legend), isFalse);
        expect(credit.overlaps(buttons), isFalse);
        expect(screen.contains(legend.topLeft) && screen.contains(legend.bottomRight), isTrue);
        expect(screen.contains(buttons.topLeft) && screen.contains(buttons.bottomRight), isTrue);
        expect(credit.bottom, lessThanOrEqualTo(screen.bottom));
        for (final pill in pills) {
          expect(pill.overlaps(legend), isFalse);
          expect(pill.overlaps(buttons), isFalse);
        }
      }

      expect(find.byType(MapPill), findsWidgets);
      expect(find.byTooltip('Map style and layers'), findsOneWidget);
      expect(find.byTooltip('Show everyone'), findsOneWidget);
      expect(find.byTooltip('Following you'), findsOneWidget);
      expectApart();
      // Every control is big enough for a glove.
      for (final e in find.byType(MapButton).evaluate()) {
        final r = tester.getRect(find.byWidget(e.widget));
        expect(r.width, greaterThanOrEqualTo(48));
        expect(r.height, greaterThanOrEqualTo(48));
      }

      await tester.tap(find.byKey(MapLegend.tapKey));
      await tester.pump(const Duration(milliseconds: 400));
      expect(MapPrefs.instance.legendOpen, isTrue);
      expect(find.text('Gondola'), findsOneWidget);
      expect(find.text('Black'), findsOneWidget);
      expectApart();
      expect(tester.takeException(), isNull);

      // Panning by hand stops the follow; the button says how to get it back.
      await tester.dragFrom(tester.getCenter(find.byType(MapScreen)), const Offset(40, 60));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byTooltip('Centre on me'), findsOneWidget);
      await tester.tap(find.byTooltip('Centre on me'));
      await tester.pump(const Duration(milliseconds: 800));
      expect(find.byTooltip('Following you'), findsOneWidget);

      // Everyone in view.
      await tester.tap(find.byTooltip('Show everyone'));
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byTooltip('Centre on me'), findsOneWidget);
      // On the map: Samantha and Jo; Alex never shared a position. All three
      // have a chip in the row at the top.
      final markers = find.descendant(of: find.byType(FriendMarkersLayer), matching: find.byType(FriendDisc));
      expect(markers, findsNWidgets(2));
      expect(find.byType(FriendDisc), findsNWidgets(5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('layers sheet: style switch, pistes on and off, the way to offline maps ($label)', (tester) async {
      final s = await makeApp(tester, size);
      await show(tester, const HomeShell());
      await tester.tap(find.text('Map'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byTooltip('Map style and layers'));
      await tester.pump(); // the sheet starts to rise
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      for (final style in MapStyle.values) {
        expect(find.text(style.label), findsOneWidget);
      }
      await tester.tap(find.text('Snow'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(MapPrefs.instance.style, MapStyle.snow);
      expect(tester.takeException(), isNull);

      expect(find.byType(PisteLayer), findsOneWidget);
      await tester.tap(find.text('Pistes and lifts'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(s.app.settings.showPisteOverlay, isFalse);
      expect(find.byType(PisteLayer), findsNothing);
      await tester.tap(find.byType(Switch).first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(s.app.settings.showPisteOverlay, isTrue);

      await tester.ensureVisible(find.text('Offline maps'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Offline maps'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(OfflineMapsScreen), findsOneWidget);
      expect(find.text('THIS VIEW'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('offline maps screen lays out and plans the view ($label)', (tester) async {
      final s = await makeApp(tester, size);
      await show(tester, const OfflineMapsScreen());
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(find.text('Frame the area to save'), findsOneWidget);
      expect(find.text('THIS VIEW'), findsOneWidget);
      expect(find.textContaining('the map gets soft when zoomed right in'), findsOneWidget);
      expect(find.textContaining('≈ '), findsOneWidget);
      await tester.tap(find.text('Detailed'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('the map is kept down to street level'), findsOneWidget);

      // Zoomed out to the whole Alps it refuses, and says why.
      final map = tester.widget<SkiMap>(find.byType(SkiMap));
      map.controller.move(const LatLng(46.5, 9.5), 6);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Too large'), findsOneWidget);
      expect(find.textContaining('Zoom in on one resort'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('Nothing saved yet'), 120, scrollable: find.byType(Scrollable).last);
      // The data saver is here too.
      await tester.scrollUntilVisible(find.text('Use saved maps only'), 120, scrollable: find.byType(Scrollable).last);
      await tester.tap(find.text('Use saved maps only'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(MapPrefs.instance.savedMapsOnly, isTrue);
      expect(s.app.tiles.allowNetwork, isFalse);
      await tester.scrollUntilVisible(find.textContaining('Mapzen Terrain Tiles'), 120, scrollable: find.byType(Scrollable).last);
      expect(find.textContaining('OpenStreetMap contributors (ODbL)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

/// World pixel x of a longitude at [scale].
double mercatorXPx(double lon, double scale) => (lon + 180.0) / 360.0 * scale;

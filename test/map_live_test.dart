import 'dart:convert';
import 'dart:io';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/tile_math.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/services/offline_regions.dart';
import 'package:skitracker/ui/map/camera.dart';
import 'package:skitracker/ui/map/chrome.dart';
import 'package:skitracker/ui/map/map_style.dart';
import 'package:skitracker/ui/map/track_layer.dart';
import 'package:skitracker/ui/map_screen.dart';
import 'package:skitracker/ui/run_rating.dart';
import 'package:skitracker/ui/ski_map.dart';
import 'package:skitracker/ui/widgets.dart';
import 'package:skitracker/ui/theme.dart';

import 'shots/support.dart';
import 'support/piste_fixture.dart';
import 'support/app_host.dart';

// The map as it is used on the mountain: while recording, on a hidden tab,
// without signal, on the first start.

const _menuires = LatLng(45.3215, 6.5375);

void main() {
  final day = syntheticDayAnalysis();
  final analysis = day.sessions.single;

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

  /// Let file reads and the (failing) tile requests of this test run their
  /// course: a tile looks on disk, then up five zoom levels, then asks.
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 14; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  MapController controllerOf(WidgetTester tester) =>
      tester.widget<SkiMap>(find.byType(SkiMap, skipOffstage: false)).controller;

  void moveMe(ShotApp s, TrackPoint to) {
    s.tracking
      ..lastFix = TrackPoint(t: to.t, lat: to.lat, lon: to.lon, alt: to.alt)
      ..lastFixAt = DateTime.now()
      ..poke();
  }

  group('the run I tapped', () {
    test('is the same run in the next analysis, although every object is new', () {
      final again = syntheticDayAnalysis().sessions.single;
      int checked = 0;
      for (final seg in analysis.segments.where((s) => s.type != SegmentType.idle)) {
        final now = resolveSegment([again], segmentKey(seg))!;
        expect(identical(now, seg), isFalse);
        expect(sameSegment(now, seg), isTrue);
        expect((now.type, now.startIndex, now.endIndex), (seg.type, seg.startIndex, seg.endIndex));
        checked++;
      }
      expect(checked, greaterThanOrEqualTo(8));

      // A run in progress was shorter a moment ago, and its start may have
      // shifted by a fix or two: still that run.
      final run = analysis.runs.last;
      final mid = (run.startTime + run.endTime) ~/ 2;
      expect(resolveSegment([analysis], (type: SegmentType.run, startTime: run.startTime, endTime: mid)), same(run));
      expect(resolveSegment([analysis], (type: SegmentType.run, startTime: run.startTime + 2000, endTime: mid)), same(run));
      final earlier = Segment(type: SegmentType.run, startIndex: 0, endIndex: 1, startTime: run.startTime + 1000, endTime: mid);
      expect(sameSegment(earlier, run), isTrue);
      // Not the lift that follows or precedes it, and not another run.
      final lift = analysis.lifts.first;
      expect(sameSegment(Segment(type: SegmentType.lift, startIndex: 0, endIndex: 1, startTime: run.startTime, endTime: mid), run),
          isFalse);
      expect(sameSegment(analysis.runs.first, run), isFalse);
      expect(
          resolveSegment([analysis], (type: SegmentType.run, startTime: lift.startTime + 1000, endTime: lift.endTime - 1000)),
          isNull);
      expect(resolveSegment(const [], segmentKey(run)), isNull);
    });

    testWidgets('stays selected while recording, and the camera is not pulled back every analysis', (tester) async {
      final s = await makeApp(tester, const Size(412, 892));
      startFakeRecording(s, day);
      await show(tester, const HomeShell());
      await tester.tap(find.text('Map'));
      await tester.pump(const Duration(milliseconds: 400));
      final controller = controllerOf(tester);

      // A point on a run, clear of the controls.
      final camera = controller.camera;
      final mapTopLeft = tester.getTopLeft(find.byType(SkiMap));
      final legend = tester.getRect(find.byType(MapLegend)).inflate(30);
      final buttons = tester.getRect(find.byType(MapButtonColumn)).inflate(30);
      Segment? expected;
      late Offset at;
      for (final run in analysis.runs) {
        final g = SegmentGeometry.of(analysis, run);
        for (int i = 2; i < g.pointCount - 2 && expected == null; i += 5) {
          final p = camera.latLngToScreenOffset(g.latLng(i)) + mapTopLeft;
          if (p.dx < 40 || p.dx > 372 || p.dy < 170 || p.dy > 760 || legend.contains(p) || buttons.contains(p)) continue;
          final hit = hitTestTrack(day.sessions, camera.zoom, camera.pixelOrigin, p - mapTopLeft);
          if (hit == null || hit.type != SegmentType.run) continue;
          expected = hit;
          at = p;
        }
      }
      expect(expected, isNotNull);
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 400)); // not a double tap
      for (int i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100)); // the map fits the run
      }
      expect(find.byType(MapInfoCard), findsOneWidget);
      final title = tester.widget<MapInfoCard>(find.byType(MapInfoCard)).title;
      expect(tester.widget<SkiMap>(find.byType(SkiMap)).highlight, same(expected));

      // A run with a piste's name can be rated from its card.
      if (expected!.name != null) {
        final stars = find.descendant(of: find.byType(MapInfoCard), matching: find.byType(StarRating));
        expect(stars, findsWidgets);
        final piste = pistesOfRun(expected.name).first;
        final p = analysis.points[expected.startIndex];
        expect(s.app.ratings.starsFor(piste, p.lat, p.lon), 0);
        tester.widget<StarRating>(stars.first).onRate(4);
        await tester.pump();
        expect(s.app.ratings.starsFor(piste, p.lat, p.lon), 4);
      }

      // I pan away to look at something; analyses keep arriving (every 3 s on
      // the mountain), each with new objects for the same runs.
      final mine = LatLng(controller.camera.center.latitude + 0.004, controller.camera.center.longitude - 0.003);
      controller.move(mine, 14.5);
      for (int round = 0; round < 4; round++) {
        final next = syntheticDayAnalysis();
        s.tracking
          ..day = next
          ..poke();
        for (int i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(MapInfoCard), findsOneWidget, reason: 'analysis $round');
        expect(tester.widget<MapInfoCard>(find.byType(MapInfoCard)).title, title);
        final highlight = tester.widget<SkiMap>(find.byType(SkiMap)).highlight!;
        expect(identical(highlight, expected), isFalse);
        expect(next.sessions.single.segments.any((seg) => identical(seg, highlight)), isTrue);
        expect(sameSegment(highlight, expected), isTrue);
        expect(controller.camera.center.latitude, closeTo(mine.latitude, 1e-9));
        expect(controller.camera.center.longitude, closeTo(mine.longitude, 1e-9));
        expect(controller.camera.zoom, 14.5);
      }

      // Closing it is still up to me.
      await tester.tap(find.byTooltip('Close'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(MapInfoCard), findsNothing);
      expect(tester.widget<SkiMap>(find.byType(SkiMap)).highlight, isNull);
      expect(tester.takeException(), isNull);
    });
  });

  group('a map nobody is looking at', () {
    testWidgets('does not follow me: no camera moves, no rebuilds, one jump when it is shown again', (tester) async {
      final s = await makeApp(tester, const Size(412, 892));
      startFakeRecording(s, day);
      final focus = ValueNotifier<String?>(null);
      addTearDown(focus.dispose);
      Widget host(bool visible) => MaterialApp(
            theme: buildTheme(),
            home: Scaffold(
              body: Visibility(visible: visible, maintainState: true, child: MapScreen(focusMember: focus)),
            ),
          );
      await tester.pumpWidget(inApp(host(true)));
      await tester.pump(const Duration(milliseconds: 300));
      final controller = controllerOf(tester);
      final first = s.tracking.lastFix!;
      expect(controller.camera.center.latitude, closeTo(first.lat, 1e-9));
      final start = controller.camera.center;

      // Another tab: the recording goes on for a long run.
      await tester.pumpWidget(inApp(host(false)));
      await tester.pump(const Duration(milliseconds: 100));
      final from = analysis.points.length ~/ 3;
      for (int i = 1; i <= 6; i++) {
        moveMe(s, analysis.points[from + i * 40]);
        await tester.pump(const Duration(seconds: 1));
      }
      final last = s.tracking.lastFix!;
      expect(const Distance().as(LengthUnit.Meter, start, LatLng(last.lat, last.lon)), greaterThan(150));
      expect(controller.camera.center, start);
      expect(controller.camera.zoom, 14);
      // Not even rebuilt: the map still holds the position it was last shown with.
      expect(tester.widget<SkiMap>(find.byType(SkiMap, skipOffstage: false)).myPosition, LatLng(first.lat, first.lon));
      expect(tester.takeException(), isNull);

      // Back on the map: one jump to where I am now.
      await tester.pumpWidget(inApp(host(true)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(controller.camera.center.latitude, closeTo(last.lat, 1e-9));
      expect(controller.camera.center.longitude, closeTo(last.lon, 1e-9));
      expect(tester.widget<SkiMap>(find.byType(SkiMap)).myPosition, LatLng(last.lat, last.lon));

      // The screen goes dark with the map showing: the same.
      addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(milliseconds: 50));
      final held = controller.camera.center;
      for (int i = 7; i <= 10; i++) {
        moveMe(s, analysis.points[from + i * 40]);
        await tester.pump(const Duration(seconds: 1));
      }
      expect(controller.camera.center, held);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final now = s.tracking.lastFix!;
      expect(controller.camera.center.latitude, closeTo(now.lat, 1e-9));
      expect(tester.widget<SkiMap>(find.byType(SkiMap)).myPosition, LatLng(now.lat, now.lon));

      // Shown, it follows as before.
      final before = controller.camera.center;
      moveMe(s, analysis.points[from - 150]);
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final there = LatLng(s.tracking.lastFix!.lat, s.tracking.lastFix!.lon);
      expect(const Distance().as(LengthUnit.Meter, before, there), greaterThan(50));
      expect(controller.camera.center.latitude, closeTo(there.latitude, 1e-7));
      expect(controller.camera.center.longitude, closeTo(there.longitude, 1e-7));
      expect(tester.takeException(), isNull);
    });
  });

  group('camera', () {
    testWidgets('centre-on-me reaches its zoom while follow steps keep arriving; one animator at a time', (tester) async {
      final controller = MapController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(inApp(MaterialApp(
        home: FlutterMap(
          mapController: controller,
          options: const MapOptions(initialCenter: LatLng(45.30, 6.50), initialZoom: 12),
          children: const [],
        ),
      )));
      final screen = MapAnimator(controller, const TestVSync());
      final map = MapAnimator(controller, const TestVSync());
      expect(screen.targetZoom, 12);

      // "Centre on me" from zoom 12, then a position every 150 ms: each
      // follow step used to restart the glide at whatever zoom was reached.
      screen.moveTo(_menuires, zoom: 15);
      expect(screen.targetZoom, 15);
      for (int i = 1; i <= 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
        expect(controller.camera.zoom, lessThan(15));
        screen.moveTo(LatLng(_menuires.latitude + i * 2e-5, _menuires.longitude),
            duration: const Duration(milliseconds: 950), curve: Curves.linear);
        expect(screen.targetZoom, 15);
      }
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(controller.camera.zoom, closeTo(15, 1e-9));
      expect(controller.camera.center.latitude, closeTo(_menuires.latitude + 12e-5, 1e-9));
      expect(screen.isAnimating, isFalse);

      // The screen's animator is gliding when the map starts to fit a run
      // with its own: the first lets go instead of fighting over the camera.
      screen.moveTo(const LatLng(45.30, 6.50), zoom: 13);
      await tester.pump(const Duration(milliseconds: 100));
      expect(screen.isAnimating, isTrue);
      map.moveTo(_menuires, zoom: 16);
      expect(screen.isAnimating, isFalse);
      for (int i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(controller.camera.zoom, closeTo(16, 1e-9));
      expect(controller.camera.center.latitude, closeTo(_menuires.latitude, 1e-9));
      // And the other way round.
      map.moveTo(const LatLng(45.30, 6.50), zoom: 13);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      screen.moveTo(_menuires);
      expect(map.isAnimating, isFalse);
      expect(screen.targetZoom, lessThan(16)); // where the camera was caught, not the other's target
      await tester.pump(const Duration(seconds: 1));

      // The map widget goes away while it was the one moving the camera; the
      // screen's animator carries on with the same controller.
      map.moveTo(const LatLng(45.30, 6.50), zoom: 13);
      await tester.pump(const Duration(milliseconds: 100));
      map.dispose();
      screen.moveTo(_menuires, zoom: 15, duration: Duration.zero);
      expect(controller.camera.zoom, 15);
      map.stop(); // late callers are harmless
      expect(tester.takeException(), isNull);
      screen.dispose();
    });
  });

  group('first start', () {
    testWidgets('opens on the newest saved region, although the list is read before the map is ready', (tester) async {
      final s = await makeApp(tester, const Size(412, 892), pistes: false);
      MapPrefs.instance
        ..lastCenter = null
        ..lastZoom = null;
      const zermatt = GeoBounds(south: 45.96, west: 7.68, north: 46.04, east: 7.80);
      await tester.runAsync(() async {
        File('${s.app.pistes.dir.path}/offline_regions.json').writeAsStringSync(jsonEncode({
          'v': 1,
          'regions': [
            {'id': 'r1', 'name': 'Zermatt', 'bounds': zermatt.toJson(), 'minZoom': 6, 'maxZoom': 14, 'complete': true},
          ],
        }));
        await OfflineRegions.of(s.app).load();
      });
      expect(OfflineRegions.of(s.app).regions.single.name, 'Zermatt');
      final focus = ValueNotifier<String?>(null);
      addTearDown(focus.dispose);
      await show(tester, Scaffold(body: MapScreen(focusMember: focus)));
      await tester.pump(const Duration(milliseconds: 100));
      final camera = controllerOf(tester).camera;
      expect(camera.center.latitude, closeTo(46.0, 0.01));
      expect(camera.center.longitude, closeTo(7.74, 0.01));
      expect(camera.zoom, greaterThan(10.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('with nothing saved, the first position brings the map down from the whole Alps', (tester) async {
      final s = await makeApp(tester, const Size(412, 892), pistes: false);
      MapPrefs.instance
        ..lastCenter = null
        ..lastZoom = null;
      final focus = ValueNotifier<String?>(null);
      addTearDown(focus.dispose);
      await show(tester, Scaffold(body: MapScreen(focusMember: focus)));
      final controller = controllerOf(tester);
      expect(controller.camera.zoom, fallbackMapZoom);

      startFakeRecording(s, day);
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final me = s.tracking.lastFix!;
      expect(controller.camera.zoom, closeTo(14, 1e-9));
      expect(controller.camera.center.latitude, closeTo(me.lat, 1e-7));
      // Later positions follow at the zoom the map has, whatever it is.
      controller.move(controller.camera.center, 16);
      moveMe(s, analysis.points[analysis.points.length ~/ 3 + 30]);
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(controller.camera.zoom, 16);
      expect(tester.takeException(), isNull);
    });
  });

  group('data', () {
    testWidgets('saved maps only: nothing is fetched while browsing, the map says so, and switching back fills it in',
        (tester) async {
      final s = await makeApp(tester, const Size(412, 915));
      MapPrefs.instance.setSavedMapsOnly(true);
      await show(tester, const HomeShell());
      await tester.tap(find.text('Map'));
      await tester.pump(const Duration(milliseconds: 400));
      await settle(tester);
      expect(s.tiles.allowNetwork, isFalse);
      expect(s.tiles.missing, isEmpty); // not one request
      expect(s.tiles.refusals, greaterThan(0));
      expect(find.text('Saved maps only'), findsOneWidget);
      expect(find.text('Map offline'), findsNothing);
      expect(tester.takeException(), isNull);

      // The switch is where the map's other choices are.
      await tester.tap(find.byTooltip('Map style and layers'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final row = find.text('Use saved maps only');
      expect(row, findsOneWidget);
      expect(find.textContaining('Browse without downloading'), findsOneWidget);
      await tester.ensureVisible(row);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(row);
      await tester.pump(const Duration(milliseconds: 200));
      expect(MapPrefs.instance.savedMapsOnly, isFalse);
      expect(s.tiles.allowNetwork, isTrue);

      // The tiles that were refused are asked for again, without the zoom
      // having to change. (This test's server is down, which the map says.)
      await settle(tester);
      expect(s.tiles.missing, isNotEmpty);
      expect(find.text('Saved maps only'), findsNothing);
      expect(s.tiles.offline, isTrue);
      // Said once: by the friends' bar when it is offline too, else by the map.
      expect(find.text('Map offline').evaluate().length + find.text('Offline').evaluate().length, 1);
      expect(tester.takeException(), isNull);
    });
  });

  for (final size in const [Size(320, 568), Size(412, 915)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('large text, outside the piste data, offline, legend open or shut: nothing overlaps ($label)',
        (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final s = await makeApp(tester, size);
      // Looking at the next valley, which has no piste data; today's runs
      // give the legend its speed scale as well.
      MapPrefs.instance
        ..lastCenter = const LatLng(45.60, 6.90)
        ..lastZoom = 13
        ..legendOpen = true;
      s.tracking
        ..day = day
        ..poke();
      fakeFriends(s);
      await show(tester, const HomeShell());
      await tester.tap(find.text('Map'));
      await tester.pump(const Duration(milliseconds: 400));
      await settle(tester);
      expect(tester.takeException(), isNull);

      void expectApart() {
        final screen = tester.getRect(find.byType(MapScreen));
        final parts = <String, Rect>{
          'legend': tester.getRect(find.byType(MapLegend)),
          'buttons': tester.getRect(find.byType(MapButtonColumn)),
          'credit': tester.getRect(find.byType(MapAttribution)),
          'get piste map': tester.getRect(find.widgetWithText(MapPill, 'Get piste map')),
          for (final text in const ['Map offline', 'Offline'])
            if (find.widgetWithText(MapPill, text).evaluate().isNotEmpty)
              'offline notice ($text)': tester.getRect(find.widgetWithText(MapPill, text)),
        };
        // No signal is said once, not by the friends' bar and the map both.
        expect(parts.keys.where((k) => k.startsWith('offline notice')), hasLength(1));
        final names = parts.keys.toList();
        for (int i = 0; i < names.length; i++) {
          final a = parts[names[i]]!;
          expect(a.left >= screen.left && a.right <= screen.right && a.top >= screen.top && a.bottom <= screen.bottom, isTrue,
              reason: '${names[i]} $a leaves the screen $screen');
          for (int j = i + 1; j < names.length; j++) {
            expect(a.overlaps(parts[names[j]]!), isFalse, reason: '${names[i]} $a over ${names[j]} ${parts[names[j]]}');
          }
        }
        // The row of friends along the top is clear of both.
        for (final e in find.byType(MapPill).evaluate()) {
          final r = tester.getRect(find.byWidget(e.widget));
          if (r.top > screen.top + 4) continue;
          expect(r.overlaps(parts['get piste map']!), isFalse);
        }
      }

      expect(find.text('Gondola'), findsOneWidget); // open
      expect(find.text('SPEED'), findsOneWidget);
      expectApart();
      await tester.tap(find.byKey(MapLegend.tapKey));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Gondola'), findsNothing);
      expectApart();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a piste or lift without a name can be tapped too, and says what it is', (tester) async {
    final s = await makeApp(tester, const Size(412, 892), pistes: false);
    s.app.pistes.setRegionForTesting(
      'unnamed',
      const [
        Piste(
          id: 1,
          name: '',
          difficulty: Difficulty.intermediate,
          coords: [45.3235, 6.5340, 45.3215, 6.5345, 45.3195, 6.5350],
        ),
        Lift(id: 2, name: '', type: LiftType.chairLift, coords: [45.3200, 6.5400, 45.3230, 6.5410]),
      ],
      fixtureBounds,
    );
    // What names my runs still only uses named ways.
    expect(s.app.pistes.index!.nearest(45.3215, 6.5345, MapWayKind.piste), isNull);
    final controller = MapController();
    addTearDown(controller.dispose);
    await show(tester, Scaffold(body: SkiMap(controller: controller, initialCenter: _menuires, initialZoom: 15)));
    final topLeft = tester.getTopLeft(find.byType(SkiMap));
    await tester.tapAt(controller.camera.latLngToScreenOffset(const LatLng(45.3215, 6.5345)) + topLeft);
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.widget<MapInfoCard>(find.byType(MapInfoCard)).title, 'Red piste');
    await tester.tapAt(controller.camera.latLngToScreenOffset(const LatLng(45.3215, 6.5405)) + topLeft);
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.widget<MapInfoCard>(find.byType(MapInfoCard)).title, 'Chairlift');
    // No name to put the kind under: the title says it; then the length.
    final card = tester.widget<MapInfoCard>(find.byType(MapInfoCard));
    expect(card.kind, isNull);
    expect(card.facts.join(' · '), matches(RegExp(r'^Length \d+\.\d km$')));
    expect(tester.takeException(), isNull);
  });
}

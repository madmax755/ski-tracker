import 'dart:async';
import 'dart:io';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/ski_route.dart';
import 'package:skitracker/core/slope_status.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/services/recorder.dart';
import 'package:skitracker/ui/map/chrome.dart';
import 'package:skitracker/ui/map/directions.dart';
import 'package:skitracker/ui/map/map_style.dart';
import 'package:skitracker/ui/map/route_layer.dart';
import 'package:skitracker/ui/map/route_panel.dart';
import 'package:skitracker/ui/map/route_words.dart';
import 'package:skitracker/ui/map/slope_view.dart';
import 'package:skitracker/ui/map/valley_status.dart';
import 'package:skitracker/ui/map/where_to.dart';
import 'package:skitracker/ui/map_screen.dart';
import 'package:skitracker/ui/ski_map.dart';
import 'package:skitracker/ui/theme.dart';

import 'shots/support.dart';
import 'support/piste_fixture.dart';
import 'support/app_host.dart';

// Directions on the Map tab, from the foot of the Croisette at 15:50 on
// 6 December, with what the resort said about its lifts that day.

const _menuires = LatLng(45.3215, 6.5375);

void main() {
  late ShotApp s;
  late DateTime now;

  void at(double lat, double lon) {
    s.tracking
      ..lastFix = TrackPoint(t: now.millisecondsSinceEpoch, lat: lat, lon: lon, alt: 1800)
      ..lastFixAccuracy = 5
      ..lastFixAt = now
      ..poke();
  }

  Future<void> makeApp(WidgetTester tester, {Size size = const Size(412, 892), double textScale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (textScale != 1) {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }
    s = await makeShotApp(tester, group: shotCreds);
    await MapPrefs.instance.reset();
    MapPrefs.instance
      ..lastCenter = _menuires
      ..lastZoom = 14;
    s.app.pistes.setRegionForTesting('fixture', fixtureWays(), fixtureBounds);
    // Built here, not in an isolate the test would have to wait for.
    SkiGraph.of(s.app.pistes.index!);
    final t = DateTime.now().millisecondsSinceEpoch;
    s.app.slopeStatus.setForTesting([
      ...parseOpenPiste(File('test/fixtures/open_piste_les_menuires.json').readAsStringSync(), 'les-menuires', t),
      ...parseResortPage(File('test/fixtures/l3v_les_menuires.html').readAsStringSync(), 'les-menuires', t),
    ]);
    SlopeClock.override = () => DateTime.utc(2026, 12, 6, 14, 50);
    addTearDown(() => SlopeClock.override = null);
    now = DateTime(2026, 12, 6, 15, 50);
  }

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  /// The Map tab on its own, with [dirs] to look into.
  Future<DirectionsController> showMap(WidgetTester tester) async {
    final dirs = DirectionsController(testApp)..clock = () => now;
    addTearDown(dirs.dispose);
    final focus = ValueNotifier<String?>(null);
    addTearDown(focus.dispose);
    await tester.pumpWidget(inApp(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(body: MapScreen(focusMember: focus, directions: dirs)),
    )));
    await settle(tester);
    return dirs;
  }

  MapController controllerOf(WidgetTester tester) => tester.widget<SkiMap>(find.byType(SkiMap)).controller;

  MapWay way(String name, MapWayKind kind) =>
      s.app.pistes.index!.ways.firstWhere((w) => w.name == name && w.kind == kind);

  Future<void> tapWay(WidgetTester tester, MapWay w) async {
    final c = controllerOf(tester);
    final mid = (w.pointCount ~/ 2) * 2;
    final p = LatLng(w.coords[mid], w.coords[mid + 1]);
    c.move(p, 15);
    await tester.pump();
    await tester.tapAt(c.camera.latLngToScreenOffset(p) + tester.getTopLeft(find.byType(SkiMap)));
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester);
  }

  Future<DirectionsController> overviewToPleinSud(WidgetTester tester) async {
    at(_menuires.latitude, _menuires.longitude);
    final dirs = await showMap(tester);
    await tapWay(tester, way('Plein Sud', MapWayKind.lift));
    expect(find.byType(MapInfoCard), findsOneWidget);
    await tester.tap(find.textContaining('Directions · about'));
    await settle(tester);
    return dirs;
  }

  group('picking where to', () {
    testWidgets('a lift\'s card says about how long; its button shows the ways there', (tester) async {
      await makeApp(tester);
      final dirs = await overviewToPleinSud(tester);
      expect(find.byType(MapInfoCard), findsNothing);
      expect(dirs.phase, DirectionsPhase.overview);
      expect(dirs.destination!.name, 'Plein Sud chairlift');
      // To its bottom station, where it is boarded.
      final lift = way('Plein Sud', MapWayKind.lift);
      expect(dirs.destination!.lat, lift.coords[0]);
      final r = dirs.route!;
      expect(r.steps.last.kind, isNot(LegKind.lift));
      expect(find.textContaining(RegExp(r'^about \d+ min$'), findRichText: true), findsOneWidget);
      expect(find.textContaining(RegExp(r'Arrive.\d')), findsOneWidget);
      expect(find.text('Start'), findsOneWidget);
      expect(find.textContaining(RegExp(r'^Times (are estimates|from your pace)')), findsOneWidget);
      final layer = tester.widget<RouteLayer>(find.byType(RouteLayer));
      expect(layer.route, same(r));
      // The legend makes way for the panel.
      expect(find.byType(MapLegend), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a piste drawn as an area offers no way there', (tester) async {
      await makeApp(tester);
      const bowl = Piste(id: 1, name: 'Bowl', difficulty: Difficulty.easy, coords: [
        45.3, 6.5, 45.31, 6.5, 45.31, 6.51, 45.3, 6.5, //
      ]);
      expect(bowl.isArea, isTrue);
      expect(destinationOf(bowl, index: s.app.pistes.index), isNull);
      final piste = s.app.pistes.index!.ways.firstWhere((w) => w is Piste && !w.isArea && w.name.isNotEmpty);
      final d = destinationOf(piste, index: s.app.pistes.index)!;
      expect(d.name, 'the top of ${piste.name}');
    });

    testWidgets('another screen asks with a place and a name', (tester) async {
      await makeApp(tester);
      at(_menuires.latitude, _menuires.longitude);
      final dirs = await showMap(tester);
      final lift = way('Plein Sud', MapWayKind.lift);
      dirs.directionsTo(LatLng(lift.coords[0], lift.coords[1]), name: 'the meet-up');
      await settle(tester);
      expect(find.textContaining('To the meet-up'), findsOneWidget);
      expect(find.byType(RouteLayer), findsOneWidget);
      await tester.tap(find.byTooltip('Close directions'));
      await settle(tester);
      expect(dirs.phase, DirectionsPhase.none);
      expect(find.byType(RouteLayer), findsNothing);
      expect(find.byType(DirectionsPanel), findsNothing);
    });

    testWidgets('a long press drops a pin; where nothing leads, it says so and draws no way', (tester) async {
      await makeApp(tester);
      at(_menuires.latitude, _menuires.longitude);
      final dirs = await showMap(tester);
      final c = controllerOf(tester);
      const far = LatLng(45.2605, 6.4705);
      c.move(far, 14);
      await tester.pump();
      await tester.longPressAt(c.camera.latLngToScreenOffset(far) + tester.getTopLeft(find.byType(SkiMap)));
      await settle(tester);
      expect(dirs.phase, DirectionsPhase.pinned);
      expect(dirs.destination!.lat, closeTo(far.latitude, 0.0005));
      expect(find.textContaining('from you'), findsOneWidget);
      await tester.tap(find.textContaining('Directions to here').first);
      await settle(tester);
      expect(dirs.problem, RouteProblem.noRoute);
      expect(find.text('No way there by piste and lift'), findsOneWidget);
      expect(find.byType(RouteLayer), findsNothing);
      expect(find.text('Start'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('without a position: the ways cannot be worked out, and it says why', (tester) async {
      await makeApp(tester);
      final dirs = await showMap(tester);
      final lift = way('Plein Sud', MapWayKind.lift);
      dirs.directionsTo(LatLng(lift.coords[0], lift.coords[1]), name: 'Plein Sud chairlift');
      await settle(tester);
      expect(dirs.problem, RouteProblem.noPosition);
      expect(find.text('Where you are is not known'), findsOneWidget);
      expect(find.byType(RouteLayer), findsNothing);
      // No estimate on a card either.
      expect(dirs.estimateTo(lift), isNull);
    });

    testWidgets('where to: lifts, pistes and villages by name', (tester) async {
      await makeApp(tester);
      at(_menuires.latitude, _menuires.longitude);
      final dirs = await showMap(tester);
      await tester.tap(find.byTooltip('Where to?'));
      await settle(tester);
      expect(find.byType(WhereToScreen), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'les menu');
      await settle(tester);
      expect(find.text('Les Menuires'), findsWidgets);
      await tester.enterText(find.byType(TextField), 'plein sud');
      await settle(tester);
      await tester.tap(find.textContaining('Plein Sud').first);
      await settle(tester);
      expect(find.byType(WhereToScreen), findsNothing);
      expect(dirs.phase, DirectionsPhase.overview);
      expect(dirs.destination!.name, contains('Plein Sud'));
      expect(dirs.route, isNotNull);
    });
  });

  group('the ways there', () {
    testWidgets('fastest or easiest, and avoiding blacks, remembered for next time', (tester) async {
      await makeApp(tester);
      final dirs = await overviewToPleinSud(tester);
      expect(dirs.easiest, isNotNull, reason: 'the fastest way has a red, the easiest only blues');
      expect(dirs.fastest!.hardest, Difficulty.intermediate);
      expect(dirs.easiest!.hardestRank, lessThan(dirs.fastest!.hardestRank));
      expect(find.text('Fastest'), findsOneWidget);
      await tester.tap(find.text('Easiest'));
      await settle(tester);
      expect(dirs.choice, RouteChoice.easiest);
      expect(tester.widget<RouteLayer>(find.byType(RouteLayer)).route, same(dirs.easiest));
      expect(find.textContaining('blue'), findsWidgets);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('route.easy'), isTrue);
      dirs.setAvoidBlack(true);
      expect(prefs.getBool('route.avoidBlack'), isTrue);
      final next = DirectionsController(testApp);
      addTearDown(next.dispose);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      expect(next.choice, RouteChoice.easiest);
      expect(next.avoidBlack, isTrue);
    });

    testWidgets('the steps, and one tapped shown on the map', (tester) async {
      await makeApp(tester);
      final dirs = await overviewToPleinSud(tester);
      await tester.tap(find.text('Steps'));
      await settle(tester);
      expect(find.byType(StepList), findsOneWidget);
      final r = dirs.route!;
      final lift = r.steps.indexWhere((x) => x.isLift);
      expect(lift, greaterThanOrEqualTo(0));
      await tester.tap(find.text(stepTitle(r.steps[lift])).first);
      await settle(tester);
      expect(dirs.focusStep, lift);
      expect(tester.widget<RouteLayer>(find.byType(RouteLayer)).focusStep, lift);
      expect(tester.takeException(), isNull);
    });
  });

  group('guidance', () {
    testWidgets('follows my position step by step, re-routes quietly, and ends there', (tester) async {
      await makeApp(tester);
      s.tracking.rec = true;
      final dirs = await overviewToPleinSud(tester);
      await tester.tap(find.text('Start'));
      await settle(tester);
      expect(dirs.phase, DirectionsPhase.guiding);
      expect(find.byType(GuidanceBanner), findsOneWidget);
      expect(find.byType(DirectionsPanel), findsNothing);
      expect(find.textContaining('arrive'), findsOneWidget);
      // The camera follows me.
      expect(controllerOf(tester).camera.zoom, closeTo(15.5, 0.6));

      // On the last lift of the way.
      final r = dirs.route!;
      final liftStep = r.steps.lastIndexWhere((x) => x.isLift);
      final p = r.steps[liftStep].path;
      final i = p.length ~/ 2 ~/ 2 * 2;
      now = now.add(const Duration(minutes: 12));
      at(p[i], p[i + 1]);
      await settle(tester);
      expect(dirs.progress!.step, liftStep);
      expect(dirs.remainingS, lessThan(r.seconds));
      expect(find.textContaining('Re-routed'), findsNothing);

      // Away from it for three fixes: planned again from here, said quietly.
      final first = dirs.route;
      for (var k = 0; k < 3; k++) {
        now = now.add(const Duration(seconds: 15));
        at(p[i] + 0.0035 + 0.0003 * k, p[i + 1] + 0.0002 * k);
        await tester.pump();
      }
      await settle(tester);
      expect(dirs.phase, DirectionsPhase.guiding);
      expect(dirs.route, isNot(same(first)));
      expect(find.textContaining('Re-routed'), findsOneWidget);

      // There.
      now = now.add(const Duration(minutes: 10));
      at(dirs.destination!.lat + 0.0003, dirs.destination!.lon);
      await settle(tester);
      expect(dirs.phase, DirectionsPhase.arrived);
      expect(find.text('You are there'), findsOneWidget);
      expect(find.byType(GuidanceBanner), findsNothing);
      await tester.tap(find.text('Done'));
      await settle(tester);
      expect(dirs.phase, DirectionsPhase.none);
      expect(find.byType(RouteLayer), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no recent position: it does not start, and says why', (tester) async {
      await makeApp(tester);
      final dirs = await overviewToPleinSud(tester);
      now = now.add(const Duration(minutes: 3));
      await tester.tap(find.text('Start'));
      await tester.pump();
      expect(dirs.phase, DirectionsPhase.overview);
      expect(find.textContaining('Your position is not known'), findsOneWidget);
      expect(find.byType(GuidanceBanner), findsNothing);
    });

    testWidgets('ending guidance goes back to the overview', (tester) async {
      await makeApp(tester);
      final dirs = await overviewToPleinSud(tester);
      await tester.tap(find.text('Start'));
      await settle(tester);
      await tester.tap(find.byTooltip('End guidance'));
      await settle(tester);
      expect(dirs.phase, DirectionsPhase.overview);
      expect(find.byType(DirectionsPanel), findsOneWidget);
    });
  });

  testWidgets('nothing recording: the map finds my position and goes there', (tester) async {
    await makeApp(tester);
    s.tracking.lastFix = null;
    s.tracking.lastFixAt = null;
    var opened = 0;
    final ctl = StreamController<RawFix>.broadcast();
    addTearDown(ctl.close);
    final dirs = DirectionsController(testApp, clock: () => now, positions: () {
      opened++;
      return ctl.stream;
    });
    addTearDown(dirs.dispose);
    final focus = ValueNotifier<String?>(null);
    addTearDown(focus.dispose);
    await tester.pumpWidget(inApp(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(body: MapScreen(focusMember: focus, directions: dirs)),
    )));
    await settle(tester);
    // Looking at the map is enough to listen.
    expect(opened, 1);
    expect(dirs.watchingPosition, isTrue);
    await tester.tap(find.byTooltip('Centre on me'));
    await tester.pump();
    expect(find.text('Finding your position…'), findsOneWidget);
    expect(find.textContaining('Start recording'), findsNothing);
    final here = LatLng(45.3301, 6.5402);
    ctl.add(RawFix(lat: here.latitude, lon: here.longitude, alt: 1800, accuracy: 8, speed: 0, heading: 0, t: 0));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(dirs.ownFix, here);
    final c = controllerOf(tester).camera;
    expect(const Distance().distance(c.center, here), lessThan(30));
    expect(find.byTooltip('Following you'), findsOneWidget);
    // The map left: nothing is listened for any more.
    await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: const Scaffold())));
    expect(dirs.watchingPosition, isFalse);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a lift picked in the valley\'s list opens its card', (tester) async {
    await makeApp(tester);
    await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: const HomeShell())));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Map'));
    await settle(tester);
    await tester.tap(find.byType(ValleyStatusChip));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Pointe de la Masse'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(ValleySheetBody), findsNothing);
    expect(find.byType(MapInfoCard), findsOneWidget);
    expect(find.descendant(of: find.byType(MapInfoCard), matching: find.textContaining('Pointe de la Masse')),
        findsWidgets);
    expect(testApp.pistes.index, isNotNull);
  });

  for (final (size, scale) in [(const Size(320, 568), 1.0), (const Size(320, 568), 1.3), (const Size(412, 892), 1.3)]) {
    testWidgets('fits a ${size.width.toInt()} wide phone at text ${scale}x', (tester) async {
      await makeApp(tester, size: size, textScale: scale);
      final dirs = await overviewToPleinSud(tester);
      expect(tester.takeException(), isNull);
      final panel = tester.getRect(find.byType(DirectionsPanel));
      expect(panel.top, greaterThan(size.height * 0.25));
      expect(tester.getRect(find.text('Start')).bottom, lessThanOrEqualTo(panel.bottom));
      // The buttons left over sit above it.
      expect(tester.getRect(find.byType(MapButtonColumn)).bottom, lessThanOrEqualTo(panel.top));
      await tester.tap(find.text('Steps'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(tester.getRect(find.byType(DirectionsPanel)).top, greaterThanOrEqualTo(0));
      await tester.tap(find.text('Start'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      final banner = tester.getRect(find.byType(GuidanceBanner));
      expect(banner.bottom, lessThan(size.height / 2));
      expect(dirs.phase, DirectionsPhase.guiding);
    });
  }
}

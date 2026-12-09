import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/route_places.dart';
import 'package:skitracker/core/ski_route.dart';
import 'package:skitracker/core/slope_status.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/services/tile_cache.dart';
import 'package:skitracker/ui/map/directions.dart';
import 'package:skitracker/ui/map/map_style.dart';
import 'package:skitracker/ui/map/route_strips.dart';
import 'package:skitracker/ui/map/slope_view.dart';
import 'package:skitracker/ui/settings_screen.dart';
import 'package:skitracker/ui/ski_map.dart';

import '../support/piste_fixture.dart';
import 'support.dart';
import '../support/app_host.dart';

// Directions beyond a tapped lift: friends, the meet-up point, home, places,
// the Track tab while guided, and picking up after a restart. Les Menuires
// at 15:50 on 6 December, with what the resort said about its lifts.

const _menuires = LatLng(45.3215, 6.5375);

final String? _terrainDir = Platform.environment['TERRAIN_DIR'] ?? (tileDir == null ? null : '${File(tileDir!).parent.path}/terrain');

class _TerrainTiles extends OfflineTiles {
  _TerrainTiles(super.root);
  @override
  File fileFor(String layer, int z, int x, int y) =>
      layer == terrainLayerName && _terrainDir != null ? File('$_terrainDir/$z/$x/$y.png') : super.fileFor(layer, z, x, y);
}

/// The app at 15:50 with the fixture's pistes, places and lift report, and
/// heights from the relief tiles.
Future<ShotApp> _app(WidgetTester tester, {MapStyle style = MapStyle.night, Size size = const Size(412, 892), double scale = 1}) async {
  shotPhone(tester, size: size);
  if (scale > 1) {
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }
  final s = await makeShotApp(tester, group: shotCreds);
  await MapPrefs.instance.reset();
  MapPrefs.instance
    ..style = style
    ..lastCenter = _menuires
    ..lastZoom = 14;
  s.app.pistes.setRegionForTesting('fixture', fixtureWays(), fixtureBounds, places: const [
    MapPlace('La Croisette', PlaceKind.village, 45.3215, 6.5375),
    MapPlace('Les Bruyères', PlaceKind.village, 45.3133, 6.5434),
    MapPlace('Preyerand', PlaceKind.village, 45.3260, 6.5340),
    MapPlace('Chalet des Neiges', PlaceKind.food, 45.3105, 6.5290),
    MapPlace('Le Bouquetin', PlaceKind.food, 45.3175, 6.5455),
    MapPlace('Refuge du Lac', PlaceKind.hut, 45.3040, 6.5520),
  ]);
  SkiGraph.of(s.app.pistes.index!);
  final a = s.app;
  useApp(App.forTesting(a.settings, a.db, a.tracking, a.friends, _TerrainTiles(s.tiles.root), a.downloader, a.pistes,
      slopeStatus: a.slopeStatus, ratings: a.ratings, weather: a.weather, health: a.health));
  final t = DateTime.now().millisecondsSinceEpoch;
  s.app.slopeStatus.setForTesting([
    ...parseOpenPiste(File('test/fixtures/open_piste_les_menuires.json').readAsStringSync(), 'les-menuires', t),
    ...parseResortPage(File('test/fixtures/l3v_les_menuires.html').readAsStringSync(), 'les-menuires', t),
  ]);
  SlopeClock.override = () => DateTime.utc(2026, 12, 6, 14, 50);
  addTearDown(() => SlopeClock.override = null);
  return s;
}

Future<void> _snap(WidgetTester tester, String name) async {
  await settleShot(tester);
  await settleShot(tester);
  await shot(tester, name);
}

class _Here {
  final ShotApp s;
  DateTime now = DateTime(2026, 12, 6, 15, 50);
  _Here(this.s);

  void at(double lat, double lon) {
    s.tracking
      ..lastFix = TrackPoint(t: now.millisecondsSinceEpoch, lat: lat, lon: lon, alt: 1800)
      ..lastFixAccuracy = 5
      ..lastFixAt = now
      ..poke();
  }
}

DirectionsController _dirs(WidgetTester tester) =>
    tester.widget<DirectionsScope>(find.byType(DirectionsScope, skipOffstage: false)).notifier!;

MapWay _way(ShotApp s, String name, MapWayKind kind) =>
    s.app.pistes.index!.ways.firstWhere((w) => w.name == name && w.kind == kind);

/// Friends on the mountain, one of them a while ago, and a meet-up point.
void _crew(ShotApp s) {
  final t = DateTime.now().millisecondsSinceEpoch;
  final plein = _way(s, 'Plein Sud', MapWayKind.lift);
  final engine = s.app.friends.engine;
  engine.members = [
    GroupMember(id: 'me', name: 'Max', lastSeen: t, position: SharedPosition(t: t, lat: 45.3215, lon: 6.5375, alt: 1800)),
    GroupMember(
        id: 'sam',
        name: 'Samantha',
        lastSeen: -140000,
        activity: Activity.skiing,
        battery: 60,
        position: SharedPosition(t: t - 140000, lat: plein.coords[0], lon: plein.coords[1], alt: 2000)),
  ];
  engine.lastSyncAt = DateTime.now();
  engine.meetup = MeetPoint(
      lat: plein.coords[plein.coords.length - 2],
      lon: plein.coords[plein.coords.length - 1],
      label: 'Top of Plein Sud',
      setByName: 'Samantha',
      expiresAt: 1 << 50);
  // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  s.app.friends.notifyListeners();
}

void main() {
  for (final (style, size, scale) in [
    (MapStyle.night, const Size(412, 892), 1.0),
    (MapStyle.classic, const Size(320, 568), 1.3),
  ]) {
    final tag = '${style.name}_${size.width.toInt()}${scale > 1 ? '_large' : ''}';

    testWidgets('directions: friends, meet-up, home ($tag)', (tester) async {
      final s = await _app(tester, style: style, size: size, scale: scale);
      final here = _Here(s);
      await pumpShot(tester, const HomeShell());
      await tester.tap(find.text('Map'));
      here.at(_menuires.latitude, _menuires.longitude);
      await tester.pump();
      final dirs = _dirs(tester)..clock = () => here.now;
      _crew(s);

      // To a friend: the way to where they were seen, and how long ago.
      dirs.directionsToFriend(s.app.friends.engine.members[1]);
      await _snap(tester, 'dir_friend_$tag');
      dirs.clear();

      // To the meet-up point.
      dirs.directionsToMeetup();
      await _snap(tester, 'dir_meetup_$tag');
      dirs.clear();

      // A long press on the chalet: a pin, and "Save as home".
      final controller = tester.widget<SkiMap>(find.byType(SkiMap)).controller;
      const chalet = LatLng(45.3133, 6.5434);
      controller.move(chalet, 15);
      await tester.pump();
      await tester.longPressAt(controller.camera.latLngToScreenOffset(chalet) + tester.getTopLeft(find.byType(SkiMap)));
      await _snap(tester, 'dir_pin_$tag');
      await tester.tap(find.text('Save as home'));
      await _snap(tester, 'dir_pin_home_$tag');
      dirs.clear();
      await tester.pump();

      // Where to: home one tap away, recent places, villages and huts.
      await s.app.settings.addRouteRecent(const SavedPlace(45.3105, 6.5290, 'Chalet des Neiges', kind: 'food'));
      await s.app.settings.addRouteRecent(SavedPlace(_way(s, 'Plein Sud', MapWayKind.lift).coords[0],
          _way(s, 'Plein Sud', MapWayKind.lift).coords[1], 'Plein Sud chairlift', kind: 'lift'));
      await tester.tap(find.byTooltip('Where to?'));
      await _snap(tester, 'dir_where_to_$tag');
      await tester.enterText(find.byType(TextField), 'chalet');
      await _snap(tester, 'dir_where_to_typed_$tag');
      await tester.enterText(find.byType(TextField), '');
      await tester.pump();
      await tester.tap(find.text('Home').first);
      await _snap(tester, 'dir_home_overview_$tag');
    }, skip: skipShots != null);

    testWidgets('directions: on the Track tab, and after a restart ($tag)', (tester) async {
      final s = await _app(tester, style: style, size: size, scale: scale);
      final here = _Here(s);
      final plein = _way(s, 'Plein Sud', MapWayKind.lift);
      await s.app.settings.setHome(SavedPlace(plein.coords[0], plein.coords[1], 'Home'));
      await pumpShot(tester, const HomeShell());
      startFakeRecording(s, syntheticDayAnalysis());
      here.at(_menuires.latitude, _menuires.longitude);
      await tester.tap(find.text('Map'));
      await tester.pump();
      final dirs = _dirs(tester)..clock = () => here.now;
      // The resort's clock keeps time with the phone's.
      SlopeClock.override = () => DateTime.utc(2026, 12, 6, 14, 50).add(here.now.difference(DateTime(2026, 12, 6, 15, 50)));

      // Recording, home saved, the last lift home closing soon: a quiet word
      // on the Track tab.
      final leave = dirs.homeLeaveBy!.at;
      here.now = leave.subtract(const Duration(minutes: 22));
      here.at(_menuires.latitude, _menuires.longitude);
      await tester.tap(find.text('Track'));
      await _snap(tester, 'dir_track_leave_soon_$tag');
      here.now = leave.subtract(const Duration(minutes: 6));
      here.at(_menuires.latitude, _menuires.longitude);
      await tester.pump();
      await _snap(tester, 'dir_track_leave_now_$tag');

      // Guided home: the next step on the Track tab; a tap opens the map.
      await tester.tap(find.text('ROUTE'));
      await settleShot(tester);
      expect(dirs.destination?.kind, DestinationKind.home);
      dirs.start();
      await tester.tap(find.text('Track'));
      await _snap(tester, 'dir_track_guiding_$tag');
      await tester.tap(find.byType(GuidanceStrip));
      await _snap(tester, 'dir_guiding_home_$tag');

      // Turned, as a skier holding the phone the way they face.
      tester.widget<SkiMap>(find.byType(SkiMap)).controller.rotate(-50);
      await _snap(tester, 'dir_guiding_rotated_$tag');
    }, skip: skipShots != null);

    testWidgets('directions: when there is no way yet ($tag)', (tester) async {
      final s = await _app(tester, style: style, size: size, scale: scale);
      final here = _Here(s);
      await pumpShot(tester, const HomeShell());
      await tester.tap(find.text('Map'));
      here.at(_menuires.latitude, _menuires.longitude);
      await tester.pump();
      final dirs = _dirs(tester)..clock = () => here.now;
      dirs.directionsToWay(_way(s, 'Plein Sud', MapWayKind.lift));
      await tester.pump();
      // Each reason the panel can give in place of a way.
      for (final p in [
        RouteProblem.building,
        RouteProblem.noPosition,
        RouteProblem.noMap,
        RouteProblem.unreadable,
        RouteProblem.noRoute,
        RouteProblem.here,
      ]) {
        dirs.problem = p;
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        dirs.notifyListeners();
        await _snap(tester, 'dir_problem_${p.name}_$tag');
      }
      expect(tester.takeException(), isNull);
    }, skip: skipShots != null);

    testWidgets('directions: offered again after a restart ($tag)', (tester) async {
      final s = await _app(tester, style: style, size: size, scale: scale);
      final plein = _way(s, 'Plein Sud', MapWayKind.lift);
      await s.app.settings.setRouteResume(jsonEncode({
        ...Destination(plein.coords[0], plein.coords[1], 'Plein Sud chairlift', kind: DestinationKind.lift).toJson(),
        'at': DateTime.now().subtract(const Duration(minutes: 25)).millisecondsSinceEpoch,
      }));
      await pumpShot(tester, const HomeShell());
      await _snap(tester, 'dir_resume_track_$tag');
      await tester.tap(find.text('Map'));
      await _snap(tester, 'dir_resume_map_$tag');
    }, skip: skipShots != null);
  }

  testWidgets('directions: settings', (tester) async {
    final s = await _app(tester);
    await s.app.settings.setHome(const SavedPlace(45.3133, 6.5434, 'Home'));
    await s.app.settings.addRouteRecent(const SavedPlace(45.3105, 6.5290, 'Chalet des Neiges'));
    await pumpShot(tester, const Scaffold(body: SettingsScreen()));
    await tester.scrollUntilVisible(find.text('DIRECTIONS'), 200, scrollable: find.byType(Scrollable).first);
    await Scrollable.ensureVisible(tester.element(find.text('DIRECTIONS')), alignment: 0.02);
    await tester.pump(const Duration(milliseconds: 500));
    await shot(tester, 'dir_settings');
  }, skip: skipShots != null);
}

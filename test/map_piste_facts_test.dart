import 'dart:io';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/piste_chain.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/terrain.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/services/terrain_heights.dart';
import 'package:skitracker/services/tile_cache.dart';
import 'package:skitracker/ui/map/chrome.dart';
import 'package:skitracker/ui/map/map_style.dart';
import 'package:skitracker/ui/map/slope_view.dart';
import 'package:skitracker/ui/ski_map.dart';
import 'package:skitracker/ui/theme.dart';

import 'shots/support.dart';
import 'support/piste_fixture.dart';
import 'support/terrain_png.dart';
import 'support/app_host.dart';

// A tapped piste says how long it is, all its pieces together, and how far it
// drops where the relief stored on the phone knows; a lift how far it climbs.

const _menuires = LatLng(45.3215, 6.5375);

void main() {
  late OfflineTiles tiles;

  Future<ShotApp> makeApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 892);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = await makeShotApp(tester);
    // A tile folder of this test's own, whatever TILE_DIR says: terrain is
    // written to it.
    final dir = Directory.systemTemp.createTempSync('piste-facts-');
    addTearDown(() => dir.deleteSync(recursive: true));
    tiles = OfflineTiles(dir);
    final a = s.app;
    useApp(App.forTesting(a.settings, a.db, a.tracking, a.friends, tiles, a.downloader, a.pistes,
        slopeStatus: a.slopeStatus, ratings: a.ratings, weather: a.weather, health: a.health));
    await MapPrefs.instance.reset();
    MapPrefs.instance
      ..lastCenter = _menuires
      ..lastZoom = 14.4;
    a.pistes.setRegionForTesting('fixture', fixtureWays(), fixtureBounds);
    return s;
  }

  /// Elevation tiles at zoom 12 around both ends of [chain]: a slope falling
  /// three metres a pixel to the south.
  void storeTerrain(PisteChain chain) {
    for (final (lat, lon) in [(chain.startLat, chain.startLon), (chain.endLat, chain.endLon)]) {
      final t = terrainPixel(lat, lon, 12).tile;
      final f = tiles.fileFor(terrainLayerName, t.z, t.x, t.y);
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(terrariumPng(256, 256, (x, y) => 4000 - (t.y * 256 + y - 1467 * 256) * 3.0));
    }
  }

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tapWay(WidgetTester tester, MapController controller, MapWay w) async {
    final mid = (w.pointCount ~/ 2) * 2;
    final at = controller.camera.latLngToScreenOffset(LatLng(w.coords[mid], w.coords[mid + 1]));
    await tester.tapAt(at + tester.getTopLeft(find.byType(SkiMap)));
    await tester.pump(const Duration(milliseconds: 400));
  }

  MapInfoCard card(WidgetTester tester) => tester.widget<MapInfoCard>(find.byType(MapInfoCard));
  String detail(WidgetTester tester) => card(tester).facts.join(' · ');

  testWidgets('a piece of a piste gives the whole piste, and its drop once the relief is stored', (tester) async {
    final s = await makeApp(tester);
    final controller = MapController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(inApp(MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: SkiMap(controller: controller, initialCenter: _menuires, initialZoom: 14.4)))));
    await tester.pump(const Duration(milliseconds: 300));
    final index = s.app.pistes.index!;
    // A short piece of Bettex, alone under the finger.
    final piece = index.ways.firstWhere((w) {
      if (w is! Piste || w.name != 'Bettex' || w.isArea || w.pointCount < 4) return false;
      final length = polylineLengthM(w.coords);
      if (length > 600) return false;
      final mid = (w.pointCount ~/ 2) * 2;
      final lat = w.coords[mid], lon = w.coords[mid + 1];
      return index.nearest(lat, lon, MapWayKind.lift, maxDistanceM: 80) == null &&
          identical(index.nearest(lat, lon, MapWayKind.piste, maxDistanceM: 30, namedOnly: false), w);
    });
    final chain = PisteChains.of(index).chainFor(piece);
    expect(chain.pieces.length, greaterThan(5));
    expect(chain.lengthM, greaterThan(2 * polylineLengthM(piece.coords)));

    await tapWay(tester, controller, piece);
    await settle(tester);
    // No relief stored: the length alone, nothing made up.
    expect(card(tester).kind, 'Blue piste');
    expect(detail(tester), 'Length 2.9 km');

    storeTerrain(chain);
    final expected = await tester.runAsync(() => TerrainHeights(tiles).verticalOf(chain));
    expect(expected, greaterThan(100));
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tapWay(tester, controller, piece);
    await settle(tester);
    expect(detail(tester), wayFacts(lift: false, lengthM: chain.lengthM, verticalM: expected).join(' · '));
    expect(detail(tester), matches(RegExp(r'^Length 2\.9 km · Vertical \d+ m · Avg slope \d+%$')));
    // With its profile, top to bottom.
    final profile = card(tester).profile!;
    expect(profile.heightM.first - profile.heightM.last, closeTo(expected!, 15));
    expect(find.byType(HeightProfileStrip), findsOneWidget);
    expect(tiles.missing.where((m) => m.contains('/$terrainLayerName/')), isEmpty);

    // A lift: its own length and climb.
    final lift = index.ways.firstWhere((w) => w is Lift && w.name == 'Bettex');
    storeTerrain(PisteChains.of(index).chainFor(lift));
    // The card, with its profile now, covers the lift.
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tapWay(tester, controller, lift);
    await settle(tester);
    expect(card(tester).kind, 'Chairlift');
    expect(detail(tester), matches(RegExp(r'^Length 1\.7 km · Climb \d+ m$')));
    expect(tester.takeException(), isNull);
  });
}

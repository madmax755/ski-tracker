import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'dart:io';

import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/slope_status.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/services/tile_cache.dart';
import 'package:skitracker/ui/map/chrome.dart';
import 'package:skitracker/ui/map/map_style.dart';
import 'package:skitracker/ui/map/slope_view.dart';
import 'package:skitracker/ui/map/valley_status.dart';
import 'package:skitracker/ui/offline_maps_screen.dart';
import 'package:skitracker/ui/ski_map.dart';

import '../support/piste_fixture.dart';
import 'support.dart';

/// Les Menuires, where the synthetic day and the tile fixtures are.
const _menuires = LatLng(45.3215, 6.5375);

Future<ShotApp> _app(WidgetTester tester, {bool vector = true, MapStyle style = MapStyle.night, double zoom = 14}) async {
  final s = await makeShotApp(tester, group: shotCreds);
  await MapPrefs.instance.reset();
  MapPrefs.instance
    ..style = style
    ..lastCenter = _menuires
    ..lastZoom = zoom;
  if (vector) s.app.pistes.setRegionForTesting('fixture', fixtureWays(), fixtureBounds);
  return s;
}

/// What both sources really said on 6 December 2026, early in the season.
void _realStatus(ShotApp s) {
  final now = DateTime.now().millisecondsSinceEpoch;
  s.app.slopeStatus.setForTesting([
    ...parseOpenPiste(File('test/fixtures/open_piste_les_menuires.json').readAsStringSync(), 'les-menuires', now),
    ...parseResortPage(File('test/fixtures/l3v_les_menuires.html').readAsStringSync(), 'les-menuires', now),
  ]);
}

/// Elevation tiles (`<z>/<x>/<y>.png`) for the relief and for heights: from
/// TERRAIN_DIR, else a `terrain` folder beside TILE_DIR, kept apart so the
/// other shots look as they always have.
final String? _terrainDir = Platform.environment['TERRAIN_DIR'] ?? (tileDir == null ? null : '${File(tileDir!).parent.path}/terrain');

class _TerrainTiles extends OfflineTiles {
  _TerrainTiles(super.root);
  @override
  File fileFor(String layer, int z, int x, int y) =>
      layer == terrainLayerName && _terrainDir != null ? File('$_terrainDir/$z/$x/$y.png') : super.fileFor(layer, z, x, y);
}

/// [s] with its tiles read through [_TerrainTiles].
void _withTerrain(ShotApp s) {
  final a = s.app;
  App.forTesting(a.settings, a.db, a.tracking, a.friends, _TerrainTiles(s.tiles.root), a.downloader, a.pistes,
      slopeStatus: a.slopeStatus, ratings: a.ratings, weather: a.weather, health: a.health);
}

/// The map read as if it were 15:50 at the resort: late in the ski day, when
/// closing times matter (the shots are often rendered after dark).
void _lateAfternoon() {
  SlopeClock.override = () => DateTime.utc(2026, 12, 6, 14, 50);
  addTearDown(() => SlopeClock.override = null);
}

/// [shot] after giving tiles time: every await in the tile loader needs a
/// turn of real time and a pump, and relief tiles take several.
Future<void> _snap(WidgetTester tester, String name) async {
  await settleShot(tester);
  await settleShot(tester);
  await shot(tester, name);
}

void main() {
  testWidgets('map: empty, then recording with friends (night)', (tester) async {
    shotPhone(tester);
    final s = await _app(tester);
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('Map'));
    await _snap(tester, 'map_empty');

    startFakeRecording(s, syntheticDayAnalysis());
    fakeFriends(s);
    await _snap(tester, 'map_recording');

    // Legend opened.
    await tester.tap(find.byKey(MapLegend.tapKey));
    await _snap(tester, 'map_recording_legend');

    // Everyone in view.
    await tester.tap(find.byTooltip('Show everyone'));
    await _snap(tester, 'map_fit_everyone');

    // Style and layers sheet.
    await tester.tap(find.byTooltip('Map style and layers'));
    await _snap(tester, 'map_layers_sheet');
  }, skip: skipShots != null);

  for (final style in [MapStyle.snow, MapStyle.classic]) {
    testWidgets('map: recording with friends (${style.name})', (tester) async {
      shotPhone(tester);
      final s = await _app(tester, style: style);
      await pumpShot(tester, const HomeShell());
      await tester.tap(find.text('Map'));
      startFakeRecording(s, syntheticDayAnalysis());
      fakeFriends(s);
      await _snap(tester, 'map_recording_${style.name}');
    }, skip: skipShots != null);
  }

  testWidgets('map: small phone', (tester) async {
    shotPhone(tester, size: const Size(320, 568));
    final s = await _app(tester);
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('Map'));
    startFakeRecording(s, syntheticDayAnalysis());
    fakeFriends(s);
    await _snap(tester, 'map_recording_320');
    await tester.tap(find.byKey(MapLegend.tapKey));
    await _snap(tester, 'map_recording_320_legend');
  }, skip: skipShots != null);

  testWidgets('map: no vector data falls back to the raster piste overlay', (tester) async {
    shotPhone(tester);
    final s = await _app(tester, vector: false);
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('Map'));
    startFakeRecording(s, syntheticDayAnalysis());
    await _snap(tester, 'map_raster_fallback');
  }, skip: skipShots != null);

  for (final style in MapStyle.values) {
    testWidgets('map: zoom levels (${style.name})', (tester) async {
      shotPhone(tester);
      await _app(tester, style: style);
      final day = syntheticDayAnalysis();
      final controller = MapController();
      addTearDown(controller.dispose);
      await pumpShot(
        tester,
        Scaffold(body: SkiMap(controller: controller, analyses: day.sessions, showLegend: true, initialCenter: _menuires, initialZoom: 12)),
      );
      for (final zoom in [12.0, 13.0, 14.0, 15.0, 16.0, 17.0]) {
        // Mostly night; the other styles at the zooms people actually use.
        if (style != MapStyle.night && zoom != 13.0 && zoom != 15.0) continue;
        controller.move(_menuires, zoom);
        await _snap(tester, 'map_${style.name}_z${zoom.toInt()}');
      }
    }, skip: skipShots != null);
  }

  testWidgets('map: closed lifts and pistes are barred, and a tap says so', (tester) async {
    shotPhone(tester);
    final s = await _app(tester, zoom: 14.4);
    _realStatus(s);
    _lateAfternoon();
    final controller = MapController();
    addTearDown(controller.dispose);
    await pumpShot(
        tester, Scaffold(body: SkiMap(controller: controller, initialCenter: _menuires, initialZoom: 14.4, showLegend: true)));
    await tester.tap(find.byKey(MapLegend.tapKey));
    await _snap(tester, 'map_closed_pistes');
    for (final style in [MapStyle.snow, MapStyle.classic]) {
      MapPrefs.instance.setStyle(style);
      await _snap(tester, 'map_closed_pistes_${style.name}');
    }
    MapPrefs.instance.setStyle(MapStyle.night);

    // A lift that shuts in 40 minutes, then a piste I rated.
    final ways = s.app.pistes.index!.ways;
    Future<void> tapWay(MapWay w) async {
      final mid = (w.pointCount ~/ 2) * 2;
      final at = controller.camera.latLngToScreenOffset(LatLng(w.coords[mid], w.coords[mid + 1]));
      await tester.tapAt(at + tester.getTopLeft(find.byType(SkiMap)));
    }

    await tapWay(ways.firstWhere((w) => w.name == 'Bettex' && w.kind == MapWayKind.lift));
    await _snap(tester, 'map_card_lift_closing');
    final piste = ways.firstWhere((w) => w.name == 'Bettex' && w.kind == MapWayKind.piste && w.pointCount > 6);
    final mid = (piste.pointCount ~/ 2) * 2;
    await tester.runAsync(() => s.app.ratings.rate('Bettex', piste.coords[mid], piste.coords[mid + 1], 4));
    await tapWay(piste);
    await _snap(tester, 'map_card_piste_rated');
    await tapWay(ways.firstWhere((w) => w.name == 'Stade' && w.kind == MapWayKind.lift));
    await _snap(tester, 'map_card_lift_closed');
  }, skip: skipShots != null);

  for (final size in const [Size(412, 892), Size(320, 568)]) {
    testWidgets('map: a tapped piste says how long and how steep, a lift how far it climbs (${size.width.toInt()})',
        (tester) async {
      shotPhone(tester, size: size);
      final s = await _app(tester, zoom: 14.4);
      _withTerrain(s);
      _realStatus(s);
      _lateAfternoon();
      final controller = MapController();
      addTearDown(controller.dispose);
      await pumpShot(tester,
          Scaffold(body: SkiMap(controller: controller, initialCenter: _menuires, initialZoom: 14.4, showLegend: true)));
      final ways = s.app.pistes.index!.ways;
      // Its middle, or else the point nearest its end that is on screen,
      // clear of the edges and the legend.
      Future<void> tapWay(MapWay w) async {
        final c = w.coords;
        final mid = (w.pointCount ~/ 2) * 2;
        final places = [
          LatLng(c[mid], c[mid + 1]),
          for (int i = c.length - 4; i >= 0; i -= 2)
            for (int k = 20; k > 0; k--)
              LatLng(c[i] + (c[i + 2] - c[i]) * k / 20, c[i + 1] + (c[i + 3] - c[i + 1]) * k / 20),
        ];
        for (final p in places) {
          final at = controller.camera.latLngToScreenOffset(p);
          if (at.dx < 30 || at.dx > size.width - 30 || at.dy < 10 || at.dy > size.height - 140) continue;
          await tester.tapAt(at + tester.getTopLeft(find.byType(SkiMap)));
          return;
        }
        fail('${w.name} is not on screen');
      }

      final w = size.width.toInt();
      // Bettex is drawn in ten pieces; one of them is tapped.
      final piece = ways.firstWhere((w) => w.id == 107706609);
      await tester.runAsync(() => s.app.ratings.rate('Bettex', piece.coords[0], piece.coords[1], 4));
      await tapWay(piece);
      await _snap(tester, 'map_card_piste_drop_$w');
      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      await tapWay(ways.firstWhere((w) => w.name == 'Bettex' && w.kind == MapWayKind.lift));
      await _snap(tester, 'map_card_lift_climb_$w');
    }, skip: skipShots != null);
  }

  testWidgets('map: how much of the valley is open, and when its lifts shut', (tester) async {
    shotPhone(tester);
    final s = await _app(tester, zoom: 14);
    _realStatus(s);
    _lateAfternoon();
    await tester.runAsync(() async {
      await s.app.ratings.rate('Bettex', 45.3326, 6.5329, 4);
      await s.app.ratings.rate('Lac Noir', 45.3060, 6.5070, 5);
    });
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('Map'));
    startFakeRecording(s, syntheticDayAnalysis());
    fakeFriends(s);
    await _snap(tester, 'map_valley_chip');
    await tester.tap(find.byType(ValleyStatusChip));
    await _snap(tester, 'map_valley_sheet');
    await tester.drag(find.text('MY RATED RUNS HERE'), const Offset(0, -560));
    await _snap(tester, 'map_valley_sheet_lifts');
  }, skip: skipShots != null);

  testWidgets('map: the valley chip on a small phone', (tester) async {
    shotPhone(tester, size: const Size(320, 568));
    final s = await _app(tester, zoom: 14);
    _realStatus(s);
    _lateAfternoon();
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('Map'));
    startFakeRecording(s, syntheticDayAnalysis());
    fakeFriends(s);
    await _snap(tester, 'map_valley_chip_320');
  }, skip: skipShots != null);

  testWidgets('map: a highlighted run, as the Day screen will use it', (tester) async {
    shotPhone(tester);
    await _app(tester);
    final day = syntheticDayAnalysis();
    final controller = MapController();
    addTearDown(controller.dispose);
    final runs = day.runs;
    Widget home(int? run) => Scaffold(
          body: Column(
            children: [
              SizedBox(
                height: 420,
                child: SkiMap(
                  controller: controller,
                  analyses: day.sessions,
                  initialBounds: boundsOf(day.sessions),
                  showLegend: true,
                  highlight: run == null ? null : runs[run],
                  onSegmentTap: (_) {},
                ),
              ),
            ],
          ),
        );
    await pumpShot(tester, home(null));
    await _snap(tester, 'day_map_whole');
    await pumpShot(tester, home(1));
    await _snap(tester, 'day_map_highlight');
  }, skip: skipShots != null);

  testWidgets('offline maps screen', (tester) async {
    shotPhone(tester);
    await _app(tester);
    await pumpShot(tester, const OfflineMapsScreen());
    await _snap(tester, 'offline_maps');
  }, skip: skipShots != null);

  testWidgets('offline maps screen: small phone', (tester) async {
    shotPhone(tester, size: const Size(320, 568));
    await _app(tester);
    await pumpShot(tester, const OfflineMapsScreen());
    await _snap(tester, 'offline_maps_320');
  }, skip: skipShots != null);
}

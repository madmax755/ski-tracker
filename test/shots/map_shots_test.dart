import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'dart:io';

import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/ski_route.dart';
import 'package:skitracker/core/slope_status.dart';
import 'package:skitracker/core/terrain.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/services/tile_cache.dart';
import 'package:skitracker/ui/map/chrome.dart';
import 'package:skitracker/ui/map/directions.dart';
import 'package:skitracker/ui/map/map_style.dart';
import 'package:skitracker/ui/map/slope_view.dart';
import 'package:skitracker/ui/map/valley_status.dart';
import 'package:skitracker/ui/offline_maps_screen.dart';
import 'package:skitracker/ui/ski_map.dart';
import 'package:skitracker/ui/theme.dart';
import 'package:skitracker/ui/widgets.dart';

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
  App.forTesting(
    a.settings,
    a.db,
    a.tracking,
    a.friends,
    _TerrainTiles(s.tiles.root),
    a.downloader,
    a.pistes,
    slopeStatus: a.slopeStatus,
    ratings: a.ratings,
    weather: a.weather,
    health: a.health,
  );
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
        Scaffold(
          body: SkiMap(controller: controller, analyses: day.sessions, showLegend: true, initialCenter: _menuires, initialZoom: 12),
        ),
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
      tester,
      Scaffold(
        body: SkiMap(controller: controller, initialCenter: _menuires, initialZoom: 14.4, showLegend: true),
      ),
    );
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
    testWidgets('map: a tapped piste says how long and how steep, a lift how far it climbs (${size.width.toInt()})', (tester) async {
      shotPhone(tester, size: size);
      final s = await _app(tester, zoom: 14.4);
      _withTerrain(s);
      _realStatus(s);
      _lateAfternoon();
      final controller = MapController();
      addTearDown(controller.dispose);
      await pumpShot(
        tester,
        Scaffold(
          body: SkiMap(controller: controller, initialCenter: _menuires, initialZoom: 14.4, showLegend: true),
        ),
      );
      final ways = s.app.pistes.index!.ways;
      // Its middle, or else the point nearest its end that is on screen,
      // clear of the edges and the legend.
      Future<void> tapWay(MapWay w) async {
        final c = w.coords;
        final mid = (w.pointCount ~/ 2) * 2;
        final places = [
          LatLng(c[mid], c[mid + 1]),
          for (int i = c.length - 4; i >= 0; i -= 2)
            for (int k = 20; k > 0; k--) LatLng(c[i] + (c[i + 2] - c[i]) * k / 20, c[i + 1] + (c[i + 3] - c[i + 1]) * k / 20),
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

  testWidgets('map: before the first lift opens', (tester) async {
    shotPhone(tester);
    final s = await _app(tester, zoom: 14);
    _realStatus(s);
    final now = DateTime.now().millisecondsSinceEpoch;
    // Every lift still to open, the first at 08:45.
    s.app.slopeStatus.setForTesting([
      for (final e in s.app.slopeStatus.board.entries)
        SlopeStatus(
          name: e.name,
          isLift: e.isLift,
          state: e.state == SlopeState.offSeason ? e.state : SlopeState.scheduled,
          area: e.area,
          detail: e.detail,
          opens: e.isLift && e.name.startsWith('B') ? '08:45' : '09:00',
          closes: '16:30',
          checkedAt: now,
          source: e.source,
        ),
    ]);
    SlopeClock.override = () => DateTime.utc(2026, 12, 6, 6, 30);
    addTearDown(() => SlopeClock.override = null);
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('Map'));
    await _snap(tester, 'map_valley_chip_morning');
  }, skip: skipShots != null);

  testWidgets('map: turned, names stay readable', (tester) async {
    shotPhone(tester);
    final s = await _app(tester, zoom: 14.4);
    _realStatus(s);
    _lateAfternoon();
    final controller = MapController();
    addTearDown(controller.dispose);
    await pumpShot(
      tester,
      Scaffold(
        body: SkiMap(controller: controller, initialCenter: _menuires, initialZoom: 14.4, showLegend: true, rotatable: true),
      ),
    );
    controller.rotate(160);
    await _snap(tester, 'map_rotated_160');
    controller.rotate(-75);
    await _snap(tester, 'map_rotated_minus_75');
  }, skip: skipShots != null);

  testWidgets('map: a tapped piste on a small phone keeps clear of the buttons', (tester) async {
    shotPhone(tester, size: const Size(320, 568));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final s = await _app(tester, zoom: 14.4);
    _withTerrain(s);
    _realStatus(s);
    _lateAfternoon();
    final piste = s.app.pistes.index!.ways.firstWhere((w) => w.id == 107706609);
    await tester.runAsync(() => s.app.ratings.rate('Bettex', piste.coords[0], piste.coords[1], 4));
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('Map'));
    await settleShot(tester);
    final controller = tester.widget<SkiMap>(find.byType(SkiMap)).controller;
    final mid = (piste.pointCount ~/ 2) * 2;
    final at = LatLng(piste.coords[mid], piste.coords[mid + 1]);
    controller.move(at, 15);
    await tester.pump();
    await tester.tapAt(controller.camera.latLngToScreenOffset(at) + tester.getTopLeft(find.byType(SkiMap)));
    await _snap(tester, 'map_card_piste_buttons_320_large');
    expect(find.byTooltip('Map style and layers'), findsNothing);
    expect(tester.takeException(), isNull);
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

  // The card a tap on a piste or lift opens, in every state it can be in.
  group('map card', () {
    const area = 'les-menuires';
    SlopeStatus piste(SlopeState state, {String? opens, String? closes, bool? groomed, int ageMin = 5, String name = 'Bettex'}) => SlopeStatus(
      name: name,
      isLift: false,
      state: state,
      area: area,
      opens: opens,
      closes: closes,
      groomed: groomed,
      checkedAt: SlopeClock.now().millisecondsSinceEpoch - ageMin * 60000,
      source: SlopeSource.resortPage,
    );
    SlopeStatus lift(String closes) => SlopeStatus(
      name: 'Bettex',
      isLift: true,
      state: SlopeState.open,
      area: area,
      opens: '09:00',
      closes: closes,
      checkedAt: SlopeClock.now().millisecondsSinceEpoch - 5 * 60000,
      source: SlopeSource.resortPage,
    );

    /// [reports] on the board, which a fresh report elsewhere keeps from
    /// being too old by the phone's own clock.
    void board(ShotApp s, List<SlopeStatus> reports) => s.app.slopeStatus.setForTesting([
      ...reports,
      SlopeStatus(
        name: 'Elsewhere',
        isLift: true,
        state: SlopeState.open,
        area: area,
        checkedAt: DateTime.now().millisecondsSinceEpoch,
        source: SlopeSource.resortPage,
      ),
    ]);

    /// The map at Bettex, and a tap on a way: its middle, or else the point
    /// nearest its end that is on screen, below where the card opens.
    Future<({ShotApp s, Future<void> Function(MapWay) tap, List<MapWay> ways})> open(
      WidgetTester tester, {
      Size size = const Size(412, 892),
      bool terrain = true,
      double textScale = 1,
      List<MapWay>? ways,
    }) async {
      shotPhone(tester, size: size);
      if (textScale != 1) {
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      final s = await _app(tester, zoom: 14.4);
      if (ways != null) s.app.pistes.setRegionForTesting('fixture', ways, fixtureBounds);
      if (terrain) _withTerrain(s);
      _lateAfternoon();
      useMiles = true;
      addTearDown(() => useMiles = false);
      final controller = MapController();
      addTearDown(controller.dispose);
      await pumpShot(
        tester,
        Scaffold(
          body: SkiMap(controller: controller, initialCenter: _menuires, initialZoom: 14.4, showLegend: true),
        ),
      );
      Future<void> tap(MapWay w) async {
        if (find.byTooltip('Close').evaluate().isNotEmpty) {
          await tester.tap(find.byTooltip('Close'));
          await tester.pump();
        }
        final c = w.coords;
        final mid = (w.pointCount ~/ 2) * 2;
        final places = [
          LatLng(c[mid], c[mid + 1]),
          for (int i = c.length - 4; i >= 0; i -= 2)
            for (int k = 20; k > 0; k--) LatLng(c[i] + (c[i + 2] - c[i]) * k / 20, c[i + 1] + (c[i + 3] - c[i + 1]) * k / 20),
        ];
        for (final p in places) {
          final at = controller.camera.latLngToScreenOffset(p);
          if (at.dx < 30 || at.dx > size.width - 30 || at.dy < 10 || at.dy > size.height - 140) continue;
          await tester.tapAt(at + tester.getTopLeft(find.byType(SkiMap)));
          return;
        }
        fail('${w.name} is not on screen');
      }

      return (s: s, tap: tap, ways: s.app.pistes.index!.ways);
    }

    MapWay bettexPiste(List<MapWay> ways) => ways.firstWhere((w) => w.id == 107706609);
    MapWay bettexLift(List<MapWay> ways) => ways.firstWhere((w) => w.name == 'Bettex' && w.kind == MapWayKind.lift);

    testWidgets('a piste through the day, and a lift', (tester) async {
      final m = await open(tester);
      final p = bettexPiste(m.ways);
      // The owner's case: not open yet, the status an hour old.
      board(m.s, [piste(SlopeState.scheduled, opens: '09:10', closes: '16:45', ageMin: 65)]);
      await m.tap(p);
      await _snap(tester, 'card_piste_not_yet');
      for (final style in [MapStyle.snow, MapStyle.classic]) {
        MapPrefs.instance.setStyle(style);
        await _snap(tester, 'card_piste_not_yet_${style.name}');
      }
      MapPrefs.instance.setStyle(MapStyle.night);
      board(m.s, [piste(SlopeState.open, opens: '09:00', closes: '17:00', groomed: true)]);
      await tester.runAsync(() => m.s.app.ratings.rate('Bettex', p.coords[0], p.coords[1], 4));
      await m.tap(p);
      await _snap(tester, 'card_piste_open_rated');
      board(m.s, [piste(SlopeState.closed, opens: '09:00', closes: '16:30')]);
      await m.tap(p);
      await _snap(tester, 'card_piste_closed');
      board(m.s, [piste(SlopeState.offSeason)]);
      await m.tap(p);
      await _snap(tester, 'card_piste_off_season');
      board(m.s, []);
      await m.tap(p);
      await _snap(tester, 'card_piste_no_status');
      board(m.s, [lift('16:30')]);
      await m.tap(bettexLift(m.ways));
      await _snap(tester, 'card_lift_closing');
      board(m.s, [lift('17:30')]);
      await m.tap(bettexLift(m.ways));
      await _snap(tester, 'card_lift_open');
    }, skip: skipShots != null);

    testWidgets('no relief stored: the length alone', (tester) async {
      final m = await open(tester, terrain: false);
      board(m.s, [piste(SlopeState.scheduled, opens: '09:10', closes: '16:45', ageMin: 65)]);
      await m.tap(bettexPiste(m.ways));
      await _snap(tester, 'card_piste_length_only');
    }, skip: skipShots != null);

    testWidgets('a long name, and a piste with none', (tester) async {
      const long = 'Boulevard de la Loze par les Crêtes';
      final ways = [
        for (final w in fixtureWays())
          w.name == 'Bettex' && w.kind == MapWayKind.piste
              ? MapWay(id: w.id, kind: w.kind, name: w.id == 107706609 ? '' : long, detail: w.detail, coords: w.coords)
              : w,
      ];
      final m = await open(tester, ways: ways);
      board(m.s, [piste(SlopeState.open, opens: '09:00', closes: '16:45', name: long)]);
      await m.tap(m.ways.firstWhere((w) => w.name == long && w.pointCount > 6));
      await _snap(tester, 'card_piste_long_name');
      await m.tap(bettexPiste(m.ways));
      await _snap(tester, 'card_piste_unnamed');
    }, skip: skipShots != null);

    // Room at the bottom for one action, at both widths.
    for (final size in const [Size(320, 568), Size(412, 892)]) {
      testWidgets('with an action (${size.width.toInt()})', (tester) async {
        shotPhone(tester, size: size);
        await _app(tester);
        useMiles = true;
        addTearDown(() => useMiles = false);
        await pumpShot(
          tester,
          Scaffold(
            backgroundColor: const Color(0xFF26323C),
            body: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(Space.sm),
                child: MapInfoCard(
                  color: difficultyColor('easy'),
                  icon: Icons.downhill_skiing,
                  title: 'Creux',
                  kind: 'Blue piste',
                  facts: wayFacts(lift: false, lengthM: 4350, verticalM: 840),
                  profile: const HeightProfile([0, 1000, 2000, 3000, 4350], [2704, 2500, 2240, 2050, 1864]),
                  badge: 'NOT YET',
                  status: 'expected today · 09:10–16:45',
                  statusColor: AppColors.warning,
                  meta: 'Checked 1 h ago',
                  rating: RatingRow(label: 'My rating', stars: null, onRate: (_) {}),
                  footer: SecondaryButton(label: 'Directions', icon: Icons.directions, size: ButtonSize.compact, onPressed: () {}),
                  onClose: () {},
                ),
              ),
            ),
          ),
        );
        await _snap(tester, 'card_with_action_${size.width.toInt()}');
      }, skip: skipShots != null);
    }

    for (final size in const [Size(320, 568), Size(412, 892)]) {
      testWidgets('large text (${size.width.toInt()})', (tester) async {
        final m = await open(tester, size: size, textScale: 1.3);
        final p = bettexPiste(m.ways);
        board(m.s, [piste(SlopeState.closed, opens: '09:00', closes: '16:30', ageMin: 65), lift('16:30')]);
        await tester.runAsync(() => m.s.app.ratings.rate('Bettex', p.coords[0], p.coords[1], 3));
        await m.tap(p);
        await _snap(tester, 'card_piste_large_text_${size.width.toInt()}');
        await m.tap(bettexLift(m.ways));
        await _snap(tester, 'card_lift_large_text_${size.width.toInt()}');
        expect(tester.takeException(), isNull);
      }, skip: skipShots != null);
    }

    for (final (size, scale) in const [(Size(412, 892), 1.0), (Size(320, 568), 1.3)]) {
      testWidgets('a recorded run and lift (${size.width.toInt()}, x$scale)', (tester) async {
        shotPhone(tester, size: size);
        if (scale != 1) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        }
        final s = await _app(tester);
        useMiles = true;
        addTearDown(() => useMiles = false);
        final day = syntheticDayAnalysis();
        final runs = day.sessions.first.runs.toList(), lifts = day.sessions.first.lifts.toList();
        runs[0]
          ..name = 'Bettex'
          ..difficulty = 'easy';
        runs[1]
          ..name = 'Jerusalem · Biolley'
          ..difficulty = 'intermediate';
        lifts[0].name = 'Bettex';
        final at = day.sessions.first.points[runs[0].startIndex];
        await tester.runAsync(() => s.app.ratings.rate('Bettex', at.lat, at.lon, 4));
        await pumpShot(tester, const HomeShell());
        await tester.tap(find.text('Map'));
        startFakeRecording(s, day);
        await settleShot(tester);
        final w = '${size.width.toInt()}${scale == 1 ? '' : '_large'}';
        Future<void> pick(Segment seg) async {
          tester.widget<SkiMap>(find.byType(SkiMap)).onSegmentTap!(seg);
          await tester.pump();
        }

        await pick(runs[0]);
        await _snap(tester, 'card_run_$w');
        await pick(runs[1]);
        await _snap(tester, 'card_run_two_pistes_$w');
        await pick(lifts[0]);
        await _snap(tester, 'card_run_lift_$w');
        expect(tester.takeException(), isNull);
      }, skip: skipShots != null);
    }
  });

  // Directions, from the foot of the Croisette at 15:50.
  for (final (style, size, scale, all) in [
    (MapStyle.night, const Size(412, 892), 1.0, true),
    (MapStyle.snow, const Size(412, 892), 1.0, false),
    (MapStyle.night, const Size(320, 568), 1.0, false),
    (MapStyle.snow, const Size(320, 568), 1.3, false),
  ]) {
    final tag = '${style.name}_${size.width.toInt()}${scale > 1 ? '_large' : ''}';
    testWidgets('map: directions ($tag)', (tester) async {
      shotPhone(tester, size: size);
      if (scale > 1) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      final s = await _app(tester, style: style, zoom: 14);
      SkiGraph.of(s.app.pistes.index!);
      _realStatus(s);
      _lateAfternoon();
      await pumpShot(tester, const HomeShell());
      await tester.tap(find.text('Map'));
      startFakeRecording(s, syntheticDayAnalysis());
      var now = DateTime(2026, 12, 6, 15, 50);
      void at(double lat, double lon) {
        s.tracking
          ..lastFix = TrackPoint(t: now.millisecondsSinceEpoch, lat: lat, lon: lon, alt: 1800)
          ..lastFixAccuracy = 5
          ..lastFixAt = now
          ..poke();
      }

      at(45.3215, 6.5375);
      await tester.pump();
      final dirs = tester.widget<DirectionsScope>(find.byType(DirectionsScope)).notifier!;
      dirs.clock = () => now;
      final controller = tester.widget<SkiMap>(find.byType(SkiMap)).controller;
      final ways = s.app.pistes.index!.ways;

      // A lift's card offers the way there.
      final lift = ways.firstWhere((w) => w.name == 'Plein Sud' && w.kind == MapWayKind.lift);
      final mid = (lift.pointCount ~/ 2) * 2;
      controller.move(LatLng(lift.coords[mid], lift.coords[mid + 1]), 15);
      await tester.pump();
      await tester.tapAt(controller.camera.latLngToScreenOffset(LatLng(lift.coords[mid], lift.coords[mid + 1])) + tester.getTopLeft(find.byType(SkiMap)));
      await _snap(tester, 'route_card_$tag');
      await tester.tap(find.textContaining('Directions ·'));
      await _snap(tester, 'route_overview_$tag');
      if (find.textContaining('Easiest').evaluate().isNotEmpty) {
        await tester.tap(find.textContaining('Easiest'));
        await _snap(tester, 'route_easiest_$tag');
      }
      await tester.tap(find.text('Steps'));
      await _snap(tester, 'route_steps_$tag');
      if (all) {
        await tester.tap(find.text('Mont de la Chambre chairlift'));
        await _snap(tester, 'route_step_focus_$tag');
      }
      await tester.tap(find.text('Start'));
      await _snap(tester, 'route_guiding_$tag');

      // Along the way: the second lift.
      final r = dirs.route!;
      final liftStep = r.steps.lastIndexWhere((x) => x.isLift);
      final p = r.steps[liftStep].path;
      now = now.add(const Duration(minutes: 12));
      at(p[p.length ~/ 2 ~/ 2 * 2], p[p.length ~/ 2 ~/ 2 * 2 + 1]);
      await _snap(tester, 'route_guiding_lift_$tag');

      // Off the way for three fixes (a run north of the lift): planned again.
      SkiGraph.of(s.app.pistes.index!);
      final off = (p[p.length ~/ 2 ~/ 2 * 2] + 0.0035, p[p.length ~/ 2 ~/ 2 * 2 + 1]);
      for (var i = 0; i < 3; i++) {
        now = now.add(const Duration(seconds: 15));
        at(off.$1 + 0.0003 * i, off.$2 + 0.0002 * i);
      }
      await _snap(tester, 'route_rerouted_$tag');

      // There.
      now = now.add(const Duration(minutes: 10));
      at(dirs.destination!.lat + 0.0003, dirs.destination!.lon);
      await _snap(tester, 'route_arrived_$tag');
      await tester.tap(find.text('Done'));
      await tester.pump();

      // A place nothing leads to.
      final far = LatLng(45.2605, 6.4705);
      controller.move(far, 14);
      await tester.pump();
      await tester.longPressAt(controller.camera.latLngToScreenOffset(far) + tester.getTopLeft(find.byType(SkiMap)));
      await _snap(tester, 'route_pin_$tag');
      await tester.tap(find.textContaining('Directions to here').first);
      await _snap(tester, 'route_none_$tag');
      await tester.tap(find.byTooltip('Close directions'));
      await tester.pump();

      if (all) {
        await tester.tap(find.byTooltip('Where to?'));
        await _snap(tester, 'route_where_to_$tag');
        await tester.enterText(find.byType(TextField), 'val');
        await _snap(tester, 'route_where_to_typed_$tag');
      }
    }, skip: skipShots != null);
  }
}

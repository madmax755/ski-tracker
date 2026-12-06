import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'dart:io';

import 'package:skitracker/core/slope_status.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/ui/map/chrome.dart';
import 'package:skitracker/ui/map/map_style.dart';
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
    // What both sources really said on 6 December 2026, early in the season.
    final now = DateTime.now().millisecondsSinceEpoch;
    s.app.slopeStatus.setForTesting([
      ...parseOpenPiste(File('test/fixtures/open_piste_les_menuires.json').readAsStringSync(), 'les-menuires', now),
      ...parseResortPage(File('test/fixtures/l3v_les_menuires.html').readAsStringSync(), 'les-menuires', now),
    ]);
    final controller = MapController();
    addTearDown(controller.dispose);
    await pumpShot(tester, Scaffold(body: SkiMap(controller: controller, initialCenter: _menuires, initialZoom: 14.4)));
    await _snap(tester, 'map_closed_pistes');
    for (final style in [MapStyle.snow, MapStyle.classic]) {
      MapPrefs.instance.style = style;
      await _snap(tester, 'map_closed_pistes_${style.name}');
    }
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

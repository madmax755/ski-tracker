import 'dart:io';
import 'dart:ui' show PictureRecorder;

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/slope_status.dart';
import 'package:skitracker/core/tile_math.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/ui/map/chrome.dart';
import 'package:skitracker/ui/map/geometry.dart';
import 'package:skitracker/ui/map/map_style.dart';
import 'package:skitracker/ui/map/piste_layer.dart';
import 'package:skitracker/ui/map/piste_scene.dart';
import 'package:skitracker/ui/map/slope_view.dart';
import 'package:skitracker/ui/map/valley_status.dart';
import 'package:skitracker/ui/ski_map.dart';
import 'package:skitracker/ui/theme.dart';

import 'shots/support.dart';
import 'support/piste_fixture.dart';

const _menuires = LatLng(45.3215, 6.5375);

/// What both sources really said on 6 December 2026 about Les Menuires.
List<SlopeStatus> _fixture(int now) => [
      ...parseOpenPiste(File('test/fixtures/open_piste_les_menuires.json').readAsStringSync(), 'les-menuires', now),
      ...parseResortPage(File('test/fixtures/l3v_les_menuires.html').readAsStringSync(), 'les-menuires', now),
    ];

/// 6 December, [hour]:[minute] at the resort (UTC+1 in winter).
DateTime _resort(int hour, int minute) => DateTime.utc(2026, 12, 6, hour - 1, minute);

SlopeStatus _lift(SlopeState state, {String? opens, String? closes}) => SlopeStatus(
      name: 'Bettex',
      isLift: true,
      state: state,
      area: 'les-menuires',
      checkedAt: 0,
      source: SlopeSource.openPiste,
      opens: opens,
      closes: closes,
    );

void main() {
  group('wording', () {
    test('open: until when, and a warning once closing is near', () {
      final s = _lift(SlopeState.open, opens: '08:55', closes: '16:30');
      final early = slopeWording(s, 8 * 60);
      expect(early.badge, 'OPENS 08:55');
      expect(early.closingIn, isNull);
      final midday = slopeWording(s, 12 * 60);
      expect(midday.badge, 'OPEN');
      expect(midday.detail, 'until 16:30');
      expect(midday.closingIn, isNull);
      final late = slopeWording(s, 15 * 60 + 50);
      expect(late.closingIn, 40);
      expect(minutesToClose(s, 15 * 60 + 50), 40);
      final after = slopeWording(s, 16 * 60 + 30);
      expect(after.badge, 'CLOSED');
      expect(after.detail, 'for the day since 16:30');
      expect(openNow(s, 16 * 60 + 30), isFalse);
      // Before its first chair it still counts as open today.
      expect(openNow(s, 8 * 60), isTrue);
      expect(runningNow(s, 8 * 60), isFalse);
    });

    test('closed, not yet, and closed for the season', () {
      expect(slopeWording(_lift(SlopeState.closed, opens: '09:00', closes: '16:30'), 600).detail, 'today · usually 09:00–16:30');
      expect(slopeWording(_lift(SlopeState.scheduled, opens: '11:00'), 600).badge, 'OPENS 11:00');
      expect(slopeWording(_lift(SlopeState.offSeason), 600).detail, 'for the season');
    });

    test('names as a sign prints them, valleys by place, minutes in words', () {
      expect(slopeDisplayName('POINTE DE LA MASSE'), 'Pointe de la Masse');
      expect(slopeDisplayName('SAINT MARTIN EXPRESS'), 'Saint Martin Express');
      expect(slopeDisplayName("L'ARMOISE"), "L'Armoise");
      expect(slopeDisplayName('Bruyères 1'), 'Bruyères 1');
      expect(valleyAt(_menuires.latitude, _menuires.longitude)?.id, 'les-menuires');
      expect(valleyAt(45.298, 6.583)?.id, 'val-thorens');
      expect(valleyAt(45.92, 6.87), isNull); // Chamonix: not on the board
      expect(formatMinutesLeft(25), '25 min');
      expect(formatMinutesLeft(70), '1 h 10');
    });
  });

  group('valley board', () {
    final now = DateTime.now().millisecondsSinceEpoch;
    final board = SlopeBoard(mergeSlopeStatus(_fixture(now)));

    test('counts what is open now, by colour, and orders the lifts by closing time', () {
      final v = ValleyBoard(board, 'les-menuires', 15 * 60 + 50);
      expect(v.lifts.length, 31);
      expect(v.liftsOpen, 15);
      expect(v.pistes, isNotEmpty);
      final closing = v.liftsByClosing;
      expect(closing.length, 15);
      expect(slopeDisplayName(closing.first.name), 'Pointe de la Masse');
      for (int i = 1; i < closing.length; i++) {
        expect(clockMinutes(closing[i].closes)!, greaterThanOrEqualTo(clockMinutes(closing[i - 1].closes)!));
      }
      // Colours add up to no more than the pistes whose colour is known.
      final colours = v.pistesByColour;
      expect(colours.map((c) => c.difficulty), [Difficulty.novice, Difficulty.easy, Difficulty.intermediate, Difficulty.advanced]);
      expect(colours.fold<int>(0, (a, c) => a + c.open), lessThanOrEqualTo(v.pistesOpen));
      expect(colours.firstWhere((c) => c.difficulty == Difficulty.advanced).open, 1);
      // Another valley's numbers are not this one's.
      expect(ValleyBoard(board, 'val-thorens', 900).isEmpty, isTrue);
    });

    test('after the last lift only what has no closing time counts as open', () {
      final v = ValleyBoard(board, 'les-menuires', 17 * 60 + 30);
      final open = v.liftsByClosing;
      expect(open.length, v.liftsOpen);
      expect(open.every((e) => e.closes == null || clockMinutes(e.closes)! > 17 * 60 + 30), isTrue);
      expect(v.liftsOpen, lessThan(2));
      expect(v.liftsNotRunning.length + v.liftsOpen + v.liftsOffSeason, v.lifts.length);
      expect(v.liftsOffSeason, 16);
    });
  });

  group('on the map', () {
    Future<ShotApp> makeApp(WidgetTester tester, {required DateTime at}) async {
      tester.view.physicalSize = const Size(412, 892);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = await makeShotApp(tester, group: shotCreds);
      await MapPrefs.instance.reset();
      MapPrefs.instance
        ..lastCenter = _menuires
        ..lastZoom = 14;
      s.app.pistes.setRegionForTesting('fixture', fixtureWays(), fixtureBounds);
      s.app.slopeStatus.setForTesting(_fixture(DateTime.now().millisecondsSinceEpoch));
      SlopeClock.override = () => at;
      addTearDown(() => SlopeClock.override = null);
      return s;
    }

    Future<void> show(WidgetTester tester, Widget home) async {
      await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: home));
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> tapWay(WidgetTester tester, MapController controller, MapWay w) async {
      final mid = (w.pointCount ~/ 2) * 2;
      final at = controller.camera.latLngToScreenOffset(LatLng(w.coords[mid], w.coords[mid + 1]));
      await tester.tapAt(at + tester.getTopLeft(find.byType(SkiMap)));
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('a lift that shuts soon says so; a closed one says closed', (tester) async {
      final s = await makeApp(tester, at: _resort(15, 50));
      final controller = MapController();
      addTearDown(controller.dispose);
      await show(tester, Scaffold(body: SkiMap(controller: controller, initialCenter: _menuires, initialZoom: 14.4)));
      final ways = s.app.pistes.index!.ways;
      await tapWay(tester, controller, ways.firstWhere((w) => w.name == 'Bettex' && w.kind == MapWayKind.lift));
      final card = tester.widget<MapInfoCard>(find.byType(MapInfoCard));
      expect(card.badge, 'OPEN');
      expect(card.status, 'until 16:30');
      expect(card.closingIn, 40);
      expect(find.text('Closes in 40 min'), findsOneWidget);
      await tapWay(tester, controller, ways.firstWhere((w) => w.name == 'Stade' && w.kind == MapWayKind.lift));
      final closed = tester.widget<MapInfoCard>(find.byType(MapInfoCard));
      expect(closed.badge, 'CLOSED');
      expect(closed.closingIn, isNull);
      expect(find.textContaining('Closes in'), findsNothing);
      // The legend says what a closed piste looks like.
      expect(tester.widget<PisteLayer>(find.byType(PisteLayer)).closed, isNotEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a map of another day does not draw today\'s closures', (tester) async {
      await makeApp(tester, at: _resort(15, 50));
      final controller = MapController();
      addTearDown(controller.dispose);
      await show(
        tester,
        Scaffold(
            body: SkiMap(
                controller: controller, initialCenter: _menuires, initialZoom: 14.4, showLegend: true, liveStatus: false)),
      );
      expect(tester.widget<PisteLayer>(find.byType(PisteLayer)).closed, isEmpty);
      expect(tester.widget<PisteLabelLayer>(find.byType(PisteLabelLayer)).closed, isEmpty);
      expect(tester.widget<MapLegend>(find.byType(MapLegend)).showClosed, isFalse);
    });

    testWidgets('the valley in view: lifts and pistes open, the lifts by closing time, and one brought into view',
        (tester) async {
      await makeApp(tester, at: _resort(15, 50));
      await show(tester, const HomeShell());
      await tester.tap(find.text('Map'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(ValleyStatusChip), findsOneWidget);
      expect(find.text('Les Menuires'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^Les Menuires: 15 of 31 lifts open')), findsOneWidget);
      // Clear of the controls on the right.
      final chip = tester.getRect(find.byType(ValleyStatusChip));
      final buttons = tester.getRect(find.byType(MapButtonColumn));
      expect(chip.right, lessThan(buttons.left));

      await tester.tap(find.byType(ValleyStatusChip));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(ValleySheetBody), findsOneWidget);
      expect(find.text('LIFTS BY CLOSING TIME'), findsOneWidget);
      expect(find.text('NOW 15:50'), findsOneWidget);
      // The first to shut, first.
      final first = tester.getTopLeft(find.text('Pointe de la Masse'));
      final later = tester.getTopLeft(find.text('Croisette'));
      expect(first.dy, lessThan(later.dy));
      expect(find.text('in 15 min'), findsOneWidget);

      final controller = tester.widget<SkiMap>(find.byType(SkiMap)).controller;
      final before = controller.camera.center;
      await tester.tap(find.text('Pointe de la Masse'));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(ValleySheetBody), findsNothing);
      expect(controller.camera.center, isNot(before));
      final lift = App.instance.pistes.index!.ways
          .firstWhere((w) => w.name == 'Pointe de la Masse' && w.kind == MapWayKind.lift);
      final mid = (lift.pointCount ~/ 2) * 2;
      final p = controller.camera.latLngToScreenOffset(LatLng(lift.coords[mid], lift.coords[mid + 1]));
      expect((Offset.zero & controller.camera.size).contains(p), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('outside the Three Valleys there is no valley chip', (tester) async {
      await makeApp(tester, at: _resort(15, 50));
      MapPrefs.instance.lastCenter = const LatLng(45.92, 6.87);
      await show(tester, const HomeShell());
      await tester.tap(find.text('Map'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(ValleyStatusChip), findsNothing);
    });

    test('closed ways paint (faded and barred) without fault', () {
      final scene = PisteScene(fixtureWays());
      final closed = {for (final w in fixtureWays().take(200)) w.id};
      final scale = worldScale(14.5);
      final origin = Offset(mercatorX(_menuires.longitude) * scale - 200, mercatorY(_menuires.latitude) * scale - 400);
      for (final palette in [MapPalette.night, MapPalette.snow]) {
        final recorder = PictureRecorder();
        final painter = PistePainter(scene, palette, 14.5, origin, const Size(400, 800), 0, closed: closed);
        painter.paint(Canvas(recorder), const Size(400, 800));
        recorder.endRecording().dispose();
        expect(painter.drawnWays, greaterThan(50));
      }
    });
  });
}

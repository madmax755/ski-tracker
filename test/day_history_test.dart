import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/day_profile.dart';
import 'package:skitracker/core/day_import.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/season.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/services/friends_service.dart';
import 'package:skitracker/services/health_service.dart';
import 'package:skitracker/services/piste_service.dart';
import 'package:skitracker/services/tile_cache.dart';
import 'package:skitracker/services/tracking_service.dart';
import 'package:skitracker/ui/day/day_chart.dart';
import 'package:skitracker/ui/day/day_hero.dart';
import 'package:skitracker/ui/day/day_map_screen.dart';
import 'package:skitracker/ui/day/heart_card.dart';
import 'package:skitracker/ui/day/pistes_card.dart';
import 'package:skitracker/ui/day/run_chart.dart';
import 'package:skitracker/ui/day/runs_compared.dart';
import 'package:skitracker/ui/day/segment_cards.dart';
import 'package:skitracker/ui/day_screen.dart';
import 'package:skitracker/ui/history/history_widgets.dart';
import 'package:skitracker/ui/history/rated_pistes.dart';
import 'package:skitracker/ui/history/season_header.dart';
import 'package:skitracker/ui/history/trip_panel.dart';
import 'package:skitracker/ui/history_screen.dart';
import 'package:skitracker/ui/share/recap_cards.dart';
import 'package:skitracker/ui/share/recap_model.dart';
import 'package:skitracker/ui/share/recap_sheet.dart';
import 'package:skitracker/ui/theme.dart';
import 'package:skitracker/ui/widgets.dart' show SectionHeader;

import 'shots/support.dart' show FakeDb, OfflineTiles, ShotApp;
import 'support/day_fixtures.dart';
import 'support/track_scenarios.dart';
import 'support/app_host.dart';

/// A tracking service whose day analysis takes as long as the test lets it.
class _SlowTracking extends LiveTracking {
  _SlowTracking(super.db, super.settings);

  /// Every day an analysis was asked for, in order.
  final asked = <int>[];
  final _waiting = <Completer<void>>[];

  @override
  Future<DayAnalysis> analyseDay(int d) async {
    asked.add(d);
    final gate = Completer<void>();
    _waiting.add(gate);
    await gate.future;
    return DayAnalysis(d, const [], statsOf(0.3), 0);
  }

  void finishOne() => _waiting.removeAt(0).complete();
}

/// The Day screen and History with synthetic days behind them (no plugins,
/// no database, no fonts: text is as wide as it can get).
/// A watch that recorded [samples].
class _Watch implements HealthBackend {
  final List<(int, num)> samples;
  _Watch(this.samples);
  @override
  Future<bool> available() async => true;
  @override
  Future<bool> requestAccess() async => true;
  @override
  Future<List<(int, num)>> heartRate(DateTime from, DateTime to) async => samples;
  @override
  Future<bool> writeWorkout(SkiWorkout w) async => false;
}

/// A run's card by its name (the pistes list names the pistes too).
Finder _run(String name) => find.descendant(of: find.byType(RunCard), matching: find.text(name));

void main() {
  Future<ShotApp> makeApp(
    WidgetTester tester, {
    Size size = const Size(412, 892),
    double textScale = 1,
    bool reducedMotion = false,
    LiveTracking Function(AppDatabase, AppSettings)? tracking,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    if (reducedMotion) {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    }
    if (tracking == null) return makeTrackApp(tester, fonts: false);
    // As makeTrackApp, with another tracking service.
    SharedPreferences.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('ski-history-');
    late ShotApp out;
    await tester.runAsync(() async {
      final settings = AppSettings();
      await settings.load();
      final db = FakeDb();
      final service = tracking(db, settings);
      final friends = FriendsService(settings, service);
      final tiles = OfflineTiles(Directory('${dir.path}/tiles'));
      final app = useApp(App.forTesting(settings, db, service, friends, tiles, AreaDownloader(tiles), PisteService(dir)));
      await friends.init(dir);
      out = ShotApp(app, service, db, tiles);
    });
    addTearDown(() {
      out.app.friends.dispose();
      dir.deleteSync(recursive: true);
    });
    return out;
  }

  /// The share sheet reads the day's history and places from disk first.
  Future<void> openShare(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Share a picture of this day'));
    for (int i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  /// One frame to start the animations a change set off, one to finish them.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
  }

  Future<void> pumpDay(WidgetTester tester, ShotApp app, DayAnalysis day) async {
    app.tracking.day = day;
    await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: DayScreen(key: UniqueKey(), day: day.day))));
    await settle(tester);
  }

  /// Returns what the shell bumps each time the History tab is shown.
  /// Show one of History's tabs: 'This trip', 'Last trip', 'Season', 'All time'.
  Future<void> showTab(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await settle(tester);
  }

  Future<ValueNotifier<int>> pumpHistory(WidgetTester tester, ShotApp app, List<DayRow> days) async {
    app.db.days = days;
    final reload = ValueNotifier(0);
    addTearDown(reload.dispose);
    await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: Scaffold(body: HistoryScreen(key: UniqueKey(), reload: reload)))));
    await settle(tester);
    return reload;
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await settle(tester);
  }

  /// The first part of [day], as a recording of today that has got that far.
  DayAnalysis partOf(DayAnalysis day, double fraction) {
    final pts = day.sessions.first.points;
    final a = const MotionClassifier().analyze(pts.sublist(0, (pts.length * fraction).round()));
    return DayAnalysis(day.day, [a], a.stats, a.points.length);
  }

  void record(ShotApp app, DayAnalysis day) {
    (app.tracking as LiveTracking)
      ..rec = true
      ..liveAnalysis = day.sessions.first
      ..day = day
      ..poke();
  }

  int keyOf(DateTime d) => dayKey(d);

  group('day screen', () {
    testWidgets('tells the day top to bottom', (tester) async {
      final app = await makeApp(tester);
      final day = named(syntheticDay());
      await pumpDay(tester, app, day);
      expect(tester.takeException(), isNull);

      final date = dayFromKey(day.day);
      expect(find.text(DateFormat('EEEE').format(date).toUpperCase()), findsOneWidget);
      expect(find.bySemanticsLabel(DateFormat('EEEE d MMMM yyyy').format(date)), findsOneWidget);
      expect(find.bySemanticsLabel('Vertical descent ${formatMetres(day.stats.verticalDescentM)} metres'), findsOneWidget);
      expect(find.byType(DayHero), findsOneWidget);
      expect(find.byType(DayChart), findsOneWidget);
      expect(find.byType(DayNumbers), findsOneWidget);
      expect(find.text('${day.stats.runCount} RUNS · ${day.stats.liftCount} LIFTS'), findsOneWidget);
      // Every run and lift of the day, lifts as quieter rows between the runs.
      expect(find.byType(RunCard), findsNWidgets(day.stats.runCount));
      expect(find.byType(LiftRow), findsNWidgets(day.stats.liftCount));
      expect(find.byType(StopRow), findsWidgets);
      expect(_run('Léo Lacroix'), findsOneWidget);
      // Not recording: no live light.
      expect(find.bySemanticsLabel('Recording now'), findsNothing);
    });

    testWidgets('a run opens to its own profile and closes again', (tester) async {
      final app = await makeApp(tester);
      await pumpDay(tester, app, named(syntheticDay()));
      expect(find.byType(RunChart), findsNothing);

      await tapVisible(tester, _run('Léo Lacroix'));
      expect(find.byType(RunChart), findsOneWidget);
      expect(find.text('Show on map'), findsOneWidget);
      // The fastest run of the day says so.
      expect(find.text('FASTEST'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Another run takes over: only one is open at a time.
      await tapVisible(tester, _run('Petit Creux'));
      expect(find.byType(RunChart), findsOneWidget);
      await tapVisible(tester, _run('Petit Creux'));
      await settle(tester);
      expect(find.byType(RunChart), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('runs side by side: the best named, any one a tap away', (tester) async {
      final app = await makeApp(tester);
      final day = named(syntheticDay());
      await pumpDay(tester, app, day);
      final compared = find.byType(RunsCompared);
      await tester.ensureVisible(compared);
      await tester.pump();
      Finder inside(String text) => find.descendant(of: compared, matching: find.text(text));
      // Vertical first: the second run went furthest down.
      expect(inside('Best of 4 runs'), findsOneWidget);
      expect(inside('Run 2 · Grand Lac · Pelozet · Gros Tougne'), findsOneWidget);
      await tester.tap(inside('Top speed'));
      await settle(tester);
      expect(inside('Run 4 · Léo Lacroix'), findsOneWidget);
      expect(inside(formatSpeed(day.sessions.first.stats.topSpeed)), findsOneWidget);

      // A tap on the first column opens that run and ranks it.
      final chart = tester.getRect(find.descendant(of: compared, matching: find.byType(CustomPaint)).last);
      await tester.tapAt(Offset(chart.left + 12, chart.bottom - 30));
      await settle(tester);
      expect(inside('Run 1 · Jerusalem · Biolley'), findsOneWidget);
      expect(find.descendant(of: compared, matching: find.textContaining(RegExp(r'^\dnd of 4 · best'))), findsOneWidget);
      expect(find.byType(RunChart), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('pistes skied, their colours, and stars to give them', (tester) async {
      final app = await makeApp(tester);
      await pumpDay(tester, app, named(syntheticDay()));
      final card = find.byType(PistesCard);
      await tester.ensureVisible(card);
      await tester.pump();
      // A run linking three pistes counts for each.
      for (final p in ['Jerusalem', 'Biolley', 'Grand Lac', 'Pelozet', 'Gros Tougne', 'Petit Creux', 'Léo Lacroix']) {
        expect(find.descendant(of: card, matching: find.text(p)), findsOneWidget, reason: p);
      }
      expect(find.descendant(of: find.widgetWithText(SectionHeader, 'PISTES'), matching: find.text('7')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^Vertical by piste colour: .*Black \d+%')), findsOneWidget);

      await tester.tap(find.descendant(of: card, matching: find.bySemanticsLabel('Rate 4 stars')).first);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(app.app.ratings.all.single.name, 'Jerusalem');
      expect(app.app.ratings.all.single.stars, 4);
      expect(tester.takeException(), isNull);
    });

    for (final (size, scale) in const [(Size(412, 892), 1.0), (Size(320, 568), 1.3)]) {
      testWidgets(
          'a watch adds the heart rate: in the chart, skiing against lifts, the hardest run '
          '(${size.width.round()} wide, text $scale)', (tester) async {
        final app = await makeApp(tester, size: size, textScale: scale);
        final day = named(syntheticDay());
        final a = app.app;
        final dir = Directory.systemTemp.createTempSync('ski-heart-');
        addTearDown(() => dir.deleteSync(recursive: true));
        // Calm on lifts, hard on the runs, hardest on the fourth.
        final runs = [for (final s in day.sessions.first.segments) if (s.type == SegmentType.run) s];
        final samples = <(int, num)>[];
        for (final p in day.sessions.first.points) {
          final run = runs.indexWhere((r) => p.t >= r.startTime && p.t <= r.endTime);
          samples.add((p.t, run < 0 ? 100 : 130 + run * 8));
        }
        useApp(App.forTesting(a.settings, a.db, a.tracking, a.friends, a.tiles, a.downloader, a.pistes,
            health: HealthService(dir, backend: _Watch(samples), enabled: true)));
        await pumpDay(tester, app, day);
        await tester.pump();
        expect(find.byType(HeartRateCard), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('Hardest run: run 4, Léo Lacroix, average 154')), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp(r'skiing average \d+, on lifts 100, day average \d+, highest 154 ')), findsOneWidget);
        expect(find.text('100'), findsOneWidget, reason: 'on lifts');
        expect(tester.takeException(), isNull);
        // Scrubbing reads it out too.
        await tester.ensureVisible(find.byType(DayChart));
        await tester.pump();
        final chart = tester.getRect(find.byType(DayChart));
        final g = await tester.startGesture(chart.center);
        await g.moveBy(const Offset(20, 0));
        await tester.pump();
        expect(find.descendant(of: find.byType(DayChart), matching: find.byIcon(Icons.favorite)), findsOneWidget);
        expect(tester.takeException(), isNull);
        await g.up();
      });
    }

    testWidgets('a selection is named under the map and can be cleared', (tester) async {
      final app = await makeApp(tester);
      await pumpDay(tester, app, named(syntheticDay()));

      await tapVisible(tester, find.text('Téléski du Stade'));
      expect(find.bySemanticsLabel(RegExp('^Highlighted on the map: .*Téléski du Stade')), findsOneWidget);
      await tapVisible(tester, find.byTooltip('Clear selection'));
      expect(find.bySemanticsLabel(RegExp('^Highlighted on the map')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('dragging over the day chart reads out that moment', (tester) async {
      final app = await makeApp(tester);
      await pumpDay(tester, app, named(syntheticDay()));
      await tester.ensureVisible(find.byType(DayChart));
      await tester.pump();
      expect(find.text('Drag to explore'), findsOneWidget);

      final chart = tester.getRect(find.byType(DayChart));
      final g = await tester.startGesture(chart.centerLeft + const Offset(40, 0));
      await g.moveBy(const Offset(30, 0));
      await g.moveBy(const Offset(60, 0));
      await tester.pump(const Duration(milliseconds: 100));
      // The legend makes way for time, altitude and speed under the finger.
      expect(find.text('Drag to explore'), findsNothing);
      expect(
          find.descendant(of: find.byType(DayChart), matching: find.textContaining(RegExp(r'^\d\d:\d\d'))), findsWidgets);
      // The cursor stays where the finger left it (the map shows the spot);
      // a tap puts the legend back and selects what is under it.
      await g.up();
      await settle(tester);
      expect(find.text('Drag to explore'), findsNothing);
      await tester.tapAt(chart.centerLeft + const Offset(130, 0));
      await settle(tester);
      expect(find.descendant(of: find.byType(DayChart), matching: find.text('Drag to explore')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Highlighted on the map')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the map opens full screen and steps through the day', (tester) async {
      final app = await makeApp(tester);
      await pumpDay(tester, app, named(syntheticDay()));
      await tester.tap(find.bySemanticsLabel('Map of the day'));
      await settle(tester);
      expect(find.byType(DayMapScreen), findsOneWidget);
      await tester.tap(find.byTooltip('Next run or lift'));
      await settle(tester);
      await tester.tap(find.byTooltip('Next run or lift'));
      await settle(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('share sheet previews the picture; the menu has the GPX file and delete', (tester) async {
      final app = await makeApp(tester);
      await pumpDay(tester, app, named(syntheticDay()));

      await openShare(tester);
      expect(find.text('Share your day'), findsOneWidget);
      expect(find.byType(DayRecapCard), findsOneWidget);
      expect(find.text('Share picture'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);
      expect(tester.getSize(find.byType(DayRecapCard)), RecapFormat.portrait.size);
      // The choices change the preview, and are remembered.
      await tester.tap(find.text('Story'));
      await tester.tap(find.text('Snow'));
      await tester.ensureVisible(find.text('Top speed').last);
      await tester.tap(find.text('Top speed').last);
      await settle(tester);
      final card = tester.widget<DayRecapCard>(find.byType(DayRecapCard));
      expect((card.format, card.style, card.hero), (RecapFormat.story, RecapStyle.snow, RecapHero.topSpeed));
      expect(tester.getSize(find.byType(DayRecapCard)), RecapFormat.story.size);
      expect(app.app.settings.recapFormat, 'story');
      expect(app.app.settings.recapStyle, 'snow');
      expect(app.app.settings.recapHero, 'topSpeed');
      expect(tester.takeException(), isNull);
      await tester.tapAt(const Offset(10, 10));
      await settle(tester);
      expect(find.byType(DayRecapCard), findsNothing);
      // Next time it opens as it was left.
      await openShare(tester);
      expect(tester.widget<DayRecapCard>(find.byType(DayRecapCard)).format, RecapFormat.story);
      await tester.tapAt(const Offset(10, 10));
      await settle(tester);

      await tester.tap(find.byTooltip('More'));
      await settle(tester);
      expect(find.text('Share GPX file'), findsOneWidget);
      expect(find.text('Save GPX to a file…'), findsOneWidget);
      expect(find.text('Delete day'), findsOneWidget);

      // Send to Strava: the day as one activity, offered as a file while no
      // account is connected.
      await tester.tap(find.text('Send to Strava'));
      await settle(tester);
      expect(find.text('Title on Strava'), findsOneWidget);
      expect(find.text('Alpine Ski'), findsOneWidget);
      expect(find.text('Upload to Strava'), findsNothing);
      await tester.ensureVisible(find.text('Share the file'));
      expect(find.text('Share the file'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the GPS comparison is in the menu only for a day with raw GPS fixes beside it', (tester) async {
      final app = await makeApp(tester);
      await pumpDay(tester, app, named(syntheticDay()));
      await tester.tap(find.byTooltip('More'));
      await settle(tester);
      expect(find.text('Share GPX file'), findsOneWidget);
      expect(find.text('Export GPS comparison'), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await settle(tester);

      // Fixes arrive while the day is open (it is being recorded): the menu
      // looks again each time it is opened.
      app.db.rawGpsFixes = 28411;
      await tester.tap(find.byTooltip('More'));
      await settle(tester);
      await tester.tapAt(const Offset(10, 10));
      await settle(tester);
      await tester.tap(find.byTooltip('More'));
      await settle(tester);
      expect(find.text('Export GPS comparison'), findsOneWidget);
      // With the other files of the day, before what changes it.
      double y(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(y('Export GPS comparison'), greaterThan(y('Save GPX to a file…')));
      expect(y('Export GPS comparison'), lessThan(y('Recordings')));
      await tester.tapAt(const Offset(10, 10));
      await settle(tester);

      // And a day opened with them has it at once.
      await pumpDay(tester, app, named(syntheticDay()));
      await tester.tap(find.byTooltip('More'));
      await settle(tester);
      expect(find.text('Export GPS comparison'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the recordings of a day are listed, and a stray one can be deleted', (tester) async {
      final app = await makeApp(tester);
      final day = named(syntheticDay());
      final first = day.sessions.first.points.first.t, last = day.sessions.first.points.last.t;
      app.db.spans = [
        StoredSpan(1, first, last, day.sessions.first.points.length),
        StoredSpan(2, last + 3600000, last + 3720000, 37),
      ];
      await pumpDay(tester, app, day);
      await tester.tap(find.byTooltip('More'));
      await settle(tester);
      await tester.tap(find.text('Recordings'));
      await settle(tester);
      expect(find.byIcon(Icons.delete_outline), findsNWidgets(2));
      expect(find.textContaining('no runs or lifts'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Cancel changes nothing.
      await tester.tap(find.byIcon(Icons.delete_outline).last);
      await settle(tester);
      expect(find.textContaining('37 GPS points'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(app.db.deleted, isEmpty);

      await tester.tap(find.byIcon(Icons.delete_outline).last);
      await settle(tester);
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(app.db.deleted, [2]);
      expect(find.byIcon(Icons.delete_outline), findsOneWidget);
      // It stays listed, deleted, with a way back.
      expect(find.text('Deleted'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
      // The last one says the day goes with it.
      await tester.tap(find.byIcon(Icons.delete_outline));
      await settle(tester);
      expect(find.textContaining('the day goes with it'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);

      // Undo puts it back.
      await tester.tap(find.text('Undo'));
      await settle(tester);
      expect(app.db.restored, [2]);
      expect(find.text('Deleted'), findsNothing);
      expect(find.byIcon(Icons.delete_outline), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a deleted day can be brought back from the snack bar', (tester) async {
      final app = await makeApp(tester);
      final day = named(syntheticDay());
      app.tracking.day = day;
      var historyChanged = 0;
      app.app.historyChanged.addListener(() => historyChanged++);
      await tester.pumpWidget(inApp(MaterialApp(
        theme: buildTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DayScreen(day: day.day))),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      )));
      await tester.tap(find.text('open'));
      await settle(tester);
      await tester.tap(find.byTooltip('More'));
      await settle(tester);
      await tester.tap(find.text('Delete day'));
      await settle(tester);
      expect(find.textContaining('You can undo this'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(app.db.deletedDays, [day.day]);
      // Back on the screen below, with the way back.
      expect(find.byType(DayScreen), findsNothing);
      expect(find.textContaining('Deleted '), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await settle(tester);
      expect(app.db.restored, [day.day]);
      expect(historyChanged, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a day with nothing stored says so and can still be deleted', (tester) async {
      final app = await makeApp(tester);
      await pumpDay(tester, app, DayAnalysis.empty(20260110));
      expect(find.text('Nothing recorded on this day'), findsOneWidget);
      expect(find.byType(DayHero), findsNothing);
      await tester.tap(find.byTooltip('More'));
      await settle(tester);
      expect(find.text('Share GPX file'), findsNothing);
      expect(find.text('Delete day'), findsOneWidget);
    });

    testWidgets('grows while today is being recorded', (tester) async {
      final app = await makeApp(tester);
      final whole = named(dayOn(DateTime.now()));
      final morning = named(partOf(whole, 0.45));
      expect(morning.stats.runCount, lessThan(whole.stats.runCount));

      record(app, morning);
      await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: DayScreen(day: whole.day))));
      await settle(tester);
      expect(find.bySemanticsLabel('Recording now'), findsOneWidget);
      expect(find.byType(RunCard), findsNWidgets(morning.runs.length));

      // A run is open when the next classification arrives: it stays open.
      await tapVisible(tester, find.byType(RunCard).first);
      expect(find.byType(RunChart), findsOneWidget);
      record(app, whole);
      await settle(tester);
      expect(find.byType(RunCard), findsNWidgets(whole.runs.length));
      expect(find.bySemanticsLabel('Vertical descent ${formatMetres(whole.stats.verticalDescentM)} metres'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Stop: the light goes out, the day stays.
      (app.tracking as LiveTracking)
        ..rec = false
        ..poke();
      await settle(tester);
      expect(find.bySemanticsLabel('Recording now'), findsNothing);
      expect(find.byType(RunCard), findsNWidgets(whole.runs.length));
      expect(tester.takeException(), isNull);
    });

    testWidgets('with animations off a run opens at once', (tester) async {
      final app = await makeApp(tester, reducedMotion: true);
      await pumpDay(tester, app, named(syntheticDay()));
      await tester.ensureVisible(_run('Léo Lacroix'));
      await tester.pump();
      final card = find.ancestor(of: _run('Léo Lacroix'), matching: find.byType(RunCard));
      final closed = tester.getSize(card);
      await tester.tap(_run('Léo Lacroix'));
      await tester.pump();
      // Open in the very next frame, at its final size.
      expect(find.byType(RunChart), findsOneWidget);
      final open = tester.getSize(card);
      expect(open.height, greaterThan(closed.height + 100));
      await tester.pump(const Duration(milliseconds: 700));
      expect(tester.getSize(card), open);
      expect(tester.takeException(), isNull);
    });

    for (final (size, scale) in const [(Size(320, 568), 1.3), (Size(320, 568), 1.0), (Size(412, 892), 1.3)]) {
      testWidgets('fits ${size.width.round()} wide at text scale $scale', (tester) async {
        final app = await makeApp(tester, size: size, textScale: scale);
        for (final (name, day) in [('full day', named(syntheticDay())), ('25 runs', named(longDay(6))), ('one run', tinyDay())]) {
          await pumpDay(tester, app, day);
          expect(tester.takeException(), isNull, reason: name);
          await tapVisible(tester, find.byType(RunCard).first);
          expect(tester.takeException(), isNull, reason: '$name, run open');
          await tapVisible(tester, find.byType(LiftRow).first);
          expect(tester.takeException(), isNull, reason: '$name, lift selected');
          final scroll = find.byType(Scrollable).first;
          for (int i = 0; i < 10; i++) {
            await tester.drag(scroll, const Offset(0, -500));
            await tester.pump(const Duration(milliseconds: 100));
            expect(tester.takeException(), isNull, reason: '$name, scrolled $i');
          }
        }
        await openShare(tester);
        expect(find.byType(DayRecapCard), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'share sheet');
      });
    }
  });

  testWidgets('the share pictures are 1080 wide in each format, whatever the text size', (tester) async {
    await makeApp(tester, textScale: 1.3);
    final day = named(syntheticDay());
    final profile = DayProfile.of(day.sessions);
    final recap = DayRecap(date: dayFromKey(day.day), stats: day.stats, profile: profile, place: 'Les Menuires', tripDay: 3);
    for (final (format, pixels) in const [
      (RecapFormat.portrait, (1080, 1350)),
      (RecapFormat.story, (1080, 1920)),
      (RecapFormat.square, (1080, 1080)),
    ]) {
      for (final style in RecapStyle.values) {
        final key = GlobalKey();
        await tester.pumpWidget(inApp(MaterialApp(
          theme: buildTheme(),
          home: Center(child: RepaintBoundary(key: key, child: DayRecapCard(recap: recap, format: format, style: style))),
        )));
        expect(tester.takeException(), isNull, reason: '$format $style');
        expect(tester.getSize(find.byType(DayRecapCard)), format.size);
        final image = await tester.runAsync(() async {
          final png = await renderRecap(key);
          final codec = await ui.instantiateImageCodec(png);
          return (await codec.getNextFrame()).image;
        });
        expect((image!.width, image.height), pixels, reason: '$format $style');
        image.dispose();
      }
    }
  });

  group('history', () {
    final now = DateTime.now();
    DateTime ago(int days) => DateTime(now.year, now.month, now.day - days);

    /// This season (today and two earlier days), the season before and the one
    /// before that, whatever today's date is.
    List<DayRow> threeSeasons() => [
          DayRow(keyOf(ago(0)), 9000, 0, 0, statsOf(0.55, top: 21.5)),
          DayRow(keyOf(ago(1)), 9000, 0, 0, statsOf(0.30, top: 19.0)),
          DayRow(keyOf(ago(366)), 9000, 0, 0, statsOf(0.95, top: 26.9)),
          DayRow(keyOf(ago(367)), 9000, 0, 0, statsOf(0.40, top: 20.1)),
          DayRow(keyOf(ago(731)), 9000, 0, 0, statsOf(0.20, top: 16.5)),
        ];

    testWidgets('with nothing recorded invites the first day', (tester) async {
      final app = await makeApp(tester);
      await pumpHistory(tester, app, []);
      expect(find.byType(EmptyHistory), findsOneWidget);
      expect(find.text('Your season starts here'), findsOneWidget);
      expect(find.byType(SeasonHeader), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('what was deleted is a tap away and can be restored', (tester) async {
      final app = await makeApp(tester);
      final t = DateTime.now().millisecondsSinceEpoch;
      final day = keyOf(ago(3));
      final start = dayFromKey(day).add(const Duration(hours: 9, minutes: 12)).millisecondsSinceEpoch;
      await pumpHistory(tester, app, [DayRow(day, 9000, 0, 0, statsOf(0.3))]);
      expect(find.byTooltip('Recently deleted'), findsNothing);

      app.db.deletedRows = [
        DeletedRow(8, t - 3600000, false, day, start, start + 8400000, 4200),
        DeletedRow(7, t - 2 * Duration.millisecondsPerDay - 3600000, true, keyOf(ago(4)), start, start, 900),
      ];
      app.app.historyChanged.value++;
      await settle(tester);
      await tester.tap(find.byTooltip('Recently deleted'));
      await settle(tester);
      expect(find.text('Recording 09:12 – 11:32'), findsOneWidget);
      expect(find.textContaining('4200 GPS points · deleted 1 h ago · kept 30 more days'), findsOneWidget);
      expect(find.text('Whole day'), findsOneWidget);
      expect(find.textContaining('kept 28 more days'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Restore').first);
      await settle(tester);
      expect(app.db.restored, [8]);
      expect(find.text('Recording 09:12 – 11:32'), findsNothing);
      expect(find.textContaining('Restored'), findsOneWidget);
      expect(find.text('Whole day'), findsOneWidget);

      // Or gone for good, after asking.
      await tester.tap(find.byTooltip('Delete for good'));
      await settle(tester);
      expect(find.textContaining('This cannot be undone'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(find.text('Whole day'), findsNothing);
      expect(find.text('Nothing deleted'), findsOneWidget);
    });

    testWidgets('with every day deleted, the way back is still there (320 wide, large text)', (tester) async {
      final app = await makeApp(tester, size: const Size(320, 640), textScale: 1.3);
      app.db.deletedRows = [
        DeletedRow(1, DateTime.now().millisecondsSinceEpoch, true, keyOf(now), 0, 0, 10),
        DeletedRow(2, DateTime.now().millisecondsSinceEpoch, false, keyOf(now), 0, 7200000, 123456),
      ];
      await pumpHistory(tester, app, []);
      expect(find.byType(EmptyHistory), findsOneWidget);
      await tester.tap(find.text('Recently deleted'));
      await settle(tester);
      expect(find.text('Whole day'), findsOneWidget);
      await tester.scrollUntilVisible(find.textContaining('123456 GPS points'), 200);
      expect(tester.takeException(), isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the first day has a season but no records to beat', (tester) async {
      final app = await makeApp(tester);
      final today = keyOf(now);
      await pumpHistory(tester, app, [DayRow(today, 9000, 0, 0, statsOf(0.3))]);
      // One day is no trip: the season is what opens.
      expect(find.text('This trip'), findsNothing);
      expect(find.text('SEASON ${seasonLabel(seasonOfDay(today))}'), findsOneWidget);
      expect(find.byType(DayCard), findsOneWidget);
      await showTab(tester, 'All time');
      expect(find.text('Nothing to beat yet'), findsOneWidget);
      expect(find.byType(RecordsGrid), findsNothing);
      expect(find.byType(DayCard), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('seasons, records and months, newest first', (tester) async {
      final app = await makeApp(tester, size: const Size(412, 4000));
      final days = threeSeasons();
      await pumpHistory(tester, app, days);
      expect(tester.takeException(), isNull);
      await showTab(tester, 'All time');

      final seasons = {for (final d in days) seasonOfDay(d.day)}.toList()..sort((a, b) => b.compareTo(a));
      for (final s in seasons) {
        expect(find.text('SEASON ${seasonLabel(s)}'), findsOneWidget);
      }
      final tops = [for (final s in seasons) tester.getTopLeft(find.text('SEASON ${seasonLabel(s)}')).dy];
      expect(tops, orderedEquals([...tops]..sort()));
      expect(find.byType(SeasonHeader), findsNWidgets(seasons.length));
      expect(find.text('PERSONAL BESTS'), findsOneWidget);
      expect(find.byType(RecordsGrid), findsOneWidget);
      expect(find.byType(DayCard), findsNWidgets(days.length));
      final months = {for (final d in days) d.day ~/ 100};
      expect(find.byType(MonthHeader), findsNWidgets(months.length));
      // The best day of all carries its records on its card.
      expect(find.descendant(of: find.byType(DayCard), matching: find.textContaining('Most vertical')), findsOneWidget);
    });

    testWidgets('a day card and a record both open their day', (tester) async {
      final app = await makeApp(tester, size: const Size(412, 4000));
      final days = threeSeasons();
      await pumpHistory(tester, app, days);
      app.tracking.day = named(syntheticDay());
      await showTab(tester, 'All time');

      await tester.tap(find.byType(DayCard).at(1));
      await settle(tester);
      expect(tester.widget<DayScreen>(find.byType(DayScreen)).day, days[1].day);
      await tester.pageBack();
      await settle(tester);
      expect(find.byType(DayScreen), findsNothing);

      // Every record of these days was set on the biggest one.
      await tester.tap(find.bySemanticsLabel(RegExp('^Most vertical: .*Opens that day')));
      await settle(tester);
      expect(tester.widget<DayScreen>(find.byType(DayScreen)).day, days[2].day);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the trip under way comes first, day by day', (tester) async {
      final app = await makeApp(tester, size: const Size(412, 4000));
      final days = threeSeasons();
      await pumpHistory(tester, app, days);
      expect(find.byType(TripPanel), findsOneWidget);
      expect(find.text('THIS TRIP'), findsOneWidget);
      // The trip's tab opens, with its days under it and nothing else.
      expect(find.byType(SeasonHeader), findsNothing);
      expect(tester.widgetList<DayCard>(find.byType(DayCard)).map((c) => c.day), [days[0].day, days[1].day]);
      final trip = find.byType(TripPanel);
      final vertical = days[0].stats!.verticalDescentM + days[1].stats!.verticalDescentM;
      expect(find.descendant(of: trip, matching: find.text(formatMetres(vertical))), findsOneWidget);
      expect(find.descendant(of: trip, matching: find.text(formatMetres(vertical / 2))), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Bar chart of vertical by day')), findsOneWidget);
      // Today was the bigger day.
      final more = days[0].stats!.verticalDescentM - days[1].stats!.verticalDescentM;
      expect(find.text('+${formatMetres(more)} m'), findsOneWidget);

      // Speed: the fastest of the trip and the average of its days' tops.
      await tester.tap(find.descendant(of: trip, matching: find.text('Top speed')));
      await settle(tester);
      expect(find.bySemanticsLabel(RegExp('^Bar chart of top speed by day')), findsOneWidget);
      expect(find.descendant(of: trip, matching: find.text('FASTEST')), findsOneWidget);
      expect(find.descendant(of: trip, matching: find.text(formatSpeed(21.5))), findsOneWidget);

      // A bar opens its day: yesterday is the left one.
      app.tracking.day = named(syntheticDay());
      final bars = tester.getRect(find.byType(TripBars));
      await tester.tapAt(bars.centerLeft + Offset(bars.width / 4, 0));
      await settle(tester);
      expect(tester.widget<DayScreen>(find.byType(DayScreen)).day, days[1].day);
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await settle(tester);

      // The trip as a picture: its days read, then the sheet.
      await tester.tap(find.text('Share this trip'));
      for (int i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(find.text('Share your trip'), findsOneWidget);
      final card = tester.widget<TripRecapCard>(find.byType(TripRecapCard));
      expect(card.recap.days.map((d) => d.day), [days[1].day, days[0].day]);
      expect(card.recap.days.every((d) => d.profile != null), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a trip that is over follows the season; one day is no trip', (tester) async {
      final app = await makeApp(tester, size: const Size(412, 4000));
      await pumpHistory(tester, app, [
        DayRow(keyOf(ago(10)), 9000, 0, 0, statsOf(0.5)),
        DayRow(keyOf(ago(11)), 9000, 0, 0, statsOf(0.4)),
      ]);
      // Home again: the season opens, the trip a tab away.
      expect(find.byType(SeasonHeader), findsOneWidget);
      expect(find.byType(TripPanel), findsNothing);
      await showTab(tester, 'Last trip');
      expect(find.text('LAST TRIP'), findsOneWidget);
      await pumpHistory(tester, app, [DayRow(keyOf(now), 9000, 0, 0, statsOf(0.5))]);
      expect(find.byType(TripPanel), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('rated pistes are listed best first, the rest a tap away', (tester) async {
      final app = await makeApp(tester, size: const Size(412, 4000));
      await pumpHistory(tester, app, threeSeasons());
      await showTab(tester, 'All time');
      expect(find.text('PISTES YOU RATED'), findsNothing);
      for (final (name, stars) in const [('Lac Creux', 2), ('Jerusalem', 5), ('Biolley', 3), ('Bouquetin', 1), ('Marmottes', 1), ('Chamois', 1)]) {
        app.app.ratings.rate(name, 45.4, 6.6, stars);
      }
      await settle(tester);
      expect(find.text('PISTES YOU RATED'), findsOneWidget);
      final rows = ['Jerusalem', 'Biolley', 'Lac Creux'].map((n) => tester.getTopLeft(find.text(n)).dy).toList();
      expect(rows, orderedEquals([...rows]..sort()));
      expect(find.bySemanticsLabel('Jerusalem, 5 of 5 stars'), findsOneWidget);
      // Five shown; the sixth behind "Show all".
      expect(find.byType(RatedPistes), findsOneWidget);
      expect(find.text('Show all 6 pistes'), findsOneWidget);
      await tester.tap(find.text('Show all 6 pistes'));
      await settle(tester);
      expect(find.text('Show fewer'), findsOneWidget);
      for (final n in ['Bouquetin', 'Marmottes', 'Chamois']) {
        expect(find.text(n), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets("today's card follows the recording", (tester) async {
      // Tall enough for the cards below the trip.
      final app = await makeApp(tester, size: const Size(412, 2400));
      final today = named(dayOn(now));
      final morning = partOf(today, 0.45);
      await pumpHistory(tester, app, [
        DayRow(today.day, 100, 0, 0, null),
        DayRow(keyOf(ago(1)), 9000, 0, 0, statsOf(0.30)),
      ]);
      expect(find.text('RECORDING'), findsNothing);

      record(app, morning);
      await settle(tester);
      expect(find.text('RECORDING'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('${morning.stats.runCount} runs?')), findsWidgets);
      record(app, today);
      await settle(tester);
      expect(find.text('RECORDING'), findsOneWidget);
      (app.tracking as LiveTracking)
        ..rec = false
        ..poke();
      await settle(tester);
      expect(find.text('RECORDING'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('stored days are recomputed in one pass, however often the tab is tapped', (tester) async {
      // Tall enough that the lazy list builds every card.
      final app = await makeApp(tester, size: const Size(412, 4000), tracking: _SlowTracking.new);
      final tracking = app.tracking as _SlowTracking;
      final days = [
        DayRow(keyOf(ago(0)), 9000, 0, 0, null),
        DayRow(keyOf(ago(1)), 9000, 0, 0, statsOf(0.30)),
        DayRow(keyOf(ago(2)), 9000, 0, 0, null),
        DayRow(keyOf(ago(3)), 9000, 0, 0, null),
      ];
      final reload = await pumpHistory(tester, app, days);
      // The first day is being worked on; all three are listed and announced.
      expect(tracking.asked, [days[0].day]);
      expect(find.text('Updating 3 days…'), findsOneWidget);
      expect(find.text('Calculating…'), findsNWidgets(3));
      expect(find.byType(DayCard), findsNWidgets(4));

      // The tab is tapped again and again meanwhile: still one day in work.
      reload.value++;
      await settle(tester);
      reload.value++;
      await settle(tester);
      expect(tracking.asked, [days[0].day]);

      // Each day shows up as it finishes, and no day is done twice.
      tracking.finishOne();
      await settle(tester);
      expect(tracking.asked, [days[0].day, days[2].day]);
      expect(find.text('Updating 2 days…'), findsOneWidget);
      expect(find.text('Calculating…'), findsNWidgets(2));
      reload.value++;
      tracking.finishOne();
      await settle(tester);
      expect(find.text('Updating 1 day…'), findsOneWidget);
      tracking.finishOne();
      await settle(tester);
      expect(tracking.asked, [days[0].day, days[2].day, days[3].day]);
      expect(find.byType(UpdatingDays), findsNothing);
      expect(find.text('Calculating…'), findsNothing);

      // Coming back later does not start over (this database keeps nothing).
      reload.value++;
      await settle(tester);
      expect(tracking.asked, hasLength(3));
      expect(find.byType(UpdatingDays), findsNothing);
      expect(tester.takeException(), isNull);
    });

    for (final (size, scale) in const [(Size(320, 568), 1.3), (Size(320, 568), 1.0), (Size(412, 892), 1.3)]) {
      testWidgets('fits ${size.width.round()} wide at text scale $scale', (tester) async {
        final app = await makeApp(tester, size: size, textScale: scale, tracking: _SlowTracking.new);
        // Mid-update: a day still being recomputed, and the line that says so.
        await pumpHistory(tester, app, [DayRow(keyOf(ago(4)), 9000, 0, 0, null), ...threeSeasons()]);
        expect(find.byType(UpdatingDays), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'updating');
        (app.tracking as _SlowTracking).finishOne();
        await settle(tester);
        await pumpHistory(tester, app, [DayRow(keyOf(now), 9000, 0, 0, statsOf(0.3))]);
        expect(tester.takeException(), isNull, reason: 'one day');
        await pumpHistory(tester, app, []);
        expect(tester.takeException(), isNull, reason: 'empty');
        app.app.ratings.rate('Mont Vallon (Combe de la Saulire par le Grand Couloir)', 45.4, 6.6, 5);
        app.app.ratings.rate('Jerusalem', 45.4, 6.6, 4);
        await pumpHistory(tester, app, [...threeSeasons(), ...seasonsOfDays()]);
        expect(tester.takeException(), isNull, reason: 'seasons');
        final scroll = find.byType(Scrollable).first;
        for (int i = 0; i < 12; i++) {
          await tester.drag(scroll, const Offset(0, -500));
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeException(), isNull, reason: 'scrolled $i');
        }
      });
    }
  });
}

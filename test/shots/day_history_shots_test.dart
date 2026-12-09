import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/day_import.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/services/health_service.dart';
import 'package:skitracker/services/tracking_service.dart';
import 'package:skitracker/ui/day/day_chart.dart';
import 'package:skitracker/ui/day/day_map_screen.dart';
import 'package:skitracker/ui/day/run_chart.dart';
import 'package:skitracker/ui/day/segment_cards.dart';
import 'package:skitracker/ui/day_screen.dart';
import 'package:skitracker/ui/history/history_widgets.dart';
import 'package:skitracker/ui/history/import_sheet.dart';
import 'package:skitracker/ui/history_screen.dart';
import 'package:skitracker/ui/map/map_style.dart';
import 'package:skitracker/ui/ski_map.dart';

import '../support/day_fixtures.dart';
import '../support/import_fakes.dart';
import '../support/piste_fixture.dart';
import 'support.dart';
import '../support/app_host.dart';

/// The shot app with the map as a phone in the resort has it: pistes and
/// lifts of the area, Night style.
Future<ShotApp> _app(WidgetTester tester) async {
  final s = await makeShotApp(tester);
  await MapPrefs.instance.reset();
  s.app.pistes.setRegionForTesting('fixture', fixtureWays(), fixtureBounds);
  return s;
}

/// A few pistes of the area starred, as after a week of rating them.
void rateSomePistes(App app) {
  for (final (name, stars) in const [
    ('Jerusalem', 5),
    ('Léo Lacroix', 5),
    ('Petit Creux', 4),
    ('Biolley', 3),
    ('Combe Saulire', 4),
    ('Lac Creux', 2),
  ]) {
    app.ratings.rate(name, 45.40, 6.60, stars);
  }
}

/// A watch that recorded [day]: calm on lifts, working on the runs, harder
/// the faster they went.
class _Watch implements HealthBackend {
  final List<(int, num)> samples;
  _Watch(this.samples);

  factory _Watch.of(DayAnalysis day) {
    final out = <(int, num)>[];
    double bpm = 92;
    for (final a in day.sessions) {
      int next = 0, last = a.points.isEmpty ? 0 : a.points.first.t;
      for (int i = 0; i < a.points.length; i++) {
        final p = a.points[i];
        // Settles with time, however far apart the fixes are.
        final pull = 1 - math.pow(0.92, (p.t - last) / 1000);
        last = p.t;
        final seg = a.segments.where((s) => i >= s.startIndex && i <= s.endIndex).firstOrNull;
        final target = switch (seg?.type) {
          // A stop inside a run (lunch) rests the heart too.
          SegmentType.run when a.speed[i] > 1.5 => 128 + a.speed[i] * 1.6,
          SegmentType.lift => 104.0,
          _ => 84.0,
        };
        bpm += (target - bpm) * pull;
        if (p.t >= next) {
          out.add((p.t, bpm));
          next = p.t + 10000;
        }
      }
    }
    return _Watch(out);
  }

  @override
  Future<bool> available() async => true;
  @override
  Future<bool> requestAccess() async => true;
  @override
  Future<List<(int, num)>> heartRate(DateTime from, DateTime to) async => samples;
  @override
  Future<bool> writeWorkout(SkiWorkout w) async => false;
}

/// [s] with the health link on and a watch that recorded [day].
Future<void> _wearWatch(WidgetTester tester, ShotApp s, DayAnalysis day) async {
  final a = s.app;
  final dir = Directory.systemTemp.createTempSync('ski-heart-');
  addTearDown(() => dir.deleteSync(recursive: true));
  useApp(App.forTesting(a.settings, a.db, a.tracking, a.friends, a.tiles, a.downloader, a.pistes,
      ratings: a.ratings, health: HealthService(dir, backend: _Watch.of(day), enabled: true)));
}

/// A run's card by its name (the pistes list names the pistes too).
Finder _run(String name) => find.descendant(of: find.byType(RunCard), matching: find.text(name));

void main() {
  testWidgets('history: empty, first days, several seasons', (tester) async {
    shotPhone(tester);
    final s = await _app(tester);
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('History'));
    await shot(tester, 'history_empty');

    Future<void> show(List<DayRow> days, String name) async {
      s.db.days = days;
      await tester.tap(find.text('Track'));
      await tester.pump();
      await tester.tap(find.text('History'));
      await shot(tester, name);
    }

    // The very first day: no records, nothing to compare with.
    await show([DayRow(20261205, 1000, 0, 0, syntheticDayAnalysis().stats)], 'history_one_day');

    rateSomePistes(s.app);
    await show(seasonsOfDays(), 'history');
    await tester.tap(find.text('Top speed'));
    await shot(tester, 'history_trip_speed');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -620));
    await shot(tester, 'history_season');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -700));
    await shot(tester, 'history_bests');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -620));
    await shot(tester, 'history_months');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -1500));
    await shot(tester, 'history_last_season');
  }, skip: skipShots != null);

  testWidgets('history: small phone, large text', (tester) async {
    shotPhone(tester, size: const Size(320, 568));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final s = await _app(tester);
    s.db.days = seasonsOfDays();
    rateSomePistes(s.app);
    // On its own: the Track tab is not this file's business.
    final reload = ValueNotifier(0);
    addTearDown(reload.dispose);
    await pumpShot(tester, Scaffold(body: HistoryScreen(reload: reload)));
    await shot(tester, 'history_small');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -520));
    await shot(tester, 'history_small_trip');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -520));
    await shot(tester, 'history_small_season');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -1000));
    await shot(tester, 'history_small_bests');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -700));
    await shot(tester, 'history_small_days');
  }, skip: skipShots != null);

  for (final small in [false, true]) {
    testWidgets('history: a week away${small ? ' (small phone, large text)' : ''}', (tester) async {
      if (small) {
        shotPhone(tester, size: const Size(320, 568));
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      } else {
        shotPhone(tester);
      }
      final s = await _app(tester);
      // Six days on snow ending yesterday, a rest day in the middle, and a
      // weekend the month before.
      final now = DateTime.now();
      int ago(int d) => dayKey(DateTime(now.year, now.month, now.day - d));
      s.db.days = [
        for (final (d, size, top) in const [
          (1, 0.62, 23.4), (2, 0.48, 22.0), (3, 0.85, 25.3), (5, 0.40, 20.6), (6, 0.55, 21.8), (7, 0.22, 17.9),
          (30, 0.35, 19.0), (31, 0.30, 18.2),
        ])
          DayRow(ago(d), 9000, 0, 0, statsOf(size, top: top)),
      ];
      final reload = ValueNotifier(0);
      addTearDown(reload.dispose);
      await pumpShot(tester, Scaffold(body: HistoryScreen(reload: reload)));
      await shot(tester, 'history_week${small ? '_small' : ''}');
      await tester.tap(find.text('Distance'));
      await shot(tester, 'history_week_distance${small ? '_small' : ''}');
    }, skip: skipShots != null);
  }

  testWidgets('history: the three tabs', (tester) async {
    final now = DateTime.now();
    int ago(int d) => dayKey(DateTime(now.year, now.month, now.day - d));
    final s = await _app(tester);
    s.db.days = [
      for (final (d, size, top) in const [
        (0, 0.62, 23.4), (1, 0.48, 22.0), (2, 0.85, 25.3), (4, 0.40, 20.6), (5, 0.55, 21.8), (6, 0.22, 17.9),
        (30, 0.35, 19.0), (31, 0.30, 18.2), (340, 0.5, 21.0), (341, 0.6, 22.0),
      ])
        DayRow(ago(d), 9000, 0, 0, statsOf(size, top: top)),
    ];
    final reload = ValueNotifier(0);
    addTearDown(reload.dispose);
    shotPhone(tester);
    await pumpShot(tester, Scaffold(body: HistoryScreen(reload: reload)));
    await shot(tester, 'history_tab_trip');
    await tester.tap(find.text('Season'));
    await shot(tester, 'history_tab_season');
    await tester.tap(find.text('All time'));
    await shot(tester, 'history_tab_all');
  }, skip: skipShots != null);

  testWidgets('history: days being recomputed', (tester) async {
    shotPhone(tester, size: const Size(412, 480));
    await _app(tester);
    final best = statsOf(0.9).verticalDescentM;
    await pumpShot(
      tester,
      Scaffold(
        body: ListView(
          padding: const EdgeInsets.all(14),
          children: [
            const UpdatingDays(left: 9, total: 14),
            DayCard(day: 20261205, stats: statsOf(0.55, top: 21.5), bestVerticalM: best, onTap: () {}),
            DayCard(day: 20261204, stats: null, bestVerticalM: best, onTap: () {}),
            DayCard(day: 20261203, stats: null, bestVerticalM: best, onTap: () {}),
          ],
        ),
      ),
    );
    await shot(tester, 'history_updating');
  }, skip: skipShots != null);

  for (final small in [false, true]) {
    testWidgets('history: importing GPX files${small ? ' (small phone, large text)' : ''}', (tester) async {
      final tag = small ? '_small' : '';
      if (small) {
        shotPhone(tester, size: const Size(320, 568));
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      } else {
        shotPhone(tester);
      }
      final s = await makeImportApp(tester);
      final db = s.db as MemoryDb;
      // One day is already there; the files bring it again, two new days,
      // and two things that are not tracks.
      final stored = importDayPoints();
      await db.importRecordings([stored]);
      final analysis = syntheticDayAnalysis();
      s.tracking.day = analysis;
      final cut = importDayPoints(seed: 5, daysLater: 2);
      final files = [
        ownGpxFile('ski-2026-12-08.gpx', importDayPoints(seed: 4, daysLater: 1)),
        ownGpxFile('ski-2026-12-07.gpx', stored),
        PickedImport('Slopes export 9 Dec.gpx', () async {
          final whole = utf8.decode(await ownGpxFile('x', cut).read());
          return Uint8List.fromList(utf8.encode(whole.substring(0, whole.length * 2 ~/ 3)));
        }),
        textFile('IMG_2041.jpg', 'not a track'),
        textFile('planned route.gpx', '<gpx version="1.1" creator="x"><wpt lat="45" lon="6"/></gpx>'),
      ];
      final reload = ValueNotifier(0);
      addTearDown(reload.dispose);
      await pumpShot(tester, Scaffold(body: HistoryScreen(reload: reload, pickImports: () async => files)));
      await shot(tester, 'history_header$tag');
      await tester.tap(find.byTooltip('Import GPX files'));
      await shot(tester, 'import_intro$tag');
      await tester.tap(find.text('Choose files'));
      await shot(tester, 'import_preview$tag');
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -500));
      await shot(tester, 'import_preview_2$tag');
      await tester.tap(find.text('Import 2 days'));
      await shot(tester, 'import_done$tag');
      await tester.tap(find.text('Done'));
      await shot(tester, 'import_history_after$tag');
    }, skip: skipShots != null);
  }

  testWidgets('history: nothing recorded, with the way in for other apps\' days', (tester) async {
    shotPhone(tester, size: const Size(320, 568));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _app(tester);
    final reload = ValueNotifier(0);
    addTearDown(reload.dispose);
    await pumpShot(tester, Scaffold(body: HistoryScreen(reload: reload)));
    await shot(tester, 'history_empty_small');
  }, skip: skipShots != null);

  testWidgets('day screen', (tester) async {
    shotPhone(tester);
    final s = await _app(tester);
    s.tracking.day = named(syntheticDayAnalysis());
    await pumpShot(tester, DayScreen(day: s.tracking.day.day));
    await shot(tester, 'day_top');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -560));
    await shot(tester, 'day_chart');

    // Scrub the day chart: read-out, cursor, and the marker on the map.
    final chart = tester.getRect(find.byType(DayChart));
    final g = await tester.startGesture(chart.centerLeft + const Offset(40, 0));
    await g.moveBy(const Offset(30, 0));
    await g.moveBy(const Offset(60, 0));
    await shot(tester, 'day_chart_scrub');
    await g.up();

    await tester.drag(find.byType(Scrollable).first, const Offset(0, -520));
    await shot(tester, 'day_runs');

    // Open a run: its own profile, and the highlight bar under the map.
    await tester.ensureVisible(_run('Léo Lacroix'));
    await tester.pump();
    await tester.tap(_run('Léo Lacroix'));
    await shot(tester, 'day_run_detail');
    final run = tester.getRect(find.byType(RunChart));
    final g2 = await tester.startGesture(run.centerLeft + const Offset(60, 0));
    await g2.moveBy(const Offset(30, 0));
    await g2.moveBy(const Offset(70, 0));
    await shot(tester, 'day_run_scrub');
    await g2.up();
    await tester.tap(find.text('Show on map'));
    await shot(tester, 'day_run_on_map');

    // The map full screen, stepping to the next lift.
    await tester.tapAt(tester.getCenter(find.byType(SkiMap)));
    await shot(tester, 'day_map_full');
    await tester.tap(find.byTooltip('Next run or lift'));
    await shot(tester, 'day_map_full_next');
    // Nothing picked: the whole day's track over pistes that step back.
    tester.widget<DayMapScreen>(find.byType(DayMapScreen)).onSelect(null);
    await tester.pump();
    await shot(tester, 'day_map_whole');
  }, skip: skipShots != null);

  testWidgets('day screen: the recordings of the day', (tester) async {
    shotPhone(tester);
    final s = await _app(tester);
    final day = named(syntheticDayAnalysis());
    s.tracking.day = day;
    final first = day.sessions.first.points.first.t, last = day.sessions.first.points.last.t;
    s.db.spans = [
      StoredSpan(1, first, last, day.sessions.first.points.length),
      StoredSpan(2, last + 5400000, last + 5520000, 37),
    ];
    await pumpShot(tester, DayScreen(day: day.day));
    await tester.tap(find.byTooltip('More'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Recordings'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    await shot(tester, 'day_recordings');
  }, skip: skipShots != null);

  testWidgets('day screen: with a watch, pistes rated', (tester) async {
    shotPhone(tester);
    final s = await _app(tester);
    final day = named(syntheticDayAnalysis());
    s.tracking.day = day;
    await _wearWatch(tester, s, day);
    final at = day.sessions.first.points.first;
    await tester.runAsync(() => testApp.ratings.rate('Léo Lacroix', at.lat, at.lon, 5));
    await pumpShot(tester, DayScreen(day: day.day));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -560));
    await shot(tester, 'day_heart_chart');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -560));
    await shot(tester, 'day_compare');
    await tester.tap(find.text('Top speed'));
    await shot(tester, 'day_compare_speed');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -420));
    await shot(tester, 'day_pistes');
  }, skip: skipShots != null);

  testWidgets('day screen: heart-rate zones', (tester) async {
    shotPhone(tester);
    final s = await _app(tester);
    final day = named(syntheticDayAnalysis());
    s.tracking.day = day;
    await _wearWatch(tester, s, day);
    await tester.runAsync(() => s.app.settings.setHeartAge(40));
    await pumpShot(tester, DayScreen(day: day.day));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -560));
    await shot(tester, 'day_zones_chart');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await shot(tester, 'day_zones');
    await tester.ensureVisible(_run('Léo Lacroix'));
    await tester.pump();
    await tester.tap(_run('Léo Lacroix'));
    await shot(tester, 'day_zones_run');
  }, skip: skipShots != null);

  testWidgets('run card: the watch has not sent the end of the run yet', (tester) async {
    shotPhone(tester);
    final s = await _app(tester);
    final day = named(syntheticDayAnalysis());
    s.tracking.day = day;
    final run = day.runs.toList()[1];
    final cut = run.startTime + ((run.endTime - run.startTime) * 0.55).round();
    final a = s.app;
    final dir = Directory.systemTemp.createTempSync('ski-heart-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final watch = _Watch([for (final x in _Watch.of(day).samples) if (x.$1 <= cut) x]);
    useApp(App.forTesting(a.settings, a.db, a.tracking, a.friends, a.tiles, a.downloader, a.pistes,
        ratings: a.ratings, health: HealthService(dir, backend: watch, enabled: true)));
    RunChart.clock = () => DateTime.fromMillisecondsSinceEpoch(run.endTime + 600000);
    addTearDown(() => RunChart.clock = DateTime.now);
    await pumpShot(tester, DayScreen(day: day.day));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.ensureVisible(_run(run.name!));
    await tester.pump();
    await tester.tap(_run(run.name!));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.ensureVisible(find.text('Heart rate').last);
    await tester.pump(const Duration(milliseconds: 300));
    await shot(tester, 'run_heart_pending');
  }, skip: skipShots != null);

  testWidgets('day screen: heart-rate zones, small phone, large text', (tester) async {
    shotPhone(tester, size: const Size(320, 568));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final s = await _app(tester);
    s.tracking.day = named(syntheticDayAnalysis());
    await _wearWatch(tester, s, s.tracking.day);
    await tester.runAsync(() => s.app.settings.setHeartMaxBpm(186));
    await pumpShot(tester, DayScreen(day: s.tracking.day.day));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -640));
    await shot(tester, 'day_zones_small_chart');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -480));
    await shot(tester, 'day_zones_small');
  }, skip: skipShots != null);

  testWidgets('day screen: small phone, large text', (tester) async {
    shotPhone(tester, size: const Size(320, 568));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final s = await _app(tester);
    s.tracking.day = named(syntheticDayAnalysis());
    await _wearWatch(tester, s, s.tracking.day);
    await pumpShot(tester, DayScreen(day: s.tracking.day.day));
    await shot(tester, 'day_small_top');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -640));
    await shot(tester, 'day_small_chart');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -480));
    await shot(tester, 'day_small_heart');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -480));
    await shot(tester, 'day_small_compare');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -480));
    await shot(tester, 'day_small_pistes');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -480));
    await shot(tester, 'day_small_runs');
    await tester.ensureVisible(find.text('Jerusalem · Biolley'));
    await tester.pump();
    await tester.tap(find.text('Jerusalem · Biolley'));
    await shot(tester, 'day_small_run_detail');
  }, skip: skipShots != null);

  testWidgets('day screen: 25 runs, one run, live', (tester) async {
    shotPhone(tester);
    final s = await _app(tester);
    s.tracking.day = named(longDay(6));
    await pumpShot(tester, DayScreen(day: s.tracking.day.day));
    await shot(tester, 'day_long_top');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -560));
    await shot(tester, 'day_long_chart');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -700));
    await shot(tester, 'day_long_runs');

    s.tracking.day = tinyDay();
    await pumpShot(tester, DayScreen(key: UniqueKey(), day: s.tracking.day.day));
    await shot(tester, 'day_tiny');

    // Today, still recording.
    final live = named(dayOn(DateTime.now()));
    startFakeRecording(s, live);
    await pumpShot(tester, DayScreen(key: UniqueKey(), day: live.day));
    await shot(tester, 'day_live');
  }, skip: skipShots != null);
}

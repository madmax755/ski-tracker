import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/core/heart_rate.dart';
import 'package:skitracker/core/heart_zones.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/services/tracking_service.dart';
import 'package:skitracker/services/health_service.dart';
import 'package:skitracker/ui/day/heart_card.dart';
import 'package:skitracker/ui/day/heart_zones_view.dart';
import 'package:skitracker/ui/day/segment_cards.dart';
import 'package:skitracker/ui/day_screen.dart';
import 'package:skitracker/ui/settings_screen.dart';
import 'package:skitracker/ui/theme.dart';

import 'shots/support.dart' show ShotApp;
import 'support/day_fixtures.dart';
import 'support/fake_phone.dart';
import 'support/settings_app.dart' as s;
import 'support/track_scenarios.dart';
import 'support/app_host.dart';

const _min = 60 * 1000;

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

void main() {
  group('zones', () {
    test('each zone starts at its share of the maximum; below half is resting', () {
      expect(HeartZone.of(99, 200), isNull);
      expect(HeartZone.of(100, 200), HeartZone.easy);
      expect(HeartZone.of(119, 200), HeartZone.easy);
      expect(HeartZone.of(120, 200), HeartZone.steady);
      expect(HeartZone.of(139, 200), HeartZone.steady);
      expect(HeartZone.of(140, 200), HeartZone.hard);
      expect(HeartZone.of(160, 200), HeartZone.veryHard);
      expect(HeartZone.of(179, 200), HeartZone.veryHard);
      expect(HeartZone.of(180, 200), HeartZone.max);
      expect(HeartZone.of(200, 200), HeartZone.max);
      // Above the maximum (it was set too low) is still Max.
      expect(HeartZone.of(215, 200), HeartZone.max);
      // Odd maximums round to the nearest beat.
      expect(HeartZone.easy.lowBpm(185), 93);
      expect(HeartZone.of(92, 185), isNull);
      expect(HeartZone.of(93, 185), HeartZone.easy);
    });

    test('ranges in beats, the top one up to the maximum', () {
      expect(HeartZone.easy.range(200), '100–119');
      expect(HeartZone.veryHard.range(200), '160–179');
      expect(HeartZone.max.range(200), '180–200');
      expect(HeartZone.values.map((z) => z.label), ['Easy', 'Steady', 'Hard', 'Very hard', 'Max']);
    });

    test('220 minus age', () => expect(estimatedMaxHeartRate(40), 180));

    test('each reading holds until the next', () {
      final h = HeartSeries.of([(0, 100), (_min, 130), (3 * _min, 150), (4 * _min, 190)]);
      final z = zoneTimes(h, 0, 4 * _min, 200);
      expect(z.of(HeartZone.easy), _min);
      expect(z.of(HeartZone.steady), 2 * _min);
      expect(z.of(HeartZone.hard), _min);
      // The last reading has no length, but it was reached.
      expect(z.of(HeartZone.max), 0);
      expect(z.top, HeartZone.max);
      expect(z.mostly, HeartZone.steady);
      expect(z.zonedMs, 4 * _min);
      expect(z.restingMs, 0);
    });

    test('a gap in the watch data is not counted, only the capped hold before it', () {
      final h = HeartSeries.of([(0, 150), (20 * _min, 150), (21 * _min, 80), (22 * _min, 80)]);
      final z = zoneTimes(h, 0, 22 * _min, 200);
      expect(z.of(HeartZone.hard), zoneSampleCapMs + _min);
      expect(z.restingMs, _min);
      expect(z.totalMs, zoneSampleCapMs + 2 * _min);
      // A tighter cap counts less.
      expect(zoneTimes(h, 0, 22 * _min, 200, capMs: _min).of(HeartZone.hard), 2 * _min);
    });

    test('exactly the cap still counts in full', () {
      final h = HeartSeries.of([(0, 150), (zoneSampleCapMs, 150)]);
      expect(zoneTimes(h, 0, zoneSampleCapMs, 200).of(HeartZone.hard), zoneSampleCapMs);
    });

    test('clipped to the stretch: a reading just before it counts for the part inside', () {
      final h = HeartSeries.of([(0, 170), (2 * _min, 130), (4 * _min, 130)]);
      // From the middle of the first reading's hold to the middle of the second's.
      final z = zoneTimes(h, _min, 3 * _min, 200);
      expect(z.of(HeartZone.veryHard), _min);
      expect(z.of(HeartZone.steady), _min);
      // The top zone is what a reading inside the stretch showed.
      expect(z.top, HeartZone.steady);
      // Nothing after the stretch, nothing before it.
      expect(zoneTimes(h, 5 * _min, 9 * _min, 200).isEmpty, isTrue);
      expect(zoneTimes(h, -9 * _min, -_min, 200).isEmpty, isTrue);
    });

    test('per run: the runs of a day add up to the day', () {
      final h = HeartSeries.of([for (int i = 0; i <= 60; i++) (i * 30000, 90 + i * 2)]);
      final day = zoneTimes(h, 0, 30 * _min, 180);
      final a = zoneTimes(h, 0, 12 * _min, 180), b = zoneTimes(h, 12 * _min, 30 * _min, 180);
      for (final zone in HeartZone.values) {
        expect(a.of(zone) + b.of(zone), day.of(zone), reason: zone.label);
      }
      expect(a.restingMs + b.restingMs, day.restingMs);
      expect(day.totalMs, 30 * _min);
    });

    test('readings in any order, repeated or impossible, count as sorted ones', () {
      final sorted = HeartSeries.of([(0, 100), (_min, 150), (2 * _min, 170), (3 * _min, 120)]);
      final messy = HeartSeries.of([(3 * _min, 120), (_min, 150), (0, 100), (_min, 150), (90000, 400), (2 * _min, 170)]);
      final a = zoneTimes(sorted, 0, 3 * _min, 200), b = zoneTimes(messy, 0, 3 * _min, 200);
      expect(b.ms, a.ms);
      expect(b.restingMs, a.restingMs);
      expect(b.top, a.top);
    });

    test('nothing to count', () {
      expect(zoneTimes(HeartSeries.empty, 0, _min, 200).isEmpty, isTrue);
      final one = HeartSeries.of([(0, 150)]);
      expect(zoneTimes(one, 0, _min, 200).isEmpty, isTrue);
      expect(zoneTimes(one, 0, _min, 200).top, HeartZone.hard);
      final two = HeartSeries.of([(0, 150), (_min, 150)]);
      expect(zoneTimes(two, _min, 0, 200).isEmpty, isTrue, reason: 'a backwards stretch');
      expect(zoneTimes(two, 0, _min, 0).isEmpty, isTrue, reason: 'no maximum');
      expect(ZoneTimes.none.mostly, isNull);
      expect(ZoneTimes.none.top, isNull);
    });

    test('words for a screen reader', () {
      expect(formatDurationWords(20000), 'under a minute');
      expect(formatDurationWords(_min), '1 minute');
      expect(formatDurationWords(65 * _min), '1 hour 5 minutes');
      expect(formatDurationWords(120 * _min), '2 hours');
    });
  });

  group('the maximum heart rate setting', () {
    test('unset by default; a typed maximum wins over an age; both are stored on their own keys', () async {
      SharedPreferences.setMockInitialValues({'healthEnabled': true});
      final settings = AppSettings();
      await settings.load();
      expect((settings.heartMax, settings.heartMaxEstimated), (null, false));
      await settings.setHeartAge(40);
      expect((settings.heartMax, settings.heartMaxEstimated), (180, true));
      await settings.setHeartMaxBpm(191);
      expect((settings.heartMax, settings.heartMaxEstimated), (191, false));
      final prefs = await SharedPreferences.getInstance();
      expect((prefs.getInt('heartMaxBpm'), prefs.getInt('heartAge')), (191, 40));
      final again = AppSettings();
      await again.load();
      expect(again.heartMax, 191);
      await again.setHeartMaxBpm(null);
      expect((again.heartMax, again.heartMaxEstimated), (180, true));
      await again.setHeartAge(null);
      expect(again.heartMax, isNull);
      expect(prefs.containsKey('heartMaxBpm') || prefs.containsKey('heartAge'), isFalse);
    });

    Finder row() => find.text('Maximum heart rate');

    Future<s.TestApp> open(WidgetTester tester, {Map<String, Object> prefs = const {}, double textScale = 1, Size? size}) async {
      s.usePhoneSize(tester, size: size ?? const Size(412, 892), textScale: textScale);
      final app = await s.makeTestApp(tester, prefs: prefs);
      usePhone(fakePhone(manufacturer: 'Google'));
      await s.pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      return app;
    }

    Future<void> answer(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.tap(find.text('OK'));
      await s.settle(tester);
    }

    Future<void> openSheet(WidgetTester tester) async {
      await s.reveal(tester, row());
      await tester.tap(row());
      await s.settle(tester);
    }

    testWidgets('only there while the health link is on', (tester) async {
      final app = await open(tester);
      await s.reveal(tester, find.text('Health Connect'));
      expect(row(), findsNothing);
      await tester.runAsync(() => app.settings.setHealthEnabled(true));
      await tester.pump();
      await s.reveal(tester, row());
      expect(find.textContaining('Not set. With it'), findsOneWidget);
    });

    testWidgets('a maximum typed in, nonsense refused, an age estimated, cleared', (tester) async {
      final app = await open(tester, prefs: {'healthEnabled': true});
      await openSheet(tester);
      await tester.tap(find.text('Enter my maximum'));
      await s.settle(tester);
      await answer(tester, '400');
      expect(app.settings.heartMax, isNull);
      expect(find.text('Enter a number from 120 to 230.'), findsOneWidget);

      await openSheet(tester);
      await tester.tap(find.text('Enter my maximum'));
      await s.settle(tester);
      await answer(tester, '188');
      expect(app.settings.heartMaxBpm, 188);
      expect(find.text('188 bpm'), findsOneWidget);

      // Estimating from age drops the typed number: the skier chose the estimate.
      await openSheet(tester);
      await tester.tap(find.text('Estimate from my age'));
      await s.settle(tester);
      await answer(tester, '35');
      expect((app.settings.heartMax, app.settings.heartMaxEstimated), (185, true));
      expect(find.text('185 bpm, estimated from age 35'), findsOneWidget);

      await openSheet(tester);
      await tester.tap(find.text('Clear maximum heart rate'));
      await s.settle(tester);
      expect(app.settings.heartMax, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('fits a small phone with large text', (tester) async {
      await open(tester, prefs: {'healthEnabled': true, 'heartAge': 41}, size: const Size(320, 568), textScale: 1.3);
      await openSheet(tester);
      expect(find.text('179 bpm, estimated from age 41'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('the Day screen', () {
    Future<(ShotApp, DayAnalysis)> showDay(WidgetTester tester, {int? max, int? age, Size size = const Size(412, 892), double textScale = 1}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await makeTrackApp(tester, fonts: false);
      final day = named(syntheticDay());
      final a = app.app;
      // Calm on lifts, hard on the runs, harder each run.
      final runs = [for (final g in day.sessions.first.segments) if (g.type == SegmentType.run) g];
      final samples = <(int, num)>[];
      for (final p in day.sessions.first.points) {
        final run = runs.indexWhere((r) => p.t >= r.startTime && p.t <= r.endTime);
        samples.add((p.t, run < 0 ? 100 : 140 + run * 12));
      }
      final dir = Directory.systemTemp.createTempSync('ski-zones-');
      addTearDown(() => dir.deleteSync(recursive: true));
      useApp(App.forTesting(a.settings, a.db, a.tracking, a.friends, a.tiles, a.downloader, a.pistes,
          health: HealthService(dir, backend: _Watch(samples), enabled: true)));
      await tester.runAsync(() async {
        await a.settings.setHealthEnabled(true);
        if (max != null) await a.settings.setHeartMaxBpm(max);
        if (age != null) await a.settings.setHeartAge(age);
      });
      app.tracking.day = day;
      await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: DayScreen(key: UniqueKey(), day: day.day))));
      await s.settle(tester);
      await tester.pump();
      return (app, day);
    }

    testWidgets('without a maximum: as before, plus one line that leads to it', (tester) async {
      await showDay(tester);
      expect(find.byType(HeartRateCard), findsOneWidget);
      expect(find.byType(HeartZonesView), findsNothing);
      final invite = find.text('Add your maximum heart rate to see time in zones');
      await tester.ensureVisible(invite);
      await tester.pump();
      await tester.tap(invite);
      await s.settle(tester);
      expect(find.text('Estimate from my age'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('with a maximum: time in each zone, read out in words', (tester) async {
      final (_, day) = await showDay(tester, age: 30);
      expect(find.byType(HeartZonesView), findsOneWidget);
      expect(find.text('Add your maximum heart rate to see time in zones'), findsNothing);
      for (final z in HeartZone.values) {
        expect(find.descendant(of: find.byType(HeartZonesView), matching: find.text(z.label)), findsOneWidget);
      }
      // 190 max: lifts at 100 are Easy, the runs climb from Hard to Max.
      final a = day.sessions.first;
      final h = testApp.health.dayOf(day.day);
      final z = zoneTimes(h, a.stats.firstTime, a.stats.lastTime, 190);
      expect(z.of(HeartZone.easy), greaterThan(0));
      expect(z.of(HeartZone.max), greaterThan(0));
      expect(find.bySemanticsLabel(RegExp(r'^Time in heart-rate zones: Max \d+ minutes?, Very hard .*Easy .*'
          r'From a maximum of 190 bpm, estimated from age 30\.$')), findsOneWidget);
      expect(find.textContaining('estimated from age 30'), findsOneWidget);

      // A run names the top zone it reached.
      final run = find.descendant(of: find.byType(RunCard), matching: find.text('Léo Lacroix'));
      await tester.ensureVisible(run);
      await tester.pump();
      await tester.tap(run);
      await s.settle(tester);
      expect(find.bySemanticsLabel(RegExp(r'^Top zone (Max|Very hard)$')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a typed maximum is not called an estimate', (tester) async {
      await showDay(tester, max: 201, age: 30);
      expect(find.textContaining('From a maximum of 201 bpm'), findsOneWidget);
      expect(find.descendant(of: find.byType(HeartZonesView), matching: find.textContaining('estimated')), findsNothing);
    });

    testWidgets('fits 320 wide with large text', (tester) async {
      await showDay(tester, max: 186, size: const Size(320, 568), textScale: 1.3);
      await tester.ensureVisible(find.byType(HeartZonesView));
      await tester.pump();
      expect(find.byType(HeartZonesView), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

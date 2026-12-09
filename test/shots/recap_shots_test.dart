// The pictures of a day and a trip that get shared, in every format and look,
// and the days that stretch them: a tiny morning, 25 runs, miles and huge
// numbers, no piste names, no records, a long place name.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/day_profile.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/map_way.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/season.dart';
import 'package:skitracker/services/tracking_service.dart';
import 'package:skitracker/ui/day/pistes_card.dart';
import 'package:skitracker/ui/day_screen.dart';
import 'package:skitracker/ui/history/trip_panel.dart';
import 'package:skitracker/ui/share/recap_cards.dart';
import 'package:skitracker/ui/share/recap_model.dart';
import 'package:skitracker/ui/share/recap_paint.dart';

import '../support/day_fixtures.dart';
import '../support/piste_fixture.dart';
import 'support.dart';
import '../support/app_host.dart';

Future<ShotApp> _app(WidgetTester tester) async {
  final s = await makeShotApp(tester);
  s.app.pistes.setRegionForTesting('fixture', fixtureWays(), fixtureBounds);
  return s;
}

/// The card at its export size: 360 wide at 3x is 1080 pixels.
Future<void> _card(WidgetTester tester, Widget card, Size size, String name) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  await pumpShot(tester, Center(child: card));
  await shot(tester, name);
}

/// Pistes as the piste map names them, each with its colour.
List<PisteSkied> _pistes(DayProfile profile) => [
      for (final p in pistesSkied(profile, testApp.pistes.index))
        PisteSkied(p.name, p.difficulty ?? _colours[p.name], p.runs, p.lat, p.lon),
    ];

const _colours = {
  'Jerusalem': Difficulty.intermediate,
  'Biolley': Difficulty.easy,
  'Grand Lac': Difficulty.easy,
  'Pelozet': Difficulty.easy,
  'Gros Tougne': Difficulty.intermediate,
  'Petit Creux': Difficulty.novice,
  'Léo Lacroix': Difficulty.advanced,
  'Combe de Caron': Difficulty.expert,
};

DayRecap _recap(DayAnalysis day,
    {String? place = 'Les Menuires', int? tripDay = 4, List<RecapRecord>? records, DayStats? stats, bool colours = true}) {
  final profile = DayProfile.of(day.sessions);
  return DayRecap(
    date: DateTime(2026, 12, 10),
    stats: stats ?? day.stats,
    profile: profile,
    place: place,
    tripDay: tripDay,
    records: records ??
        const [RecapRecord(RecordScope.season, RecordKind.vertical), RecapRecord(RecordScope.trip, RecordKind.topSpeed)],
    pistes: colours ? _pistes(profile) : pistesSkied(profile, testApp.pistes.index),
  );
}

void main() {
  testWidgets('day recap: every format and look', (tester) async {
    await _app(tester);
    final recap = _recap(named(syntheticDayAnalysis()));
    for (final f in RecapFormat.values) {
      for (final st in RecapStyle.values) {
        await _card(tester, DayRecapCard(recap: recap, format: f, style: st), f.size, 'recap_${f.name}_${st.name}');
      }
    }
    // The trace drawn as one glowing colour instead of by speed.
    for (final st in RecapStyle.values) {
      await _card(tester, DayRecapCard(recap: recap, style: st, ink: TraceInk.glow), RecapFormat.portrait.size,
          'recap_portrait_${st.name}_glow');
    }
  }, skip: skipShots != null);

  testWidgets('day recap: each big number', (tester) async {
    await _app(tester);
    final recap = _recap(named(syntheticDayAnalysis()));
    for (final h in RecapHero.values) {
      await _card(tester, DayRecapCard(recap: recap, hero: h), RecapFormat.portrait.size, 'recap_hero_${h.name}');
    }
  }, skip: skipShots != null);

  testWidgets('day recap: tiny, long, huge in miles, nothing known', (tester) async {
    await _app(tester);
    // One lift, one run, no piste names, first day: nothing to beat.
    final tiny = _recap(tinyDay(), place: null, tripDay: null, records: const []);
    for (final f in RecapFormat.values) {
      await _card(tester, DayRecapCard(recap: tiny, format: f), f.size, 'recap_tiny_${f.name}');
    }
    // 25 runs.
    final long = _recap(named(longDay(6)), records: const [RecapRecord(RecordScope.ever, RecordKind.runs)]);
    for (final f in RecapFormat.values) {
      await _card(tester, DayRecapCard(recap: long, format: f), f.size, 'recap_long_${f.name}');
    }
    await _card(tester, DayRecapCard(recap: long, style: RecapStyle.snow, format: RecapFormat.story), RecapFormat.story.size,
        'recap_long_story_snow');

    // Miles, and numbers as big as they come, under a long name.
    useMiles = true;
    addTearDown(() => useMiles = false);
    final s = longDay(6).stats;
    final huge = DayStats(
      topSpeed: 118 / 3.6,
      verticalDescentM: 25480,
      skiDistanceM: 168000,
      runCount: 112,
      liftCount: 108,
      skiMs: s.skiMs,
      liftMs: s.liftMs,
      idleMs: s.idleMs,
      maxAltitudeM: 3842,
      minAltitudeM: 1300,
      firstTime: s.firstTime,
      lastTime: s.lastTime,
      pointCount: s.pointCount,
    );
    final big = _recap(named(longDay(6)),
        stats: huge, place: 'Saint-Martin-de-Belleville – Les Menuires – Val Thorens', tripDay: 12);
    for (final f in RecapFormat.values) {
      for (final h in [RecapHero.vertical, RecapHero.distance]) {
        await _card(tester, DayRecapCard(recap: big, format: f, hero: h), f.size, 'recap_huge_${f.name}_${h.name}');
      }
    }
    await _card(tester, DayRecapCard(recap: big, hero: RecapHero.topSpeed, style: RecapStyle.snow), RecapFormat.portrait.size,
        'recap_huge_portrait_speed_snow');
  }, skip: skipShots != null);

  testWidgets('trip recap: every format and look', (tester) async {
    await _app(tester);
    final start = DateTime(2026, 12, 5);
    final sizes = [0.62, 0.48, 0.85, 0.0, 0.40, 0.55];
    final days = <TripRecapDay>[];
    for (int i = 0; i < sizes.length; i++) {
      if (sizes[i] == 0) continue;
      final a = named(dayOn(start.add(Duration(days: i)), seed: 3 + i));
      days.add(TripRecapDay(a.day, statsOf(sizes[i], top: 20 + i * 1.3), DayProfile.of(a.sessions)));
    }
    final trip = Trip([for (final d in days) DayEntry(d.day, d.stats)], current: true);
    final recap = TripRecap(
      trip: trip,
      days: days,
      place: 'Les 3 Vallées',
      pistes: [for (final p in tripPistes([for (final d in days) d.profile!], testApp.pistes.index)) PisteSkied(p.name, _colours[p.name], p.runs, p.lat, p.lon)],
      fastest: fastestOfTrip(days),
      records: [TripRecord(const RecapRecord(RecordScope.season, RecordKind.vertical), days[2].day, days[2].stats.verticalDescentM)],
    );
    for (final f in RecapFormat.values) {
      for (final st in RecapStyle.values) {
        await _card(tester, TripRecapCard(recap: recap, format: f, style: st), f.size, 'trip_${f.name}_${st.name}');
      }
    }
    // A fortnight: two rows of days.
    final more = <TripRecapDay>[];
    for (int i = 0; i < 13; i++) {
      final a = named(dayOn(start.add(Duration(days: i)), seed: 3 + i % 6));
      more.add(TripRecapDay(a.day, statsOf(0.2 + (i * 37 % 10) / 12, top: 18 + i % 7), DayProfile.of(a.sessions)));
    }
    final long = TripRecap(
      trip: Trip([for (final d in more) DayEntry(d.day, d.stats)], current: false),
      days: more,
      fastest: fastestOfTrip(more),
    );
    for (final f in RecapFormat.values) {
      await _card(tester, TripRecapCard(recap: long, format: f), f.size, 'trip_long_${f.name}');
    }
  }, skip: skipShots != null);

  testWidgets('share sheet over the day', (tester) async {
    shotPhone(tester);
    final s = await _app(tester);
    final day = named(syntheticDayAnalysis());
    s.tracking.day = day;
    await pumpShot(tester, DayScreen(day: day.day));
    await tester.tap(find.byTooltip('Share a picture of this day'));
    await shot(tester, 'recap_sheet');
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -600));
    await shot(tester, 'recap_sheet_controls');
    await tester.tap(find.text('Story'));
    await tester.tap(find.text('Snow'));
    await tester.drag(find.byType(Scrollable).last, const Offset(0, 900));
    await shot(tester, 'recap_sheet_story_snow');
  }, skip: skipShots != null);
}

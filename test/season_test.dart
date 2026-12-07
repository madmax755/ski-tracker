import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/season.dart';
import 'package:skitracker/ui/history/trip_panel.dart';

DayEntry day(int key, {int runs = 5, double vert = 3000, double dist = 15000, double top = 20, double alt = 2800}) => DayEntry(
      key,
      DayStats(
        runCount: runs,
        liftCount: runs,
        verticalDescentM: vert,
        skiDistanceM: dist,
        topSpeed: top,
        maxAltitudeM: alt,
        skiMs: 3600000,
        pointCount: 100,
      ),
    );

void main() {
  test('a season runs July to June and is named after both years', () {
    expect(seasonOfDay(20260701), 2026);
    expect(seasonOfDay(20261231), 2026);
    expect(seasonOfDay(20270101), 2026);
    expect(seasonOfDay(20270630), 2026);
    expect(seasonOfDay(20260630), 2025);
    expect(seasonLabel(2026), '2026/27');
    expect(seasonLabel(1999), '1999/00');
    expect(seasonLabel(2009), '2009/10');
  });

  test('day of season counts from 1 July, across New Year and leap days', () {
    expect(dayOfSeason(20260701), 0);
    expect(dayOfSeason(20260702), 1);
    expect(dayOfSeason(20261231), 183);
    expect(dayOfSeason(20270101), 184);
    expect(dayOfSeason(20270630), 364);
    // 2027/28 contains 29 February 2028.
    expect(dayOfSeason(20280630), 365);
  });

  test('seasons are grouped newest first with their totals', () {
    final seasons = groupSeasons([
      day(20260214, runs: 8, vert: 5000, dist: 25000, top: 24),
      day(20261205, runs: 6, vert: 4000, dist: 20000, top: 22),
      day(20251220, runs: 4, vert: 2000, dist: 9000, top: 18),
      day(20261128, runs: 5, vert: 3000, dist: 14000, top: 26, alt: 3100),
    ]);
    expect(seasons.map((s) => s.startYear), [2026, 2025]);
    expect(seasons[0].label, '2026/27');
    expect(seasons[0].days.map((d) => d.day), [20261205, 20261128]);
    expect(seasons[1].days.map((d) => d.day), [20260214, 20251220]);
    final t = seasons[0].totals;
    expect(t.days, 2);
    expect(t.runs, 11);
    expect(t.lifts, 11);
    expect(t.verticalM, 7000);
    expect(t.distanceM, 34000);
    expect(t.topSpeed, 26);
    expect(t.maxAltitudeM, 3100);
    expect(t.skiMs, 7200000);
    expect(seasons[1].totals.verticalM, 7000);
    expect(groupSeasons(const []), isEmpty);
  });

  test('a day without a run is listed but is not a ski day', () {
    final walk = DayEntry(20261201, const DayStats(pointCount: 300, maxAltitudeM: 1800, minAltitudeM: 1790));
    final season = groupSeasons([walk, day(20261205)]).single;
    expect(season.days.length, 2);
    expect(season.totals.days, 1);
    expect(personalRecords([walk]), isEmpty);
    expect(SeasonTotals.of(const []).isEmpty, isTrue);
    expect(season.totals.isEmpty, isFalse);
  });

  test('months are grouped newest first and know their length', () {
    final months = groupMonths([day(20260214), day(20261205), day(20260215), day(20261203), day(20280229)]);
    expect(months.map((m) => (m.year, m.month)), [(2028, 2), (2026, 12), (2026, 2)]);
    expect(months[1].days.map((d) => d.day), [20261205, 20261203]);
    expect(months[1].totals.days, 2);
    expect(months[0].length, 29);
    expect(months[1].length, 31);
    expect(months[2].length, 28);
  });

  test('cumulative vertical runs oldest to newest', () {
    final season = groupSeasons([day(20261205, vert: 4000), day(20261128, vert: 3000), day(20270110, vert: 1000)]).single;
    final c = season.cumulativeVertical;
    expect(c.map((p) => p.verticalM), [3000, 7000, 8000]);
    expect(c.map((p) => p.dayOfSeason), [dayOfSeason(20261128), dayOfSeason(20261205), dayOfSeason(20270110)]);
  });

  group('season comparison', () {
    final seasons = groupSeasons([
      day(20261205, vert: 4000),
      day(20261128, vert: 3000),
      // Last season: two days before 5 December, two after.
      day(20251129, vert: 2500),
      day(20251204, vert: 1500),
      day(20251220, vert: 6000),
      day(20260214, vert: 7000),
    ]);

    test('a season in progress is measured against the same date last season', () {
      final c = compareSeasons(seasons[0], seasons[1], asOfDay: 20261205)!;
      expect(c.previous.startYear, 2025);
      expect(c.wholeSeason, isFalse);
      expect(c.previousToDate.days, 2);
      expect(c.previousToDate.verticalM, 4000);
      // The day itself counts.
      final onTheDay = compareSeasons(seasons[0], seasons[1], asOfDay: 20261220)!;
      expect(onTheDay.previousToDate.days, 3);
    });

    test('before last season had started there is nothing to date', () {
      final c = compareSeasons(seasons[0], seasons[1], asOfDay: 20261120)!;
      expect(c.previousToDate.days, 0);
      expect(c.previousToDate.isEmpty, isTrue);
      expect(c.previous.totals.days, 4);
    });

    test('a finished season is compared as a whole', () {
      final c = compareSeasons(seasons[0], seasons[1], asOfDay: 20270801)!;
      expect(c.wholeSeason, isTrue);
      expect(c.previousToDate.days, 4);
      expect(c.previousToDate.verticalM, 17000);
    });

    test('no previous season, no comparison', () {
      expect(compareSeasons(seasons[1], null, asOfDay: 20261205), isNull);
      expect(compareSeasons(seasons[0], Season(2025, const []), asOfDay: 20261205), isNull);
    });
  });

  test('personal records name the best day of each kind; ties go to the earlier day', () {
    final records = personalRecords([
      day(20261205, runs: 9, vert: 5000, dist: 20000, top: 22),
      day(20260214, runs: 12, vert: 5000, dist: 31000, top: 21),
      day(20251220, runs: 4, vert: 2000, dist: 9000, top: 27.5),
    ]);
    final by = {for (final r in records) r.kind: r};
    expect(by.keys, RecordKind.values);
    expect(by[RecordKind.vertical]!.value, 5000);
    expect(by[RecordKind.vertical]!.day, 20260214);
    expect(by[RecordKind.topSpeed]!.day, 20251220);
    expect(by[RecordKind.topSpeed]!.value, 27.5);
    expect(by[RecordKind.runs]!.day, 20260214);
    expect(by[RecordKind.runs]!.value, 12);
    expect(by[RecordKind.distance]!.day, 20260214);
    expect(personalRecords(const []), isEmpty);
  });

  group('trip', () {
    test('ski days with a rest day between still make one trip', () {
      final t = latestTrip([
        day(20261207),
        day(20261205),
        day(20261204),
        // Three days off: the weekend before is another trip.
        day(20261130),
        day(20261129),
      ], today: 20261208)!;
      expect([for (final e in t.days) e.day], [20261204, 20261205, 20261207]);
      expect(t.span, 4);
      expect(t.current, isTrue);
      expect(t.totals.days, 3);
      expect(tripRange(t), '4–7 DEC');
    });

    test('a test walk does not count, nor does a lone day', () {
      expect(latestTrip([day(20261205)], today: 20261205), isNull);
      // The walk on the 6th is no ski day, so the 5th stands alone.
      expect(latestTrip([day(20261206, runs: 0), day(20261205), day(20261201)], today: 20261206), isNull);
    });

    test('a trip that ended a while ago is the last one, not this one', () {
      final t = latestTrip([day(20260215), day(20260214)], today: 20260301)!;
      expect(t.current, isFalse);
      expect(tripRange(t), '14–15 FEB');
    });

    test('across a month end, and kept to the last two weeks', () {
      expect(tripRange(latestTrip([day(20261201), day(20261130)], today: 20261201)!), '30 NOV – 1 DEC');
      final daily = [for (int d = 1; d <= 25; d++) day(20270100 + d)];
      final t = latestTrip(daily, today: 20270125)!;
      expect(t.days.first.day, 20270112);
      expect(t.span, 14);
    });
  });
}

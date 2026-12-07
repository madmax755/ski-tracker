import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/route_places.dart';
import 'package:skitracker/core/season.dart';
import 'package:skitracker/ui/history/trip_panel.dart';
import 'package:skitracker/ui/share/recap_model.dart';

import 'support/day_fixtures.dart';

DayEntry _day(int key, double size, {double top = 20}) => DayEntry(key, statsOf(size, top: top));

void main() {
  group('records', () {
    test('a day better than every day before it in its trip, its season, or ever', () {
      // A season and a half before, an early day of this season, then four days of this trip.
      final history = [
        for (final (d, size) in const [(20251220, 0.9), (20251221, 0.3), (20260214, 0.5), (20260215, 0.4), (20260216, 0.2)])
          _day(d, size, top: 30),
        _day(20261115, 0.1, top: 28),
        for (final (d, size) in const [(20261201, 0.3), (20261202, 0.4), (20261203, 0.2), (20261204, 0.35)]) _day(d, size),
      ];
      // Most vertical of the season, not ever; top speed of the trip only.
      final records = recordsOf(20261205, statsOf(0.6, top: 25), history, max: 9);
      expect(records.first, const RecapRecord(RecordScope.season, RecordKind.vertical));
      expect(records.last, const RecapRecord(RecordScope.trip, RecordKind.topSpeed));
      expect(recordsOf(20261205, statsOf(0.6, top: 25), history), hasLength(2));
      expect(records.first.text, 'SEASON BEST · VERTICAL');
      expect(recordsOf(20261205, statsOf(0.95, top: 31), history).first, const RecapRecord(RecordScope.ever, RecordKind.vertical));
    });

    test('nothing to beat: no records; equal is not better; later days do not count', () {
      expect(recordsOf(20261205, statsOf(0.6), const []), isEmpty);
      // The first day of a trip is not the best of it.
      expect(recordsOf(20261205, statsOf(0.6), [_day(20261120, 0.2)]), isEmpty);
      final level = [for (final d in [20261201, 20261202, 20261203, 20261204]) _day(d, 0.5)];
      expect(recordsOf(20261205, statsOf(0.5), level), isEmpty);
      expect(recordsOf(20261202, statsOf(0.6), [_day(20261201, 0.5), _day(20261203, 0.9)]),
          contains(const RecapRecord(RecordScope.trip, RecordKind.vertical)));
    });

    test('which day of a trip', () {
      final history = [_day(20261201, 0.3), _day(20261202, 0.3), _day(20261204, 0.3), _day(20261120, 0.3)];
      expect(tripDayOf(20261204, history), 3);
      expect(tripDayOf(20261201, history), isNull);
      expect(tripDayOf(20261120, history), isNull);
    });

    test('a trip\'s records name the day they were set', () {
      final before = [for (final d in [20261110, 20261111, 20261112]) _day(d, 0.5, top: 30)];
      final trip = Trip([_day(20261201, 0.4), _day(20261202, 0.8), _day(20261203, 0.3)], current: true);
      final records = tripRecords(trip, [...before, ...trip.days]);
      expect(records.first.record, const RecapRecord(RecordScope.season, RecordKind.vertical));
      expect(records.first.day, 20261202);
      expect(records.first.value, statsOf(0.8).verticalDescentM);
    });
  });

  test('the hero first, a record next, the rest in order; units follow the setting', () {
    final s = statsOf(0.5, top: 25);
    List<String> labels(RecapHero hero, [List<RecapRecord> r = const []]) => [
          for (final f in recapFigures(
              hero: hero,
              verticalM: s.verticalDescentM,
              distanceM: s.skiDistanceM,
              topSpeed: s.topSpeed,
              runs: s.runCount,
              highestM: s.maxAltitudeM,
              records: r))
            f.label,
        ];
    expect(labels(RecapHero.vertical), ['Vertical', 'Runs', 'Distance', 'Top speed', 'Highest']);
    expect(labels(RecapHero.runs), ['Runs', 'Vertical', 'Distance', 'Top speed', 'Highest']);
    expect(labels(RecapHero.vertical, const [RecapRecord(RecordScope.trip, RecordKind.topSpeed)]),
        ['Vertical', 'Top speed', 'Runs', 'Distance', 'Highest']);
    useMiles = true;
    addTearDown(() => useMiles = false);
    final f = recapFigures(hero: RecapHero.distance, verticalM: 0, distanceM: 160934.4, topSpeed: 0, runs: 0).first;
    expect((f.value, f.unit), ('100', 'mi'));
  });

  test('the village nearest the bottom of the day, within reach', () {
    const places = [
      MapPlace('Les Menuires', PlaceKind.village, 45.3238, 6.5386),
      MapPlace('Val Thorens', PlaceKind.village, 45.2980, 6.5800),
      MapPlace('Chez Pépé Nicolas', PlaceKind.food, 45.3250, 6.5400),
    ];
    expect(nearestVillage(places, 45.3250, 6.5400), 'Les Menuires');
    expect(nearestVillage(places, 45.2990, 6.5790), 'Val Thorens');
    expect(nearestVillage(places, 45.60, 6.90), isNull);
  });

  test('formats are 1080 wide at 3x, in the ratios feeds and stories use', () {
    expect(RecapFormat.portrait.size * 3, const Size(1080, 1350));
    expect(RecapFormat.story.size * 3, const Size(1080, 1920));
    expect(RecapFormat.square.size * 3, const Size(1080, 1080));
    expect(RecapFormat.parse('nonsense'), RecapFormat.portrait);
    expect(RecapStyle.parse('snow'), RecapStyle.snow);
    expect(RecapHero.parse(null), RecapHero.vertical);
  });
}

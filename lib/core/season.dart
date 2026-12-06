/// Season totals, comparisons and personal records for the History screen.
/// Pure Dart: everything is derived from the per-day [DayStats].
library;

import 'dart:math' as math;

import 'motion_classifier.dart';

/// One recorded day and its totals.
class DayEntry {
  /// Local calendar day as yyyymmdd.
  final int day;
  final DayStats stats;
  const DayEntry(this.day, this.stats);

  int get year => day ~/ 10000;
  int get month => (day ~/ 100) % 100;
  int get dayOfMonth => day % 100;

  /// A day only counts as a ski day once a run was detected: a test walk
  /// around the village should not inflate "days this season".
  bool get isSkiDay => stats.runCount > 0;
}

/// First month of a season. Northern-hemisphere seasons run July to June, so
/// a winter that spans New Year stays in one piece.
const int seasonStartMonth = 7;

/// The season a day belongs to, identified by the year it starts in.
int seasonOfDay(int dayKey) {
  final year = dayKey ~/ 10000;
  final month = (dayKey ~/ 100) % 100;
  return month >= seasonStartMonth ? year : year - 1;
}

/// "2026/27".
String seasonLabel(int startYear) => '$startYear/${((startYear + 1) % 100).toString().padLeft(2, '0')}';

/// Days since the season's 1 July (0-based), for "same point last season".
int dayOfSeason(int dayKey) {
  final date = DateTime.utc(dayKey ~/ 10000, (dayKey ~/ 100) % 100, dayKey % 100);
  return date.difference(DateTime.utc(seasonOfDay(dayKey), seasonStartMonth, 1)).inDays;
}

/// Sums over a set of days.
class SeasonTotals {
  /// Days with at least one run.
  final int days;
  final int runs;
  final int lifts;
  final double verticalM;
  final double distanceM;
  final double topSpeed;
  final double maxAltitudeM;
  final int skiMs;

  const SeasonTotals({
    this.days = 0,
    this.runs = 0,
    this.lifts = 0,
    this.verticalM = 0,
    this.distanceM = 0,
    this.topSpeed = 0,
    this.maxAltitudeM = 0,
    this.skiMs = 0,
  });

  static const empty = SeasonTotals();

  factory SeasonTotals.of(Iterable<DayEntry> entries) {
    int days = 0, runs = 0, lifts = 0, skiMs = 0;
    double vert = 0, dist = 0, top = 0, maxAlt = 0;
    for (final e in entries) {
      final s = e.stats;
      if (e.isSkiDay) days++;
      runs += s.runCount;
      lifts += s.liftCount;
      skiMs += s.skiMs;
      vert += s.verticalDescentM;
      dist += s.skiDistanceM;
      top = math.max(top, s.topSpeed);
      if (!s.isEmpty) maxAlt = math.max(maxAlt, s.maxAltitudeM);
    }
    return SeasonTotals(
      days: days,
      runs: runs,
      lifts: lifts,
      verticalM: vert,
      distanceM: dist,
      topSpeed: top,
      maxAltitudeM: maxAlt,
      skiMs: skiMs,
    );
  }

  bool get isEmpty => days == 0 && runs == 0;
}

/// The days of one season, newest first.
class Season {
  final int startYear;
  final List<DayEntry> days;
  final SeasonTotals totals;
  Season(this.startYear, this.days) : totals = SeasonTotals.of(days);

  String get label => seasonLabel(startYear);

  /// Running total of vertical through the season, oldest day first: one
  /// point per recorded day as (day of season, metres so far).
  List<({int dayOfSeason, double verticalM})> get cumulativeVertical {
    final out = <({int dayOfSeason, double verticalM})>[];
    double sum = 0;
    for (final e in days.reversed) {
      sum += e.stats.verticalDescentM;
      out.add((dayOfSeason: dayOfSeason(e.day), verticalM: sum));
    }
    return out;
  }
}

/// Split days into seasons, newest season first, days newest first.
List<Season> groupSeasons(Iterable<DayEntry> entries) {
  final sorted = entries.toList()..sort((a, b) => b.day.compareTo(a.day));
  final bySeason = <int, List<DayEntry>>{};
  for (final e in sorted) {
    (bySeason[seasonOfDay(e.day)] ??= []).add(e);
  }
  final years = bySeason.keys.toList()..sort((a, b) => b.compareTo(a));
  return [for (final y in years) Season(y, bySeason[y]!)];
}

/// The days of one calendar month, newest first.
class MonthGroup {
  final int year;
  final int month;
  final List<DayEntry> days;
  final SeasonTotals totals;
  MonthGroup(this.year, this.month, this.days) : totals = SeasonTotals.of(days);

  /// Number of days in this calendar month.
  int get length => DateTime.utc(year, month + 1, 0).day;
}

/// Split days into calendar months, newest first.
List<MonthGroup> groupMonths(Iterable<DayEntry> entries) {
  final sorted = entries.toList()..sort((a, b) => b.day.compareTo(a.day));
  final out = <MonthGroup>[];
  List<DayEntry> current = [];
  int key = -1;
  void flush() {
    if (current.isNotEmpty) out.add(MonthGroup(key ~/ 100, key % 100, current));
  }

  for (final e in sorted) {
    final k = e.day ~/ 100;
    if (k != key) {
      flush();
      key = k;
      current = [];
    }
    current.add(e);
  }
  flush();
  return out;
}

/// How a season stands against the one before it.
class SeasonComparison {
  final Season previous;

  /// The previous season's totals up to the same day of the season as the
  /// comparison date: in January this is "where I was last January", which is
  /// the fair thing to measure a season in progress against.
  final SeasonTotals previousToDate;

  /// Whether the comparison is against the whole previous season (the current
  /// one is over, or the date is past the previous season's last day).
  final bool wholeSeason;

  const SeasonComparison(this.previous, this.previousToDate, {required this.wholeSeason});
}

/// Compare [current] with [previous] as of the calendar day [asOfDay]
/// (normally today). Null when there is nothing to compare with.
SeasonComparison? compareSeasons(Season current, Season? previous, {required int asOfDay}) {
  if (previous == null || previous.days.isEmpty) return null;
  // A season that is not the one in progress is compared as a whole.
  final inProgress = seasonOfDay(asOfDay) == current.startYear;
  final cutoff = inProgress ? dayOfSeason(asOfDay) : 1 << 30;
  final toDate = [
    for (final e in previous.days)
      if (dayOfSeason(e.day) <= cutoff) e,
  ];
  return SeasonComparison(previous, SeasonTotals.of(toDate), wholeSeason: toDate.length == previous.days.length);
}

enum RecordKind { vertical, topSpeed, runs, distance }

/// A personal best and the day it was set.
class PersonalRecord {
  final RecordKind kind;

  /// SI units: metres, m/s, or a count.
  final double value;
  final int day;
  const PersonalRecord(this.kind, this.value, this.day);
}

double _recordValue(RecordKind kind, DayStats s) => switch (kind) {
      RecordKind.vertical => s.verticalDescentM,
      RecordKind.topSpeed => s.topSpeed,
      RecordKind.runs => s.runCount.toDouble(),
      RecordKind.distance => s.skiDistanceM,
    };

/// Best day for each [RecordKind]. Kinds with nothing to show are left out;
/// when two days tie, the earlier one keeps the record.
List<PersonalRecord> personalRecords(Iterable<DayEntry> entries) {
  final sorted = entries.where((e) => e.isSkiDay).toList()..sort((a, b) => a.day.compareTo(b.day));
  final out = <PersonalRecord>[];
  for (final kind in RecordKind.values) {
    DayEntry? best;
    double bestValue = 0;
    for (final e in sorted) {
      final v = _recordValue(kind, e.stats);
      if (v > bestValue) {
        bestValue = v;
        best = e;
      }
    }
    if (best != null) out.add(PersonalRecord(kind, bestValue, best.day));
  }
  return out;
}

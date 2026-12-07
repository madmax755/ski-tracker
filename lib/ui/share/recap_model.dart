import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/day_profile.dart';
import '../../core/format.dart';
import '../../core/geo.dart';
import '../../core/motion_classifier.dart';
import '../../core/route_places.dart';
import '../../core/season.dart';
import '../../services/app.dart';
import '../../services/offline_regions.dart';
import '../day/pistes_card.dart';
import '../history/trip_panel.dart';

/// The shape of the picture: what chats and feeds show uncropped.
enum RecapFormat {
  /// 4:5, 1080 x 1350: a feed post, and the best fit in a chat.
  portrait('Post', Size(360, 450)),

  /// 9:16, 1080 x 1920: a story. Content stays clear of the app's own bars.
  story('Story', Size(360, 640)),

  /// 1:1, 1080 x 1080.
  square('Square', Size(360, 360));

  final String label;

  /// Laid out at this size; exported at [RecapCard.pixelRatio] times it.
  final Size size;
  const RecapFormat(this.label, this.size);

  /// Room around the content. A story keeps clear of the name and progress
  /// bar at the top and the reply field at the bottom (about 180 and 250 of
  /// the 1920 pixels).
  EdgeInsets get insets => switch (this) {
        RecapFormat.portrait => const EdgeInsets.fromLTRB(24, 22, 24, 18),
        RecapFormat.story => const EdgeInsets.fromLTRB(26, 60, 26, 84),
        RecapFormat.square => const EdgeInsets.fromLTRB(22, 20, 22, 16),
      };

  static RecapFormat parse(String? name) => values.where((v) => v.name == name).firstOrNull ?? portrait;
}

/// The look of the picture.
enum RecapStyle {
  /// The app's own dark.
  night('Night'),

  /// High-key, light: snow in the sun.
  snow('Snow');

  final String label;
  const RecapStyle(this.label);

  static RecapStyle parse(String? name) => values.where((v) => v.name == name).firstOrNull ?? night;
}

/// The one big number.
enum RecapHero {
  vertical('Vertical'),
  distance('Distance'),
  topSpeed('Top speed'),
  runs('Runs');

  final String label;
  const RecapHero(this.label);

  static RecapHero parse(String? name) => values.where((v) => v.name == name).firstOrNull ?? vertical;
}

/// A number of the picture: "87.5" "km/h" "Top speed", and the record it
/// set, if any.
class RecapFigure {
  final String value;
  final String? unit;
  final String label;
  final RecordKind? kind;
  final RecapRecord? record;
  const RecapFigure(this.value, this.unit, this.label, {this.kind, this.record});

  RecapFigure withRecord(RecapRecord? r) => RecapFigure(value, unit, label, kind: kind, record: r);
}

/// The figures of a set of totals: the [hero] first, then those that set a
/// record, then the rest in a fixed order.
List<RecapFigure> recapFigures({
  required RecapHero hero,
  required double verticalM,
  required double distanceM,
  required double topSpeed,
  required int runs,
  double? highestM,
  int? skiMs,
  int? lifts,
  List<RecapRecord> records = const [],
}) {
  final byHero = {
    RecapHero.vertical: RecapFigure(formatMetres(verticalM), 'm', 'Vertical', kind: RecordKind.vertical),
    RecapHero.runs: RecapFigure('$runs', null, runs == 1 ? 'Run' : 'Runs', kind: RecordKind.runs),
    RecapHero.distance: RecapFigure(formatDistance(distanceM), distanceUnit, 'Distance', kind: RecordKind.distance),
    RecapHero.topSpeed: RecapFigure(formatSpeed(topSpeed), speedUnit, 'Top speed', kind: RecordKind.topSpeed),
  };
  final rest = [
    for (final h in const [RecapHero.vertical, RecapHero.runs, RecapHero.distance, RecapHero.topSpeed])
      if (h != hero) byHero[h]!,
    if (highestM != null && highestM > 0) RecapFigure(formatMetres(highestM), 'm', 'Highest'),
    if (skiMs != null && skiMs > 0) RecapFigure(formatDuration(skiMs), null, 'Skiing'),
    if (lifts != null) RecapFigure('$lifts', null, lifts == 1 ? 'Lift' : 'Lifts'),
  ];
  RecapFigure marked(RecapFigure f) => f.withRecord(records.where((r) => r.kind == f.kind).firstOrNull);
  final out = [for (final f in rest) marked(f)];
  // A record is news: its number comes before the others.
  final recorded = [for (final f in out) if (f.record != null) f];
  return [marked(byHero[hero]!), ...recorded, for (final f in out) if (f.record == null) f];
}

/// How far a record reaches.
enum RecordScope {
  trip('Trip best'),
  season('Season best'),
  ever('Personal best');

  final String label;
  const RecordScope(this.label);
}

/// "SEASON BEST · TOP SPEED": something the day did better than every day
/// before it within [scope].
class RecapRecord {
  final RecordScope scope;
  final RecordKind kind;
  const RecapRecord(this.scope, this.kind);

  String get kindLabel => switch (kind) {
        RecordKind.vertical => 'Vertical',
        RecordKind.topSpeed => 'Top speed',
        RecordKind.runs => 'Runs',
        RecordKind.distance => 'Distance',
      };

  String get text => '${scope.label} · $kindLabel'.toUpperCase();

  @override
  String toString() => text;

  @override
  bool operator ==(Object other) => other is RecapRecord && other.scope == scope && other.kind == kind;
  @override
  int get hashCode => Object.hash(scope, kind);
}

double _kindValue(RecordKind kind, DayStats s) => switch (kind) {
      RecordKind.vertical => s.verticalDescentM,
      RecordKind.topSpeed => s.topSpeed,
      RecordKind.runs => s.runCount.toDouble(),
      RecordKind.distance => s.skiDistanceM,
    };

/// What [day] did better than every ski day before it: across all of
/// [history], within its season, or within its trip, the widest that holds
/// for each kind, widest first, at most [max]. A scope needs a few days
/// before this one to mean anything ("best of the trip" on its first day is
/// not news). Equal is not better.
List<RecapRecord> recordsOf(int day, DayStats stats, Iterable<DayEntry> history, {int max = 2}) {
  if (stats.runCount == 0) return const [];
  final before = [for (final e in history) if (e.isSkiDay && e.day < day) e];
  final trip = latestTrip([...before, DayEntry(day, stats)], today: day);
  final inTrip = trip == null || trip.last != day ? const <DayEntry>[] : trip.days.where((e) => e.day != day).toList();
  final inSeason = [for (final e in before) if (seasonOfDay(e.day) == seasonOfDay(day)) e];
  final scopes = [
    (RecordScope.ever, before, 5),
    (RecordScope.season, inSeason, 3),
    (RecordScope.trip, inTrip, 1),
  ];
  final out = <RecapRecord>[];
  for (final kind in const [RecordKind.vertical, RecordKind.topSpeed, RecordKind.distance, RecordKind.runs]) {
    final v = _kindValue(kind, stats);
    for (final (scope, days, least) in scopes) {
      if (days.length < least) continue;
      final best = days.fold<double>(0, (a, e) => math.max(a, _kindValue(kind, e.stats)));
      // Better as shown, not by a rounding error.
      final margin = kind == RecordKind.topSpeed ? 0.05 / 3.6 : 0.5;
      if (v > best + margin) {
        out.add(RecapRecord(scope, kind));
        break;
      }
    }
  }
  // Widest first; among equals, in the order of the kinds above.
  final ordered = [for (final scope in RecordScope.values.reversed) ...out.where((r) => r.scope == scope)];
  return ordered.take(max).toList();
}

/// Which day of its trip [day] was (1 for the first), or null when it is
/// not part of one.
int? tripDayOf(int day, Iterable<DayEntry> history) {
  final upTo = [for (final e in history) if (e.day <= day) e];
  final trip = latestTrip(upTo, today: day);
  if (trip == null || trip.last != day) return null;
  return trip.days.length;
}

/// The run that went fastest, with its name: "Léo Lacroix 87.5 km/h".
({String name, double speed, Segment run})? fastestRun(DayProfile profile) {
  if (profile.runs.isEmpty) return null;
  final run = profile.bests.fastest ?? profile.runs.reduce((a, b) => b.maxSpeed > a.maxSpeed ? b : a);
  if (run.maxSpeed <= 0) return null;
  final name = run.name;
  return (name: name == null || name.isEmpty ? 'Run ${profile.runNumber(run)}' : name, speed: run.maxSpeed, run: run);
}

/// Vertical by piste colour (a run counts as its hardest piste), easiest
/// first; empty when no run's colour is known.
List<({String? difficulty, double vertical})> verticalByColour(Iterable<Segment> runs) {
  const order = ['novice', 'easy', 'intermediate', 'advanced', 'expert'];
  final vertical = <String?, double>{};
  bool known = false;
  for (final r in runs) {
    var d = r.difficulty;
    if (d == 'freeride' || d == 'extreme') d = 'expert';
    if (!order.contains(d)) d = null;
    known |= d != null;
    vertical[d] = (vertical[d] ?? 0) + r.verticalDropM;
  }
  if (!known) return const [];
  return [
    for (final d in [...order, null])
      if ((vertical[d] ?? 0) > 0) (difficulty: d, vertical: vertical[d]!),
  ];
}

/// Everything a day's picture says, gathered once.
class DayRecap {
  final DateTime date;
  final DayStats stats;
  final DayProfile profile;

  /// The ski area, as saved in Offline maps or the village at the bottom of
  /// the day; null when not known (or not to be shown).
  final String? place;

  /// Which day of a trip this was, 2 and up; null otherwise.
  final int? tripDay;
  final List<RecapRecord> records;

  /// Most skied first.
  final List<PisteSkied> pistes;

  DayRecap({
    required this.date,
    required this.stats,
    required this.profile,
    this.place,
    this.tripDay,
    this.records = const [],
    this.pistes = const [],
  });

  DayRecap withoutPlace() =>
      DayRecap(date: date, stats: stats, profile: profile, tripDay: tripDay, records: records, pistes: pistes);

  late final fastest = fastestRun(profile);
  late final colours = verticalByColour(profile.runs);

  List<RecapFigure> figures(RecapHero hero) => recapFigures(
        hero: hero,
        verticalM: stats.verticalDescentM,
        distanceM: stats.skiDistanceM,
        topSpeed: stats.topSpeed,
        runs: stats.runCount,
        highestM: stats.maxAltitudeM,
        skiMs: stats.skiMs,
        lifts: stats.liftCount,
        records: records,
      );

  /// The day as the app knows it: its pistes from the piste map, the place
  /// from Offline maps, records and trip from History. Nothing is fetched.
  static Future<DayRecap> gather({required int day, required DayProfile profile, required DayStats stats}) async {
    final app = App.instance;
    final entries = <DayEntry>[];
    try {
      for (final d in await app.db.listDays()) {
        if (d.day == day) continue;
        if (d.stats case final s?) entries.add(DayEntry(d.day, s));
      }
    } catch (_) {
      // Without history the picture only leaves out the records.
    }
    final all = [...entries, DayEntry(day, stats)];
    final trip = tripDayOf(day, all);
    return DayRecap(
      date: dayFromKey(day),
      stats: stats,
      profile: profile,
      place: await placeOf(profile),
      tripDay: trip != null && trip >= 2 ? trip : null,
      records: recordsOf(day, stats, entries),
      pistes: pistesSkied(profile),
    );
  }
}

/// The name of where [profile] was skied: the saved area around it, else the
/// village nearest the lowest point of the day (within 4 km). From what is
/// on the phone only.
Future<String?> placeOf(DayProfile profile) async {
  final pts = profile.points;
  if (pts.isEmpty) return null;
  double s = 90, n = -90, w = 180, e = -180;
  int low = 0;
  for (int i = 0; i < pts.length; i++) {
    s = math.min(s, pts[i].lat);
    n = math.max(n, pts[i].lat);
    w = math.min(w, pts[i].lon);
    e = math.max(e, pts[i].lon);
    if (profile.altitude[i] < profile.altitude[low]) low = i;
  }
  try {
    final regions = OfflineRegions.of();
    // The list is read first; checking the saved tiles after it can take a
    // while on a full phone, and the picture does not wait for that.
    await regions.load().timeout(const Duration(milliseconds: 400), onTimeout: () {});
    final saved = regions.savedRegionAt((s + n) / 2, (w + e) / 2)?.name;
    if (saved != null) {
      final name = saved.replaceAll(RegExp(r'\s*\(earlier download\)$'), '').trim();
      if (name.isNotEmpty) return name;
    }
  } catch (_) {
    // No saved areas to read: try the villages.
  }
  return nearestVillage(App.instance.pistes.places, pts[low].lat, pts[low].lon);
}

/// The village within [maxM] of a spot, nearest first.
String? nearestVillage(Iterable<MapPlace> places, double lat, double lon, {double maxM = 4000}) {
  MapPlace? best;
  double bestM = maxM;
  for (final p in places) {
    if (p.kind != PlaceKind.village) continue;
    final d = haversine(lat, lon, p.lat, p.lon);
    if (d <= bestM) {
      best = p;
      bestM = d;
    }
  }
  return best?.name;
}

/// One day of a trip for its picture.
class TripRecapDay {
  final int day;
  final DayStats stats;

  /// Null while it has not been read, or when it has no fixes.
  final DayProfile? profile;
  const TripRecapDay(this.day, this.stats, this.profile);
}

/// Everything a trip's picture says.
class TripRecap {
  final Trip trip;
  final List<TripRecapDay> days;
  final String? place;

  /// The pistes of the whole trip, most skied first.
  final List<PisteSkied> pistes;

  /// The fastest run of the trip and its day.
  final ({String name, double speed, int day})? fastest;

  /// Records set on a day of the trip.
  final List<TripRecord> records;

  TripRecap({
    required this.trip,
    required this.days,
    this.place,
    this.pistes = const [],
    this.fastest,
    this.records = const [],
  });

  TripRecap withoutPlace() => TripRecap(trip: trip, days: days, pistes: pistes, fastest: fastest, records: records);

  late final colours = verticalByColour([
    for (final d in days) ...?d.profile?.runs,
  ]);

  SeasonTotals get totals => trip.totals;

  /// The day with the most vertical.
  int get bestDay => trip.days.reduce((a, b) => b.stats.verticalDescentM > a.stats.verticalDescentM ? b : a).day;

  List<RecapFigure> figures(RecapHero hero) => recapFigures(
        hero: hero,
        verticalM: totals.verticalM,
        distanceM: totals.distanceM,
        topSpeed: totals.topSpeed,
        runs: totals.runs,
        highestM: totals.maxAltitudeM,
        skiMs: totals.skiMs,
      );

  /// Read each day of [trip] (one at a time: classifying a day is heavy)
  /// and work out what the picture says. [history] is every ski day, for
  /// the season's records.
  static Future<TripRecap> gather(Trip trip, Iterable<DayEntry> history) async {
    final app = App.instance;
    final days = <TripRecapDay>[];
    for (final e in trip.days) {
      DayProfile? profile;
      try {
        final a = await app.tracking.analyseDay(e.day);
        if (!a.isEmpty) profile = DayProfile.of(a.sessions);
      } catch (_) {
        // The day keeps its numbers, without a shape.
      }
      days.add(TripRecapDay(e.day, e.stats, profile));
    }
    final profiles = [for (final d in days) ?d.profile];
    return TripRecap(
      trip: trip,
      days: days,
      place: profiles.isEmpty ? null : await placeOf(profiles.last),
      pistes: tripPistes(profiles),
      fastest: fastestOfTrip(days),
      records: tripRecords(trip, history),
    );
  }
}

/// The pistes of several days, most skied first: a piste's runs over all of
/// them (numbered across the days, in order).
List<PisteSkied> tripPistes(Iterable<DayProfile> profiles) {
  final byName = <String, PisteSkied>{};
  int offset = 0;
  for (final p in profiles) {
    for (final piste in pistesSkied(p)) {
      final seen = byName[piste.name];
      final runs = [...?seen?.runs, for (final r in piste.runs) r + offset];
      byName[piste.name] = PisteSkied(piste.name, seen?.difficulty ?? piste.difficulty, runs, piste.lat, piste.lon);
    }
    offset += p.runs.length;
  }
  return byName.values.toList()
    ..sort((a, b) => a.times != b.times ? b.times.compareTo(a.times) : a.runs.first.compareTo(b.runs.first));
}

({String name, double speed, int day})? fastestOfTrip(Iterable<TripRecapDay> days) {
  ({String name, double speed, int day})? best;
  for (final d in days) {
    final f = d.profile == null ? null : fastestRun(d.profile!);
    if (f != null && (best == null || f.speed > best.speed)) best = (name: f.name, speed: f.speed, day: d.day);
  }
  return best;
}

/// A record set on a day of a trip.
class TripRecord {
  final RecapRecord record;
  final int day;
  final double value;
  const TripRecord(this.record, this.day, this.value);
}

/// Season and personal records set during [trip] (its best day for each kind
/// against every ski day before the trip), widest first, at most 2.
List<TripRecord> tripRecords(Trip trip, Iterable<DayEntry> history) {
  final before = [for (final e in history) if (e.isSkiDay && e.day < trip.first) e];
  final inSeason = [for (final e in before) if (seasonOfDay(e.day) == seasonOfDay(trip.last)) e];
  final out = <TripRecord>[];
  for (final kind in const [RecordKind.vertical, RecordKind.topSpeed, RecordKind.distance, RecordKind.runs]) {
    final top = trip.days.reduce((a, b) => _kindValue(kind, b.stats) > _kindValue(kind, a.stats) ? b : a);
    final v = _kindValue(kind, top.stats);
    for (final (scope, days, least) in [(RecordScope.ever, before, 5), (RecordScope.season, inSeason, 3)]) {
      if (days.length < least) continue;
      final best = days.fold<double>(0, (a, e) => math.max(a, _kindValue(kind, e.stats)));
      if (v > best + (kind == RecordKind.topSpeed ? 0.05 / 3.6 : 0.5)) {
        out.add(TripRecord(RecapRecord(scope, kind), top.day, v));
        break;
      }
    }
  }
  final ordered = [for (final scope in RecordScope.values.reversed) ...out.where((r) => r.record.scope == scope)];
  return ordered.take(2).toList();
}

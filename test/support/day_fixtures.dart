// Days and seasons to render and test the Day and History screens with.
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/map_way.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/services/tracking_service.dart';

import 'synthetic_day.dart';

/// A classified synthetic ski day (4 runs, 4 lifts, a long stop, GPS outage).
DayAnalysis syntheticDay({int seed = 3}) {
  final pts = SyntheticDayGenerator.fullDay(seed: seed).points;
  final a = const MotionClassifier().analyze(pts);
  return DayAnalysis(dayKey(DateTime.fromMillisecondsSinceEpoch(pts.first.t)), [a], a.stats, pts.length);
}

const _pisteNames = [
  ('Jerusalem · Biolley', Difficulty.intermediate),
  ('Grand Lac · Pelozet · Gros Tougne', Difficulty.easy),
  ('Petit Creux', Difficulty.novice),
  ('Léo Lacroix', Difficulty.advanced),
  ('Combe de Caron', Difficulty.expert),
];
const _liftNames = ['Télésiège des Granges', 'Télécabine de la Masse 1', 'Téléski du Stade', null];

/// Name the runs and lifts as the piste index would.
DayAnalysis named(DayAnalysis day) {
  int r = 0, l = 0;
  for (final s in day.sessions) {
    for (final seg in s.segments) {
      if (seg.type == SegmentType.run) {
        final n = _pisteNames[r++ % _pisteNames.length];
        seg.name = n.$1;
        seg.difficulty = n.$2;
      } else if (seg.type == SegmentType.lift) {
        seg.name = _liftNames[l++ % _liftNames.length];
      }
    }
  }
  return day;
}

/// [copies] synthetic days back to back as one recording: a 25-run day.
DayAnalysis longDay(int copies) {
  final pts = <TrackPoint>[];
  int shift = 0;
  for (int c = 0; c < copies; c++) {
    final day = SyntheticDayGenerator.fullDay(seed: 3 + c).points;
    for (final p in day) {
      pts.add(TrackPoint(t: p.t + shift, lat: p.lat, lon: p.lon, alt: p.alt, speed: p.speed, accuracy: p.accuracy, heading: p.heading));
    }
    shift = pts.last.t - day.first.t + 60000;
  }
  final a = const MotionClassifier().analyze(pts);
  return DayAnalysis(dayKey(DateTime.fromMillisecondsSinceEpoch(pts.first.t)), [a], a.stats, pts.length);
}

/// A plausible day's totals: [size] 0..1 from a short morning to a huge day.
DayStats statsOf(double size, {double top = 20}) {
  final runs = 4 + (size * 18).round();
  return DayStats(
    topSpeed: top,
    verticalDescentM: 1400 + size * 8200,
    skiDistanceM: 7000 + size * 41000,
    runCount: runs,
    liftCount: runs,
    skiMs: ((40 + size * 130) * 60000).round(),
    liftMs: ((50 + size * 90) * 60000).round(),
    idleMs: 75 * 60000,
    maxAltitudeM: 2700 + size * 500,
    minAltitudeM: 1450,
    liftVerticalM: 1400 + size * 8000,
    liftDistanceM: 9000 + size * 20000,
    firstTime: 1,
    lastTime: 2,
    pointCount: 9000,
  );
}

/// Three seasons: this one just started, a full one before it, and two days
/// from the one before that.
List<DayRow> seasonsOfDays() {
  const days = [
    (20261205, 0.55, 21.5), (20261204, 0.30, 19.0), (20261203, 0.72, 24.3), (20261129, 0.18, 17.2), (20261128, 0.40, 20.1),
    (20260328, 0.35, 18.4), (20260327, 0.62, 23.0), (20260215, 0.95, 26.9), (20260214, 0.80, 25.1), (20260213, 0.50, 22.2),
    (20260118, 0.25, 19.6), (20260117, 0.45, 21.0), (20251221, 0.33, 18.9), (20251220, 0.20, 16.5), (20251129, 0.42, 20.4),
    (20250302, 0.28, 17.7), (20250301, 0.38, 19.9),
  ];
  return [for (final d in days) DayRow(d.$1, 9000, 0, 0, statsOf(d.$2, top: d.$3))];
}

/// The synthetic day moved to the calendar day of [date].
DayAnalysis dayOn(DateTime date, {int seed = 3}) {
  final src = SyntheticDayGenerator.fullDay(seed: seed).points;
  final first = DateTime.fromMillisecondsSinceEpoch(src.first.t);
  final shift = DateTime(date.year, date.month, date.day, first.hour, first.minute).millisecondsSinceEpoch - src.first.t;
  final pts = [
    for (final p in src)
      TrackPoint(t: p.t + shift, lat: p.lat, lon: p.lon, alt: p.alt, speed: p.speed, accuracy: p.accuracy, heading: p.heading),
  ];
  final a = const MotionClassifier().analyze(pts);
  return DayAnalysis(dayKey(date), [a], a.stats, pts.length);
}

/// A short morning: one lift, one run.
DayAnalysis tinyDay() {
  final g = SyntheticDayGenerator(seed: 4);
  g.idle(60);
  g.lift(gainM: 420, speed: 5.0, vertRate: 1.2, bearingDeg: 200);
  g.idle(40);
  g.ski(dropM: 420, speed: 13, slope: 0.25, bearingDeg: 20, countRun: true);
  g.idle(60);
  final pts = g.build().points;
  final a = const MotionClassifier().analyze(pts);
  return DayAnalysis(dayKey(DateTime.fromMillisecondsSinceEpoch(pts.first.t)), [a], a.stats, pts.length);
}

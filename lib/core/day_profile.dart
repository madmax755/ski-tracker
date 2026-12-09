/// A day laid out for drawing: one flat series of fixes across all of the
/// day's recordings, cut into coloured spans (run / lift / stopped / not
/// recording), plus the helpers the charts need. Pure Dart.
library;

import 'dart:math' as math;

import 'geo.dart';
import 'map_way.dart';
import 'motion_classifier.dart';
import 'track_point.dart';

/// Vertical by piste colour (a run counts as its hardest piste; ski routes
/// and off-piste as expert), easiest first and what is not known last;
/// empty when no run's colour is known.
List<({Difficulty? difficulty, double vertical})> verticalByColour(Iterable<Segment> runs) {
  final vertical = <Difficulty?, double>{};
  for (final r in runs) {
    final d = r.difficulty;
    final colour = d == null || d.rank < Difficulty.expert.rank ? d : Difficulty.expert;
    vertical[colour] = (vertical[colour] ?? 0) + r.verticalDropM;
  }
  if (vertical.keys.every((d) => d == null)) return const [];
  return [
    for (final d in [...Difficulty.values, null])
      if ((vertical[d] ?? 0) > 0) (difficulty: d, vertical: vertical[d]!),
  ];
}

enum SpanKind {
  run,
  lift,

  /// Standing still: between lifts, or a pause in the middle of a run.
  stop,

  /// Nothing was being recorded (between two recordings of the same day).
  gap,
}

/// A stretch of the day in one colour. Indices refer to [DayProfile.points].
class DaySpan {
  final SpanKind kind;
  final int start;
  final int end;
  final int startTime;
  final int endTime;

  /// The run or lift this belongs to. A pause inside a run still points at
  /// the run; stops between lifts and gaps have none.
  final Segment? segment;

  const DaySpan(this.kind, this.start, this.end, this.startTime, this.endTime, [this.segment]);

  int get durationMs => endTime - startTime;
}

/// Bests among the runs of a day.
class DayBests {
  final Segment? fastest;
  final Segment? longest;
  final Segment? mostVertical;
  const DayBests({this.fastest, this.longest, this.mostVertical});

  static const none = DayBests();

  /// With a single run every "best" would be that run, which says nothing.
  factory DayBests.of(List<Segment> runs) {
    if (runs.length < 2) return none;
    Segment best(double Function(Segment) f) => runs.reduce((a, b) => f(b) > f(a) ? b : a);
    return DayBests(
      fastest: best((s) => s.maxSpeed),
      longest: best((s) => s.distanceM),
      mostVertical: best((s) => s.verticalDropM),
    );
  }
}

class DayProfile {
  /// Fixes of every recording of the day, in time order.
  final List<TrackPoint> points;

  /// Smoothed altitude (m) and speed (m/s) per point.
  final List<double> altitude;
  final List<double> speed;

  /// Coloured spans covering the day without overlap, in time order.
  final List<DaySpan> spans;

  /// Runs and lifts in the order they happened.
  final List<Segment> runs;
  final List<Segment> lifts;
  final DayBests bests;
  final double minAltitude;
  final double maxAltitude;

  final Map<Segment, _Home> _home;

  DayProfile._(this.points, this.altitude, this.speed, this.spans, this.runs, this.lifts, this.minAltitude,
      this.maxAltitude, this._home)
      : bests = DayBests.of(runs);

  static final DayProfile empty = DayProfile.of(const []);

  /// A pause inside a run is drawn as a stop when the skier stayed within
  /// [stopRadiusM] for at least [minStopMs].
  static const int minStopMs = 2 * 60 * 1000;
  static const double stopRadiusM = 30;

  factory DayProfile.of(List<TrackAnalysis> sessions) {
    final ordered = [
      for (final s in sessions)
        if (s.points.isNotEmpty) s,
    ]..sort((a, b) => a.points.first.t.compareTo(b.points.first.t));
    // One recording is the usual case: use its lists as they are.
    final single = ordered.length == 1 ? ordered.first : null;
    final points = single?.points ?? <TrackPoint>[];
    final altitude = single?.altitude ?? <double>[];
    final speed = single?.speed ?? <double>[];
    final spans = <DaySpan>[];
    final runs = <Segment>[];
    final lifts = <Segment>[];
    final home = <Segment, _Home>{};
    int offset = 0;
    for (final a in ordered) {
      if (single == null) {
        if (points.isNotEmpty) {
          spans.add(DaySpan(SpanKind.gap, offset - 1, offset, points.last.t, a.points.first.t));
        }
        points.addAll(a.points);
        altitude.addAll(a.altitude);
        speed.addAll(a.speed);
      }
      for (final seg in a.segments) {
        final s = seg.startIndex + offset, e = seg.endIndex + offset;
        switch (seg.type) {
          case SegmentType.run:
            runs.add(seg);
            home[seg] = _Home(a, offset);
            _splitRun(a.points, seg, offset, spans);
          case SegmentType.lift:
            lifts.add(seg);
            home[seg] = _Home(a, offset);
            spans.add(DaySpan(SpanKind.lift, s, e, seg.startTime, seg.endTime, seg));
          case SegmentType.idle:
            spans.add(DaySpan(SpanKind.stop, s, e, seg.startTime, seg.endTime));
        }
      }
      offset += a.points.length;
    }
    double lo = double.infinity, hi = double.negativeInfinity;
    for (final v in altitude) {
      if (v < lo) lo = v;
      if (v > hi) hi = v;
    }
    if (altitude.isEmpty) lo = hi = 0;
    return DayProfile._(points, altitude, speed, _mergeStops(spans), runs, lifts, lo, hi, home);
  }

  /// Cut a run into moving and stopped spans (stay-point detection: lunch on
  /// a terrace half-way down is part of the run for the classifier, but on a
  /// timeline it has to read as a stop).
  static void _splitRun(List<TrackPoint> pts, Segment seg, int offset, List<DaySpan> out) {
    int cursor = seg.startIndex;
    void add(SpanKind kind, int a, int b) {
      if (b > a) out.add(DaySpan(kind, a + offset, b + offset, pts[a].t, pts[b].t, seg));
    }

    int i = seg.startIndex;
    while (i < seg.endIndex) {
      int j = i;
      while (j < seg.endIndex &&
          haversine(pts[i].lat, pts[i].lon, pts[j + 1].lat, pts[j + 1].lon) <= stopRadiusM) {
        j++;
      }
      if (pts[j].t - pts[i].t >= minStopMs) {
        add(SpanKind.run, cursor, i);
        add(SpanKind.stop, i, j);
        cursor = j;
        i = j;
      } else {
        i++;
      }
    }
    add(SpanKind.run, cursor, seg.endIndex);
  }

  /// Join stops that touch (the wait at the bottom of a run and the queue for
  /// the next lift are one stop to the eye).
  static List<DaySpan> _mergeStops(List<DaySpan> spans) {
    final out = <DaySpan>[];
    for (final s in spans) {
      final prev = out.isEmpty ? null : out.last;
      if (prev != null && prev.kind == SpanKind.stop && s.kind == SpanKind.stop && prev.end == s.start) {
        // A pause that reaches the end of a run keeps pointing at the run.
        out[out.length - 1] = DaySpan(SpanKind.stop, prev.start, s.end, prev.startTime, s.endTime, prev.segment ?? s.segment);
      } else {
        out.add(s);
      }
    }
    return out;
  }

  bool get isEmpty => points.isEmpty;
  int get startTime => points.isEmpty ? 0 : points.first.t;
  int get endTime => points.isEmpty ? 0 : points.last.t;

  /// Number of the run within the day (1-based), or 0.
  int runNumber(Segment seg) => runs.indexOf(seg) + 1;

  /// The recording a run or lift belongs to.
  TrackAnalysis? analysisOf(Segment seg) => _home[seg]?.analysis;

  /// First and last index of [seg] in [points].
  ({int start, int end})? rangeOf(Segment seg) {
    final h = _home[seg];
    return h == null ? null : (start: seg.startIndex + h.offset, end: seg.endIndex + h.offset);
  }

  /// Index of the fix nearest in time to [timeMs].
  int indexAtTime(int timeMs) {
    if (points.isEmpty) return -1;
    int lo = 0, hi = points.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (points[mid].t < timeMs) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo > 0 && timeMs - points[lo - 1].t < points[lo].t - timeMs) lo--;
    return lo;
  }

  /// The span that contains [timeMs], or null outside the day.
  DaySpan? spanAtTime(int timeMs) {
    for (final s in spans) {
      if (timeMs >= s.startTime && timeMs <= s.endTime) return s;
    }
    return null;
  }

  /// The span that contains the point [index]. A boundary point belongs to
  /// the span that starts there.
  DaySpan? spanAtIndex(int index) {
    DaySpan? hit;
    for (final s in spans) {
      if (index >= s.start && index <= s.end) hit = s;
      if (s.start > index) break;
    }
    return hit;
  }

  /// Stops of at least [minMs], longest first.
  List<DaySpan> longStops({int minMs = 15 * 60 * 1000}) => [
        for (final s in spans)
          if (s.kind == SpanKind.stop && s.durationMs >= minMs) s,
      ]..sort((a, b) => b.durationMs.compareTo(a.durationMs));
}

class _Home {
  final TrackAnalysis analysis;
  final int offset;
  const _Home(this.analysis, this.offset);
}

/// What to call a long stop: a long one around midday is lunch.
String stopName(DaySpan stop) {
  final mid = DateTime.fromMillisecondsSinceEpoch((stop.startTime + stop.endTime) ~/ 2);
  final minutes = mid.hour * 60 + mid.minute;
  final midday = minutes >= 11 * 60 + 15 && minutes <= 14 * 60 + 45;
  if (midday && stop.durationMs >= 20 * 60 * 1000) return 'Lunch';
  return 'Break';
}

/// One run or lift against distance, for its detail chart.
class SegmentProfile {
  final TrackAnalysis analysis;
  final Segment segment;

  /// Distance from the start of the segment (m) for each of its points;
  /// `distance[i]` belongs to `analysis.points[segment.startIndex + i]`.
  final List<double> distance;

  /// Index (into the analysis) of the fastest point.
  final int topSpeedIndex;
  final double minAltitude;
  final double maxAltitude;

  SegmentProfile._(this.analysis, this.segment, this.distance, this.topSpeedIndex, this.minAltitude, this.maxAltitude);

  factory SegmentProfile.of(TrackAnalysis a, Segment seg) {
    final n = seg.endIndex - seg.startIndex + 1;
    final dist = List<double>.filled(math.max(n, 0), 0);
    int top = seg.startIndex;
    double lo = double.infinity, hi = double.negativeInfinity;
    for (int k = 0; k < n; k++) {
      final i = seg.startIndex + k;
      if (k > 0) {
        final p = a.points[i - 1], q = a.points[i];
        final dh = haversine(p.lat, p.lon, q.lat, q.lon);
        final dv = a.altitude[i] - a.altitude[i - 1];
        dist[k] = dist[k - 1] + math.sqrt(dh * dh + dv * dv);
      }
      if (a.speed[i] > a.speed[top]) top = i;
      lo = math.min(lo, a.altitude[i]);
      hi = math.max(hi, a.altitude[i]);
    }
    // The segment's own distance leaves out GPS wander while stopped; scale
    // to it so the chart's axis and the card's number agree.
    if (n > 1 && dist.last > 0 && seg.distanceM > 0) {
      final f = seg.distanceM / dist.last;
      for (int k = 0; k < n; k++) {
        dist[k] *= f;
      }
    }
    return SegmentProfile._(a, seg, dist, top, lo.isFinite ? lo : 0, hi.isFinite ? hi : 0);
  }

  int get length => distance.length;
  double get totalDistance => distance.isEmpty ? 0 : distance.last;
  double get topSpeed => length == 0 ? 0 : analysis.speed[topSpeedIndex];
  double get topSpeedDistance => length == 0 ? 0 : distance[topSpeedIndex - segment.startIndex];

  /// Average gradient of the descent (or climb) as a fraction, 0.25 = 25 %.
  double get gradient {
    final dv = (segment.startAlt - segment.endAlt).abs();
    final d = totalDistance;
    // [distance] is measured along the slope.
    final horizontal = d > dv ? math.sqrt(d * d - dv * dv) : 0.0;
    return horizontal <= 0 ? 0 : dv / horizontal;
  }

  /// Local index (0-based within the segment) nearest to [metres].
  int indexAtDistance(double metres) {
    if (distance.isEmpty) return -1;
    int lo = 0, hi = distance.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (distance[mid] < metres) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo > 0 && metres - distance[lo - 1] < distance[lo] - metres) lo--;
    return lo;
  }
}

/// Pick the indices in [start]..[end] needed to draw y(x) faithfully when it
/// is [columns] pixels wide: per column the first, lowest, highest and last
/// sample (the "M4" reduction). A 25,000-fix day becomes at most 4 x columns
/// points and every peak and trough survives.
///
/// [x] must not decrease with the index.
List<int> downsample(int start, int end, int columns, double Function(int) x, double Function(int) y) {
  if (end < start) return const [];
  final n = end - start + 1;
  if (columns <= 0 || n <= columns * 4) return [for (int i = start; i <= end; i++) i];
  final x0 = x(start);
  final span = x(end) - x0;
  if (span <= 0) return [start, end];
  final out = <int>[];
  int i = start;
  while (i <= end) {
    final column = math.min(columns - 1, ((x(i) - x0) / span * columns).floor());
    final first = i;
    int lo = i, hi = i;
    while (i + 1 <= end && math.min(columns - 1, ((x(i + 1) - x0) / span * columns).floor()) == column) {
      i++;
      if (y(i) < y(lo)) lo = i;
      if (y(i) > y(hi)) hi = i;
    }
    final picks = [first, lo, hi, i]..sort();
    for (final p in picks) {
      if (out.isEmpty || out.last != p) out.add(p);
    }
    i++;
  }
  return out;
}

/// A round step so that [range] is cut into at most [maxTicks] intervals
/// (1, 2, 2.5 or 5 times a power of ten).
double niceStep(double range, int maxTicks) {
  if (range <= 0 || maxTicks <= 0) return 1;
  final raw = range / maxTicks;
  final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  for (final m in const [1.0, 2.0, 2.5, 5.0, 10.0]) {
    if (mag * m >= raw) return mag * m;
  }
  return mag * 10;
}

/// Clock times to label on a time axis from [startMs] to [endMs]: whole
/// hours (or 2 h, 30, 15, 5 minutes) of local time, at most [maxTicks].
List<int> timeTicks(int startMs, int endMs, int maxTicks) {
  if (endMs <= startMs || maxTicks <= 0) return const [];
  const steps = [5, 10, 15, 30, 60, 120, 180, 240, 360];
  final minutes = (endMs - startMs) / 60000;
  final step = steps.firstWhere((s) => minutes / s <= maxTicks, orElse: () => steps.last);
  final first = DateTime.fromMillisecondsSinceEpoch(startMs);
  // Align to local midnight so ticks fall on round clock times.
  final midnight = DateTime(first.year, first.month, first.day);
  final sinceMidnight = first.difference(midnight).inMinutes;
  final out = <int>[];
  for (int m = (sinceMidnight ~/ step) * step; ; m += step) {
    final t = midnight.add(Duration(minutes: m)).millisecondsSinceEpoch;
    if (t > endMs) break;
    if (t >= startMs) out.add(t);
  }
  return out;
}

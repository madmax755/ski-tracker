import 'dart:math' as math;

import 'fused_altitude.dart';
import 'geo.dart';
import 'lift_lines.dart';
import 'track_point.dart';

/// What the skier is doing.
enum Activity { idle, skiing, lift }

enum SegmentType { run, lift, idle }

/// Tunables for [MotionClassifier]. Defaults are tuned for alpine resorts
/// (lifts climbing at 0.4-3 m/s vertical, skiing at 2-30 m/s).
class ClassifierConfig {
  /// Fixes with a worse reported accuracy are ignored.
  final double maxAccuracyM;

  /// Implied speed between consecutive fixes above this is a GPS teleport.
  final double maxPlausibleSpeed;

  /// Half-width of the median window that removes altitude spikes.
  final int altMedianHalfWindowMs;

  /// A fix further than this from the window median (plus the window's trend)
  /// is treated as an altitude spike.
  final double altSpikeThresholdM;

  /// Half-width of the smoothing window applied after de-spiking.
  final int altMeanHalfWindowMs;

  /// Half-width of the window used for the vertical-rate estimate.
  final int vertRateHalfWindowMs;

  /// Half-width of the window used for the horizontal-speed estimate.
  final int speedHalfWindowMs;

  /// Vertical rate (m/s) at which a climb starts being a lift candidate.
  final double liftEnterVertRate;

  /// Vertical rate (m/s) below which a lift candidate stops being extended.
  final double liftExitVertRate;

  /// How long the climb may stall before the lift candidate is closed.
  final int liftExitHoldMs;

  /// Two climbs separated by less than this (and no real descent) are one lift.
  final int liftMergeGapMs;
  final double liftMergeMaxDropM;

  final double minLiftVerticalM;
  final int minLiftDurationMs;
  final double minLiftSpeed;
  final double maxLiftSpeed;

  /// Net displacement / path length; lifts are straight, hiking zig-zags are not.
  final double minLiftStraightness;

  /// Below this speed (m/s) between two fixes the skier is considered stopped.
  final double idleSpeed;

  /// Movement is judged on net displacement over this long either side.
  final int idleWindowMs;

  /// A stop inside a run shorter than this is a pause (regrouping, waiting
  /// for somebody, a photo); longer, a break.
  final int pauseMaxMs;

  /// Stands less than this much way apart are one stop.
  final double pauseEndsAfterM;

  /// Queueing for a lift: the time before boarding spent within
  /// [queueRadiusM] of where one got on, shuffling forward. A stand of
  /// [queueMaxStandMs] without the 5 m that bring a new fix is not a queue
  /// moving, and nothing before it counts; nor more than [queueMaxMs] in all.
  final double queueRadiusM;
  final int queueMaxStandMs;
  final int queueMaxMs;

  /// Faster than this between two fixes is arriving, not queueing; a queue
  /// is at least [queueMinMs] long and [queueMinMoveM] of way to the gate.
  final double queueMaxSpeed;
  final int queueMinMs;
  final double queueMinMoveM;

  /// A longer pause in a climb still counts as one lift as long as the rider
  /// did not move more than [liftStoppageMaxMoveM] meanwhile (the lift
  /// stopped), or stayed on the straight line of the lift without dropping
  /// [minRunVerticalM] (a flat stretch, a dip over a ridge, a crawl).
  final int liftStoppageMergeGapMs;
  final double liftStoppageMaxMoveM;

  final double minRunVerticalM;
  final double minRunDistanceM;

  /// Altitude changes smaller than this are ignored when summing vertical.
  final double verticalDeadbandM;

  /// Live state falls back to idle when the last fix is older than this.
  final int liveStaleMs;

  /// A lift whose last fix is no older than this before the newest is the
  /// lift being ridden.
  final int liftTrailMs;

  /// Riding a gondola DOWN looks like skiing to the altitude logic. It is
  /// recognised only when the descent is machine-like: for at least
  /// [minDownLiftDurationMs] the speed (measured over [downLiftBlockMs] blocks)
  /// stays between [downLiftMinSpeed] and [downLiftMaxSpeed] with the fastest
  /// block at most [downLiftSpeedRatio] times the slowest, every block heads
  /// within [downLiftMaxBearingDevDeg] of the first, the path is straight
  /// ([downLiftMinStraightness], 90 % of fixes within [downLiftMaxLateralM] of
  /// the line, course steady) and it drops at least [minDownLiftDropM].
  /// Deliberately strict: a real run must never be taken for a lift.
  final bool detectDownLifts;
  final int downLiftBlockMs;
  final int minDownLiftDurationMs;
  final double minDownLiftDropM;
  final double downLiftMinSpeed;
  final double downLiftMaxSpeed;
  final double downLiftSpeedRatio;
  final double downLiftMaxBearingDevDeg;
  final double downLiftMinStraightness;
  final double downLiftMaxLateralM;

  /// Minimum average steepness (drop / distance). Holding a slow, constant
  /// speed in a straight line on a slope this steep is only possible in a
  /// cabin; gentle cat tracks, where skiers do glide steadily, are excluded.
  final double downLiftMinGrade;

  /// A skier has no engine: the speed at a fix cannot exceed what the speed
  /// [speedGainMinMs]..[speedGainMaxMs] earlier plus the height lost since
  /// then gives in free fall. [speedGainSlackM] of extra height allows for
  /// altitude error and skating.
  final int speedGainMinMs;
  final int speedGainMaxMs;
  final double speedGainSlackM;

  const ClassifierConfig({
    this.maxAccuracyM = 40,
    this.maxPlausibleSpeed = 70,
    this.altMedianHalfWindowMs = 6000,
    this.altSpikeThresholdM = 15,
    this.altMeanHalfWindowMs = 10000,
    this.vertRateHalfWindowMs = 15000,
    this.speedHalfWindowMs = 8000,
    this.liftEnterVertRate = 0.35,
    this.liftExitVertRate = 0.10,
    this.liftExitHoldMs = 25000,
    this.liftMergeGapMs = 90000,
    this.liftMergeMaxDropM = 10,
    this.minLiftVerticalM = 25,
    this.minLiftDurationMs = 40000,
    this.minLiftSpeed = 0.8,
    this.maxLiftSpeed = 15,
    this.minLiftStraightness = 0.7,
    this.idleSpeed = 1.0,
    this.idleWindowMs = 15000,
    this.pauseMaxMs = 5 * 60 * 1000,
    this.pauseEndsAfterM = 60,
    this.queueRadiusM = 90,
    this.queueMaxStandMs = 150 * 1000,
    this.queueMaxMs = 40 * 60 * 1000,
    this.queueMaxSpeed = 2.5,
    this.queueMinMs = 30000,
    this.queueMinMoveM = 8,
    this.liftStoppageMergeGapMs = 300000,
    this.liftStoppageMaxMoveM = 30,
    this.minRunVerticalM = 30,
    this.minRunDistanceM = 100,
    this.verticalDeadbandM = 3,
    this.liveStaleMs = 20000,
    this.liftTrailMs = 12000,
    this.detectDownLifts = true,
    this.downLiftBlockMs = 20000,
    this.minDownLiftDurationMs = 180000,
    this.minDownLiftDropM = 80,
    this.downLiftMinSpeed = 2.5,
    this.downLiftMaxSpeed = 8.5,
    this.downLiftSpeedRatio = 1.3,
    this.downLiftMaxBearingDevDeg = 12,
    this.downLiftMinStraightness = 0.99,
    this.downLiftMaxLateralM = 12,
    this.downLiftMinGrade = 0.15,
    this.speedGainMinMs = 10000,
    this.speedGainMaxMs = 30000,
    this.speedGainSlackM = 10,
  });
}

/// A classified stretch of the track. Indices refer to [TrackAnalysis.points].
class Segment {
  final SegmentType type;
  final int startIndex;
  final int endIndex;
  final int startTime;
  final int endTime;

  /// Distance travelled while moving, metres (slope distance for runs).
  final double distanceM;

  /// Sum of descents (runs) in metres.
  final double verticalDropM;

  /// Net climb (lifts) in metres; negative for a lift ridden downhill.
  final double verticalGainM;
  final double maxSpeed;

  /// Time actually moving inside the segment.
  final int movingMs;

  /// Runs: time stood still on the way down in stops short enough to be
  /// pauses, not breaks ([ClassifierConfig.pauseMaxMs]).
  final int pauseMs;

  /// Lifts: time queued for it before boarding.
  final int queueMs;
  final double startAlt;
  final double endAlt;

  /// Piste or lift name. A lift recognised by its mapped line carries that
  /// line's name; the rest is filled in later from map data when available.
  String? name;

  /// Piste difficulty (novice/easy/intermediate/advanced/...) when known.
  String? difficulty;

  Segment({
    required this.type,
    required this.startIndex,
    required this.endIndex,
    required this.startTime,
    required this.endTime,
    this.distanceM = 0,
    this.verticalDropM = 0,
    this.verticalGainM = 0,
    this.maxSpeed = 0,
    this.movingMs = 0,
    this.pauseMs = 0,
    this.queueMs = 0,
    this.startAlt = 0,
    this.endAlt = 0,
    this.name,
    this.difficulty,
  });

  int get durationMs => endTime - startTime;

  /// Average speed while moving, m/s.
  double get avgSpeed => movingMs > 0 ? distanceM / (movingMs / 1000.0) : 0;
}

/// Totals for a session or a whole day. All SI units (m, m/s, ms).
class DayStats {
  final double topSpeed;
  final double verticalDescentM;
  final double skiDistanceM;
  final int runCount;
  final int liftCount;
  final int skiMs;
  final int liftMs;
  final int idleMs;

  /// Of [idleMs]: queueing for lifts, and short pauses on runs. The rest of
  /// it is breaks and everything else off the skis.
  final int queueMs;
  final int pauseMs;
  final double maxAltitudeM;
  final double minAltitudeM;
  final double liftVerticalM;
  final double liftDistanceM;
  final int firstTime;
  final int lastTime;
  final int pointCount;

  const DayStats({
    this.topSpeed = 0,
    this.verticalDescentM = 0,
    this.skiDistanceM = 0,
    this.runCount = 0,
    this.liftCount = 0,
    this.skiMs = 0,
    this.liftMs = 0,
    this.idleMs = 0,
    this.queueMs = 0,
    this.pauseMs = 0,
    this.maxAltitudeM = 0,
    this.minAltitudeM = 0,
    this.liftVerticalM = 0,
    this.liftDistanceM = 0,
    this.firstTime = 0,
    this.lastTime = 0,
    this.pointCount = 0,
  });

  static const empty = DayStats();

  /// Stopped for longer, or off the skis: [idleMs] less queues and pauses.
  int get breakMs => math.max(0, idleMs - queueMs - pauseMs);

  int get totalMs => skiMs + liftMs + idleMs;
  bool get isEmpty => pointCount == 0;

  /// Combine the stats of several recordings made on the same day.
  static DayStats combine(Iterable<DayStats> parts) {
    final list = parts.where((s) => !s.isEmpty).toList();
    if (list.isEmpty) return empty;
    double sum(double Function(DayStats) f) => list.fold(0.0, (a, s) => a + f(s));
    int sumI(int Function(DayStats) f) => list.fold(0, (a, s) => a + f(s));
    return DayStats(
      topSpeed: list.map((s) => s.topSpeed).reduce(math.max),
      verticalDescentM: sum((s) => s.verticalDescentM),
      skiDistanceM: sum((s) => s.skiDistanceM),
      runCount: sumI((s) => s.runCount),
      liftCount: sumI((s) => s.liftCount),
      skiMs: sumI((s) => s.skiMs),
      liftMs: sumI((s) => s.liftMs),
      idleMs: sumI((s) => s.idleMs),
      queueMs: sumI((s) => s.queueMs),
      pauseMs: sumI((s) => s.pauseMs),
      maxAltitudeM: list.map((s) => s.maxAltitudeM).reduce(math.max),
      minAltitudeM: list.map((s) => s.minAltitudeM).reduce(math.min),
      liftVerticalM: sum((s) => s.liftVerticalM),
      liftDistanceM: sum((s) => s.liftDistanceM),
      firstTime: list.map((s) => s.firstTime).reduce(math.min),
      lastTime: list.map((s) => s.lastTime).reduce(math.max),
      pointCount: sumI((s) => s.pointCount),
    );
  }

  Map<String, dynamic> toJson() => {
        'topSpeed': topSpeed,
        'verticalDescentM': verticalDescentM,
        'skiDistanceM': skiDistanceM,
        'runCount': runCount,
        'liftCount': liftCount,
        'skiMs': skiMs,
        'liftMs': liftMs,
        'idleMs': idleMs,
        'queueMs': queueMs,
        'pauseMs': pauseMs,
        'maxAltitudeM': maxAltitudeM,
        'minAltitudeM': minAltitudeM,
        'liftVerticalM': liftVerticalM,
        'liftDistanceM': liftDistanceM,
        'firstTime': firstTime,
        'lastTime': lastTime,
        'pointCount': pointCount,
      };

  static DayStats fromJson(Map<String, dynamic> j) {
    double d(String k) => (j[k] as num?)?.toDouble() ?? 0;
    int i(String k) => (j[k] as num?)?.toInt() ?? 0;
    return DayStats(
      topSpeed: d('topSpeed'),
      verticalDescentM: d('verticalDescentM'),
      skiDistanceM: d('skiDistanceM'),
      runCount: i('runCount'),
      liftCount: i('liftCount'),
      skiMs: i('skiMs'),
      liftMs: i('liftMs'),
      idleMs: i('idleMs'),
      queueMs: i('queueMs'),
      pauseMs: i('pauseMs'),
      maxAltitudeM: d('maxAltitudeM'),
      minAltitudeM: d('minAltitudeM'),
      liftVerticalM: d('liftVerticalM'),
      liftDistanceM: d('liftDistanceM'),
      firstTime: i('firstTime'),
      lastTime: i('lastTime'),
      pointCount: i('pointCount'),
    );
  }
}

/// Result of classifying one continuous recording.
class TrackAnalysis {
  /// The fixes that survived cleaning (accuracy, ordering, teleports).
  final List<TrackPoint> points;

  /// Smoothed altitude per point (m).
  final List<double> altitude;

  /// De-spiked speed per point (m/s).
  final List<double> speed;

  /// Segments in time order, covering the whole recording without overlap.
  final List<Segment> segments;
  final DayStats stats;
  final ClassifierConfig config;

  /// Vertical rate (m/s) and horizontal speed (m/s) at the newest fix.
  final double tailVertRate;
  final double tailSpeed;

  /// When lift lines were used: for each lift in order, the time of the
  /// newest fix it was decided on, or [undecided] while a pass along a lift
  /// line that could still change it is under way. Empty otherwise (a lift
  /// is then decided at its own end). [IncrementalAnalyzer] keeps a lift for
  /// good only once the recording has run well past this.
  final List<int> liftDecidedAt;

  /// See [liftDecidedAt]: later than any fix.
  static const int undecided = 9007199254740991;

  const TrackAnalysis({
    required this.points,
    required this.altitude,
    required this.speed,
    required this.segments,
    required this.stats,
    required this.config,
    this.tailVertRate = 0,
    this.tailSpeed = 0,
    this.liftDecidedAt = const [],
  });

  static const empty = TrackAnalysis(
    points: [],
    altitude: [],
    speed: [],
    segments: [],
    stats: DayStats.empty,
    config: ClassifierConfig(),
  );

  Iterable<Segment> get runs => segments.where((s) => s.type == SegmentType.run);
  Iterable<Segment> get lifts => segments.where((s) => s.type == SegmentType.lift);

  /// What the skier is doing right now, given the wall-clock time [nowMs].
  ///
  /// Uses the confirmed segments plus a provisional rule for the newest fixes,
  /// because a lift is only confirmed after ~40 s and 25 m of climbing.
  Activity liveActivity(int nowMs) {
    if (points.isEmpty) return Activity.idle;
    final last = points.last;
    if (nowMs - last.t > config.liveStaleMs) return Activity.idle;
    final seg = segments.isEmpty ? null : segments.last;
    // A lift that reaches the newest fixes: its end trails them by a few
    // where the latest lie a little off the line.
    if (seg != null && seg.type == SegmentType.lift && last.t - seg.endTime <= config.liftTrailMs) {
      return Activity.lift;
    }
    if (tailVertRate >= config.liftEnterVertRate && tailSpeed >= config.minLiftSpeed) {
      return Activity.lift;
    }
    if (tailSpeed >= 1.5) return Activity.skiing;
    return Activity.idle;
  }
}

/// Classifies a GPS recording into lifts, runs and idle time.
///
/// The approach, in order:
///  1. Clean: drop inaccurate, out-of-order and teleporting fixes.
///  2. Altitude: fused with the barometer where fixes carry a pressure
///     ([AltitudeFusion]), then smoothed over time (median to kill spikes,
///     then a local linear fit).
///  3. Find lifts: sustained climbs (windowed vertical rate with hysteresis;
///     a hole in the recording counts as one step), merged across short
///     stalls and flat or dipping stretches of the same straight line, then
///     validated on vertical gain, duration, speed and straightness. Given
///     the mapped lift lines of the area ([LiftLines]), a stretch of track
///     that rides one of them is a lift from station to station whatever it
///     climbs, and takes the line's name.
///  4. Everything between two lifts is one potential run. It counts as a run when
///     its summed descent and distance are meaningful; time spent stopped inside
///     it (lunch, waiting, lift queue) is counted as idle, not skiing.
class MotionClassifier {
  final ClassifierConfig config;

  const MotionClassifier([this.config = const ClassifierConfig()]);

  /// Remove unusable fixes. Input must be in recording order.
  List<TrackPoint> clean(List<TrackPoint> raw) {
    final cleaner = TrackCleaner(config);
    return [
      for (final p in raw)
        if (cleaner.accept(p)) p,
    ];
  }

  /// Classify a raw recording. [lines] are the mapped lift lines of the area
  /// when they are known; without them lifts are found by their climb alone.
  TrackAnalysis analyze(List<TrackPoint> raw, {LiftLines? lines}) => analyzeClean(clean(raw), lines: lines);

  /// Classify already-cleaned fixes.
  ///
  /// With [start] > 0 the fixes before it are context only: they feed the
  /// smoothing windows, but segments and stats cover [start] onwards, exactly
  /// as if a lift had ended at [start]. [IncrementalAnalyzer] uses this to
  /// re-classify just the recent part of a long recording.
  ///
  /// [fused] is [fusedAltitude] of the whole recording from its first fix,
  /// for [pts] (a tail of it); worked out from [pts] when not given.
  TrackAnalysis analyzeClean(List<TrackPoint> pts, {int start = 0, LiftLines? lines, List<double>? fused}) {
    final n = pts.length;
    if (n == 0) return TrackAnalysis.empty;
    if (start < 0 || start >= n) throw RangeError.range(start, 0, n - 1, 'start');
    final raw = fused ?? fusedAltitude(pts);
    if (raw.length != n) throw ArgumentError.value(raw.length, 'fused', 'one per fix');
    if (n - start == 1) {
      final p = pts[n - 1];
      return TrackAnalysis(
        points: pts,
        altitude: List.of(raw),
        speed: [for (final q in pts) math.max(0.0, q.speed)],
        segments: const [],
        stats: DayStats(
          maxAltitudeM: raw[n - 1],
          minAltitudeM: raw[n - 1],
          firstTime: p.t,
          lastTime: p.t,
          pointCount: 1,
        ),
        config: config,
      );
    }

    final alt = _smoothAltitude(pts, raw);
    // cum[i] = path length from the first fix to fix i.
    final cum = List<double>.filled(n, 0);
    for (int i = 1; i < n; i++) {
      cum[i] = cum[i - 1] + haversine(pts[i - 1].lat, pts[i - 1].lon, pts[i].lat, pts[i].lon);
    }
    final hSpeed = List<double>.filled(n, 0);
    final vRate = List<double>.filled(n, 0);
    _windowRates(pts, alt, cum, hSpeed, vRate);
    final speed = _robustSpeed(pts, alt, cum, hSpeed);

    // A track that never comes near a mapped lift is classified exactly as
    // if there were no map.
    final onLines = lines == null || lines.isEmpty ? null : lines.project(pts, from: start);
    final decidedAt = <int>[];
    final lifts = onLines == null || onLines.isEmpty
        ? _findLifts(pts, alt, cum, hSpeed, vRate, start)
        : _findLiftsOnLines(pts, alt, cum, hSpeed, vRate, start, onLines, decidedAt);
    final segments = <Segment>[];

    int cursor = start;
    for (final l in lifts) {
      final q = _queueStart(pts, cum, cursor, l.start);
      _classifyRegion(pts, alt, cum, speed, cursor, q, segments);
      _addQueue(pts, alt, q, l.start, segments);
      segments.add(_liftSegment(pts, alt, cum, speed, l.start, l.end, name: l.name, queueMs: pts[l.start].t - pts[q].t));
      cursor = l.end;
    }
    _classifyRegion(pts, alt, cum, speed, cursor, n - 1, segments);

    return TrackAnalysis(
      points: pts,
      altitude: alt,
      speed: speed,
      segments: segments,
      stats: statsFor(pts, alt, segments, start, n - 1),
      config: config,
      tailVertRate: _tailVertRate(pts, alt),
      tailSpeed: _tailSpeed(pts, cum, speed),
      liftDecidedAt: decidedAt,
    );
  }

  // ---- smoothing -------------------------------------------------------

  /// [raw]: one altitude per fix, GPS or fused with the barometer.
  List<double> _smoothAltitude(List<TrackPoint> pts, List<double> raw) {
    final n = pts.length;
    final med = List<double>.filled(n, 0);
    final buf = <double>[];
    int lo = 0, hi = 0;
    for (int i = 0; i < n; i++) {
      final t = pts[i].t;
      while (pts[lo].t < t - config.altMedianHalfWindowMs) {
        lo++;
      }
      if (hi < i) hi = i;
      while (hi + 1 < n && pts[hi + 1].t <= t + config.altMedianHalfWindowMs) {
        hi++;
      }
      int a = lo, b = hi;
      // Sparse data: borrow the direct neighbours if they are reasonably close
      // in time so a lone spike still gets out-voted.
      if (b - a < 2) {
        if (a > 0 && t - pts[a - 1].t <= 30000) a--;
        if (b + 1 < n && pts[b + 1].t - t <= 30000) b++;
      }
      med[i] = _despiked(raw, a, b, i, buf);
    }
    // Local linear fit over the window, evaluated at the fix. Unlike a plain
    // mean this is unbiased when the window is one-sided (fixes are dense while
    // moving and sparse while stopped, e.g. at the end of a run).
    final out = List<double>.filled(n, 0);
    lo = 0;
    hi = 0;
    for (int i = 0; i < n; i++) {
      final t = pts[i].t;
      while (hi + 1 < n && pts[hi + 1].t <= t + config.altMeanHalfWindowMs) {
        hi++;
      }
      while (pts[lo].t < t - config.altMeanHalfWindowMs) {
        lo++;
      }
      final m = hi - lo + 1;
      double sx = 0, sy = 0, sxx = 0, sxy = 0;
      for (int k = lo; k <= hi; k++) {
        final x = (pts[k].t - t) / 1000.0;
        sx += x;
        sy += med[k];
        sxx += x * x;
        sxy += x * med[k];
      }
      final den = m * sxx - sx * sx;
      if (m < 4 || den.abs() < 1e-6) {
        out[i] = sy / m;
      } else {
        final slope = (m * sxy - sx * sy) / den;
        out[i] = (sy - slope * sx) / m; // intercept at x = 0, i.e. at this fix
      }
    }
    return out;
  }

  /// Altitude of fix [i] unless it is a spike relative to the fixes [a]..[b]
  /// around it, in which case the window median is used instead (a Hampel-style
  /// filter). The tolerance grows with the trend across the window so the
  /// genuine start and end of a steep descent are not clipped.
  double _despiked(List<double> alt, int a, int b, int i, List<double> buf) {
    final m = b - a + 1;
    final raw = alt[i];
    if (m < 3) return raw;
    double median(int from, int to) {
      buf.clear();
      for (int k = from; k <= to; k++) {
        buf.add(alt[k]);
      }
      buf.sort();
      final c = buf.length;
      return c.isOdd ? buf[c ~/ 2] : (buf[c ~/ 2 - 1] + buf[c ~/ 2]) / 2;
    }

    final mid = a + m ~/ 2;
    final trend = m >= 4 ? (median(mid, b) - median(a, mid - 1)).abs() : 0.0;
    final all = median(a, b);
    return (raw - all).abs() > config.altSpikeThresholdM + trend ? all : raw;
  }

  /// Horizontal speed and vertical rate over a time window centred on each fix.
  void _windowRates(List<TrackPoint> pts, List<double> alt, List<double> cum, List<double> hSpeed,
      List<double> vRate) {
    final n = pts.length;
    int sLo = 0, sHi = 0, vLo = 0, vHi = 0;
    for (int i = 0; i < n; i++) {
      final t = pts[i].t;
      while (pts[sLo].t < t - config.speedHalfWindowMs) {
        sLo++;
      }
      if (sHi < i) sHi = i;
      while (sHi + 1 < n && pts[sHi + 1].t <= t + config.speedHalfWindowMs) {
        sHi++;
      }
      while (pts[vLo].t < t - config.vertRateHalfWindowMs) {
        vLo++;
      }
      if (vHi < i) vHi = i;
      while (vHi + 1 < n && pts[vHi + 1].t <= t + config.vertRateHalfWindowMs) {
        vHi++;
      }
      int a = sLo, b = sHi;
      if (a == b) {
        // Isolated fix (gap on both sides): fall back to its direct neighbours.
        if (a > 0) a--;
        if (b + 1 < n) b++;
      }
      final dtS = (pts[b].t - pts[a].t) / 1000.0;
      hSpeed[i] = dtS > 0 ? (cum[b] - cum[a]) / dtS : 0;

      a = vLo;
      b = vHi;
      if (a == b) {
        if (a > 0) a--;
        if (b + 1 < n) b++;
      }
      final dtV = (pts[b].t - pts[a].t) / 1000.0;
      vRate[i] = dtV > 0 ? (alt[b] - alt[a]) / dtV : 0;
    }
  }

  /// Per-fix speed: receiver speed when present, otherwise derived from
  /// positions; then the middle of each reading and the two beside it, which
  /// removes single-fix spikes and keeps a top speed held for two seconds
  /// (a wider median shaved several km/h off every short burst); capped by
  /// the speed implied by the positions around it and by what the height
  /// lost over the preceding seconds can have given.
  List<double> _robustSpeed(List<TrackPoint> pts, List<double> alt, List<double> cum, List<double> hSpeed) {
    final n = pts.length;
    final rawV = List<double>.filled(n, 0);
    for (int i = 0; i < n; i++) {
      double v = pts[i].speed;
      if (!(v >= 0) || !v.isFinite) {
        if (i > 0 && pts[i].t - pts[i - 1].t <= 5000) {
          v = (cum[i] - cum[i - 1]) / ((pts[i].t - pts[i - 1].t) / 1000.0);
        } else {
          v = hSpeed[i];
        }
      }
      rawV[i] = math.max(v, _movedSpeed(pts, i));
    }
    final out = List<double>.filled(n, 0);
    for (int i = 0; i < n; i++) {
      // The readings a second either side (not across a hole in the track).
      final before = i > 0 && pts[i].t - pts[i - 1].t <= 2500 ? rawV[i - 1] : null;
      final after = i + 1 < n && pts[i + 1].t - pts[i].t <= 2500 ? rawV[i + 1] : null;
      double v = rawV[i];
      if (before != null && after != null) {
        // The middle one of the three: a single wild reading, up or down,
        // goes; a peak held for two fixes stands.
        final lo = math.min(before, after), hi = math.max(before, after);
        v = v < lo ? lo : (v > hi ? hi : v);
      } else {
        // One neighbour only: it cannot vouch for much more than itself.
        final nb = before ?? after;
        if (nb != null && v > nb * 1.3 + 2) v = nb * 1.3 + 2;
      }
      // Whatever the receiver claims, it cannot be far above what the positions
      // over the surrounding seconds say (catches bursts of bad speed readings).
      final cap = hSpeed[i] * 1.6 + 3;
      if (v > cap) v = cap;
      // Nor, where the fixes either side are good, far above the way made
      // between them.
      if (before != null && after != null) {
        final accA = pts[i - 1].accuracy, accB = pts[i + 1].accuracy;
        final dt = (pts[i + 1].t - pts[i - 1].t) / 1000.0;
        if (accA >= 0 && accB >= 0 && accA <= 15 && accB <= 15 && dt > 0) {
          final local = (cum[i + 1] - cum[i - 1]) / dt * 1.2 + 1.5;
          if (v > local) v = local;
        }
      }
      out[i] = math.min(v, config.maxPlausibleSpeed);
    }
    // Twice, so that a bad reading cannot vouch for the next one; not more,
    // so that a speed still depends only on the fixes of the last minute.
    return _energyBound(pts, alt, _energyBound(pts, alt, out));
  }

  /// Some phones go on reporting a speed of nothing for half a minute after a
  /// long stand (the queue, then the lift moves off) while their positions
  /// march away. Where the fixes of the last seconds are clearly apart, more
  /// than their accuracy allows, and the reported speed is under half of what
  /// that takes, as it was through most of them, the positions are believed: most of the speed they imply.
  /// Looks back only, so the newest fix is judged live as it will be later.
  double _movedSpeed(List<TrackPoint> pts, int i) {
    int a = i;
    while (a > 0 && pts[i].t - pts[a - 1].t <= 12000) {
      a--;
    }
    final dt = (pts[i].t - pts[a].t) / 1000.0;
    if (dt < 1.5) return 0;
    final accA = pts[a].accuracy, accI = pts[i].accuracy;
    if (!(accA >= 0 && accI >= 0) || accA > 25 || accI > 25) return 0;
    final net = haversine(pts[a].lat, pts[a].lon, pts[i].lat, pts[i].lon);
    if (net < math.max(12.0, accA + accI)) return 0;
    final moved = net / dt;
    // Still moving at this very fix: coming to a stand is not a stuck speed.
    final stepS = (pts[i].t - pts[i - 1].t) / 1000.0;
    final step = haversine(pts[i - 1].lat, pts[i - 1].lon, pts[i].lat, pts[i].lon);
    if (stepS <= 0 || stepS > 12 || step / stepS < 1.5) return 0;
    final v = pts[i].speed;
    if (!(v >= 0 && v < 0.5 * moved)) return 0;
    // Stuck, not braking: most of those seconds were reported as standing.
    int still = 0;
    for (int k = a; k <= i; k++) {
      if (pts[k].speed >= 0 && pts[k].speed < 1) still++;
    }
    return 2 * still > i - a + 1 ? 0.8 * moved : 0;
  }

  /// Positions that jump about (a receiver that reports no accuracy to reject
  /// them by) imply any speed at all. Whatever the positions say, energy is
  /// conserved: against every fix a little earlier, the speed now is at most
  /// the speed then plus a free fall through the height lost since. Looking
  /// back 10 s and more, an honest reading is far inside this (a skier doing
  /// 90 km/h loses several times the slack in that time).
  List<double> _energyBound(List<TrackPoint> pts, List<double> alt, List<double> v) {
    final out = List<double>.of(v);
    int lo = 0, hi = 0;
    for (int i = 0; i < pts.length; i++) {
      final t = pts[i].t;
      while (pts[lo].t < t - config.speedGainMaxMs) {
        lo++;
      }
      while (hi < i && pts[hi].t <= t - config.speedGainMinMs) {
        hi++;
      }
      // Some loggers repeat the last altitude for many seconds. One that has
      // not changed at all in that time says nothing about the height lost.
      if (hi > lo && pts[hi - 1].alt == pts[i].alt) continue;
      for (int j = lo; j < hi; j++) {
        final drop = math.max(0.0, alt[j] - alt[i]);
        final limit = math.sqrt(v[j] * v[j] + 2 * 9.81 * (drop + config.speedGainSlackM));
        if (out[i] > limit) out[i] = limit;
      }
    }
    return out;
  }

  double _tailVertRate(List<TrackPoint> pts, List<double> alt) {
    final n = pts.length;
    final tEnd = pts[n - 1].t;
    int a = n - 1;
    while (a > 0 && tEnd - pts[a - 1].t <= 20000) {
      a--;
    }
    final dt = (tEnd - pts[a].t) / 1000.0;
    if (dt < 8) return 0;
    return (alt[n - 1] - alt[a]) / dt;
  }

  /// Speed at the newest fix from net displacement over the last few seconds
  /// (jitter while standing still must not read as movement).
  double _tailSpeed(List<TrackPoint> pts, List<double> cum, List<double> speed) {
    final n = pts.length;
    final tEnd = pts[n - 1].t;
    int a = n - 1;
    while (a > 0 && tEnd - pts[a - 1].t <= 8000) {
      a--;
    }
    final dt = (tEnd - pts[a].t) / 1000.0;
    if (a == n - 1 || dt < 3) return math.min(speed[n - 1], 1.0);
    return haversine(pts[a].lat, pts[a].lon, pts[n - 1].lat, pts[n - 1].lon) / dt;
  }

  // ---- lifts -----------------------------------------------------------

  List<_Range> _findLifts(List<TrackPoint> pts, List<double> alt, List<double> cum,
      List<double> hSpeed, List<double> vRate, int from) {
    final n = pts.length;
    final candidates = <_Range>[];
    bool inLift = false;
    int start = 0, lastUp = 0;
    for (int i = from; i < n; i++) {
      // A hole in the recording (no sky in a cabin or tunnel, recording
      // paused or restarted) hides whatever happened in it from the windowed
      // rates, which only see the fixes on one side. Judge the hole as one
      // step, on its own average climb and speed, by the same thresholds.
      bool holeStarts = false, holeContinues = false;
      if (i > from && pts[i].t - pts[i - 1].t > config.liftExitHoldMs) {
        final dt = (pts[i].t - pts[i - 1].t) / 1000.0;
        final rate = (alt[i] - alt[i - 1]) / dt;
        final v = (cum[i] - cum[i - 1]) / dt;
        holeStarts = rate >= config.liftEnterVertRate && v >= config.minLiftSpeed;
        holeContinues = rate >= config.liftExitVertRate && v >= config.minLiftSpeed * 0.5;
      }
      if (!inLift) {
        if (holeStarts) {
          inLift = true;
          start = i - 1;
          lastUp = i;
        } else if (vRate[i] >= config.liftEnterVertRate && hSpeed[i] >= config.minLiftSpeed) {
          inLift = true;
          start = i;
          lastUp = i;
        }
      } else {
        if (holeContinues || (vRate[i] >= config.liftExitVertRate && hSpeed[i] >= config.minLiftSpeed * 0.5)) {
          lastUp = i;
        } else if (pts[i].t - pts[lastUp].t > config.liftExitHoldMs) {
          candidates.add(_Range(start, lastUp));
          inLift = false;
        }
      }
    }
    if (inLift) candidates.add(_Range(start, lastUp));

    // Merge climbs split by a slow/flat stretch (mid-station, lift stoppage).
    final merged = <_Range>[];
    for (final c in candidates) {
      if (merged.isNotEmpty) {
        final prev = merged.last;
        final gapMs = pts[c.start].t - pts[prev.end].t;
        double minAlt = alt[prev.end];
        for (int k = prev.end; k <= c.start; k++) {
          if (alt[k] < minAlt) minAlt = alt[k];
        }
        final noDrop = alt[prev.end] - minAlt <= config.liftMergeMaxDropM;
        final moved =
            haversine(pts[prev.end].lat, pts[prev.end].lon, pts[c.start].lat, pts[c.start].lon);
        final shortGap = gapMs <= config.liftMergeGapMs;
        final stoppage =
            gapMs <= config.liftStoppageMergeGapMs && moved <= config.liftStoppageMaxMoveM;
        // A lift does not climb all the way: cables dip over a ridge, drag
        // lifts and gondolas have flat stretches, cabins crawl through a
        // mid-station. If the rider stayed on one straight line from the
        // start of the first climb to the end of the second, and the dip in
        // between is too small to have been a run, it is still one lift.
        final sameLine = gapMs <= config.liftStoppageMergeGapMs &&
            alt[prev.end] - minAlt < config.minRunVerticalM &&
            _followsStraightLine(pts, prev.start, c.end);
        if ((noDrop && (shortGap || stoppage)) || sameLine) {
          merged[merged.length - 1] = _Range(prev.start, c.end);
          continue;
        }
      }
      merged.add(c);
    }

    final lifts = <_Range>[];
    int floor = from; // lifts may not overlap the previous one
    for (final c in merged) {
      // The windowed rate blurs the ends by a few seconds: snap the start to the
      // lowest and the end to the highest nearby smoothed altitude.
      // The search outwards stops at the first interval where the rider was
      // not moving, so a lift never swallows the queue or the stop at the top.
      int s = c.start;
      for (int k = c.start - 1;
          k >= floor && pts[c.start].t - pts[k].t <= 20000 && _moving(pts, cum, k);
          k--) {
        if (alt[k] < alt[s]) s = k;
      }
      for (int k = c.start; k < c.end && pts[k].t - pts[c.start].t <= 10000; k++) {
        if (alt[k] < alt[s]) s = k;
      }
      int e = c.end;
      for (int k = c.end + 1;
          k < n && pts[k].t - pts[c.end].t <= 20000 && _moving(pts, cum, k - 1);
          k++) {
        if (alt[k] > alt[e]) e = k;
      }
      for (int k = c.end; k > s && pts[c.end].t - pts[k].t <= 10000; k--) {
        if (alt[k] > alt[e]) e = k;
      }
      if (e <= s || !_climbsLikeALift(pts, alt, cum, s, e)) continue;
      lifts.add(_Range(s, e));
      floor = e;
    }
    return lifts;
  }

  /// Whether the fixes [s]..[e] gain enough height, for long enough, at lift
  /// speed and straight enough to be a lift on the evidence of the climb.
  bool _climbsLikeALift(List<TrackPoint> pts, List<double> alt, List<double> cum, int s, int e) {
    if (e <= s) return false;
    final gain = alt[e] - alt[s];
    final durMs = pts[e].t - pts[s].t;
    final path = cum[e] - cum[s];
    final net = haversine(pts[s].lat, pts[s].lon, pts[e].lat, pts[e].lon);
    final avg = path / (durMs / 1000.0);
    if (gain < config.minLiftVerticalM) return false;
    if (durMs < config.minLiftDurationMs) return false;
    if (avg < config.minLiftSpeed || avg > config.maxLiftSpeed) return false;
    if (path > 0 && net / path < config.minLiftStraightness) return false;
    return true;
  }

  /// Lifts when mapped lift lines are known: rides on a line
  /// ([TrackOnLines.rides]) together with the climbs of [_findLifts].
  ///
  /// Works forwards one lift at a time and starts afresh from the end of
  /// each, so that what comes after a lift never depends on what came before
  /// it ([IncrementalAnalyzer] relies on that).
  ///
  /// A ride is a lift from where the rider starts moving along the line to
  /// where they stop, however little of that climbs. Climbing found right
  /// before or after it that would be a lift in its own right is the same
  /// lift (the track strayed from the mapped line), unless it belongs to the
  /// next ride. Climbs with no ride on them are lifts as they always were.
  ///
  /// [decidedAt] receives [TrackAnalysis.liftDecidedAt].
  List<_Range> _findLiftsOnLines(List<TrackPoint> pts, List<double> alt, List<double> cum,
      List<double> hSpeed, List<double> vRate, int from, TrackOnLines onLines, List<int> decidedAt) {
    final lifts = <_Range>[];
    int cursor = from;
    while (cursor < pts.length - 1) {
      final origin = cursor;
      final climbs = _findLifts(pts, alt, cum, hSpeed, vRate, cursor);
      final rides = onLines.rides(alt, from: cursor);
      if (rides.isEmpty) {
        if (climbs.isEmpty) break;
        lifts.add(climbs.first);
      } else if (climbs.isNotEmpty && climbs.first.end <= rides.first.startIndex) {
        lifts.add(climbs.first);
      } else {
        final ride = rides.first;
        int s = ride.startIndex, e = ride.endIndex;
        if (ride.climbs) {
          // The ends of a climb are only known to within the reach of the
          // smoothing; inside that the climb's end stands, as without a map.
          final blurMs = config.vertRateHalfWindowMs + 20000;
          bool sameLift(int a, int b) => pts[b].t - pts[a].t <= blurMs || _climbsLikeALift(pts, alt, cum, a, b);
          if (climbs.isNotEmpty && climbs.first.start < s && sameLift(climbs.first.start, s)) {
            s = climbs.first.start;
          }
          for (final c in climbs) {
            if (c.start >= e) break;
            if (c.end <= e) continue;
            if (rides.length > 1 && rides[1].startIndex < c.end) {
              final stop = rides[1].startIndex;
              if (_climbsLikeALift(pts, alt, cum, e, stop)) e = stop;
            } else if (sameLift(e, c.end)) {
              e = c.end;
            }
            break;
          }
        }
        // Named after the line only if the ride is most of the lift.
        final mostly = 2 * (ride.endTime - ride.startTime) >= pts[e].t - pts[s].t;
        lifts.add(_Range(s, e, mostly ? ride.name : null));
      }
      cursor = lifts.last.end;

      // What this lift was decided on: its own fixes, any climb reaching
      // beyond it, and the absence of a ride that starts before those end or
      // carries straight on from them as the lift's next section. A pass
      // along a line still under way there may yet become such a ride.
      int reach = cursor;
      for (final c in climbs) {
        if (c.start >= cursor) break;
        if (c.end > reach) reach = c.end;
      }
      final pending = onLines.pendingFrom(from: origin);
      int at = pending < pts.length && pts[pending].t <= pts[reach].t + TrackOnLines.maxStallMs
          ? TrackAnalysis.undecided
          : pts[reach].t;
      if (decidedAt.isNotEmpty && decidedAt.last > at) at = decidedAt.last;
      decidedAt.add(at);
    }
    return lifts;
  }

  Segment _liftSegment(List<TrackPoint> pts, List<double> alt, List<double> cum, List<double> speed,
      int s, int e, {String? name, int queueMs = 0}) {
    double maxV = 0;
    for (int k = s; k <= e; k++) {
      if (speed[k] > maxV) maxV = speed[k];
    }
    return Segment(
      type: SegmentType.lift,
      startIndex: s,
      endIndex: e,
      startTime: pts[s].t,
      endTime: pts[e].t,
      distanceM: cum[e] - cum[s],
      verticalGainM: alt[e] - alt[s],
      maxSpeed: maxV,
      movingMs: pts[e].t - pts[s].t,
      queueMs: queueMs,
      startAlt: alt[s],
      endAlt: alt[e],
      name: name,
    );
  }

  /// The fix at which the rider joined the queue for the lift boarded at
  /// fix [s], looking back no further than fix [from]; [s] itself when there
  /// was no queue. Queueing is the time just before boarding spent near
  /// where one got on, shuffling forward: never faster than
  /// [ClassifierConfig.queueMaxSpeed] (skiing in is not queueing yet) and
  /// never standing for [ClassifierConfig.queueMaxStandMs].
  int _queueStart(List<TrackPoint> pts, List<double> cum, int from, int s) {
    int q = s;
    for (int k = s - 1; k >= from; k--) {
      final dt = pts[k + 1].t - pts[k].t;
      if (dt <= 0) continue;
      if (dt > config.queueMaxStandMs) break;
      if (pts[s].t - pts[k].t > config.queueMaxMs) break;
      if ((cum[k + 1] - cum[k]) / (dt / 1000.0) > config.queueMaxSpeed) break;
      if (haversine(pts[k].lat, pts[k].lon, pts[s].lat, pts[s].lon) > config.queueRadiusM) break;
      q = k;
    }
    // A queue takes a while and moves: a few seconds, or no way made towards
    // the lift, is merely standing where one got on.
    if (pts[s].t - pts[q].t < config.queueMinMs) return s;
    if (haversine(pts[q].lat, pts[q].lon, pts[s].lat, pts[s].lon) < config.queueMinMoveM) return s;
    return q;
  }

  /// The queue from fix [q] to boarding at fix [s] as stopped time, joined to
  /// a stop that led straight into it.
  void _addQueue(List<TrackPoint> pts, List<double> alt, int q, int s, List<Segment> out) {
    if (q >= s) return;
    int from = q;
    if (out.isNotEmpty && out.last.type == SegmentType.idle && out.last.endIndex == q) {
      from = out.removeLast().startIndex;
    }
    out.add(Segment(
      type: SegmentType.idle,
      startIndex: from,
      endIndex: s,
      startTime: pts[from].t,
      endTime: pts[s].t,
      startAlt: alt[from],
      endAlt: alt[s],
    ));
  }

  // ---- runs and idle ---------------------------------------------------

  /// Classify the fixes [a]..[b] (inclusive) that lie between two uphill
  /// lifts: first carve out any lift ridden downhill, then runs and idle time.
  void _classifyRegion(List<TrackPoint> pts, List<double> alt, List<double> cum, List<double> speed,
      int a, int b, List<Segment> out) {
    int cursor = a;
    if (config.detectDownLifts) {
      for (final d in _findDownLifts(pts, alt, cum, a, b)) {
        final q = _queueStart(pts, cum, cursor, d.start);
        _classifyBetweenLifts(pts, alt, cum, speed, cursor, q, out);
        _addQueue(pts, alt, q, d.start, out);
        out.add(_liftSegment(pts, alt, cum, speed, d.start, d.end, queueMs: pts[d.start].t - pts[q].t));
        cursor = d.end;
      }
    }
    _classifyBetweenLifts(pts, alt, cum, speed, cursor, b, out);
  }

  /// Machine-like descents inside [a]..[b]; see [ClassifierConfig.detectDownLifts].
  List<_Range> _findDownLifts(List<TrackPoint> pts, List<double> alt, List<double> cum, int a, int b) {
    final out = <_Range>[];
    if (b <= a || pts[b].t - pts[a].t < config.minDownLiftDurationMs) return out;
    // Cut the stretch into blocks of ~downLiftBlockMs; chords between block
    // ends are long enough that GPS jitter hardly affects speed or bearing.
    final edge = <int>[a];
    for (int i = a + 1; i <= b; i++) {
      if (pts[i].t - pts[edge.last].t >= config.downLiftBlockMs) edge.add(i);
    }
    final m = edge.length - 1;
    if (m < 2) return out;
    final v = List<double>.filled(m, 0);
    final len = List<double>.filled(m, 0);
    final brg = List<double>.filled(m, 0);
    for (int j = 0; j < m; j++) {
      final p = pts[edge[j]], q = pts[edge[j + 1]];
      len[j] = haversine(p.lat, p.lon, q.lat, q.lon);
      v[j] = len[j] / ((q.t - p.t) / 1000.0);
      brg[j] = bearing(p.lat, p.lon, q.lat, q.lon);
    }
    bool speedOk(double x) => x >= config.downLiftMinSpeed && x <= config.downLiftMaxSpeed;
    int i = 0;
    while (i < m) {
      if (!speedOk(v[i])) {
        i++;
        continue;
      }
      int j = i;
      double minV = v[i], maxV = v[i], path = len[i];
      while (j + 1 < m) {
        final nv = v[j + 1];
        if (!speedOk(nv)) break;
        final lo = math.min(minV, nv), hi = math.max(maxV, nv);
        if (hi > lo * config.downLiftSpeedRatio) break;
        final dev = ((brg[j + 1] - brg[i] + 540) % 360 - 180).abs();
        if (dev > config.downLiftMaxBearingDevDeg) break;
        minV = lo;
        maxV = hi;
        j++;
        path += len[j];
      }
      int s = edge[i], e = edge[j + 1];
      final net = haversine(pts[s].lat, pts[s].lon, pts[e].lat, pts[e].lon);
      if (pts[e].t - pts[s].t >= config.minDownLiftDurationMs &&
          alt[s] - alt[e] >= config.minDownLiftDropM &&
          path > 0 &&
          net / path >= config.downLiftMinStraightness &&
          (alt[s] - alt[e]) / net >= config.downLiftMinGrade &&
          _followsStraightLine(pts, s, e)) {
        // Blocks are coarse: grow the ends fix by fix while the motion still
        // matches (still moving, no gap), up to one block each way.
        final floor = out.isEmpty ? a : out.last.end;
        bool fits(int k) {
          final dt = (pts[k + 1].t - pts[k].t) / 1000.0;
          if (dt <= 0 || dt > 10) return false;
          return _moving(pts, cum, k);
        }

        while (s > floor && pts[edge[i]].t - pts[s - 1].t <= config.downLiftBlockMs && fits(s - 1)) {
          s--;
        }
        while (e < b && pts[e + 1].t - pts[edge[j + 1]].t <= config.downLiftBlockMs && fits(e)) {
          e++;
        }
        out.add(_Range(s, e));
        // Continue with the first block that starts at or after the lift's end.
        i = j + 1;
        while (i < m && edge[i] < e) {
          i++;
        }
      } else {
        i++;
      }
    }
    return out;
  }

  /// A cabin on a cable travels in a straight line and never turns: nearly
  /// every fix lies close to the line from [s] to [e], and the receiver's
  /// course (when it reports one) stays on that line's bearing. A skier making
  /// even gentle, regular turns fails one or the other.
  bool _followsStraightLine(List<TrackPoint> pts, int s, int e) {
    final p = pts[s], q = pts[e];
    final line = bearing(p.lat, p.lon, q.lat, q.lon);
    int total = 0, near = 0, withCourse = 0, onCourse = 0;
    for (int k = s; k <= e; k++) {
      total++;
      if (distanceToSegment(pts[k].lat, pts[k].lon, p.lat, p.lon, q.lat, q.lon) <= config.downLiftMaxLateralM) near++;
      final h = pts[k].heading;
      if (h >= 0) {
        withCourse++;
        if (((h - line + 540) % 360 - 180).abs() <= config.downLiftMaxBearingDevDeg) onCourse++;
      }
    }
    if (near < total * 0.9) return false;
    if (withCourse >= total * 0.5 && onCourse < withCourse * 0.8) return false;
    return true;
  }

  /// Classify the fixes [a]..[b] (inclusive) that lie between two lifts.
  void _classifyBetweenLifts(List<TrackPoint> pts, List<double> alt, List<double> cum,
      List<double> speed, int a, int b, List<Segment> out) {
    if (b <= a) return;
    int firstMoving = -1, lastMoving = -1;
    for (int k = a; k < b; k++) {
      if (_moving(pts, cum, k)) {
        if (firstMoving < 0) firstMoving = k;
        lastMoving = k;
      }
    }
    Segment idle(int s, int e) => Segment(
          type: SegmentType.idle,
          startIndex: s,
          endIndex: e,
          startTime: pts[s].t,
          endTime: pts[e].t,
          startAlt: alt[s],
          endAlt: alt[e],
        );
    if (firstMoving < 0) {
      out.add(idle(a, b));
      return;
    }
    final s = firstMoving;
    final e = lastMoving + 1;
    double dist = 0, drop = 0, maxV = 0;
    int movingMs = 0, pauseMs = 0, stood = 0;
    // Way made since last standing: a few steps between two stands (round a
    // terrace, to the next table) do not make two pauses of one break.
    double since = 0;
    double ref = alt[s];
    bool wasMoving = true;
    for (int k = s; k < e; k++) {
      final moving = _moving(pts, cum, k);
      if (!moving) {
        stood += pts[k + 1].t - pts[k].t;
        since = 0;
      }
      if (moving) {
        since += cum[k + 1] - cum[k];
        // Properly off again: what was stood through was a pause if short.
        if (stood > 0 && since >= config.pauseEndsAfterM) {
          if (stood < config.pauseMaxMs) pauseMs += stood;
          stood = 0;
        }
        // After a stop the altitude estimate may have wandered: start afresh so
        // GPS drift during lunch is not counted as descent.
        if (!wasMoving) ref = alt[k];
        final dh = cum[k + 1] - cum[k];
        final dv = alt[k + 1] - alt[k];
        dist += math.sqrt(dh * dh + dv * dv);
        movingMs += pts[k + 1].t - pts[k].t;
        if (speed[k] > maxV) maxV = speed[k];
        if (speed[k + 1] > maxV) maxV = speed[k + 1];
        final d = alt[k + 1] - ref;
        if (d <= -config.verticalDeadbandM) {
          drop += -d;
          ref = alt[k + 1];
        } else if (d >= config.verticalDeadbandM) {
          ref = alt[k + 1];
        }
      }
      wasMoving = moving;
    }
    if (stood > 0 && stood < config.pauseMaxMs) pauseMs += stood;
    if (drop < config.minRunVerticalM || dist < config.minRunDistanceM) {
      out.add(idle(a, b));
      return;
    }
    if (s > a) out.add(idle(a, s));
    out.add(Segment(
      type: SegmentType.run,
      startIndex: s,
      endIndex: e,
      startTime: pts[s].t,
      endTime: pts[e].t,
      distanceM: dist,
      verticalDropM: drop,
      maxSpeed: maxV,
      movingMs: movingMs,
      pauseMs: pauseMs,
      startAlt: alt[s],
      endAlt: alt[e],
    ));
    if (e < b) out.add(idle(e, b));
  }

  /// Whether the skier was moving between fix [k] and fix [k]+1.
  ///
  /// Judged on net displacement over a window around the interval, so GPS
  /// jitter while standing still (which produces fixes that hop a few metres
  /// back and forth) does not count as movement.
  bool _moving(List<TrackPoint> pts, List<double> cum, int k) {
    final dt = (pts[k + 1].t - pts[k].t) / 1000.0;
    if (dt <= 0) return false;
    if ((cum[k + 1] - cum[k]) / dt < config.idleSpeed) return false;
    int a = k, b = k + 1;
    while (a > 0 && pts[k].t - pts[a - 1].t <= config.idleWindowMs) {
      a--;
    }
    while (b + 1 < pts.length && pts[b + 1].t - pts[k + 1].t <= config.idleWindowMs) {
      b++;
    }
    final wdt = (pts[b].t - pts[a].t) / 1000.0;
    final net = haversine(pts[a].lat, pts[a].lon, pts[b].lat, pts[b].lon);
    return net / wdt >= config.idleSpeed;
  }

  /// Totals for [segments], which must lie within fixes [from]..[to] of [pts].
  DayStats statsFor(List<TrackPoint> pts, List<double> alt, Iterable<Segment> segments, int from, int to) {
    double top = 0, vert = 0, dist = 0, liftVert = 0, liftDist = 0;
    int runs = 0, lifts = 0, skiMs = 0, liftMs = 0, queueMs = 0, pauseMs = 0;
    for (final s in segments) {
      switch (s.type) {
        case SegmentType.run:
          runs++;
          pauseMs += s.pauseMs;
          vert += s.verticalDropM;
          dist += s.distanceM;
          skiMs += s.movingMs;
          if (s.maxSpeed > top) top = s.maxSpeed;
        case SegmentType.lift:
          lifts++;
          liftMs += s.durationMs;
          queueMs += s.queueMs;
          if (s.verticalGainM > 0) liftVert += s.verticalGainM;
          liftDist += s.distanceM;
        case SegmentType.idle:
          break;
      }
    }
    double maxAlt = alt[from], minAlt = alt[from];
    for (int i = from; i <= to; i++) {
      final a = alt[i];
      if (a > maxAlt) maxAlt = a;
      if (a < minAlt) minAlt = a;
    }
    final total = pts[to].t - pts[from].t;
    return DayStats(
      topSpeed: top,
      verticalDescentM: vert,
      skiDistanceM: dist,
      runCount: runs,
      liftCount: lifts,
      skiMs: skiMs,
      liftMs: liftMs,
      idleMs: math.max(0, total - skiMs - liftMs),
      queueMs: queueMs,
      pauseMs: pauseMs,
      maxAltitudeM: maxAlt,
      minAltitudeM: minAlt,
      liftVerticalM: liftVert,
      liftDistanceM: liftDist,
      firstTime: pts[from].t,
      lastTime: pts[to].t,
      pointCount: to - from + 1,
    );
  }
}

/// Stateful version of [MotionClassifier.clean]: feed fixes in recording order.
class TrackCleaner {
  final ClassifierConfig config;
  TrackPoint? _last;
  int _rejectedInARow = 0;

  TrackCleaner([this.config = const ClassifierConfig()]);

  /// Whether [p] is usable (accurate enough, in order, not a teleport).
  bool accept(TrackPoint p) {
    if (p.accuracy > config.maxAccuracyM) return false;
    if (!p.lat.isFinite || !p.lon.isFinite || !p.alt.isFinite) return false;
    final prev = _last;
    if (prev != null) {
      final dt = p.t - prev.t;
      if (dt <= 0) return false;
      final d = haversine(prev.lat, prev.lon, p.lat, p.lon);
      // A jump needing an impossible speed is a bad fix. If several fixes in a
      // row "teleport", the earlier accepted fix was the bad one: resync.
      if (d / (dt / 1000.0) > config.maxPlausibleSpeed && d > 30 && _rejectedInARow < 3) {
        _rejectedInARow++;
        return false;
      }
    }
    _rejectedInARow = 0;
    _last = p;
    return true;
  }
}

class _Range {
  final int start;
  final int end;

  /// For a lift found on a mapped line: the line's name.
  final String? name;
  const _Range(this.start, this.end, [this.name]);
}

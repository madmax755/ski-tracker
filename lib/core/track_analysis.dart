/// What a recording is found to hold: its runs, lifts and stops, and the
/// numbers of the day.
library;

import 'dart:math' as math;

import 'map_way.dart';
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

  /// A speed reading may stand this far (m/s) above both readings beside
  /// it: a skier gains and loses that much within a second, so the single
  /// fastest second of a run is not a wild reading. Further above either of
  /// them it is, and the higher of the two stands in for it.
  final double speedPeakSlack;

  /// Speed is measured along the slope: the receiver's is the speed over the
  /// map, and the fall of the ground under the fixes around is added to it.
  /// The slope is not believed to be steeper than this (rise over run), and
  /// is only taken where those fixes cover [slopeMinDistanceM] of ground;
  /// half of that or less, and the speed stays the one over the map.
  final double slopeMaxGradient;
  final double slopeMinDistanceM;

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
    this.speedPeakSlack = 1.5,
    this.slopeMaxGradient = 0.84,
    this.slopeMinDistanceM = 40,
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

  /// The piste's difficulty when known.
  Difficulty? difficulty;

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

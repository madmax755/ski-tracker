import 'fused_altitude.dart';
import 'lift_lines.dart';
import 'motion_classifier.dart';
import 'track_point.dart';

/// Keeps a recording classified as fixes arrive, without re-classifying the
/// whole day each time.
///
/// Once a lift has finished long enough ago that nothing arriving now can
/// change it ([settleMs]), everything up to the end of that lift is frozen:
/// its segments and totals are kept as they are. Each [update] then only
/// re-classifies from that lift's end onwards (plus a little context before it
/// for the smoothing windows), so the cost depends on how long ago the last
/// settled lift ended, not on the length of the day.
///
/// The result matches [MotionClassifier.analyze] on the full recording, with
/// the same [lines].
class IncrementalAnalyzer {
  final MotionClassifier classifier;

  /// A lift is settled when it ended at least this long before the newest fix.
  /// Must exceed every look-back of the classifier (the longest is the 5 min
  /// lift-stoppage merge). With lift lines a lift can depend on more than
  /// what lies before its end: see [TrackAnalysis.liftDecidedAt].
  final int settleMs;

  /// How much recording before the frozen boundary is given as context.
  final int contextMs;

  IncrementalAnalyzer({
    this.classifier = const MotionClassifier(),
    this.settleMs = 10 * 60 * 1000,
    this.contextMs = 3 * 60 * 1000,
    this._lines,
  }) : _cleaner = TrackCleaner(classifier.config);

  LiftLines? _lines;

  /// The mapped lift lines of the area, when known. They may arrive or change
  /// in the middle of a recording (the map loads after tracking starts):
  /// what was frozen was classified without them, so the next [update]
  /// classifies the whole recording once more.
  LiftLines? get lines => _lines;
  set lines(LiftLines? value) {
    if (identical(value, _lines)) return;
    _lines = value;
    _frozen.clear();
    _frozenStats = DayStats.empty;
    _cut = 0;
    _dirty = _points.isNotEmpty;
  }

  final TrackCleaner _cleaner;
  final List<TrackPoint> _points = [];

  /// Altitude per fix before smoothing. Causal, so it never changes once
  /// worked out, frozen or not, and needs no context window.
  final AltitudeFusion _fusion = AltitudeFusion();
  final List<double> _altitude = [];
  final List<double> _speed = [];
  final List<Segment> _frozen = [];
  DayStats _frozenStats = DayStats.empty;

  /// Index (into [_points]) where the frozen part ends; 0 = nothing frozen.
  int _cut = 0;
  bool _dirty = false;
  TrackAnalysis _analysis = TrackAnalysis.empty;

  /// Number of usable fixes received.
  int get length => _points.length;

  /// Fixes currently re-classified on each update (for tests/diagnostics).
  int get liveWindowLength => _points.isEmpty ? 0 : _points.length - _contextStart();

  /// True when fixes were added since the last [update].
  bool get isDirty => _dirty;

  /// The newest classification (as of the last [update]).
  TrackAnalysis get analysis => _analysis;

  /// Add a raw fix. Cheap; call [update] to refresh [analysis].
  void add(TrackPoint p) {
    if (_cleaner.accept(p)) {
      _points.add(p);
      _fusion.add(p);
      _dirty = true;
    }
  }

  void addAll(Iterable<TrackPoint> points) {
    for (final p in points) {
      add(p);
    }
  }

  int _contextStart() {
    if (_cut == 0) return 0;
    int i = _cut;
    final limit = _points[_cut].t - contextMs;
    // Enough time for every smoothing window, and never fewer than a handful
    // of fixes (sparse data borrows direct neighbours).
    while (i > 0 && (_points[i - 1].t >= limit || _cut - i < 12)) {
      i--;
    }
    return i;
  }

  /// Re-classify the unfrozen tail and return the combined result.
  TrackAnalysis update() {
    if (!_dirty) return _analysis;
    _dirty = false;
    final n = _points.length;
    final ctx = _contextStart();
    final tailPoints = ctx == 0 ? _points : _points.sublist(ctx);
    final fused = _fusion.values;
    final tail = classifier.analyzeClean(tailPoints,
        start: _cut - ctx, lines: _lines, fused: ctx == 0 ? fused : fused.sublist(ctx));

    // Global per-fix arrays: frozen values stay, the tail is replaced.
    _altitude.length = _cut;
    _speed.length = _cut;
    for (int i = _cut; i < n; i++) {
      _altitude.add(tail.altitude[i - ctx]);
      _speed.add(tail.speed[i - ctx]);
    }
    final live = <Segment>[
      for (final s in tail.segments) _shift(s, ctx),
    ];

    _analysis = TrackAnalysis(
      points: _points,
      altitude: _altitude,
      speed: _speed,
      segments: [..._frozen, ...live],
      stats: _join(_frozenStats, tail.stats),
      config: classifier.config,
      tailVertRate: tail.tailVertRate,
      tailSpeed: tail.tailSpeed,
    );

    // Freeze up to the end of the newest settled uphill lift.
    final newest = _points.last.t;
    int freezeUpTo = -1;
    int lift = tail.liftDecidedAt.length;
    for (int i = live.length - 1; i >= 0; i--) {
      final s = live[i];
      if (s.type != SegmentType.lift) continue;
      lift--;
      final decidedAt = lift >= 0 ? tail.liftDecidedAt[lift] : s.endTime;
      if (s.verticalGainM >= classifier.config.minLiftVerticalM && newest - decidedAt >= settleMs) {
        freezeUpTo = i;
        break;
      }
    }
    if (freezeUpTo >= 0) {
      final settled = live.sublist(0, freezeUpTo + 1);
      final newCut = settled.last.endIndex;
      _frozenStats = _join(_frozenStats, classifier.statsFor(_points, _altitude, settled, _cut, newCut));
      _frozen.addAll(settled);
      _cut = newCut;
    }
    return _analysis;
  }

  static Segment _shift(Segment s, int by) {
    if (by == 0) return s;
    return Segment(
      type: s.type,
      startIndex: s.startIndex + by,
      endIndex: s.endIndex + by,
      startTime: s.startTime,
      endTime: s.endTime,
      distanceM: s.distanceM,
      verticalDropM: s.verticalDropM,
      verticalGainM: s.verticalGainM,
      maxSpeed: s.maxSpeed,
      movingMs: s.movingMs,
      pauseMs: s.pauseMs,
      queueMs: s.queueMs,
      startAlt: s.startAlt,
      endAlt: s.endAlt,
      name: s.name,
      difficulty: s.difficulty,
    );
  }

  /// Totals of two adjacent parts that share one boundary fix.
  static DayStats _join(DayStats a, DayStats b) {
    if (a.isEmpty) return b;
    if (b.isEmpty) return a;
    final c = DayStats.combine([a, b]);
    return DayStats(
      topSpeed: c.topSpeed,
      verticalDescentM: c.verticalDescentM,
      skiDistanceM: c.skiDistanceM,
      runCount: c.runCount,
      liftCount: c.liftCount,
      skiMs: c.skiMs,
      liftMs: c.liftMs,
      idleMs: c.idleMs,
      queueMs: c.queueMs,
      pauseMs: c.pauseMs,
      maxAltitudeM: c.maxAltitudeM,
      minAltitudeM: c.minAltitudeM,
      liftVerticalM: c.liftVerticalM,
      liftDistanceM: c.liftDistanceM,
      firstTime: c.firstTime,
      lastTime: c.lastTime,
      pointCount: c.pointCount - 1, // the boundary fix is in both parts
    );
  }
}

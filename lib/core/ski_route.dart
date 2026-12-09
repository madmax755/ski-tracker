/// Getting from one place on the mountain to another by piste and lift, and
/// how long it takes an ordinary skier (pure Dart).
///
/// The graph is built from the map's own lines: pistes run the way they are
/// drawn (OpenStreetMap draws them top to bottom), lifts from their first
/// point to their last (bottom to top) and cabins both ways. Lines are joined
/// where they come close, and the ends of lines are joined by short walks.
/// Everything here is an estimate from typical speeds, never a promise.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'pistes.dart';
import 'slope_status.dart';

/// Lines this close are one place: a skier crosses from one to the other.
const double joinRadiusM = 35;

/// The end of a line and anything this close can be walked between (a piste
/// that stops short of the lift's bottom station).
const double walkRadiusM = 120;

/// Furthest the start or the meet-up point may be from the nearest line.
const double reachRadiusM = 300;

// Kinds of edge.
const int _piste = 0, _lift = 1, _liftDown = 2, _join = 3, _walk = 4;

/// Along-the-line speed of an ordinary skier on a piste of this difficulty,
/// m/s, stops included (the line is straighter than the turns on it).
/// About 15 km/h on a blue: an ordinary skier on a busy afternoon, not
/// the fastest of the group.
double pisteSpeed(Difficulty? difficulty) => switch (difficulty) {
      Difficulty.novice => 3.0,
      Difficulty.easy => 4.2,
      Difficulty.intermediate => 4.5,
      Difficulty.advanced || null => 4.0,
      Difficulty.expert || Difficulty.freeride || Difficulty.extreme => 2.8,
    };

/// Speed of a lift along its line, m/s.
double liftSpeed(LiftType type) => switch (type) {
      LiftType.cableCar => 9.0,
      LiftType.funicular => 8.0,
      LiftType.gondola || LiftType.mixedLift => 5.0,
      LiftType.chairLift => 4.0,
      LiftType.dragLift || LiftType.tBar || LiftType.jBar || LiftType.platter || LiftType.other => 3.0,
      LiftType.ropeTow => 2.0,
      LiftType.magicCarpet => 0.8,
    };

/// Speeds learned from recorded rides, by the lift's way id (see
/// `lift_speeds.dart`); set by the app, replaced as a whole when it changes.
Map<int, double> learnedLiftSpeeds = const {};

/// The speed of lift [w] along its line: as learned from rides of it, held
/// within what a lift of its kind can plausibly run at, else its kind's.
double liftSpeedOf(Lift w) {
  final kind = liftSpeed(w.type);
  final learned = learnedLiftSpeeds[w.id];
  return learned == null ? kind : learned.clamp(0.5 * kind, 2 * kind);
}

/// Getting on: the queue and, for a cable car, the wait for the next cabin.
double liftBoardS(LiftType type) => switch (type) {
      LiftType.cableCar || LiftType.funicular => 300,
      LiftType.gondola || LiftType.mixedLift || LiftType.chairLift => 180,
      LiftType.magicCarpet => 60,
      LiftType.dragLift || LiftType.tBar || LiftType.jBar || LiftType.platter || LiftType.ropeTow || LiftType.other => 120,
    };

/// Lifts that may be ridden down as well as up: the ones with cabins.
bool rideableDown(LiftType type) => type.liftClass == LiftClass.cabin;

const double _walkSpeed = 0.8; // boots on snow, skis on the shoulder
const double _joinSpeed = 2.0; // a few skating steps across
const double _reachSpeed = 1.2; // off the lines, to the first one or the point
const double _downPenaltyS = 240; // riding down is a last resort, and not every cabin allows it

/// Seconds a ride down counts on top of the board and the ride.
const double rideDownExtraS = _downPenaltyS;

/// The rate an ordinary skier keeps on a run, m/s, as recorded (with turns).
const double typicalRunSpeed = 6.5;

/// How much faster or slower than [typicalRunSpeed] this skier's runs are
/// today, from [skiDistanceM] in [skiMs]; 1 when too little is known.
double speedScaleFrom({required double skiDistanceM, required int skiMs, required int runCount}) {
  if (runCount < 2 || skiMs < 10 * 60000 || skiDistanceM < 2000) return 1;
  final v = skiDistanceM / (skiMs / 1000);
  return (v / typicalRunSpeed).clamp(0.6, 1.6);
}

/// How fast this skier skis each colour against an ordinary skier: a factor
/// on piste speed (above 1: quicker). Lifts and walks are the same for all.
class Pace {
  /// For a colour nothing particular is known of.
  final double base;

  /// By [difficultyRank].
  final Map<int, double> byRank;

  /// Worked out from this skier's own runs (not the ordinary skier's).
  final bool personal;
  const Pace(this.base, {this.byRank = const {}, this.personal = false});

  static const ordinary = Pace(1);

  double of(Difficulty? difficulty) => byRank[difficultyRank(difficulty)] ?? base;

  @override
  bool operator ==(Object other) =>
      other is Pace &&
      other.base == base &&
      other.personal == personal &&
      other.byRank.length == byRank.length &&
      byRank.entries.every((e) => other.byRank[e.key] == e.value);

  @override
  int get hashCode => Object.hash(base, personal, Object.hashAllUnordered(byRank.entries.map((e) => Object.hash(e.key, e.value))));
}

/// How a route is chosen among the ways there are: the quickest, or the one
/// kindest to legs and nerves.
class RouteProfile {
  /// Prefer greens and blues: a red counts as twice its time, a black as
  /// five times, off-piste as ten.
  final bool easy;

  /// Leave out blacks, expert runs and ski routes altogether.
  final bool avoidBlack;
  const RouteProfile({this.easy = false, this.avoidBlack = false});

  static const fastest = RouteProfile();

  /// What a second on a piste of [difficulty] costs; null: not used at all.
  double? pisteWeight(Difficulty? difficulty) {
    final rank = difficultyRank(difficulty);
    if (avoidBlack && rank >= 4) return null;
    if (!easy) return 1;
    return switch (rank) { 0 => 1.5, 3 => 2.0, 4 => 5.0, 5 => 10.0, _ => 1.0 };
  }

  @override
  bool operator ==(Object other) => other is RouteProfile && other.easy == easy && other.avoidBlack == avoidBlack;

  @override
  int get hashCode => Object.hash(easy, avoidBlack);
}

/// How a stretch of a route is covered.
enum LegKind {
  piste,
  lift,

  /// A cabin ridden down.
  liftDown,
  walk;

  bool get isLift => this == lift || this == liftDown;
}

/// One stretch of a route on one line.
class RouteLeg {
  final LegKind kind;

  /// The piste or lift; null for a walk.
  final MapWay? way;
  final double seconds;
  final double lengthM;

  /// Where it goes, as lat, lon pairs in order (for drawing it).
  final List<double> path;
  const RouteLeg(this.kind, this.way, this.seconds, this.lengthM, {this.path = const []});

  String get name => way?.name ?? '';
}

/// A lift the route rides that closes before it would be boarded.
class LateLift {
  final Lift way;
  final String closes;
  const LateLift(this.way, this.closes);
}

class SkiRoute {
  final double seconds;
  final List<RouteLeg> legs;

  /// Lifts on the way that will have closed by the time they are reached:
  /// empty unless no route without them was found.
  final List<LateLift> lateLifts;

  /// Lifts and pistes on the way said to be closed today: empty unless there
  /// is no way without them.
  final List<MapWay> closedWays;
  const SkiRoute(this.seconds, this.legs, {this.lateLifts = const [], this.closedWays = const []});

  SkiRoute withClosed(List<MapWay> closed) => SkiRoute(seconds, legs, lateLifts: lateLifts, closedWays: closed);

  /// The lifts ridden, in order (each once).
  List<Lift> get lifts {
    final out = <Lift>[];
    for (final l in legs) {
      if (l.way case final Lift w when out.isEmpty || out.last != w) out.add(w);
    }
    return out;
  }

  /// The named lines that make up most of the way, in order: "Jerusalem",
  /// "Roc 1 chairlift", "Biolley". Long routes keep the first two and the
  /// last, with "…" between.
  List<String> get steps {
    final parts = <String>[];
    for (final l in legs) {
      if (l.seconds < 45) continue;
      final String part;
      switch (l.way) {
        case null:
          continue;
        case Piste(:final name):
          if (name.isEmpty) continue;
          part = name;
        case Lift(:final name, :final type):
          final what = type.label.toLowerCase();
          final base = name.isEmpty ? 'a $what' : '$name $what';
          part = l.kind == LegKind.liftDown ? '$base down' : base;
      }
      if (parts.isNotEmpty && parts.last == part) continue;
      parts.add(part);
    }
    return parts.length > 4 ? [...parts.take(2), '…', parts.last] : parts;
  }

  /// "Jerusalem → Roc 1 chairlift → Biolley"; '' when nothing is named.
  String get summary => steps.join(' → ');

  bool get usesLift => legs.any((l) => l.kind.isLift);
}

/// What is known about whether a line can be used: null for nothing known.
typedef StatusOf = SlopeStatus? Function(MapWay way);

int? _minutes(String? t) => t == null ? null : int.parse(t.substring(0, 2)) * 60 + int.parse(t.substring(3));

/// The routing graph of a set of ways. Build once per piste index ([of]).
class SkiGraph {
  final List<MapWay> ways;
  late final Float64List _lat, _lon;
  // Edges, all of them in one array each; [_first] / [_next] chain the edges
  // that leave each node.
  late final Int32List _first, _next, _src, _to, _way;
  late final Float32List _len;
  late final Uint8List _kind;
  late final _Grid _nodeGrid;

  int get nodeCount => _lat.length;
  int get edgeCount => _to.length;

  static final Expando<SkiGraph> _memo = Expando();

  /// The graph of [index]'s ways, built on first use and kept with it.
  static SkiGraph of(PisteIndex index) => _memo[index] ??= SkiGraph(index.ways);

  /// Whether [of] has the graph of [index] already.
  static bool isBuilt(PisteIndex index) => _memo[index] != null;

  /// Keep a graph built elsewhere (in another isolate) with its index.
  static void remember(PisteIndex index, SkiGraph graph) => _memo[index] = graph;

  SkiGraph(this.ways) {
    _build();
  }

  void _build() {
    // Pistes drawn as a line, and lifts. A piste drawn as an area outlines
    // the slope and says nothing of which way is down: it is left out.
    // Positions along a way are "segment index + fraction"; whole numbers
    // are its own points.
    final stops = List<Set<double>>.generate(ways.length, (_) => <double>{});
    final segGrid = _Grid();
    for (var w = 0; w < ways.length; w++) {
      final way = ways[w];
      final n = way.pointCount;
      if (n < 2 || way.isArea) continue;
      if (way.kind == MapWayKind.lift) {
        stops[w]..add(0)..add((n - 1).toDouble());
        continue;
      }
      for (var i = 0; i < n; i++) {
        stops[w].add(i.toDouble());
      }
      for (var i = 0; i + 1 < n; i++) {
        segGrid.addBox(way.coords[2 * i], way.coords[2 * i + 1], way.coords[2 * i + 2], way.coords[2 * i + 3], w * 1048576 + i);
      }
    }

    // Where a point of one line comes within [joinRadiusM] of another piste,
    // the nearest place on that piste becomes a stop too.
    final joins = <(int, double, int, double, double)>[];
    // A place along segment [i] of way [w], moved onto a point of the way
    // within 3 m of it.
    double snap(int w, int i, double t) {
      final c = ways[w].coords;
      final segLen = _metres(c[2 * i], c[2 * i + 1], c[2 * i + 2], c[2 * i + 3]);
      if (t * segLen < 3) return i.toDouble();
      if ((1 - t) * segLen < 3) return i + 1.0;
      return i + t;
    }

    void joinFrom(int w, int k) {
      final a = ways[w];
      final lat = a.coords[2 * k], lon = a.coords[2 * k + 1];
      final best = <int, (double, int, double)>{};
      for (final ref in segGrid.near(lat, lon, joinRadiusM)) {
        final b = ref ~/ 1048576, i = ref % 1048576;
        if (b == w) continue;
        final c = ways[b].coords;
        final p = _project(lat, lon, c[2 * i], c[2 * i + 1], c[2 * i + 2], c[2 * i + 3]);
        if (p.d > joinRadiusM) continue;
        final old = best[b];
        if (old == null || p.d < old.$1) best[b] = (p.d, i, p.t);
      }
      best.forEach((b, v) {
        final pos = snap(b, v.$2, v.$3);
        stops[b].add(pos);
        joins.add((w, k.toDouble(), b, pos, v.$1));
      });
    }

    for (var w = 0; w < ways.length; w++) {
      final way = ways[w];
      final n = way.pointCount;
      if (n < 2 || way.isArea) continue;
      if (way.kind == MapWayKind.lift) {
        joinFrom(w, 0);
        joinFrom(w, n - 1);
      } else {
        for (var k = 0; k < n; k++) {
          joinFrom(w, k);
        }
      }
    }

    // Pistes that cross between their points, on long straight stretches.
    for (var w = 0; w < ways.length; w++) {
      final a = ways[w];
      if (a.kind != MapWayKind.piste || a.isArea) continue;
      final c = a.coords;
      for (var i = 0; i + 1 < a.pointCount; i++) {
        for (final ref in segGrid.inBox(c[2 * i], c[2 * i + 1], c[2 * i + 2], c[2 * i + 3])) {
          final b = ref ~/ 1048576, j = ref % 1048576;
          if (b <= w) continue;
          final d = ways[b].coords;
          final x = _cross(c[2 * i], c[2 * i + 1], c[2 * i + 2], c[2 * i + 3], d[2 * j], d[2 * j + 1], d[2 * j + 2], d[2 * j + 3]);
          if (x == null) continue;
          final pa = snap(w, i, x.t), pb = snap(b, j, x.u);
          stops[w].add(pa);
          stops[b].add(pb);
          joins.add((w, pa, b, pb, 0));
        }
      }
    }

    // Nodes: one per stop, shared where two lines share a point.
    final lat = <double>[], lon = <double>[];
    final byCoord = <int, int>{};
    final nodeOf = List<Map<double, int>>.generate(ways.length, (_) => {});
    int node(double la, double lo) {
      final key = (la * 1e6).round() * 400000000 + (lo * 1e6).round();
      return byCoord.putIfAbsent(key, () {
        lat.add(la);
        lon.add(lo);
        return lat.length - 1;
      });
    }

    final from = <int>[], to = <int>[], wayOf = <int>[], kind = <int>[];
    final len = <double>[];
    void edge(int a, int b, int k, int w, double m) {
      if (a == b) return;
      from.add(a);
      to.add(b);
      kind.add(k);
      wayOf.add(w);
      len.add(m);
    }

    final ends = <int>[];
    final endWay = <int>[];
    for (var w = 0; w < ways.length; w++) {
      final way = ways[w];
      final n = way.pointCount;
      if (n < 2 || way.isArea) continue;
      final c = way.coords;
      final sorted = stops[w].toList()..sort();
      final ids = <int>[];
      for (final pos in sorted) {
        final i = math.min(pos.floor(), n - 2);
        final t = pos - i;
        final la = c[2 * i] + (c[2 * i + 2] - c[2 * i]) * t;
        final lo = c[2 * i + 1] + (c[2 * i + 3] - c[2 * i + 1]) * t;
        final id = node(la, lo);
        nodeOf[w][pos] = id;
        ids.add(id);
      }
      if (way is Lift) {
        double m = 0;
        for (var i = 0; i + 1 < n; i++) {
          m += _metres(c[2 * i], c[2 * i + 1], c[2 * i + 2], c[2 * i + 3]);
        }
        edge(ids.first, ids.last, _lift, w, m);
        if (rideableDown(way.type)) edge(ids.last, ids.first, _liftDown, w, m);
        ends
          ..add(ids.first)
          ..add(ids.last);
        endWay
          ..add(w)
          ..add(w);
        continue;
      }
      for (var j = 0; j + 1 < ids.length; j++) {
        edge(ids[j], ids[j + 1], _piste, w, _metres(lat[ids[j]], lon[ids[j]], lat[ids[j + 1]], lon[ids[j + 1]]));
      }
      ends
        ..add(ids.first)
        ..add(ids.last);
      endWay
        ..add(w)
        ..add(w);
    }

    for (final (a, pa, b, pb, d) in joins) {
      final x = nodeOf[a][pa]!, y = nodeOf[b][pb]!;
      edge(x, y, _join, -1, d);
      edge(y, x, _join, -1, d);
    }

    _lat = Float64List.fromList(lat);
    _lon = Float64List.fromList(lon);
    _nodeGrid = _Grid();
    for (var i = 0; i < lat.length; i++) {
      _nodeGrid.addPoint(lat[i], lon[i], i);
    }

    // Short walks from the end of a line to the nearest point of each other
    // line around (a piste's end to the lift's bottom station).
    final lineOf = List<int>.filled(lat.length, -1);
    for (var w = 0; w < ways.length; w++) {
      for (final id in nodeOf[w].values) {
        lineOf[id] = w;
      }
    }
    final liftEnd = <int>{};
    for (var e = 0; e < ends.length; e++) {
      if (ways[endWay[e]].kind == MapWayKind.lift) liftEnd.add(ends[e]);
    }
    for (var e = 0; e < ends.length; e++) {
      final a = ends[e];
      final best = <int, (int, double)>{};
      for (final b in _nodeGrid.near(_lat[a], _lon[a], walkRadiusM)) {
        final w = lineOf[b];
        if (w == endWay[e] || b == a) continue;
        // Mid-span points of a lift cannot be boarded: only its ends.
        if (ways[w].kind == MapWayKind.lift && !liftEnd.contains(b)) continue;
        final d = _metres(_lat[a], _lon[a], _lat[b], _lon[b]);
        if (d <= joinRadiusM || d > walkRadiusM) continue;
        final old = best[w];
        if (old == null || d < old.$2) best[w] = (b, d);
      }
      best.forEach((_, v) {
        edge(a, v.$1, _walk, -1, v.$2);
        edge(v.$1, a, _walk, -1, v.$2);
      });
    }

    final edges = to.length;
    _src = Int32List.fromList(from);
    _to = Int32List.fromList(to);
    _way = Int32List.fromList(wayOf);
    _kind = Uint8List.fromList(kind);
    _len = Float32List.fromList(len);
    _first = Int32List(lat.length)..fillRange(0, lat.length, -1);
    _next = Int32List(edges);
    for (var e = edges - 1; e >= 0; e--) {
      _next[e] = _first[from[e]];
      _first[from[e]] = e;
    }
  }

  /// Nodes that can be reached from [node] (for checks and tests).
  Iterable<int> successors(int node) sync* {
    for (var e = _first[node]; e >= 0; e = _next[e]) {
      yield _to[e];
    }
  }

  ({double lat, double lon}) nodeAt(int node) => (lat: _lat[node], lon: _lon[node]);

  /// The node nearest to a point, or -1 with none within [radiusM].
  int nearestNode(double lat, double lon, {double radiusM = 60}) {
    var best = -1;
    var bestD = radiusM;
    for (final n in _nodeGrid.near(lat, lon, radiusM)) {
      final d = _metres(lat, lon, _lat[n], _lon[n]);
      if (d <= bestD) {
        bestD = d;
        best = n;
      }
    }
    return best;
  }

  /// The quickest way from one point to another, or null when none is known.
  ///
  /// [scale] speeds the skiing up or down (see [speedScaleFrom]). With
  /// [statusOf], lines known to be closed are left out, and with [nowMinutes]
  /// (the resort's time of day) so are lifts that close before they would be
  /// boarded, unless there is no other way: the route then names them.
  /// [onLift]: the start is riding a lift; it carries on to the top.
  /// [profile] weighs pistes by difficulty; the times given stay real ones.
  SkiRoute? route({
    required double fromLat,
    required double fromLon,
    required double toLat,
    required double toLon,
    double scale = 1,
    Pace? pace,
    StatusOf? statusOf,
    int? nowMinutes,
    bool onLift = false,
    RouteProfile profile = RouteProfile.fastest,
  }) {
    final p = pace ?? Pace(scale);
    final strict = _route(fromLat, fromLon, toLat, toLon, p, statusOf, nowMinutes, onLift, true, profile);
    if (strict != null || nowMinutes == null || statusOf == null) return strict;
    final loose = _route(fromLat, fromLon, toLat, toLon, p, statusOf, nowMinutes, onLift, false, profile);
    if (loose == null) return null;
    // Which lifts on it close before they are reached.
    final late = <LateLift>[];
    var t = 0.0;
    for (final l in loose.legs) {
      if (l.way case final Lift lift) {
        final s = statusOf(lift);
        final closes = _minutes(s?.closes);
        if (closes != null && nowMinutes + t / 60 >= closes) late.add(LateLift(lift, s!.closes!));
      }
      t += l.seconds;
    }
    return SkiRoute(loose.seconds, loose.legs, lateLifts: late);
  }

  SkiRoute? _route(double fromLat, double fromLon, double toLat, double toLon, Pace pace, StatusOf? statusOf,
      int? nowMinutes, bool onLift, bool keepHours, RouteProfile profile) {
    final n = nodeCount;
    if (n == 0) return null;
    // [dist] is what the search minimises (time weighted by [profile]),
    // [time] the real seconds along the same way.
    final dist = Float64List(n)..fillRange(0, n, double.infinity);
    final time = Float64List(n);
    final via = Int32List(n)..fillRange(0, n, -1);
    final heap = _Heap();

    // Way usable at all (known closed lines are not), and lifts by the hour.
    final usable = <int, bool>{};
    bool open(int w) => usable.putIfAbsent(w, () {
          final s = statusOf?.call(ways[w]);
          return s == null || s.state == SlopeState.open || s.state == SlopeState.scheduled;
        });
    // A lift not open yet is waited for by nobody; one that has closed by
    // the time it is reached is only used when [keepHours] is off.
    bool inHours(int w, double atS) {
      final s = statusOf?.call(ways[w]);
      if (s == null) return true;
      if (nowMinutes == null) return s.state == SlopeState.open;
      final at = nowMinutes + atS / 60;
      final opens = _minutes(s.opens), closes = _minutes(s.closes);
      if (s.state == SlopeState.scheduled && (opens == null || at < opens)) return false;
      if (opens != null && at < opens) return false;
      return !keepHours || closes == null || at < closes;
    }

    // Starting on a lift: up to its top.
    var started = false;
    var rideFrom = 0;
    if (onLift) {
      var bestD = 60.0;
      int? bestW;
      double along = 0, total = 0;
      for (var w = 0; w < ways.length; w++) {
        final way = ways[w];
        if (way.kind != MapWayKind.lift) continue;
        final c = way.coords;
        double acc = 0;
        for (var i = 0; i + 1 < way.pointCount; i++) {
          final seg = _metres(c[2 * i], c[2 * i + 1], c[2 * i + 2], c[2 * i + 3]);
          final p = _project(fromLat, fromLon, c[2 * i], c[2 * i + 1], c[2 * i + 2], c[2 * i + 3]);
          if (p.d < bestD) {
            bestD = p.d;
            bestW = w;
            along = acc + p.t * seg;
            rideFrom = i + 1;
          }
          acc += seg;
        }
        if (bestW == w) total = acc;
      }
      if (bestW != null) {
        final way = ways[bestW] as Lift;
        final top = nearestNode(way.coords[way.coords.length - 2], way.coords.last, radiusM: 1);
        if (top >= 0) {
          dist[top] = time[top] = (total - along) / liftSpeedOf(way);
          via[top] = -2 - bestW;
          heap.push(dist[top], top);
          started = true;
        }
      }
    }
    if (!started) {
      for (final i in _nodeGrid.near(fromLat, fromLon, reachRadiusM)) {
        final d = _metres(fromLat, fromLon, _lat[i], _lon[i]);
        if (d > reachRadiusM) continue;
        final s = d / (d < joinRadiusM ? _joinSpeed : _reachSpeed);
        if (s < dist[i]) {
          dist[i] = time[i] = s;
          heap.push(s, i);
        }
      }
    }

    final endCost = <int, double>{};
    for (final i in _nodeGrid.near(toLat, toLon, reachRadiusM)) {
      final d = _metres(toLat, toLon, _lat[i], _lon[i]);
      if (d <= reachRadiusM) endCost[i] = d / (d < joinRadiusM ? _joinSpeed : _reachSpeed);
    }
    if (endCost.isEmpty) return null;

    var best = double.infinity, bestTime = double.infinity;
    var bestNode = -1;
    final direct = _metres(fromLat, fromLon, toLat, toLon);
    if (!onLift && direct <= reachRadiusM) best = bestTime = direct / _reachSpeed;

    while (heap.isNotEmpty) {
      final d = heap.topKey;
      final u = heap.pop();
      if (d > dist[u]) continue;
      if (d >= best) break;
      final ec = endCost[u];
      if (ec != null && d + ec < best) {
        best = d + ec;
        bestTime = time[u] + ec;
        bestNode = u;
      }
      for (var e = _first[u]; e >= 0; e = _next[e]) {
        final k = _kind[e];
        final w = _way[e];
        final m = _len[e];
        double s;
        var weight = 1.0;
        switch (k) {
          case _piste:
            if (!open(w)) continue;
            final difficulty = (ways[w] as Piste).difficulty;
            final pw = profile.pisteWeight(difficulty);
            if (pw == null) continue;
            weight = pw;
            s = m / (pisteSpeed(difficulty) * pace.of(difficulty));
          case _lift:
          case _liftDown:
            if (!open(w) || !inHours(w, time[u])) continue;
            final lift = ways[w] as Lift;
            s = liftBoardS(lift.type) + m / liftSpeedOf(lift) + (k == _liftDown ? _downPenaltyS : 0);
          case _join:
            s = m / _joinSpeed;
          default:
            s = m / _walkSpeed;
        }
        final v = _to[e];
        final nd = d + s * weight;
        if (nd < dist[v]) {
          dist[v] = nd;
          time[v] = time[u] + s;
          via[v] = e;
          heap.push(nd, v);
        }
      }
    }
    if (best == double.infinity) return null;
    if (bestNode < 0) {
      return SkiRoute(bestTime, [RouteLeg(LegKind.walk, null, bestTime, direct, path: [fromLat, fromLon, toLat, toLon])]);
    }

    // Back along the edges, then lines merged into legs.
    final edges = <int>[];
    var u = bestNode;
    MapWay? riding;
    while (true) {
      final e = via[u];
      if (e == -1) break;
      if (e <= -2) {
        riding = ways[-2 - e];
        break;
      }
      edges.add(e);
      u = _src[e];
    }
    final legs = <RouteLeg>[];
    if (riding != null) {
      final c = riding.coords;
      double m = 0;
      final path = [fromLat, fromLon];
      for (var i = rideFrom; i < riding.pointCount; i++) {
        m += _metres(path[path.length - 2], path.last, c[2 * i], c[2 * i + 1]);
        path..add(c[2 * i])..add(c[2 * i + 1]);
      }
      legs.add(RouteLeg(LegKind.lift, riding, time[u], m, path: path));
    }
    var t = time[u];
    if (riding == null && t > 0) {
      legs.add(RouteLeg(LegKind.walk, null, t, _metres(fromLat, fromLon, _lat[u], _lon[u]),
          path: [fromLat, fromLon, _lat[u], _lon[u]]));
    }
    for (final e in edges.reversed) {
      final k = _kind[e], w = _way[e];
      final s = time[_to[e]] - t;
      t = time[_to[e]];
      final kind = switch (k) { _piste => LegKind.piste, _lift => LegKind.lift, _liftDown => LegKind.liftDown, _ => LegKind.walk };
      final way = w < 0 ? null : ways[w];
      final a = _src[e], b = _to[e];
      final List<double> path;
      if (kind.isLift) {
        final c = way!.coords;
        path = kind == LegKind.lift
            ? List.of(c)
            : [for (var i = way.pointCount - 1; i >= 0; i--) ...[c[2 * i], c[2 * i + 1]]];
      } else {
        path = [_lat[a], _lon[a], _lat[b], _lon[b]];
      }
      final prev = legs.isEmpty ? null : legs.last;
      if (prev != null && prev.kind == kind && prev.way == way && !kind.isLift) {
        legs[legs.length - 1] =
            RouteLeg(kind, way, prev.seconds + s, prev.lengthM + _len[e], path: [...prev.path, ...path.skip(2)]);
      } else {
        legs.add(RouteLeg(kind, way, s, _len[e].toDouble(), path: path));
      }
    }
    final tail = bestTime - t;
    if (tail > 0) {
      legs.add(RouteLeg(LegKind.walk, null, tail, _metres(_lat[bestNode], _lon[bestNode], toLat, toLon),
          path: [_lat[bestNode], _lon[bestNode], toLat, toLon]));
    }
    return SkiRoute(bestTime, legs);
  }
}

/// The latest time of day (resort minutes) [route] can be set off on and
/// still board each lift on it before it closes, and the lift that decides
/// it; null when no lift on it has a closing time known.
({double minutes, Lift lift, String closes})? latestDeparture(SkiRoute route, StatusOf statusOf) {
  ({double minutes, Lift lift, String closes})? best;
  var t = 0.0;
  for (final l in route.legs) {
    if (l.way case final Lift w) {
      final closes = statusOf(w)?.closes;
      final c = _minutes(closes);
      if (c != null) {
        // Boarded after the queue: the ride itself may run past closing.
        final wait = (l.seconds - l.lengthM / liftSpeedOf(w)).clamp(0.0, liftBoardS(w.type) + rideDownExtraS);
        final latest = c - (t + wait) / 60;
        if (best == null || latest < best.minutes) best = (minutes: latest, lift: w, closes: closes!);
      }
    }
    t += l.seconds;
  }
  return best;
}

/// The lifts on [route] nothing is known of (no status, or no closing time).
int liftsWithoutHours(SkiRoute route, StatusOf statusOf) =>
    route.lifts.where((w) => _minutes(statusOf(w)?.closes) == null).length;

/// Lifts and pistes on [route] that [statusOf] says are shut today.
List<MapWay> closedOn(SkiRoute route, StatusOf statusOf) {
  final out = <MapWay>[];
  for (final l in route.legs) {
    final w = l.way;
    if (w == null || out.contains(w)) continue;
    final s = statusOf(w);
    if (s != null && (s.state == SlopeState.closed || s.state == SlopeState.offSeason)) out.add(w);
  }
  return out;
}

double _metres(double lat1, double lon1, double lat2, double lon2) {
  final dy = (lat2 - lat1) * 111320;
  final dx = (lon2 - lon1) * 111320 * math.cos(lat1 * math.pi / 180);
  return math.sqrt(dx * dx + dy * dy);
}

/// Nearest point of segment A-B to P: its distance and place along (0..1).
({double d, double t}) _project(double pLat, double pLon, double aLat, double aLon, double bLat, double bLon) {
  final k = math.cos(pLat * math.pi / 180);
  final ax = (aLon - pLon) * 111320 * k, ay = (aLat - pLat) * 111320;
  final bx = (bLon - pLon) * 111320 * k, by = (bLat - pLat) * 111320;
  final dx = bx - ax, dy = by - ay;
  final l2 = dx * dx + dy * dy;
  final t = l2 == 0 ? 0.0 : (-(ax * dx + ay * dy) / l2).clamp(0.0, 1.0);
  final cx = ax + t * dx, cy = ay + t * dy;
  return (d: math.sqrt(cx * cx + cy * cy), t: t);
}

/// Where segments A-B and C-D cross, as fractions along each; null when
/// they do not.
({double t, double u})? _cross(
    double aLat, double aLon, double bLat, double bLon, double cLat, double cLon, double dLat, double dLon) {
  final k = math.cos(aLat * math.pi / 180);
  final bx = (bLon - aLon) * k, by = bLat - aLat;
  final cx = (cLon - aLon) * k, cy = cLat - aLat;
  final dx = (dLon - aLon) * k, dy = dLat - aLat;
  final ex = dx - cx, ey = dy - cy;
  final den = bx * ey - by * ex;
  if (den == 0) return null;
  final t = (cx * ey - cy * ex) / den;
  final u = (cx * by - cy * bx) / den;
  if (t <= 0 || t >= 1 || u <= 0 || u >= 1) return null;
  return (t: t, u: u);
}

/// Buckets of about 40 m for "what is near here".
class _Grid {
  static const double _cell = 0.00036; // ~40 m of latitude
  final Map<int, List<int>> _cells = {};

  static int _key(int r, int c) => r * 2000003 + c;

  void addPoint(double lat, double lon, int v) {
    (_cells[_key((lat / _cell).floor(), (lon / _cell).floor())] ??= []).add(v);
  }

  void addBox(double lat1, double lon1, double lat2, double lon2, int v) {
    final r0 = (math.min(lat1, lat2) / _cell).floor(), r1 = (math.max(lat1, lat2) / _cell).floor();
    final c0 = (math.min(lon1, lon2) / _cell).floor(), c1 = (math.max(lon1, lon2) / _cell).floor();
    if (r1 - r0 > 300 || c1 - c0 > 300) return;
    for (var r = r0; r <= r1; r++) {
      for (var c = c0; c <= c1; c++) {
        (_cells[_key(r, c)] ??= []).add(v);
      }
    }
  }

  /// Everything in the cells the box of A-B touches, once.
  Iterable<int> inBox(double lat1, double lon1, double lat2, double lon2) sync* {
    final r0 = (math.min(lat1, lat2) / _cell).floor(), r1 = (math.max(lat1, lat2) / _cell).floor();
    final c0 = (math.min(lon1, lon2) / _cell).floor(), c1 = (math.max(lon1, lon2) / _cell).floor();
    if (r1 - r0 > 300 || c1 - c0 > 300) return;
    final seen = <int>{};
    for (var r = r0; r <= r1; r++) {
      for (var c = c0; c <= c1; c++) {
        final list = _cells[_key(r, c)];
        if (list == null) continue;
        for (final v in list) {
          if (seen.add(v)) yield v;
        }
      }
    }
  }

  /// Everything in the cells within [radiusM] (and a little beyond), once.
  Iterable<int> near(double lat, double lon, double radiusM) sync* {
    final dr = (radiusM / 111320 / _cell).ceil();
    final dc = (radiusM / (111320 * math.max(0.2, math.cos(lat * math.pi / 180))) / _cell).ceil();
    final r = (lat / _cell).floor(), c = (lon / _cell).floor();
    final seen = <int>{};
    for (var i = r - dr; i <= r + dr; i++) {
      for (var j = c - dc; j <= c + dc; j++) {
        final list = _cells[_key(i, j)];
        if (list == null) continue;
        for (final v in list) {
          if (seen.add(v)) yield v;
        }
      }
    }
  }
}

/// A binary min-heap of node ids by cost.
class _Heap {
  final List<double> _k = [];
  final List<int> _v = [];

  bool get isNotEmpty => _k.isNotEmpty;
  double get topKey => _k[0];

  void push(double k, int v) {
    _k.add(k);
    _v.add(v);
    var i = _k.length - 1;
    while (i > 0) {
      final p = (i - 1) >> 1;
      if (_k[p] <= k) break;
      _k[i] = _k[p];
      _v[i] = _v[p];
      i = p;
    }
    _k[i] = k;
    _v[i] = v;
  }

  int pop() {
    final top = _v[0];
    final k = _k.removeLast(), v = _v.removeLast();
    if (_k.isEmpty) return top;
    var i = 0;
    final n = _k.length;
    while (true) {
      final l = 2 * i + 1;
      if (l >= n) break;
      final r = l + 1;
      final c = r < n && _k[r] < _k[l] ? r : l;
      if (_k[c] >= k) break;
      _k[i] = _k[c];
      _v[i] = _v[c];
      i = c;
    }
    _k[i] = k;
    _v[i] = v;
    return top;
  }
}

import 'dart:math' as math;

import 'pistes.dart';
import 'slope_status.dart';

/// A piste as the skier knows it, from the pieces OpenStreetMap cuts it into.
///
/// Mappers split one piste into several ways of the same name wherever a tag
/// changes, and a variant often leaves or joins the main line part-way down.
/// The pieces of one piste (same name, same colour) are joined where an end
/// of one meets an end or a point of another, and the longest chain that
/// runs through the whole of the tapped piece is taken.
///
/// A piece drawn the wrong way round is walked backwards where the chain
/// simply carries on through it. Where pieces branch, the chain only follows
/// pieces that run on from one another, so two variants that meet at the
/// bottom are not joined into one up-and-down "piste".

/// Points closer than this are one: OpenStreetMap pieces normally share a
/// node, and hand-drawn ones land a few metres off.
const double chainJoinM = 20;

/// Pieces of one name further than this from the tapped one are not looked
/// at: the same name in the next valley is another piste.
const double chainReachM = 15000;

/// One way of a chain, or the stretch of it from point [first] to point
/// [last], and whether the chain walks it against its drawing.
class ChainPiece {
  final MapWay way;
  final bool reversed;
  final int first, last;
  const ChainPiece(this.way, this.reversed, this.first, this.last);
  ChainPiece.whole(this.way, {this.reversed = false})
      : first = 0,
        last = way.pointCount - 1;

  bool get isWhole => first == 0 && last == way.pointCount - 1;

  int get _start => reversed ? last : first;
  int get _end => reversed ? first : last;
  double get startLat => way.coords[2 * _start];
  double get startLon => way.coords[2 * _start + 1];
  double get endLat => way.coords[2 * _end];
  double get endLon => way.coords[2 * _end + 1];

  double get lengthM => polylineLengthM(way.coords.sublist(2 * first, 2 * last + 2));

  @override
  String toString() => '${way.id}${isWhole ? '' : '[$first..$last]'}${reversed ? 'r' : ''}';
}

/// Pieces end to end, in the order of the piste.
class PisteChain {
  final List<ChainPiece> pieces;
  final double lengthM;
  const PisteChain(this.pieces, this.lengthM);

  double get startLat => pieces.first.startLat;
  double get startLon => pieces.first.startLon;
  double get endLat => pieces.last.endLat;
  double get endLon => pieces.last.endLon;

  /// Start and end in one place (a loop): no top-to-bottom to speak of.
  bool get endsMeet => groundDistanceM(startLat, startLon, endLat, endLon) <= chainJoinM;

  @override
  String toString() => pieces.join(' ');
}

/// Distance between two nearby points along the ground, in metres.
double groundDistanceM(double lat1, double lon1, double lat2, double lon2) {
  final k = math.cos((lat1 + lat2) / 2 * math.pi / 180);
  final dy = (lat2 - lat1) * 111320, dx = (lon2 - lon1) * 111320 * k;
  return math.sqrt(dx * dx + dy * dy);
}

/// Length of a polyline (flat lat, lon list) along the ground, in metres.
double polylineLengthM(List<double> c) {
  double total = 0;
  for (int i = 2; i + 1 < c.length; i += 2) {
    total += groundDistanceM(c[i - 2], c[i - 1], c[i], c[i + 1]);
  }
  return total;
}

/// Whether [a] and [b] can be pieces of one piste.
bool samePiste(MapWay a, MapWay b) =>
    a.kind == MapWayKind.piste &&
    b.kind == MapWayKind.piste &&
    !a.isArea &&
    !b.isArea &&
    a.detail == b.detail &&
    slopeNameKey(a.name).isNotEmpty &&
    slopeNameKey(a.name) == slopeNameKey(b.name);

/// The chain through [tapped] among [ways] (any ways; those that are not
/// pieces of the same piste, or are far off, are ignored). A lift, an area
/// or a piece without a name is a chain of itself.
PisteChain chainThrough(MapWay tapped, Iterable<MapWay> ways) {
  final alone = PisteChain([ChainPiece.whole(tapped)], polylineLengthM(tapped.coords));
  if (tapped.kind != MapWayKind.piste || tapped.isArea || tapped.pointCount < 2 || slopeNameKey(tapped.name).isEmpty) {
    return alone;
  }
  final box = _Box.of(tapped.coords);
  final group = [
    tapped,
    for (final w in ways)
      if (w.id != tapped.id && w.pointCount >= 2 && samePiste(tapped, w) && box.near(_Box.of(w.coords), chainReachM)) w,
  ];
  if (group.length == 1) return alone;
  return _Graph(group).longestThroughTapped();
}

class _Box {
  final double south, west, north, east;
  const _Box(this.south, this.west, this.north, this.east);

  static _Box of(List<double> c) {
    double s = c[0], n = c[0], w = c[1], e = c[1];
    for (int i = 2; i + 1 < c.length; i += 2) {
      s = math.min(s, c[i]);
      n = math.max(n, c[i]);
      w = math.min(w, c[i + 1]);
      e = math.max(e, c[i + 1]);
    }
    return _Box(s, w, n, e);
  }

  bool near(_Box o, double metres) {
    final dLat = metres / 111320, dLon = dLat / math.cos(south * math.pi / 180);
    return o.south <= north + dLat && o.north >= south - dLat && o.west <= east + dLon && o.east >= west - dLon;
  }
}

class _Edge {
  final ChainPiece piece;
  final int from, to;
  final double length;

  /// Direction (east, north) leaving [from] along the piece, and leaving
  /// [to] back along it.
  final ({double x, double y}) outOfFrom, outOfTo;
  _Edge(this.piece, this.from, this.to, this.length, this.outOfFrom, this.outOfTo);
}

/// A step of a path: an edge, walked along its drawing or against it.
typedef _Step = ({int edge, bool reversed});

class _Graph {
  final List<_Edge> edges = [];
  final List<List<int>> at = [];

  /// Nodes the chain may not pass: where other pieces meet the tapped one
  /// part-way along. The chain runs through all of the tapped piece.
  final Set<int> blocked = {};

  /// Paths tried before settling for the best so far: a tangle of a hundred
  /// pieces of one name should not hold up a tap.
  static const int _budget = 20000;
  int _steps = 0;

  /// [ways] with the tapped one first.
  _Graph(List<MapWay> ways) {
    // Where the end of one piece meets another part-way along, that other is
    // cut in two there. The tapped piece stays whole; where others meet it,
    // the chain cannot go.
    final cuts = [for (final _ in ways) <int>{}];
    for (int i = 0; i < ways.length; i++) {
      final c = ways[i].coords;
      for (final end in [0, c.length - 2]) {
        for (int j = 0; j < ways.length; j++) {
          if (j == i) continue;
          final k = _nearestVertex(ways[j].coords, c[end], c[end + 1]);
          if (k > 0 && k < ways[j].pointCount - 1) cuts[j].add(k);
        }
      }
    }
    // The pieces, and a point for each of their ends.
    final points = <({double lat, double lon})>[];
    final pieces = <ChainPiece>[];
    for (int i = 0; i < ways.length; i++) {
      final w = ways[i];
      final stops = i == 0 ? [0, w.pointCount - 1] : ([0, ...cuts[i], w.pointCount - 1]..sort());
      for (int s = 0; s + 1 < stops.length; s++) {
        pieces.add(ChainPiece(w, false, stops[s], stops[s + 1]));
        points.add((lat: w.coords[2 * stops[s]], lon: w.coords[2 * stops[s] + 1]));
        points.add((lat: w.coords[2 * stops[s + 1]], lon: w.coords[2 * stops[s + 1] + 1]));
      }
    }
    final blockedFrom = points.length;
    for (final k in cuts[0]) {
      points.add((lat: ways[0].coords[2 * k], lon: ways[0].coords[2 * k + 1]));
    }
    // Points within [chainJoinM] of each other are one node.
    final parent = List<int>.generate(points.length, (i) => i);
    int root(int i) {
      while (parent[i] != i) {
        i = parent[i] = parent[parent[i]];
      }
      return i;
    }

    for (int i = 0; i < points.length; i++) {
      for (int j = i + 1; j < points.length; j++) {
        if (groundDistanceM(points[i].lat, points[i].lon, points[j].lat, points[j].lon) <= chainJoinM) {
          parent[root(i)] = root(j);
        }
      }
    }
    final node = <int, int>{};
    int nodeOf(int point) => node.putIfAbsent(root(point), () {
          at.add([]);
          return at.length - 1;
        });
    for (int i = 0; i < pieces.length; i++) {
      final p = pieces[i];
      final c = p.way.coords.sublist(2 * p.first, 2 * p.last + 2);
      final e = _Edge(p, nodeOf(2 * i), nodeOf(2 * i + 1), polylineLengthM(c), _leaving(c, false), _leaving(c, true));
      edges.add(e);
      at[e.from].add(i);
      if (e.to != e.from) at[e.to].add(i);
    }
    for (int i = blockedFrom; i < points.length; i++) {
      blocked.add(nodeOf(i));
    }
  }

  /// The point of polyline [c] at most [chainJoinM] from a place, or -1.
  static int _nearestVertex(List<double> c, double lat, double lon) {
    int best = -1;
    double bestD = chainJoinM;
    for (int i = 0; i + 1 < c.length; i += 2) {
      final d = groundDistanceM(lat, lon, c[i], c[i + 1]);
      if (d <= bestD) {
        bestD = d;
        best = i ~/ 2;
      }
    }
    return best;
  }

  /// Direction away from one end of a polyline, over its first 30 m or so.
  static ({double x, double y}) _leaving(List<double> c, bool fromEnd) {
    final n = c.length ~/ 2;
    int idx(int k) => fromEnd ? n - 1 - k : k;
    final lat0 = c[2 * idx(0)], lon0 = c[2 * idx(0) + 1];
    double lat = lat0, lon = lon0;
    for (int k = 1; k < n; k++) {
      lat = c[2 * idx(k)];
      lon = c[2 * idx(k) + 1];
      if (groundDistanceM(lat0, lon0, lat, lon) >= 30) break;
    }
    return (x: (lon - lon0) * math.cos(lat0 * math.pi / 180), y: lat - lat0);
  }

  /// Whether a path may pass through [node] from [a] to [b]. Pieces that run
  /// on from one another always join. One drawn against the other only where
  /// nothing else meets ([node] has just the two) and the line goes on rather
  /// than doubling back: a slip of the mapper's, not two variants meeting.
  bool _joins(int node, _Step a, _Step b) {
    if (a.reversed == b.reversed) return true;
    if (at[node].length != 2) return false;
    final ea = edges[a.edge], eb = edges[b.edge];
    final oa = node == ea.to ? ea.outOfTo : ea.outOfFrom;
    final ob = node == eb.from ? eb.outOfFrom : eb.outOfTo;
    // Going on: the two leave the node in roughly opposite directions.
    return oa.x * ob.x + oa.y * ob.y < 0;
  }

  /// Every way on from [node], reached by [last], over nodes not in [used]:
  /// calls [visit] with each path (steps leaving [node]) and its length.
  void _walk(int node, _Step last, Set<int> used, List<_Step> path, double length,
      void Function(List<_Step> path, double length) visit) {
    visit(path, length);
    for (final i in at[node]) {
      if (++_steps > _budget) return;
      final e = edges[i];
      if (e.from == e.to || i == last.edge) continue;
      final reversed = e.to == node;
      final next = reversed ? e.from : e.to;
      if (used.contains(next)) continue;
      final step = (edge: i, reversed: reversed);
      if (!_joins(node, last, step)) continue;
      used.add(next);
      path.add(step);
      _walk(next, step, used, path, length + e.length, visit);
      path.removeLast();
      used.remove(next);
    }
  }

  /// The longest chain through the tapped piece (edge 0) that passes no
  /// node twice.
  PisteChain longestThroughTapped() {
    final t = edges[0];
    if (t.from == t.to) return PisteChain([t.piece], t.length);
    const ahead0 = (edge: 0, reversed: false), behind0 = (edge: 0, reversed: true);
    double best = -1;
    List<_Step> bestAhead = const [], bestBehind = const [];
    final used = {t.from, t.to, ...blocked};
    // Ahead: on from the tapped piece's end. Behind: back from its start, as
    // if the chain ran the other way, turned round after. [used] holds the
    // nodes of the path ahead while the path behind is looked for: the two
    // cannot cross.
    _walk(t.to, ahead0, used, [], 0, (ahead, aheadLength) {
      _walk(t.from, behind0, used, [], 0, (behind, behindLength) {
        if (aheadLength + behindLength > best) {
          best = aheadLength + behindLength;
          bestAhead = List.of(ahead);
          bestBehind = List.of(behind);
        }
      });
    });
    final steps = [
      for (final s in bestBehind.reversed) (edge: s.edge, reversed: !s.reversed),
      ahead0,
      ...bestAhead,
    ];
    // The way most of it is drawn: for a piste, downhill as a rule.
    double back = 0, along = 0;
    for (final s in steps) {
      if (s.reversed) {
        back += edges[s.edge].length;
      } else {
        along += edges[s.edge].length;
      }
    }
    final ordered = back > along ? [for (final s in steps.reversed) (edge: s.edge, reversed: !s.reversed)] : steps;
    return PisteChain([
      for (final s in ordered)
        ChainPiece(edges[s.edge].piece.way, s.reversed, edges[s.edge].piece.first, edges[s.edge].piece.last),
    ], t.length + best);
  }
}

/// Chains of one map, worked out once per way and kept while the map's data
/// stays the same.
class PisteChains {
  final PisteIndex index;
  PisteChains._(this.index);

  static final Expando<PisteChains> _of = Expando();

  /// The chains of [index]; a new index (new data) starts afresh.
  static PisteChains of(PisteIndex index) => _of[index] ??= PisteChains._(index);

  Map<String, List<MapWay>>? _byKey;
  final Map<int, PisteChain> _chains = {};

  /// The chain through [way]: the whole piste it is a piece of.
  PisteChain chainFor(MapWay way) {
    final hit = _chains[way.id];
    if (hit != null && hit.pieces.any((p) => identical(p.way, way))) return hit;
    final key = way.kind == MapWayKind.piste ? slopeNameKey(way.name) : '';
    final candidates = key.isEmpty ? const <MapWay>[] : (_groups()[key] ?? const <MapWay>[]);
    return _chains[way.id] = chainThrough(way, candidates);
  }

  Map<String, List<MapWay>> _groups() {
    final known = _byKey;
    if (known != null) return known;
    final out = <String, List<MapWay>>{};
    for (final w in index.ways) {
      if (w.kind != MapWayKind.piste || w.name.isEmpty || w.isArea) continue;
      final key = slopeNameKey(w.name);
      if (key.isNotEmpty) (out[key] ??= []).add(w);
    }
    return _byKey = out;
  }
}

/// The points of [chain] in its order, as one flat lat, lon list; a point
/// two pieces share is given once.
List<double> chainCoords(PisteChain chain) {
  final out = <double>[];
  for (final p in chain.pieces) {
    final c = p.way.coords;
    final step = p.reversed ? -1 : 1;
    for (int i = p.reversed ? p.last : p.first;; i += step) {
      final lat = c[2 * i], lon = c[2 * i + 1];
      if (out.isEmpty || out[out.length - 2] != lat || out.last != lon) out.addAll([lat, lon]);
      if (i == (p.reversed ? p.first : p.last)) break;
    }
  }
  return out;
}

/// [n] (at least 2) places evenly spaced along the polyline [coords] (flat
/// lat, lon list), both ends included, each with its distance from the start.
List<({double lat, double lon, double atM})> samplesAlong(List<double> coords, int n) {
  final total = polylineLengthM(coords);
  final out = <({double lat, double lon, double atM})>[(lat: coords[0], lon: coords[1], atM: 0)];
  int i = 2;
  double before = 0, segment = coords.length > 3 ? groundDistanceM(coords[0], coords[1], coords[2], coords[3]) : 0;
  for (int k = 1; k < n - 1; k++) {
    final want = total * k / (n - 1);
    while (i + 3 < coords.length && before + segment < want) {
      before += segment;
      i += 2;
      segment = groundDistanceM(coords[i - 2], coords[i - 1], coords[i], coords[i + 1]);
    }
    final t = segment <= 0 ? 0.0 : ((want - before) / segment).clamp(0.0, 1.0);
    out.add((
      lat: coords[i - 2] + (coords[i] - coords[i - 2]) * t,
      lon: coords[i - 1] + (coords[i + 1] - coords[i - 1]) * t,
      atM: want,
    ));
  }
  if (n > 1) out.add((lat: coords[coords.length - 2], lon: coords.last, atM: total));
  return out;
}

import 'dart:math' as math;

import 'geo.dart';
import 'lift_lines.dart';
import 'pistes.dart';
import 'track_point.dart';

/// The fixes of an earlier ride, [start]..[end] of [points], with the
/// recording's altitude for each point.
typedef RideFixes = ({List<TrackPoint> points, List<double> altitude, int start, int end});

/// A mapped lift laid out in the direction it is being ridden: one line, or
/// the sections of one lift that meet at their mid-stations (OpenStreetMap
/// often draws "Olympe 1", "Olympe 2" and "Olympe 3" as three ways).
class LiftCourse {
  /// The lines, in the order ridden.
  final List<MapWay> sections;

  /// Lat/lon of the whole course from the station boarded towards to the
  /// station ridden to, and the distance along it at each point.
  final List<double> _coords;
  final List<double> _cum;

  /// Distance along the course of each station between two sections.
  final List<double> midStationsM;

  /// Per section, where it starts along the course.
  final List<double> _sectionStartM;

  LiftCourse._(this.sections, this._coords, this._cum, this.midStationsM, this._sectionStartM);

  double get lengthM => _cum.last;

  /// The section at [m] along the course.
  MapWay sectionAt(double m) {
    int k = 0;
    while (k + 1 < sections.length && _sectionStartM[k + 1] <= m) {
      k++;
    }
    return sections[k];
  }

  /// Sections meet at a station: their ends are within this of each other.
  static const double _stationM = 10;

  /// The course of the lift [way] is part of, ridden in direction [dir] (+1
  /// towards its last point). A neighbouring line is another section of the
  /// same lift when it is the only line to carry on from that station, of
  /// the same kind, without turning back, and of the same name but for a
  /// section number. Two lifts that merely share a station have their own
  /// names, and stay apart.
  static LiftCourse build(MapWay way, int dir, Iterable<MapWay> lifts) {
    final family = _family(way.name);
    final chain = <(MapWay, bool)>[(way, dir < 0)];
    final used = {way.id};
    List<double> pts(MapWay w, bool rev) {
      final out = <double>[];
      for (int i = 0; i < w.pointCount; i++) {
        final k = rev ? w.pointCount - 1 - i : i;
        out
          ..add(w.coords[2 * k])
          ..add(w.coords[2 * k + 1]);
      }
      return out;
    }

    // From the end of the line in direction [ahead] (true: forwards), the one
    // line that carries on, and whether it runs reversed.
    (MapWay, bool)? next(MapWay w, bool rev, bool ahead) {
      if (family.isEmpty) return null;
      final p = pts(w, rev);
      final n = p.length;
      final endLat = ahead ? p[n - 2] : p[0], endLon = ahead ? p[n - 1] : p[1];
      final inLat = ahead ? p[n - 4] : p[2], inLon = ahead ? p[n - 3] : p[3];
      final heading = ahead ? bearing(inLat, inLon, endLat, endLon) : bearing(endLat, endLon, inLat, inLon);
      (MapWay, bool)? found;
      for (final o in lifts) {
        if (used.contains(o.id) || o.kind != MapWayKind.lift || o.pointCount < 2) continue;
        if (o.detail != w.detail || _family(o.name) != family) continue;
        final c = o.coords, m = o.pointCount;
        final first = haversine(endLat, endLon, c[0], c[1]) <= _stationM;
        final last = haversine(endLat, endLon, c[2 * m - 2], c[2 * m - 1]) <= _stationM;
        if (first == last) continue;
        // Ridden on from this station: away from it when ahead, towards it
        // when behind.
        final oRev = ahead ? last : first;
        final q = pts(o, oRev);
        final h = ahead ? bearing(q[0], q[1], q[2], q[3]) : bearing(q[q.length - 4], q[q.length - 3], q[q.length - 2], q[q.length - 1]);
        final turn = ((h - heading + 540) % 360 - 180).abs();
        if (turn > 90) continue;
        if (found != null) return null; // a fork: no telling which way
        found = (o, oRev);
      }
      return found;
    }

    for (var n = next(way, dir < 0, true); n != null; n = next(n.$1, n.$2, true)) {
      chain.add(n);
      used.add(n.$1.id);
    }
    for (var n = next(way, dir < 0, false); n != null; n = next(n.$1, n.$2, false)) {
      chain.insert(0, n);
      used.add(n.$1.id);
    }

    final coords = <double>[];
    final cum = <double>[];
    final mids = <double>[];
    final starts = <double>[];
    for (final (w, rev) in chain) {
      final p = pts(w, rev);
      if (coords.isNotEmpty) {
        mids.add(cum.last);
        starts.add(cum.last);
        // The shared station is one point.
        p.removeRange(0, 2);
        cum.add(cum.last + haversine(coords[coords.length - 2], coords.last, p[0], p[1]));
      } else {
        starts.add(0);
        cum.add(0);
      }
      coords.addAll(p);
      for (int k = cum.length; 2 * k < coords.length; k++) {
        cum.add(cum.last + haversine(coords[2 * k - 2], coords[2 * k - 1], coords[2 * k], coords[2 * k + 1]));
      }
    }
    return LiftCourse._([for (final (w, _) in chain) w], coords, cum, mids, starts);
  }

  /// The course from the station at [fromM] on (a mid-station of this one):
  /// what is ridden by somebody who got on there.
  LiftCourse startingAt(double fromM) {
    int k = 0;
    while (k + 1 < sections.length && _sectionStartM[k + 1] <= fromM + 1e-6) {
      k++;
    }
    if (k == 0) return this;
    final at = _sectionStartM[k];
    int i = 0;
    while (i + 1 < _cum.length && _cum[i] < at - 1e-6) {
      i++;
    }
    return LiftCourse._(
      sections.sublist(k),
      _coords.sublist(2 * i),
      [for (int j = i; j < _cum.length; j++) _cum[j] - at],
      [for (final m in midStationsM) if (m > at + 1e-6) m - at],
      [for (int j = k; j < sections.length; j++) _sectionStartM[j] - at],
    );
  }

  /// "Olympe 2" and "Olympe" are of one family; "Plan des Mains" of its own.
  static String _family(String name) =>
      name.toLowerCase().replaceAll(RegExp(r'[\s\-–]*(\d+|[ivx]+)$'), '').trim();

  /// Where (lat, lon) lies along the course and how far from it, metres.
  ({double m, double off}) locate(double lat, double lon) {
    const deg = math.pi / 180;
    final mLat = earthRadiusM * deg;
    final mLon = mLat * math.cos(lat * deg);
    double best = double.infinity, at = 0;
    for (int k = 0; 2 * k + 3 < _coords.length; k++) {
      final ax = (_coords[2 * k + 1] - lon) * mLon, ay = (_coords[2 * k] - lat) * mLat;
      final dx = (_coords[2 * k + 3] - _coords[2 * k + 1]) * mLon, dy = (_coords[2 * k + 2] - _coords[2 * k]) * mLat;
      final len2 = dx * dx + dy * dy;
      final t = len2 == 0 ? 0.0 : (-(ax * dx + ay * dy) / len2).clamp(0.0, 1.0);
      final cx = ax + t * dx, cy = ay + t * dy;
      final d = math.sqrt(cx * cx + cy * cy);
      if (d < best) {
        best = d;
        at = _cum[k] + t * (_cum[k + 1] - _cum[k]);
      }
    }
    return (m: at, off: best);
  }
}

/// How far up a lift the rider is, and when they reach the top: the mapped
/// line being ridden, where along it the newest fix lies and how fast the
/// rider moves along it. Distances are along the line, in the direction
/// ridden; "top" is the station ridden to, up or down.
class LiftProgress {
  final LiftCourse course;

  /// Metres along the course at the newest fix, [atMs].
  final double doneM;
  final int atMs;

  /// Typical speed along the line lately, m/s; null until it is known.
  final double? speed;

  /// Hardly moving along the line for the last half minute (a stopped lift,
  /// or crawling through a mid-station).
  final bool paused;

  /// Height gained since boarding by the recording's own altitude (negative
  /// riding down).
  final double climbedM;

  /// Height still to gain to the top, read off an earlier ride of the same
  /// lift today; null without one. Negative riding down.
  final double? verticalToGoM;

  const LiftProgress({
    required this.course,
    required this.doneM,
    required this.atMs,
    required this.speed,
    required this.paused,
    required this.climbedM,
    this.verticalToGoM,
  });

  /// The name of the section being ridden, or null when the map has none.
  String? get name {
    final n = course.sectionAt(doneM).name;
    return n.isEmpty ? null : n;
  }

  double get lengthM => course.lengthM;
  double get remainingM => math.max(0, lengthM - doneM);

  /// Clearly going down (a gondola ridden back to the valley).
  bool get descends => climbedM <= -15 || (verticalToGoM ?? 0) <= -15;

  /// The first fix on the line this close before a mid-station (or beyond
  /// it): the rider got on there.
  static const double boardedNearM = 80;

  /// Fixes can be missing for a while (a cabin without sky): the position
  /// is carried on at [speed] for up to this long, never past a station.
  static const int maxCarryMs = 120000;

  /// The first mid-station still ahead, metres along the course.
  double? get nextMidStationM {
    for (final m in course.midStationsM) {
      if (m > doneM + 15) return m;
    }
    return null;
  }

  bool get _moving => !paused && speed != null;

  /// Metres along the course at [nowMs], carried on from the newest fix.
  double doneAt(int nowMs) {
    if (!_moving) return doneM;
    final dt = (nowMs - atMs).clamp(0, maxCarryMs) / 1000.0;
    return math.min(nextMidStationM ?? lengthM, doneM + speed! * dt);
  }

  double fractionAt(int nowMs) => lengthM > 0 ? (doneAt(nowMs) / lengthM).clamp(0.0, 1.0) : 0;

  /// When the top is reached at the speed so far; null while paused or
  /// before the speed is known.
  int? get arriveAt => _moving ? atMs + (remainingM / speed! * 1000).round() : null;

  /// When the next mid-station is reached, as [arriveAt].
  int? get midStationAt {
    final m = nextMidStationM;
    return m == null || !_moving ? null : atMs + ((m - doneM) / speed! * 1000).round();
  }

  // ---- finding it -----------------------------------------------------

  /// How far up a mapped lift the rider is at the newest of [pts], having
  /// boarded at fix [board]. [altitude] has one value per fix. [earlier]
  /// are rides of the day before this one, any lift, newest last: one of
  /// the same lift gives the height still to climb. Null when the track
  /// follows no mapped line, or has left it.
  static LiftProgress? of({
    required LiftLines lines,
    required List<TrackPoint> pts,
    required List<double> altitude,
    required int board,
    List<RideFixes> earlier = const [],
  }) {
    if (lines.isEmpty || board < 0 || pts.length - board < 10) return null;
    final last = pts.length - 1;
    final lastT = pts[last].t;
    final passes = lines.project(pts, from: board).passes(altitude, from: board, minAlongM: 50);
    // The line travelled along most recently; of lines side by side, the
    // closer one.
    LinePass? pick;
    double score(LinePass p) => p.alongM / (1 + p.meanLateralM);
    for (final p in passes) {
      if (p.endTime < lastT - TrackOnLines.maxStallMs) continue;
      if (pick == null || p.endTime > pick.endTime + 30000 || (p.endTime >= pick.endTime - 30000 && score(p) > score(pick))) {
        pick = p;
      }
    }
    if (pick == null) return null;
    var course = LiftCourse.build(pick.way, pick.toM > pick.fromM ? 1 : -1, lines.ways);
    // Got on at a mid-station: the ride is from there to the top, not the
    // whole lift from the valley.
    if (course.midStationsM.isNotEmpty) {
      for (int i = board; i <= last; i++) {
        final at = course.locate(pts[i].lat, pts[i].lon);
        if (at.off > LiftLines.corridorM) continue;
        final joined = course.midStationsM.where((m) => m <= at.m + boardedNearM);
        if (joined.isNotEmpty) course = course.startingAt(joined.last);
        break;
      }
    }

    // The ride laid along the course: fixes from boarding on that lie on it.
    final ts = <int>[], ms = <double>[];
    int firstOn = -1, recent = 0, recentOn = 0;
    for (int i = board; i <= last; i++) {
      final at = course.locate(pts[i].lat, pts[i].lon);
      final on = at.off <= LiftLines.corridorM;
      if (pts[i].t >= lastT - 120000) {
        recent++;
        if (on) recentOn++;
      }
      if (!on) continue;
      if (firstOn < 0) firstOn = i;
      ts.add(pts[i].t);
      ms.add(at.m);
    }
    // Still on it: the newest fix, and most of the last two minutes.
    // (The newest few may lie off it: one stray fix is not getting off.)
    if (ts.isEmpty || lastT - ts.last > 10000 || recentOn < 0.7 * recent) return null;

    // Where the rider is: the middle of the last three fixes, carried on to
    // the newest at the lift's speed, so a single jump of the receiver does
    // not move the bar.
    final speed = _speed(ts, ms);
    final paused = _paused(ts, ms);
    final tail = [for (int k = math.max(0, ms.length - 3); k < ms.length; k++) k]..sort((a, b) => ms[a].compareTo(ms[b]));
    final mid = tail[tail.length ~/ 2];
    final carry = speed == null || paused ? 0.0 : speed * (lastT - ts[mid]) / 1000;
    final done = (ms[mid] + carry).clamp(0.0, course.lengthM);

    return LiftProgress(
      course: course,
      doneM: done,
      atMs: lastT,
      speed: speed,
      paused: paused,
      climbedM: altitude[last] - altitude[firstOn],
      verticalToGoM: _toGo(course, done, earlier),
    );
  }

  /// Speed along the line while it runs: the median over the latest nine
  /// blocks of 20 s in which the rider moved, so a stop, a crawl through a
  /// station or a few bad fixes do not count.
  static double? _speed(List<int> ts, List<double> ms) {
    final rates = <double>[];
    int e = ts.length - 1;
    for (int k = ts.length - 2; k >= 0 && rates.length < 9; k--) {
      if (ts[k + 1] - ts[k] > 10000) {
        e = k; // a block never spans a hole
        continue;
      }
      if (ts[e] - ts[k] >= 20000) {
        final r = (ms[e] - ms[k]) / ((ts[e] - ts[k]) / 1000.0);
        if (r >= _movingRate) rates.add(r);
        e = k;
      }
    }
    double? v;
    if (rates.isNotEmpty) {
      rates.sort();
      v = rates[rates.length ~/ 2];
    } else if (ts.length >= 2 && ts.last - ts.first >= 15000) {
      v = (ms.last - ms.first) / ((ts.last - ts.first) / 1000.0);
    }
    // Lifts run between a slow drag and a fast tram.
    return v == null || v < 0.5 || v > 15 ? null : v;
  }

  /// Slower than this along the line, the rider is not carried along it.
  static const double _movingRate = 0.4;

  /// Less than 10 m along the line in the last 30 s, well recorded.
  static bool _paused(List<int> ts, List<double> ms) {
    int k = ts.length - 1;
    while (k > 0 && ts.last - ts[k - 1] <= 30000) {
      k--;
    }
    return ts.last - ts[k] >= 20000 && (ms.last - ms[k]).abs() < 10;
  }

  /// The height from [doneM] to the top on the latest earlier ride of the
  /// course that went from there to the top station.
  static double? _toGo(LiftCourse course, double doneM, List<RideFixes> earlier) {
    for (final r in earlier.reversed) {
      double? altHere, altTop;
      double hereGap = double.infinity, far = -1;
      double first = double.nan;
      for (int i = r.start; i <= r.end && i < r.points.length; i++) {
        final at = course.locate(r.points[i].lat, r.points[i].lon);
        if (at.off > LiftLines.corridorM) continue;
        if (first.isNaN) first = at.m;
        final gap = (at.m - doneM).abs();
        if (gap < hereGap) {
          hereGap = gap;
          altHere = r.altitude[i];
        }
        if (at.m > far) {
          far = at.m;
          altTop = r.altitude[i];
        }
      }
      // Same way, through here, all the way up.
      if (altHere == null || altTop == null) continue;
      if (first > doneM + 30 || far - first < 100 || hereGap > 30 || far < course.lengthM - 60) continue;
      return altTop - altHere;
    }
    return null;
  }
}

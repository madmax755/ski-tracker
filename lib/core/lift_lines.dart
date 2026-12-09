import 'dart:math' as math;

import 'geo.dart';
import 'pistes.dart';
import 'track_point.dart';

/// One fix seen from one lift line.
class _Hit {
  final int i; // fix index
  final double s; // metres along the line
  final double d; // metres off the line, signed by side
  const _Hit(this.i, this.s, this.d);
}

/// A stretch of track that travels along one mapped lift line in one
/// direction, already cut down to the part where the rider really moves
/// (no queue at the bottom, no standing around at the top).
class LinePass {
  final Lift way;
  final int startIndex;
  final int endIndex;
  final int startTime;
  final int endTime;

  /// Length of the whole lift line, metres.
  final double lineLengthM;

  /// Position along the line (metres from its first point) at both ends.
  final double fromM;
  final double toM;

  /// Climb over the pass by the altitude given to [TrackOnLines.passes].
  final double gainM;

  /// Mean distance of the fixes from the line, metres.
  final double meanLateralM;

  /// How far the fixes wander sideways around their own typical offset: the
  /// 90th percentile of |offset - median offset|. A cabin stays parallel to
  /// the line even where the map or the GPS is off by a constant.
  final double lateralSpreadM;

  /// Share of the pass's duration recorded with fixes at most 10 s apart.
  final double sampledShare;

  /// Typical speed along the line where it is well recorded (median over
  /// blocks of 20 s), m/s; 0 when there is no such stretch.
  final double typicalSpeed;

  const LinePass({
    required this.way,
    required this.startIndex,
    required this.endIndex,
    required this.startTime,
    required this.endTime,
    required this.lineLengthM,
    required this.fromM,
    required this.toM,
    required this.gainM,
    required this.meanLateralM,
    required this.lateralSpreadM,
    required this.sampledShare,
    required this.typicalSpeed,
  });

  int get durationMs => endTime - startTime;
  double get alongM => (toM - fromM).abs();

  /// Share of the lift line covered.
  double get share => lineLengthM > 0 ? alongM / lineLengthM : 0;

  /// Average speed along the line, m/s.
  double get speed => durationMs > 0 ? alongM / (durationMs / 1000.0) : 0;

  /// Distance from where the pass starts / ends to the nearer end of the line.
  double get startToStationM => math.min(fromM, lineLengthM - fromM);
  double get endToStationM => math.min(toM, lineLengthM - toM);

  String get label => way.name.isEmpty ? '${way.type.osm} #${way.id}' : way.name;

  /// The end of the line the pass heads for (true) or comes from (false).
  ({double lat, double lon}) station({required bool ahead}) {
    final last = (toM > fromM) == ahead;
    final k = last ? way.pointCount - 1 : 0;
    return (lat: way.coords[2 * k], lon: way.coords[2 * k + 1]);
  }
}

/// One ride on a mapped lift: a pass along its line that can only have been
/// made sitting on it (see [TrackOnLines.rides] for the rule). A lift mapped
/// in sections that was ridden straight through is one ride.
class LineRide {
  /// The passes along each section, in the order ridden.
  final List<LinePass> sections;

  LineRide._(LinePass first) : sections = [first];

  int get startIndex => sections.first.startIndex;
  int get endIndex => sections.last.endIndex;
  int get startTime => sections.first.startTime;
  int get endTime => sections.last.endTime;

  /// Whether the ride goes up (as opposed to a lift ridden down or across).
  bool get climbs => sections.first.gainM >= TrackOnLines.minRideGainM;

  /// The lift's name ("Olympe 1 · Olympe 2" for sections named apart), or
  /// null when the map has none.
  String? get name {
    final names = <String>[];
    for (final p in sections) {
      if (p.way.name.isNotEmpty && !names.contains(p.way.name)) names.add(p.way.name);
    }
    return names.isEmpty ? null : names.join(' · ');
  }
}

/// Mapped lift lines, indexed so that a track can be laid against them.
///
/// Give one to [MotionClassifier.analyze] and lifts are recognised by the
/// line they follow as well as by their climb.
class LiftLines {
  /// The lift ways (pistes and degenerate ways are left out).
  final List<Lift> ways;

  /// Per way: distance along it at each of its points.
  final List<List<double>> _cum = [];
  final Map<int, List<(int, int)>> _grid = {};

  static const double _cellDeg = 0.002; // ~220 m N-S, ~155 m E-W at 45N

  /// Fixes further than this from a line are not on it.
  static const double corridorM = 40;

  LiftLines(Iterable<MapWay> all)
      : ways = [
          for (final w in all.whereType<Lift>())
            if (w.pointCount >= 2) w,
        ] {
    for (int w = 0; w < ways.length; w++) {
      final c = ways[w].coords;
      final lengths = <double>[0];
      for (int k = 0; k + 1 < ways[w].pointCount; k++) {
        final lat1 = c[2 * k], lon1 = c[2 * k + 1], lat2 = c[2 * k + 2], lon2 = c[2 * k + 3];
        lengths.add(lengths.last + haversine(lat1, lon1, lat2, lon2));
        final r0 = _cell(math.min(lat1, lat2)), r1 = _cell(math.max(lat1, lat2));
        final c0 = _cell(math.min(lon1, lon2)), c1 = _cell(math.max(lon1, lon2));
        // Guard against absurdly long segments blowing up the index.
        if (r1 - r0 > 400 || c1 - c0 > 400) continue;
        for (int r = r0; r <= r1; r++) {
          for (int q = c0; q <= c1; q++) {
            (_grid[_key(r, q)] ??= []).add((w, k));
          }
        }
      }
      _cum.add(lengths);
    }
  }

  bool get isEmpty => ways.isEmpty;

  static int _cell(double deg) => (deg / _cellDeg).floor();
  static int _key(int r, int c) => r * 1000003 + c;

  /// Lay the fixes [from].. of [pts] against the lines.
  TrackOnLines project(List<TrackPoint> pts, {int from = 0}) {
    final hits = <int, List<_Hit>>{};
    final best = <int, _Hit>{};
    for (int i = from; i < pts.length; i++) {
      final p = pts[i];
      final r = _cell(p.lat), c = _cell(p.lon);
      best.clear();
      for (int dr = -1; dr <= 1; dr++) {
        for (int dc = -1; dc <= 1; dc++) {
          final list = _grid[_key(r + dr, c + dc)];
          if (list == null) continue;
          for (final (w, k) in list) {
            final co = ways[w].coords;
            final proj = _project(p.lat, p.lon, co[2 * k], co[2 * k + 1], co[2 * k + 2], co[2 * k + 3]);
            if (proj.d.abs() > corridorM) continue;
            final old = best[w];
            if (old == null || proj.d.abs() < old.d.abs()) {
              best[w] = _Hit(i, _cum[w][k] + proj.t * (_cum[w][k + 1] - _cum[w][k]), proj.d);
            }
          }
        }
      }
      best.forEach((w, h) => (hits[w] ??= []).add(h));
    }
    return TrackOnLines._(this, pts, hits);
  }
}

/// A track laid against [LiftLines]: for every line, the fixes near it.
class TrackOnLines {
  final LiftLines lines;
  final List<TrackPoint> _pts;
  final Map<int, List<_Hit>> _hits;

  TrackOnLines._(this.lines, this._pts, this._hits);

  /// Passes already measured (the classifier asks again from the end of
  /// every lift, and most of the answer is the same), and the altitude they
  /// were measured with.
  final Map<(int, int, int, int), LinePass?> _measured = {};
  List<double>? _measuredWith;

  /// Whether no fix lies near any line.
  bool get isEmpty => _hits.isEmpty;

  /// The longest a rider may sit still on the line (a stopped lift) before
  /// what follows is a new pass, and the longest wait between two sections
  /// of one lift.
  static const int maxStallMs = 300000;

  /// Fixes missing for up to this long while on the line (a cabin without
  /// sky) do not end a pass.
  static const int _maxGapMs = 180000;

  /// A hole between two consecutive fixes, however it came about (recording
  /// paused, watch asleep), is bridged up to this long.
  static const int _maxHoleMs = 1800000;

  /// Along-line travel that turns round by more than this starts a new pass.
  /// A receiver coasting through a cabin's bad reception has been seen to
  /// snap back 37 m when it recovers.
  static const double _turnM = 50;

  /// The ends of a pass are where the rider travels along the line at this
  /// rate or more over [_rateWindowMs]; the slowest drag lifts do twice that.
  static const double _minRate = 0.75;
  static const int _rateWindowMs = 20000;

  /// A ride covers at least this much of a line, and this share of it.
  static const double minRideAlongM = 150;
  static const double minRideShare = 0.25;

  /// A pass that climbs at least this much is a ride on that evidence alone.
  static const double minRideGainM = 15;

  /// Bounds on the average speed along the line, stops included.
  static const double _minRideSpeed = 0.7;
  static const int _minRideMs = 40000;

  /// A pass that does not climb must cover this share of the line, with the
  /// fixes wandering no more than [_machineSpreadM] sideways and this share
  /// of the time well recorded.
  static const double _machineShare = 0.9;
  static const double _machineSpreadM = 8;
  static const double _machineSampledShare = 0.75;

  /// Nobody rides a drag lift down a slope, and next to nobody a chair, but
  /// pistes run under both: a pass down one that drops more steeply than
  /// this (beyond what the altitude may be off by) is never a ride.
  static const double _maxOpenAirDescent = 0.05;
  static const double _altitudeSlackM = 5;

  /// Sections of one lift meet at a station: their lines end within this.
  static const double _sameStationM = 10;

  static const _dragLifts = {
    LiftType.dragLift, LiftType.tBar, LiftType.jBar, LiftType.platter, LiftType.ropeTow, LiftType.magicCarpet, //
  };

  /// No lift of this kind runs faster (m/s): detachable platters reach 5,
  /// detachable chairs 6, the fastest gondolas (tricable) 8.5, aerial
  /// tramways and funiculars 12 to 14.
  static double _topSpeed(LiftType t) {
    if (_dragLifts.contains(t)) return 5.5;
    if (t == LiftType.chairLift || t == LiftType.mixedLift) return 6.5;
    if (t == LiftType.gondola) return 10;
    return 15;
  }

  /// Whether a pass along a lift line was a ride on that lift.
  ///
  /// Going up, travelling along the line is proof enough: nobody covers
  /// 150 m and a quarter of a lift line, climbing, at lift speed, without
  /// sitting on the lift. Not climbing (a gondola ridden down, a flat
  /// connecting lift) it must look like a machine and not like a skier on the
  /// piste underneath: station to station, never wandering sideways, at a
  /// speed the lift can run at, recorded well enough to tell, and, on a lift
  /// without cabins, not down a slope.
  static bool isRide(LinePass p) {
    if (p.alongM < minRideAlongM || p.durationMs < _minRideMs) return false;
    if (p.speed < _minRideSpeed) return false;
    if ((p.typicalSpeed > 0 ? p.typicalSpeed : p.speed) > _topSpeed(p.way.type)) return false;
    if (p.gainM >= minRideGainM) return p.share >= minRideShare;
    final openAir = _dragLifts.contains(p.way.type) || p.way.type == LiftType.chairLift;
    if (openAir && p.gainM < -(_maxOpenAirDescent * p.alongM + _altitudeSlackM)) return false;
    return p.share >= _machineShare &&
        p.lateralSpreadM <= _machineSpreadM &&
        p.sampledShare >= _machineSampledShare;
  }

  /// A pass still going on at the newest fix counts for less than this.
  static const int _underWayMs = 25000;

  /// Whether [p] is a ride still under way: it reaches the newest fixes and
  /// has so far looked like a machine, dead along the line at a speed the
  /// lift can run at. Its climb is not asked for. In a cabin the altitude
  /// swings by tens of metres for minutes on end, and what the screen says
  /// in the meantime must not swing with it. Once the pass has ended it is
  /// a ride by [isRide] alone, so nothing lasting rests on this.
  bool _underWay(LinePass p) {
    if (_pts.last.t - p.endTime > _underWayMs) return false;
    if (p.alongM < minRideAlongM || p.durationMs < _minRideMs) return false;
    if (p.speed < _minRideSpeed) return false;
    if ((p.typicalSpeed > 0 ? p.typicalSpeed : p.speed) > _topSpeed(p.way.type)) return false;
    if (p.lateralSpreadM > _machineSpreadM || p.sampledShare < _machineSampledShare) return false;
    // Down a slope under the line, beyond anything the altitude is off by.
    return p.gainM >= -(0.15 * p.alongM + 40);
  }

  /// The rides on mapped lifts among the fixes from [from] on, in time order
  /// and without overlap worth speaking of. Nothing before [from] is looked at.
  List<LineRide> rides(List<double> altitude, {int from = 0}) {
    final kept = <LinePass>[];
    for (final p in passes(altitude, from: from, minAlongM: minRideAlongM)) {
      if (!isRide(p) && !_underWay(p)) continue;
      if (kept.isNotEmpty) {
        // Lifts running side by side both match: keep the closer line.
        final q = kept.last;
        final overlap = math.min(q.endTime, p.endTime) - math.max(q.startTime, p.startTime);
        if (overlap > 0.5 * math.min(q.durationMs, p.durationMs)) {
          if (p.alongM / (1 + p.meanLateralM) > q.alongM / (1 + q.meanLateralM)) kept[kept.length - 1] = p;
          continue;
        }
      }
      kept.add(p);
    }
    final out = <LineRide>[];
    for (final p in kept) {
      if (out.isNotEmpty && _sameLift(out.last.sections.last, p)) {
        out.last.sections.add(p);
      } else {
        out.add(LineRide._(p));
      }
    }
    return out;
  }

  /// Whether [next] is the following section of the lift ridden in [prev]:
  /// the two lines meet at one station and the rider went from one onto the
  /// other, the same way up or down, without a long wait. Two different
  /// lifts taken one after the other have their stations apart.
  static bool _sameLift(LinePass prev, LinePass next) {
    if (next.startTime - prev.endTime > maxStallMs) return false;
    if ((prev.gainM >= minRideGainM) != (next.gainM >= minRideGainM)) return false;
    final a = prev.station(ahead: true), b = next.station(ahead: false);
    return haversine(a.lat, a.lon, b.lat, b.lon) <= _sameStationM;
  }

  /// Every pass of at least [minAlongM] along a line, in either direction,
  /// using only the fixes from [from] on. [altitude] has one value per fix.
  List<LinePass> passes(List<double> altitude, {int from = 0, double minAlongM = 100}) {
    final out = <LinePass>[];
    if (!identical(altitude, _measuredWith)) {
      _measured.clear();
      _measuredWith = altitude;
    }
    _hits.forEach((w, all) {
      final lo = _firstHit(all, from);
      if (all.length - lo < 2) return;
      void close(int a, int b, int dir) {
        final p = _measured[(w, a, b, dir)] ??= _measure(w, all, a, b, dir, altitude);
        if (p != null && p.alongM >= minAlongM) out.add(p);
      }

      final open = _walk(all, lo, close);
      if (open.dir != 0) close(open.a, open.turn, open.dir);
    });
    out.sort((x, y) => x.startIndex != y.startIndex ? x.startIndex.compareTo(y.startIndex) : x.way.id.compareTo(y.way.id));
    return out;
  }

  /// The first fix (from [from] on) of a pass that fixes still to come could
  /// add to or alter, or the number of fixes when there is none: whatever
  /// [passes] finds entirely before this index stays as it is however the
  /// recording goes on.
  ///
  /// A pass is still open when the rider was near its line during the last
  /// five minutes, and a finished one is not final until the smoothed
  /// altitude at its end is, which takes under a minute.
  int pendingFrom({int from = 0}) {
    int pending = _pts.length;
    final horizon = _pts.last.t - maxStallMs;
    _hits.forEach((w, all) {
      final lo = _firstHit(all, from);
      if (lo >= all.length) return;
      void note(int a) {
        if (all[a].i < pending) pending = all[a].i;
      }

      final open = _walk(all, lo, (a, b, dir) {
        if (_t(all[b]) > horizon) note(a);
      });
      if (_t(all.last) > horizon) note(open.a);
    });
    return pending;
  }

  int _t(_Hit h) => _pts[h.i].t;

  /// Index in [all] of the first hit at or after fix [from].
  static int _firstHit(List<_Hit> all, int from) {
    int lo = 0, hi = all.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (all[mid].i < from) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// Follow the hits on one line from [first] and report each finished
  /// stretch of travel one way along it: from somewhere after hit `a` to hit
  /// `b`, the furthest it got. Returns the stretch still under way at the
  /// last hit (`dir` 0: none yet, only an anchor `a`).
  ({int a, int turn, int dir}) _walk(List<_Hit> list, int first, void Function(int a, int b, int dir) close) {
    int a = first, dir = 0, turn = first;
    double base = list[first].s, far = list[first].s;
    for (int k = first + 1; k < list.length; k++) {
      final s = list[k].s;
      final gap = _t(list[k]) - _t(list[k - 1]);
      final hole = list[k].i == list[k - 1].i + 1 && gap <= _maxHoleMs;
      if (gap > _maxGapMs && !hole) {
        if (dir != 0) close(a, turn, dir);
        a = turn = k;
        dir = 0;
        base = far = s;
        continue;
      }
      if (dir == 0) {
        if ((s - base).abs() > _turnM) {
          dir = s > base ? 1 : -1;
          far = s;
          turn = k;
        } else if (_t(list[k]) - _t(list[a]) > maxStallMs) {
          // Hanging about near the line: what happened long ago is not part
          // of whatever pass may follow.
          a = turn = k;
          base = far = s;
        }
      } else if ((s - far) * dir > 0) {
        far = s;
        turn = k;
      } else if ((far - s) * dir > _turnM) {
        close(a, turn, dir);
        a = turn;
        dir = -dir;
        far = s;
        turn = k;
      } else if (_t(list[k]) - _t(list[turn]) > maxStallMs) {
        close(a, turn, dir);
        a = turn = k;
        dir = 0;
        base = far = s;
      }
    }
    return (a: a, turn: turn, dir: dir);
  }

  /// The pass that runs in direction [dir] from somewhere after hit [a] to
  /// hit [b], the furthest point it reached; null if nothing is left of it.
  LinePass? _measure(int w, List<_Hit> list, int a, int b, int dir, List<double> altitude) {
    // It starts where the rider was last furthest back (walking about the
    // station beforehand is not the ride)...
    for (int k = a + 1; k <= b; k++) {
      if ((list[k].s - list[a].s) * dir <= 0) a = k;
    }
    // ...and, to leave out the queue and the stand-around at the top, each
    // end moves inwards until the rider really travels along the line.
    double rate(int k, int step) {
      int j = k;
      while (j + step >= a && j + step <= b && (_t(list[j]) - _t(list[k])).abs() < _rateWindowMs) {
        j += step;
      }
      final dt = (_t(list[j]) - _t(list[k])).abs() / 1000.0;
      return dt > 0 ? (list[j].s - list[k].s) * dir * step / dt : 0;
    }

    while (a < b && rate(a, 1) < _minRate) {
      a++;
    }
    while (b > a && rate(b, -1) < _minRate) {
      b--;
    }
    if (b <= a) return null;
    final i0 = list[a].i, i1 = list[b].i;
    final durMs = _pts[i1].t - _pts[i0].t;
    if (durMs <= 0) return null;

    final offsets = <double>[];
    double lateral = 0;
    for (int k = a; k <= b; k++) {
      lateral += list[k].d.abs();
      offsets.add(list[k].d);
    }
    offsets.sort();
    final median = offsets[offsets.length ~/ 2];
    final dev = [for (final d in offsets) (d - median).abs()]..sort();
    final spread = dev[((dev.length - 1) * 0.9).floor()];

    // Speed along the line in blocks of ~20 s, well-recorded stretches only.
    int sampledMs = 0;
    final blockRate = <double>[];
    int e = a;
    for (int k = a + 1; k <= b; k++) {
      final step = _t(list[k]) - _t(list[k - 1]);
      if (step > 10000) {
        e = k; // a block never spans a hole
        continue;
      }
      sampledMs += step;
      if (_t(list[k]) - _t(list[e]) >= _rateWindowMs) {
        blockRate.add((list[k].s - list[e].s) * dir / ((_t(list[k]) - _t(list[e])) / 1000.0));
        e = k;
      }
    }
    blockRate.sort();
    final typical = blockRate.isEmpty ? 0.0 : blockRate[blockRate.length ~/ 2];

    return LinePass(
      way: lines.ways[w],
      startIndex: i0,
      endIndex: i1,
      startTime: _pts[i0].t,
      endTime: _pts[i1].t,
      lineLengthM: lines._cum[w].last,
      fromM: list[a].s,
      toM: list[b].s,
      gainM: altitude[i1] - altitude[i0],
      meanLateralM: lateral / (b - a + 1),
      lateralSpreadM: spread,
      sampledShare: sampledMs / durMs,
      typicalSpeed: typical,
    );
  }
}

/// Where P projects onto the segment A-B: [t] in 0..1 along it and the
/// distance [d] from it, positive on one side and negative on the other.
({double t, double d}) _project(double pLat, double pLon, double aLat, double aLon, double bLat, double bLon) {
  const deg = math.pi / 180;
  final mLat = earthRadiusM * deg;
  final mLon = mLat * math.cos(pLat * deg);
  final ax = (aLon - pLon) * mLon, ay = (aLat - pLat) * mLat;
  final dx = (bLon - aLon) * mLon, dy = (bLat - aLat) * mLat;
  final len2 = dx * dx + dy * dy;
  double t = len2 == 0 ? 0 : -(ax * dx + ay * dy) / len2;
  t = t.clamp(0.0, 1.0);
  final cx = ax + t * dx, cy = ay + t * dy;
  final d = math.sqrt(cx * cx + cy * cy);
  return (t: t, d: dx * cy - dy * cx < 0 ? -d : d);
}

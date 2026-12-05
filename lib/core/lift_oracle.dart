import 'dart:convert';
import 'dart:math' as math;

import 'geo.dart';
import 'motion_classifier.dart';
import 'pistes.dart';
import 'track_point.dart';

/// A stretch of track that follows a mapped lift line uphill.
///
/// This is ground truth that needs no human: whatever the motion classifier
/// thinks, nobody travels several hundred metres up the line of a chairlift
/// without sitting on it. Used to measure the classifier on real recordings.
class LiftRide {
  final MapWay way;
  final int startIndex;
  final int endIndex;
  final int startTime;
  final int endTime;

  /// Distance covered along the lift line, metres.
  final double alongM;

  /// Mean distance of the fixes from the line, metres.
  final double meanLateralM;
  final double gainM;

  const LiftRide({
    required this.way,
    required this.startIndex,
    required this.endIndex,
    required this.startTime,
    required this.endTime,
    required this.alongM,
    required this.meanLateralM,
    required this.gainM,
  });

  int get durationMs => endTime - startTime;
  String get label => way.name.isEmpty ? '${way.detail} #${way.id}' : way.name;
}

class _Hit {
  final int i; // fix index
  final double s; // metres along the way
  final double d; // metres off the way
  const _Hit(this.i, this.s, this.d);
}

/// Find where the fixes [pts] ride one of [ways] (lifts only) uphill.
///
/// [altitude] is the height to judge "uphill" on, one value per fix (the
/// classifier's smoothed altitude); raw [TrackPoint.alt] when omitted.
///
/// A ride is a run of fixes within [maxLateralM] of one lift line that moves
/// steadily along it for at least [minAlongM] and [minShare] of its length,
/// climbs at least [minGainM] and does so at lift speed. Gaps of up to
/// [maxGapMs] are bridged (cabins lose the sky), and so is a hole of up to
/// [maxHoleMs] with no fixes at all.
List<LiftRide> findLiftRides(
  List<TrackPoint> pts,
  List<MapWay> ways, {
  List<double>? altitude,
  double maxLateralM = 40,
  double minAlongM = 150,
  double minShare = 0.25,
  double minGainM = 15,
  int maxGapMs = 180000,
  int maxHoleMs = 1800000,
}) {
  final lifts = [
    for (final w in ways)
      if (w.kind == MapWayKind.lift && w.pointCount >= 2) w,
  ];
  if (lifts.isEmpty || pts.length < 2) return const [];
  double alt(int i) => altitude != null ? altitude[i] : pts[i].alt;

  // Grid of way segments, cells of ~200 m.
  const cell = 0.002;
  int key(int r, int c) => r * 1000003 + c;
  final grid = <int, List<(int, int)>>{};
  final cum = <List<double>>[];
  for (int w = 0; w < lifts.length; w++) {
    final c = lifts[w].coords;
    final lengths = <double>[0];
    for (int k = 0; k + 1 < lifts[w].pointCount; k++) {
      final lat1 = c[2 * k], lon1 = c[2 * k + 1], lat2 = c[2 * k + 2], lon2 = c[2 * k + 3];
      lengths.add(lengths.last + haversine(lat1, lon1, lat2, lon2));
      final r0 = (math.min(lat1, lat2) / cell).floor(), r1 = (math.max(lat1, lat2) / cell).floor();
      final c0 = (math.min(lon1, lon2) / cell).floor(), c1 = (math.max(lon1, lon2) / cell).floor();
      if (r1 - r0 > 400 || c1 - c0 > 400) continue;
      for (int r = r0; r <= r1; r++) {
        for (int q = c0; q <= c1; q++) {
          (grid[key(r, q)] ??= []).add((w, k));
        }
      }
    }
    cum.add(lengths);
  }

  // Per way: the fixes close to it, with their position along it.
  final hits = <int, List<_Hit>>{};
  for (int i = 0; i < pts.length; i++) {
    final p = pts[i];
    final r = (p.lat / cell).floor(), c = (p.lon / cell).floor();
    final best = <int, _Hit>{};
    for (int dr = -1; dr <= 1; dr++) {
      for (int dc = -1; dc <= 1; dc++) {
        final list = grid[key(r + dr, c + dc)];
        if (list == null) continue;
        for (final (w, k) in list) {
          final co = lifts[w].coords;
          final proj = _project(p.lat, p.lon, co[2 * k], co[2 * k + 1], co[2 * k + 2], co[2 * k + 3]);
          if (proj.d > maxLateralM) continue;
          final old = best[w];
          if (old == null || proj.d < old.d) {
            best[w] = _Hit(i, cum[w][k] + proj.t * (cum[w][k + 1] - cum[w][k]), proj.d);
          }
        }
      }
    }
    best.forEach((w, h) => (hits[w] ??= []).add(h));
  }

  final rides = <LiftRide>[];
  hits.forEach((w, list) {
    final length = cum[w].last;
    void close(int a, int b, int dir) {
      // Leave out the queue and the stand-around at the top: move each end
      // inwards until the rider really travels along the line, at 0.75 m/s
      // or more over the following / preceding 20 s (the slowest drag lifts
      // do twice that).
      double rate(int k, int step) {
        int j = k;
        while (j + step >= a && j + step <= b && (pts[list[j].i].t - pts[list[k].i].t).abs() < 20000) {
          j += step;
        }
        final dt = (pts[list[j].i].t - pts[list[k].i].t).abs() / 1000.0;
        return dt > 0 ? (list[j].s - list[k].s) * dir * step / dt : 0;
      }

      while (a < b && rate(a, 1) < 0.75) {
        a++;
      }
      while (b > a && rate(b, -1) < 0.75) {
        b--;
      }
      if (b <= a) return;
      final i0 = list[a].i, i1 = list[b].i;
      final along = (list[b].s - list[a].s).abs();
      final dtS = (pts[i1].t - pts[i0].t) / 1000.0;
      final gain = alt(i1) - alt(i0);
      if (along < minAlongM || along < length * minShare) return;
      if (!(gain >= minGainM)) return;
      if (dtS <= 0 || along / dtS < 0.7 || along / dtS > 15) return;
      double lateral = 0;
      for (int k = a; k <= b; k++) {
        lateral += list[k].d;
      }
      rides.add(LiftRide(
        way: lifts[w],
        startIndex: i0,
        endIndex: i1,
        startTime: pts[i0].t,
        endTime: pts[i1].t,
        alongM: along,
        meanLateralM: lateral / (b - a + 1),
        gainM: gain,
      ));
    }

    // Walk the hits, cutting a new pass after a long absence or when travel
    // along the line turns round by more than GPS jitter (25 m).
    int a = 0, dir = 0, turn = 0;
    double base = list[0].s, far = list[0].s;
    for (int k = 1; k < list.length; k++) {
      final s = list[k].s;
      // A hole in the recording itself (two consecutive fixes far apart in
      // time, as when a watch pauses on lifts) is bridged however long it
      // is: nothing was recorded elsewhere in between.
      final gap = pts[list[k].i].t - pts[list[k - 1].i].t;
      final hole = list[k].i == list[k - 1].i + 1 && gap <= maxHoleMs;
      if (gap > maxGapMs && !hole) {
        if (dir != 0) close(a, k - 1, dir);
        a = k;
        dir = 0;
        base = far = s;
        continue;
      }
      if (dir == 0) {
        if ((s - base).abs() > 25) {
          dir = s > base ? 1 : -1;
          far = s;
          turn = k;
        }
      } else if ((s - far) * dir >= 0) {
        far = s;
        turn = k;
      } else if ((far - s) * dir > 25) {
        close(a, turn, dir);
        a = turn;
        dir = -dir;
        far = s;
        turn = k;
      }
    }
    if (dir != 0) close(a, list.length - 1, dir);
  });

  // Parallel lifts a few metres apart both match: keep the closer line.
  rides.sort((x, y) => x.startTime.compareTo(y.startTime));
  final out = <LiftRide>[];
  for (final r in rides) {
    if (out.isNotEmpty) {
      final prev = out.last;
      final overlap = math.min(prev.endTime, r.endTime) - math.max(prev.startTime, r.startTime);
      if (overlap > 0.5 * math.min(prev.durationMs, r.durationMs)) {
        if (r.alongM / (1 + r.meanLateralM) > prev.alongM / (1 + prev.meanLateralM)) out[out.length - 1] = r;
        continue;
      }
    }
    out.add(r);
  }
  return out;
}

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
  return (t: t, d: math.sqrt(cx * cx + cy * cy));
}

enum LiftVerdict {
  /// One detected lift for one mapped ride.
  matched,

  /// No lift was detected anywhere on the ride.
  missed,

  /// A lift was detected for less than half of the ride.
  partial,

  /// The ride is covered by two or more detected lifts.
  split,

  /// One detected lift spans this ride and another one.
  merged,
}

class LiftCheck {
  final LiftRide ride;
  final LiftVerdict verdict;

  /// Detected lift segments overlapping the ride.
  final List<Segment> detected;

  /// Share of the ride's time that detected lifts cover.
  final double covered;

  const LiftCheck(this.ride, this.verdict, this.detected, this.covered);
}

/// How the classifier's lifts compare with the rides the map proves.
class LiftComparison {
  final List<LiftCheck> checks;

  /// Detected uphill lifts with no mapped lift under them: either a false
  /// positive (a hike, a road) or a lift missing from the map.
  final List<Segment> unconfirmed;

  const LiftComparison(this.checks, this.unconfirmed);

  int count(LiftVerdict v) => checks.where((c) => c.verdict == v).length;
  bool get clean => count(LiftVerdict.matched) == checks.length && unconfirmed.isEmpty;
}

/// Compare the lifts in [analysis] with [rides] found on the same fixes.
LiftComparison compareLifts(TrackAnalysis analysis, List<LiftRide> rides) {
  final lifts = [
    for (final s in analysis.lifts)
      if (s.verticalGainM > 0) s,
  ];
  int overlapMs(Segment s, LiftRide r) =>
      math.max(0, math.min(s.endTime, r.endTime) - math.max(s.startTime, r.startTime));
  final ridesPerLift = <Segment, int>{};
  final hitsOf = <LiftRide, List<Segment>>{};
  for (final r in rides) {
    // A lift counts for a ride when it covers a real part of it (not the few
    // seconds by which neighbours touch).
    final hit = [
      for (final s in lifts)
        if (overlapMs(s, r) >= 0.25 * math.min(r.durationMs, s.durationMs)) s,
    ];
    hitsOf[r] = hit;
    for (final s in hit) {
      ridesPerLift[s] = (ridesPerLift[s] ?? 0) + 1;
    }
  }
  final checks = <LiftCheck>[];
  for (final r in rides) {
    final hit = hitsOf[r]!;
    final total = hit.fold(0, (n, s) => n + overlapMs(s, r));
    final covered = r.durationMs > 0 ? total / r.durationMs : 0.0;
    final LiftVerdict v;
    if (hit.isEmpty) {
      v = LiftVerdict.missed;
    } else if (covered < 0.5) {
      v = LiftVerdict.partial;
    } else if (hit.length > 1) {
      v = LiftVerdict.split;
    } else if (ridesPerLift[hit.single]! > 1) {
      v = LiftVerdict.merged;
    } else {
      v = LiftVerdict.matched;
    }
    checks.add(LiftCheck(r, v, hit, covered));
  }
  return LiftComparison(checks, [
    for (final s in lifts)
      if (!ridesPerLift.containsKey(s)) s,
  ]);
}

/// Read lift and piste lines from either a raw Overpass response (see
/// [overpassQuery]) or the app's own stored form ([encodeWays]).
List<MapWay> readMapWays(String body) {
  final j = jsonDecode(body);
  if (j is Map && j['ways'] is List) return decodeWays(body);
  if (j is Map && j['elements'] is List) return parseOverpass(body);
  throw const FormatException('Neither an Overpass response nor stored ways');
}

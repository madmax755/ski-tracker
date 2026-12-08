/// How fast each lift really runs, learned from recorded rides (pure Dart).
/// A ride that follows a mapped lift line gives metres per second along
/// that line while the lift runs; the routes then reckon with that instead
/// of a figure for the kind of lift.
library;

import 'dart:convert';

import 'lift_lines.dart';
import 'lift_progress.dart';
import 'track_point.dart';

/// One ride of one mapped lift line.
typedef LiftRideSpeed = ({int wayId, double speed});

/// The lift lines ridden between fixes [start] and [end] of [pts] and the
/// speed along each while it ran. Lines ridden for less than half their
/// length, or for too short a time to tell, are left out.
List<LiftRideSpeed> measureLiftRide(LiftLines lines, List<TrackPoint> pts, List<double> altitude, int start, int end) {
  if (lines.isEmpty || start < 0 || end >= pts.length || end - start < 10 || altitude.length < pts.length) return const [];
  final sub = pts.sublist(start, end + 1);
  final alt = altitude.sublist(start, end + 1);
  final passes = lines.project(sub).passes(alt, minAlongM: 150);
  double score(LinePass p) => p.alongM / (1 + p.meanLateralM);
  // Lines side by side both match: the better one of those that overlap.
  final kept = <LinePass>[];
  for (final p in passes..sort((a, b) => a.startTime.compareTo(b.startTime))) {
    if (p.alongM < 200 || p.share < 0.5) continue;
    if (kept.isNotEmpty) {
      final q = kept.last;
      final overlap = (q.endTime < p.endTime ? q.endTime : p.endTime) - (q.startTime > p.startTime ? q.startTime : p.startTime);
      if (2 * overlap > (q.durationMs < p.durationMs ? q.durationMs : p.durationMs)) {
        if (score(p) > score(q)) kept[kept.length - 1] = p;
        continue;
      }
    }
    kept.add(p);
  }
  final out = <LiftRideSpeed>[];
  for (final p in kept) {
    final course = LiftCourse.build(p.way, p.toM > p.fromM ? 1 : -1, [p.way]);
    final ts = <int>[], ms = <double>[];
    for (int i = p.startIndex; i <= p.endIndex && i < sub.length; i++) {
      final f = sub[i];
      if (f.accuracy > 30) continue;
      final at = course.locate(f.lat, f.lon);
      if (at.off > LiftLines.corridorM) continue;
      ts.add(f.t);
      ms.add(at.m);
    }
    final v = runningSpeed(ts, ms);
    if (v != null) out.add((wayId: p.way.id, speed: v));
  }
  return out;
}

/// The speed along a line while the lift runs: the median over blocks of
/// 20 s in which the rider moved, so stops and the crawl through a station
/// do not count. Null with fewer than four such blocks.
double? runningSpeed(List<int> ts, List<double> ms) {
  final rates = <double>[];
  int s = 0;
  for (int k = 1; k < ts.length; k++) {
    if (ts[k] - ts[k - 1] > 10000) {
      s = k; // a block never spans a hole
      continue;
    }
    if (ts[k] - ts[s] >= 20000) {
      final r = (ms[k] - ms[s]) / ((ts[k] - ts[s]) / 1000.0);
      if (r >= 0.4) rates.add(r);
      s = k;
    }
  }
  if (rates.length < 4) return null;
  rates.sort();
  final v = rates[rates.length ~/ 2];
  return v < 0.5 || v > 15 ? null : v;
}

double _median(List<double> v) {
  final s = [...v]..sort();
  final m = s.length ~/ 2;
  return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
}

/// What is known of lift speeds on this phone: its own rides, what all
/// users' rides say (from the server), and what has yet to be sent.
class LiftSpeedBook {
  /// This phone's rides by way id, newest last.
  final Map<int, List<double>> own;

  /// By way id: the speed over everyone's rides and how many there were.
  final Map<int, ({double v, int n})> shared;

  /// Rides not sent yet.
  final List<LiftRideSpeed> pending;

  /// The start of the newest ride measured, ms.
  final int learnedTo;

  /// The server's clock at the last fetch, and this phone's.
  final int since;
  final int fetchedAt;

  const LiftSpeedBook({
    this.own = const {},
    this.shared = const {},
    this.pending = const [],
    this.learnedTo = 0,
    this.since = 0,
    this.fetchedAt = 0,
  });

  static const int keepOwn = 8;
  static const int keepPending = 200;

  /// The speed to reckon with for each lift something is known of: what
  /// several rides of all users say, else this phone's own rides, else a
  /// single ride of somebody's.
  Map<int, double> get speeds {
    final out = <int, double>{};
    shared.forEach((id, s) => out[id] = s.v);
    own.forEach((id, v) {
      final s = shared[id];
      if (v.isNotEmpty && (s == null || s.n < 2)) out[id] = _median(v);
    });
    return out;
  }

  LiftSpeedBook copy({
    Map<int, List<double>>? own,
    Map<int, ({double v, int n})>? shared,
    List<LiftRideSpeed>? pending,
    int? learnedTo,
    int? since,
    int? fetchedAt,
  }) =>
      LiftSpeedBook(
        own: own ?? this.own,
        shared: shared ?? this.shared,
        pending: pending ?? this.pending,
        learnedTo: learnedTo ?? this.learnedTo,
        since: since ?? this.since,
        fetchedAt: fetchedAt ?? this.fetchedAt,
      );

  /// With [rides] added (the newest of them started at [newestStart]).
  LiftSpeedBook withRides(List<LiftRideSpeed> rides, int newestStart) {
    final o = {for (final e in own.entries) e.key: [...e.value]};
    for (final r in rides) {
      final l = o[r.wayId] ??= [];
      l.add(r.speed);
      if (l.length > keepOwn) l.removeRange(0, l.length - keepOwn);
    }
    final p = [...pending, ...rides];
    return copy(
      own: o,
      pending: p.length > keepPending ? p.sublist(p.length - keepPending) : p,
      learnedTo: newestStart > learnedTo ? newestStart : learnedTo,
    );
  }

  String encode() => jsonEncode({
        'own': {for (final e in own.entries) '${e.key}': [for (final v in e.value) _r(v)]},
        'shared': {for (final e in shared.entries) '${e.key}': [_r(e.value.v), e.value.n]},
        'pending': [for (final r in pending) [r.wayId, _r(r.speed)]],
        'learnedTo': learnedTo,
        'since': since,
        'fetchedAt': fetchedAt,
      });

  static double _r(double v) => (v * 100).round() / 100;

  static LiftSpeedBook decode(String? s) {
    if (s == null || s.isEmpty) return const LiftSpeedBook();
    try {
      final j = jsonDecode(s);
      if (j is! Map) return const LiftSpeedBook();
      final own = <int, List<double>>{};
      final shared = <int, ({double v, int n})>{};
      final pending = <LiftRideSpeed>[];
      final o = j['own'], sh = j['shared'], p = j['pending'];
      if (o is Map) {
        o.forEach((k, v) {
          final id = int.tryParse('$k');
          if (id == null || v is! List) return;
          final l = [for (final x in v) if (x is num && x >= 0.5 && x <= 15) x.toDouble()];
          if (l.isNotEmpty) own[id] = l;
        });
      }
      if (sh is Map) {
        sh.forEach((k, v) {
          final id = int.tryParse('$k');
          if (id == null || v is! List || v.length != 2 || v[0] is! num || v[1] is! num) return;
          shared[id] = (v: (v[0] as num).toDouble(), n: (v[1] as num).toInt());
        });
      }
      if (p is List) {
        for (final x in p) {
          if (x is List && x.length == 2 && x[0] is int && x[1] is num) pending.add((wayId: x[0] as int, speed: (x[1] as num).toDouble()));
        }
      }
      int n(Object? v) => v is num ? v.toInt() : 0;
      return LiftSpeedBook(
          own: own, shared: shared, pending: pending, learnedTo: n(j['learnedTo']), since: n(j['since']), fetchedAt: n(j['fetchedAt']));
    } catch (_) {
      return const LiftSpeedBook();
    }
  }
}

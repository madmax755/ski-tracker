/// This skier's own pace on each piste colour, from the runs they recorded,
/// against an ordinary skier's (pure Dart). Used to scale how long the
/// skiing on a route takes; lifts and queues are the same for everyone.
library;

import 'dart:convert';

import 'motion_classifier.dart';
import 'pistes.dart';
import 'ski_route.dart';

/// Rank used for runs whose colour is not known.
const int _unknownRank = 0;

/// The recorded speed (moving, with turns) of an ordinary skier on a piste
/// of [rank], m/s: [typicalRunSpeed] on a red, the others in proportion to
/// the router's own speeds.
double referenceRunSpeed(int rank) {
  final d = switch (rank) {
    1 => Difficulty.novice,
    2 => Difficulty.easy,
    3 => Difficulty.intermediate,
    4 => Difficulty.advanced,
    5 => Difficulty.expert,
    _ => null,
  };
  return typicalRunSpeed * pisteSpeed(d) / pisteSpeed(Difficulty.intermediate);
}

/// Runs of one colour added up.
class PaceTally {
  final double metres;
  final int ms;
  final int runs;
  const PaceTally(this.metres, this.ms, this.runs);

  PaceTally operator +(PaceTally o) => PaceTally(metres + o.metres, ms + o.ms, runs + o.runs);

  List<num> toJson() => [metres.round(), ms, runs];
  static PaceTally? fromJson(Object? j) =>
      j is List && j.length == 3 && j.every((v) => v is num) ? PaceTally((j[0] as num).toDouble(), (j[1] as num).toInt(), (j[2] as num).toInt()) : null;
}

/// [runs] added up by colour ([difficultyRank]; 0 for not known). Runs
/// shorter than 150 m or 30 s say little and are left out.
Map<int, PaceTally> tallyRuns(Iterable<Segment> runs) {
  final out = <int, PaceTally>{};
  for (final r in runs) {
    if (r.type != SegmentType.run) continue;
    final ms = r.movingMs > 0 ? r.movingMs : r.endTime - r.startTime;
    if (r.distanceM < 150 || ms < 30000) continue;
    final rank = difficultyRank(r.difficulty);
    out[rank] = (out[rank] ?? const PaceTally(0, 0, 0)) + PaceTally(r.distanceM, ms, 1);
  }
  return out;
}

/// Too little to go by below these: the ordinary skier's pace is used.
const int paceMinRuns = 4;
const double paceMinMetres = 3000;

/// The pace of the runs in [tallies] (one map per day, any number of days).
/// Every colour skied enough gets its own factor, pulled towards the overall
/// one while there is little of it; all within 0.6 to 1.6 of ordinary.
Pace paceFrom(Iterable<Map<int, PaceTally>> tallies) {
  final sum = <int, PaceTally>{};
  for (final t in tallies) {
    t.forEach((rank, v) => sum[rank] = (sum[rank] ?? const PaceTally(0, 0, 0)) + v);
  }
  var metres = 0.0, runs = 0, ms = 0;
  var expectedS = 0.0;
  sum.forEach((rank, v) {
    metres += v.metres;
    runs += v.runs;
    ms += v.ms;
    expectedS += v.metres / referenceRunSpeed(rank);
  });
  if (runs < paceMinRuns || metres < paceMinMetres || ms <= 0) return Pace.ordinary;
  final base = (expectedS / (ms / 1000)).clamp(0.6, 1.6);
  final byRank = <int, double>{};
  sum.forEach((rank, v) {
    if (rank == _unknownRank || v.runs < 3 || v.metres < 1500 || v.ms <= 0) return;
    final own = (v.metres / referenceRunSpeed(rank)) / (v.ms / 1000);
    final w = (v.metres / 6000).clamp(0.0, 1.0);
    byRank[rank] = (base + (own - base) * w).clamp(0.6, 1.6);
  });
  return Pace(base, byRank: byRank, personal: true);
}

/// Tallies kept day by day (`yyyymmdd` → colour → tally), as stored in the
/// settings: only the newest [keepDays] days.
class PaceLog {
  static const int keepDays = 30;
  final Map<int, Map<int, PaceTally>> days;
  const PaceLog(this.days);

  static PaceLog decode(String? s) {
    if (s == null || s.isEmpty) return const PaceLog({});
    try {
      final j = jsonDecode(s);
      if (j is! Map) return const PaceLog({});
      final out = <int, Map<int, PaceTally>>{};
      j.forEach((k, v) {
        final day = int.tryParse('$k');
        if (day == null || v is! Map) return;
        final m = <int, PaceTally>{};
        v.forEach((r, t) {
          final rank = int.tryParse('$r');
          final tally = PaceTally.fromJson(t);
          if (rank != null && tally != null) m[rank] = tally;
        });
        if (m.isNotEmpty) out[day] = m;
      });
      return PaceLog(out);
    } catch (_) {
      return const PaceLog({});
    }
  }

  String encode() => jsonEncode({
        for (final e in days.entries) '${e.key}': {for (final t in e.value.entries) '${t.key}': t.value.toJson()},
      });

  /// With [day] set to [tally] (replacing what was there), oldest dropped.
  PaceLog withDay(int day, Map<int, PaceTally> tally) {
    final next = {...days};
    if (tally.isEmpty) {
      next.remove(day);
    } else {
      next[day] = tally;
    }
    final keys = next.keys.toList()..sort();
    for (final k in keys.take(keys.length > keepDays ? keys.length - keepDays : 0)) {
      next.remove(k);
    }
    return PaceLog(next);
  }

  /// The pace of every day kept but [except], and [today] on top.
  Pace pace({int? except, Map<int, PaceTally>? today}) =>
      paceFrom([for (final e in days.entries) if (e.key != except) e.value, ?today]);
}

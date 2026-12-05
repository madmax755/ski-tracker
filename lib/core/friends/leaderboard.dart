import 'models.dart';

/// The group's day, ranked. Pure Dart.

enum LeaderboardMetric { vertical, distance, runs, topSpeed }

class LeaderboardEntry {
  /// 1 for the leader. Members with the same value share a rank.
  final int rank;
  final GroupMember member;
  final SharedDayStats stats;

  /// The value that was ranked: metres, runs or m/s depending on the metric.
  final double value;

  const LeaderboardEntry({required this.rank, required this.member, required this.stats, required this.value});
}

double? _value(SharedDayStats s, LeaderboardMetric metric) => switch (metric) {
      LeaderboardMetric.vertical => s.verticalM,
      LeaderboardMetric.distance => s.distanceM,
      LeaderboardMetric.runs => s.runs?.toDouble(),
      LeaderboardMetric.topSpeed => s.topSpeed,
    };

/// Rank [members] by [metric] for the local day [day] (yyyymmdd, see `dayKey`),
/// best first.
///
/// Only members whose shared stats are for that day and have the metric take
/// part: somebody who has not recorded today, shares no stats (an older app)
/// or whose numbers are from yesterday is left out rather than shown as zero.
List<LeaderboardEntry> leaderboard(
  Iterable<GroupMember> members, {
  required int day,
  LeaderboardMetric metric = LeaderboardMetric.vertical,
}) {
  final rows = <(GroupMember, SharedDayStats, double)>[];
  for (final m in members) {
    final s = m.stats;
    if (s == null || s.day != day) continue;
    final v = _value(s, metric);
    if (v == null || !v.isFinite) continue;
    rows.add((m, s, v));
  }
  // Best first; ties keep the group's own order (stable for equal values).
  final order = List.generate(rows.length, (i) => i)
    ..sort((a, b) {
      final c = rows[b].$3.compareTo(rows[a].$3);
      return c != 0 ? c : a.compareTo(b);
    });
  final out = <LeaderboardEntry>[];
  for (var i = 0; i < order.length; i++) {
    final (member, stats, value) = rows[order[i]];
    final rank = i > 0 && out[i - 1].value == value ? out[i - 1].rank : i + 1;
    out.add(LeaderboardEntry(rank: rank, member: member, stats: stats, value: value));
  }
  return out;
}

import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/friends/leaderboard.dart';
import '../../core/friends/models.dart';
import '../theme.dart';
import '../widgets.dart';
import 'distance.dart';
import 'kit.dart';

extension LeaderboardMetricText on LeaderboardMetric {
  String get label => switch (this) {
        LeaderboardMetric.vertical => 'Vertical',
        LeaderboardMetric.runs => 'Runs',
        LeaderboardMetric.distance => 'Distance',
        LeaderboardMetric.topSpeed => 'Top speed',
      };

  IconData get icon => switch (this) {
        LeaderboardMetric.vertical => Icons.south_east,
        LeaderboardMetric.runs => Icons.downhill_skiing,
        LeaderboardMetric.distance => Icons.straighten,
        LeaderboardMetric.topSpeed => Icons.speed,
      };

  String get unit => switch (this) {
        LeaderboardMetric.vertical => 'm',
        LeaderboardMetric.runs => '',
        LeaderboardMetric.distance => distanceUnit,
        LeaderboardMetric.topSpeed => speedUnit,
      };

  /// The ranked value as shown: "3,120", "6", "18.4", "72.4".
  String format(double v) => switch (this) {
        LeaderboardMetric.vertical => formatMetres(v),
        LeaderboardMetric.runs => v.round().toString(),
        LeaderboardMetric.distance => formatDistance(v),
        LeaderboardMetric.topSpeed => formatSpeed(v),
      };

  /// For a screen reader: "3,120 metres of vertical".
  String spoken(double v) => switch (this) {
        LeaderboardMetric.vertical => '${format(v)} metres of vertical',
        LeaderboardMetric.runs => v.round() == 1 ? '1 run' : '${v.round()} runs',
        LeaderboardMetric.distance => '${format(v)} $distanceUnitSpoken',
        LeaderboardMetric.topSpeed => 'top speed ${format(v)} $speedUnitSpoken',
      };
}

/// The order the metrics are offered in: the one skiers compare first, first.
const leaderboardMetrics = [
  LeaderboardMetric.vertical,
  LeaderboardMetric.runs,
  LeaderboardMetric.distance,
  LeaderboardMetric.topSpeed,
];

/// Today, side by side: everyone who has recorded, ranked by one number at a
/// time. It is a comparison among friends, so nobody is "last": there is no
/// red, no podium, and people who are not recording are simply listed below.
class LeaderboardPanel extends StatelessWidget {
  final List<GroupMember> members;
  final int day;
  final String? myId;
  final Map<String, String> initials;
  final LeaderboardMetric metric;
  final ValueChanged<LeaderboardMetric> onMetric;

  const LeaderboardPanel({
    super.key,
    required this.members,
    required this.day,
    required this.initials,
    required this.metric,
    required this.onMetric,
    this.myId,
  });

  @override
  Widget build(BuildContext context) {
    final entries = leaderboard(members, day: day, metric: metric);
    final anyToday = members.any((m) => m.stats?.day == day);
    if (!anyToday) {
      return const SurfaceCard(
        child: EmptyState(
          compact: true,
          icon: Icons.leaderboard_outlined,
          title: 'Nobody has recorded yet today',
          message: 'Runs, vertical and top speed show up here as soon as someone in the group starts recording.',
        ),
      );
    }
    final ranked = {for (final e in entries) e.member.id};
    final without = [
      for (final m in members)
        if (!ranked.contains(m.id)) m.id == myId ? 'you' : m.name,
    ];
    final best = entries.isEmpty ? 0.0 : entries.first.value;
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // All four in view: a row that scrolls hid the last one. Where one
          // bar would shrink each label to a different size, they wrap.
          LayoutBuilder(
            builder: (context, box) => box.maxWidth >= 330 * MediaQuery.textScalerOf(context).scale(1)
                ? SegmentedControl<LeaderboardMetric>(
                    options: [for (final m in leaderboardMetrics) SegmentOption(value: m, label: m.label)],
                    value: metric,
                    onChanged: onMetric,
                  )
                : Wrap(
                    spacing: Space.sm,
                    runSpacing: Space.sm,
                    children: [
                      for (final m in leaderboardMetrics)
                        ChoicePill(label: m.label, selected: m == metric, onTap: () => onMetric(m)),
                    ],
                  ),
          ),
          const SizedBox(height: Space.md),
          if (entries.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.sm),
              child: Text('No ${metric.label.toLowerCase()} numbers yet today.', style: AppType.caption),
            ),
          for (final e in entries)
            _Row(
              entry: e,
              metric: metric,
              isMe: e.member.id == myId,
              initials: initials[e.member.id] ?? '?',
              share: best <= 0 ? 0 : (e.value / best).clamp(0.0, 1.0),
              behind: best - e.value,
            ),
          if (without.isNotEmpty && entries.isNotEmpty) ...[
            const SizedBox(height: Space.xs),
            Text('Not recording today: ${without.join(', ')}', style: AppType.caption.copyWith(fontSize: 13)),
          ],
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  final LeaderboardEntry entry;
  final LeaderboardMetric metric;
  final bool isMe;
  final String initials;
  final double share;

  /// How far behind the leader, in the metric's own measure; 0 for the leader.
  final double behind;
  const _Row({
    required this.entry,
    required this.metric,
    required this.isMe,
    required this.initials,
    required this.share,
    required this.behind,
  });

  @override
  Widget build(BuildContext context) {
    final color = isMe ? AppColors.accent : AppColors.text;
    final name = isMe ? '${entry.member.name} (you)' : entry.member.name;
    // The gap as shown: nothing when it rounds away ("0" behind is a tie).
    final shownGap = behind > 0 && metric.format(behind) != metric.format(0) ? metric.format(behind) : null;
    return Semantics(
      container: true,
      label: '${entry.rank}. $name, ${metric.spoken(entry.value)}${shownGap == null ? '' : ', $shownGap behind'}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: ReadoutScale(
          child: Builder(builder: (context) {
            final gap = shownGap == null ? null : keepTogether('\u2212$shownGap${metric.unit.isEmpty ? '' : ' ${metric.unit}'}');
            return Row(
              children: [
                SizedBox(
                  width: 22,
                  child: Text('${entry.rank}', style: monoValue(size: 15, color: AppColors.textDim)),
                ),
                FriendAvatar(initials: initials, color: isMe ? AppColors.accent : AppColors.textDim, size: 30, solid: isMe),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Expanded(
                            child: Text(name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppType.body.copyWith(fontSize: 15, height: 1.2, fontWeight: FontWeight.w700)),
                          ),
                          const SizedBox(width: Space.sm),
                          AnimatedNumber(
                            value: entry.value,
                            format: metric.format,
                            style: _valueStyle.copyWith(color: color),
                          ),
                          if (metric.unit.isNotEmpty) ...[
                            const SizedBox(width: 3),
                            Text(metric.unit, style: _unitStyle),
                          ],
                        ],
                      ),
                      const SizedBox(height: 5),
                      // How far behind the leader, after the bar that shows it
                      // and clear of the name. The slot is there on every row
                      // so the bars share one length.
                      Row(
                        children: [
                          Expanded(child: _Bar(share: share, color: isMe ? AppColors.accent : AppColors.textFaint)),
                          SizedBox(
                            width: 70,
                            height: 15,
                            child: gap == null
                                ? null
                                : FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: Text(gap, maxLines: 1, style: _gapStyle),
                                  ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            );
          }),
        ),
      ),
    );
  }
}

final _valueStyle = AppType.readoutSm.copyWith(fontSize: 18);
final _unitStyle = AppType.unit.copyWith(fontSize: 12);
final _gapStyle = factText(size: 12.5, weight: FontWeight.w600).copyWith(height: 1);

/// A thin bar: this member's number as a share of the best one.
class _Bar extends StatelessWidget {
  final double share;
  final Color color;
  const _Bar({required this.share, required this.color});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: SizedBox(
        height: 5,
        child: Stack(
          children: [
            const Positioned.fill(child: ColoredBox(color: AppColors.hairline)),
            TweenAnimationBuilder<double>(
              tween: Tween<double>(end: share),
              duration: Motion.of(context, Motion.slow),
              curve: Motion.standard,
              builder: (context, v, _) => FractionallySizedBox(
                widthFactor: v.clamp(0.0, 1.0),
                heightFactor: 1,
                alignment: Alignment.centerLeft,
                child: ColoredBox(color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

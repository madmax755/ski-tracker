import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/motion_classifier.dart';
import '../theme.dart';
import '../widgets.dart';

String _count(double v) => v.round().toString();

/// The day in one glance: date, time on the mountain, the four numbers that
/// matter, and how the time was split. Everything else is demoted to
/// [DayNumbers].
class DayHero extends StatelessWidget {
  final DateTime date;
  final DayStats stats;

  /// Today, with a recording running.
  final bool live;

  const DayHero({super.key, required this.date, required this.stats, this.live = false});

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final clock = DateFormat('HH:mm');
    String hm(int ms) => clock.format(DateTime.fromMillisecondsSinceEpoch(ms));
    final onMountain = s.lastTime - s.firstTime;
    final thisYear = date.year == DateTime.now().year;
    return GlassPanel(
      tint: live ? AppColors.skiing : null,
      glow: live,
      padding: const EdgeInsets.fromLTRB(18, Space.lg, 18, Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  label: DateFormat('EEEE d MMMM yyyy').format(date),
                  excludeSemantics: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(DateFormat('EEEE').format(date).toUpperCase(), style: AppType.label.copyWith(color: AppColors.accent)),
                      const SizedBox(height: Space.xxs),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(DateFormat(thisYear ? 'd MMMM' : 'd MMMM yyyy').format(date),
                            maxLines: 1, style: AppType.title.copyWith(fontSize: 26, height: 1.1)),
                      ),
                    ],
                  ),
                ),
              ),
              if (live) const Padding(padding: EdgeInsets.only(left: Space.sm, top: Space.xs), child: _Live()),
            ],
          ),
          const SizedBox(height: Space.xs + 2),
          Semantics(
            label: 'From ${hm(s.firstTime)} to ${hm(s.lastTime)}, ${formatDuration(onMountain)} on the mountain',
            excludeSemantics: true,
            // Wraps onto a second line on a narrow screen rather than shrink.
            child: Wrap(
              spacing: Space.md,
              runSpacing: Space.xxs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.schedule, size: Sizes.iconSm, color: AppColors.textDim),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text('${hm(s.firstTime)}–${hm(s.lastTime)}',
                          maxLines: 1, style: AppType.mono.copyWith(color: AppColors.text)),
                    ),
                  ],
                ),
                Text('${formatDuration(onMountain)} on the mountain',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.caption),
              ],
            ),
          ),
          const SizedBox(height: Space.lg),
          // The headline: vertical is the number skiers compare.
          BigVertical(metres: s.verticalDescentM, size: 68, semanticLabel: 'Vertical descent'),
          const SizedBox(height: Space.md + 2),
          const Hairline(),
          const SizedBox(height: Space.md),
          LayoutBuilder(
            builder: (context, box) => StatStrip(
              framed: false,
              flex: const [5, 7, 8],
              stats: [
                InlineStat.number(
                    label: s.runCount == 1 ? 'Run' : 'Runs', number: s.runCount.toDouble(), format: _count, color: AppColors.skiing),
                InlineStat.number(
                    // The long word is cut short on a small phone with large text.
                    label: box.maxWidth / ReadoutScale.of(context) >= 250 ? 'Distance' : 'Skied',
                    number: s.skiDistanceM,
                    format: formatDistance,
                    unit: distanceUnit),
                InlineStat.number(label: 'Top speed', number: s.topSpeed, format: formatSpeed, unit: speedUnit),
              ],
            ),
          ),
          const SizedBox(height: Space.lg),
          SplitBar(parts: [
            SplitPart(label: 'Skiing', amount: s.skiMs.toDouble(), text: formatDuration(s.skiMs), color: AppColors.skiing),
            // The words of the Track tab's same bar.
            SplitPart(label: 'On lifts', amount: s.liftMs.toDouble(), text: formatDuration(s.liftMs), color: AppColors.lift),
            SplitPart(label: 'Standing', amount: s.idleMs.toDouble(), text: formatDuration(s.idleMs), color: AppColors.textFaint),
          ]),
        ],
      ),
    );
  }
}

/// A vertical-descent headline: a number larger than any stat tile, with its
/// unit and a "VERTICAL" tag in the skiing colour. Shared by the day's hero
/// and the season header. Shrinks to fit; eases to a new value.
class BigVertical extends StatelessWidget {
  final double metres;
  final double size;
  final String semanticLabel;
  const BigVertical({super.key, required this.metres, required this.size, required this.semanticLabel});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$semanticLabel ${formatMetres(metres)} metres',
      excludeSemantics: true,
      child: ReadoutScale(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.bottomLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    AnimatedNumber(
                      value: metres,
                      format: formatMetres,
                      style: AppType.readoutXl.copyWith(fontSize: size, height: 1.05, letterSpacing: -size / 34),
                    ),
                    const SizedBox(width: 6),
                    Text('m', style: AppType.unit.copyWith(fontSize: size * 0.36)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: Space.md),
            Padding(
              padding: EdgeInsets.only(bottom: size * 0.16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.south_east, size: Sizes.iconSm, color: AppColors.skiing),
                  const SizedBox(width: Space.xs),
                  Text('VERTICAL', style: AppType.label.copyWith(color: AppColors.skiing)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The recording light, as on the Track tab, while the day is still growing.
class _Live extends StatelessWidget {
  const _Live();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Recording now',
      excludeSemantics: true,
      child: ReadoutScale(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const StatusDot(color: AppColors.stop, pulse: true),
            const SizedBox(width: Space.sm),
            Text('LIVE', style: AppType.monoLabel.copyWith(letterSpacing: 1.5, color: AppColors.text)),
          ],
        ),
      ),
    );
  }
}

/// The supporting numbers of the day: one quiet card, the same strip as the
/// season's totals, so they do not compete with the hero above.
class DayNumbers extends StatelessWidget {
  final DayStats stats;

  /// Longest single run of the day in metres, when there is one.
  final double? longestRunM;
  const DayNumbers({super.key, required this.stats, this.longestRunM});

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final avg = s.skiMs > 0 ? s.skiDistanceM / (s.skiMs / 1000) : 0.0;
    const size = StatSize.compact;
    final cells = <Widget>[
      InlineStat.number(
          label: s.liftCount == 1 ? 'Lift' : 'Lifts', number: s.liftCount.toDouble(), format: _count, color: AppColors.lift, size: size),
      InlineStat.number(label: 'Highest', number: s.maxAltitudeM, format: formatMetres, unit: 'm', size: size),
      InlineStat.number(label: 'Avg speed', number: avg, format: formatSpeed, unit: speedUnit, size: size),
      if (longestRunM != null)
        InlineStat.number(label: 'Longest run', number: longestRunM!, format: formatDistance, unit: distanceUnit, size: size)
      else
        InlineStat.number(label: 'Lift vertical', number: s.liftVerticalM, format: formatMetres, unit: 'm', size: size),
    ];
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth / ReadoutScale.of(context) >= 420) return StatStrip(framed: false, stats: cells);
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              StatStrip(framed: false, stats: cells.sublist(0, 2)),
              const SizedBox(height: Space.md),
              StatStrip(framed: false, stats: cells.sublist(2)),
            ],
          );
        },
      ),
    );
  }
}

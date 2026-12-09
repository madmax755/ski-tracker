import 'package:material_ui/material_ui.dart';

import '../../core/day_profile.dart';
import '../../core/heart_rate.dart';
import '../../core/heart_zones.dart';
import '../../core/motion_classifier.dart';
import '../app_scope.dart';
import '../settings/heart_max.dart';
import '../theme.dart';
import '../widgets.dart';
import 'day_style.dart';
import 'heart_zones_view.dart';

/// Heart rate, wherever it is drawn.
const Color heartColor = Color(0xFFFF5C7A);

/// How hard the heart worked: skiing against riding the lifts, the peak, and
/// the run that asked the most of it.
class HeartDay {
  final ({int avg, int max, int samples}) day;
  final int? skiingAvg, liftAvg;

  /// Run with the highest average, its number and that average.
  final Segment? hardest;
  final int hardestNumber, hardestAvg;
  const HeartDay(this.day, this.skiingAvg, this.liftAvg, this.hardest, this.hardestNumber, this.hardestAvg);

  static HeartDay? of(HeartSeries s, int fromMs, int toMs, DayProfile? profile) {
    final day = s.between(fromMs, toMs);
    if (day == null) return null;
    int? avgOver(Iterable<Segment> segs) {
      int sum = 0, n = 0;
      for (final g in segs) {
        final h = s.between(g.startTime, g.endTime);
        if (h == null) continue;
        sum += h.avg * h.samples;
        n += h.samples;
      }
      return n == 0 ? null : (sum / n).round();
    }

    Segment? hardest;
    int number = 0, best = 0;
    final runs = profile?.runs ?? const <Segment>[];
    for (int i = 0; i < runs.length; i++) {
      final h = s.between(runs[i].startTime, runs[i].endTime);
      if (h == null || h.samples < 2) continue;
      if (h.avg > best) {
        best = h.avg;
        hardest = runs[i];
        number = i + 1;
      }
    }
    return HeartDay(day, avgOver(runs), avgOver(profile?.lifts ?? const []), runs.length > 1 ? hardest : null, number, best);
  }
}

/// The day's heart rate from the watch, when the health link is on and the
/// watch has synced. Nothing at all otherwise.
class HeartRateCard extends StatelessWidget {
  final int day;
  final int fromMs, toMs;

  /// The day's runs and lifts, to split the heart rate by.
  final DayProfile? profile;
  const HeartRateCard({super.key, required this.day, required this.fromMs, required this.toMs, this.profile});

  static const Color heart = heartColor;

  @override
  Widget build(BuildContext context) {
    final health = AppScope.of(context).health;
    final settings = AppScope.of(context).settings;
    return ListenableBuilder(
      listenable: Listenable.merge([health, settings]),
      builder: (context, _) {
        if (!health.enabled) return const SizedBox.shrink();
        // Asking is what makes it load.
        final series = health.dayOf(day);
        final h = HeartDay.of(series, fromMs, toMs, profile);
        if (h == null) return const SizedBox.shrink();
        final max = settings.heartMax;
        final zones = max == null ? null : zoneTimes(series, fromMs, toMs, max);
        final hardest = h.hardest;
        final label = StringBuffer('Heart rate: ');
        if (h.skiingAvg != null) label.write('skiing average ${h.skiingAvg}, ');
        if (h.liftAvg != null) label.write('on lifts ${h.liftAvg}, ');
        label.write('day average ${h.day.avg}, highest ${h.day.max} beats per minute');
        if (hardest != null) {
          label.write('. Hardest run: run ${h.hardestNumber}${hardest.name == null ? '' : ', ${hardest.name}'}, average ${h.hardestAvg}');
        }
        const size = StatSize.compact;
        return Padding(
          padding: const EdgeInsets.only(top: Space.sm),
          child: SurfaceCard(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  label: label.toString(),
                  excludeSemantics: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.favorite, color: heartColor, size: Sizes.icon),
                          const SizedBox(width: Space.md),
                          Expanded(
                            child: StatStrip(
                              framed: false,
                              stats: [
                                if (h.skiingAvg != null)
                                  InlineStat(label: 'Skiing', value: '${h.skiingAvg}', unit: 'bpm', size: size)
                                else
                                  InlineStat(label: 'Average', value: '${h.day.avg}', unit: 'bpm', size: size),
                                if (h.liftAvg != null) InlineStat(label: 'Lifts', value: '${h.liftAvg}', unit: 'bpm', size: size),
                                InlineStat(label: 'Peak', value: '${h.day.max}', unit: 'bpm', color: heartColor, size: size),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (hardest != null) ...[
                        const SizedBox(height: Space.sm + 2),
                        const Hairline(),
                        const SizedBox(height: Space.sm + 2),
                        Row(
                          children: [
                            const SizedBox(width: 2),
                            const Icon(Icons.local_fire_department, color: heartColor, size: Sizes.iconSm + 2),
                            const SizedBox(width: Space.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('HARDEST RUN', style: AppType.label.copyWith(fontSize: 12, letterSpacing: 1)),
                                  Text('Run ${h.hardestNumber}${hardest.name == null ? '' : ' · ${hardest.name}'}',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppType.body.copyWith(fontWeight: FontWeight.w700, height: 1.3)),
                                ],
                              ),
                            ),
                            const SizedBox(width: Space.sm),
                            ReadoutScale(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.baseline,
                                    textBaseline: TextBaseline.alphabetic,
                                    children: [
                                      Text('${h.hardestAvg}', style: figureStyle(size: 20)),
                                      const SizedBox(width: 3),
                                      Text('bpm', style: AppType.unit.copyWith(fontSize: 13)),
                                    ],
                                  ),
                                  // Its average: beside "Peak" it would pass for a peak.
                                  Text('average', style: AppType.caption.copyWith(fontSize: 12)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                if (max != null && zones != null && !zones.isEmpty) ...[
                  const SizedBox(height: Space.sm + 2),
                  const Hairline(),
                  const SizedBox(height: Space.sm + 2),
                  HeartZonesView(zones: zones, maxBpm: max, source: heartMaxLabel(AppScope.of(context).settings)!),
                ] else if (max == null) ...[
                  const SizedBox(height: Space.xs),
                  const _ZonesInvite(),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// One quiet line: the maximum heart rate turns on the zones.
class _ZonesInvite extends StatelessWidget {
  const _ZonesInvite();

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(AppType.caption).copyWith(fontSize: 13);
    return Semantics(
      button: true,
      child: InkWell(
        onTap: () => showHeartMaxSheet(context),
        borderRadius: BorderRadius.circular(Radii.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            children: [
              const SizedBox(width: 2),
              const Icon(Icons.monitor_heart_outlined, size: Sizes.iconSm, color: AppColors.textFaint),
              const SizedBox(width: Space.md),
              Expanded(child: Text('Add your maximum heart rate to see time in zones', style: style)),
              const Icon(Icons.chevron_right, size: Sizes.iconSm + 2, color: AppColors.textFaint),
            ],
          ),
        ),
      ),
    );
  }
}

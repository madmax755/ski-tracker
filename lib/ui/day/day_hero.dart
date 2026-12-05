import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/motion_classifier.dart';
import '../theme.dart';
import 'day_style.dart';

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
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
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
                      Text(DateFormat('EEEE').format(date).toUpperCase(), style: capsStyle(size: 12, color: AppColors.accent)),
                      const SizedBox(height: 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          DateFormat(thisYear ? 'd MMMM' : 'd MMMM yyyy').format(date),
                          maxLines: 1,
                          style: const TextStyle(fontSize: 26, height: 1.1, fontWeight: FontWeight.w800, letterSpacing: -0.4),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (live) const Padding(padding: EdgeInsets.only(left: 8, top: 2), child: _LiveTag()),
            ],
          ),
          const SizedBox(height: 6),
          Semantics(
            label: 'From ${hm(s.firstTime)} to ${hm(s.lastTime)}, ${formatDuration(onMountain)} on the mountain',
            excludeSemantics: true,
            // Wraps onto a second line on a narrow screen rather than shrink.
            child: Wrap(
              spacing: 12,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.schedule, size: 15, color: AppColors.textDim),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text('${hm(s.firstTime)} – ${hm(s.lastTime)}', maxLines: 1, style: monoStyle(size: 13.5, color: AppColors.text)),
                    ),
                  ],
                ),
                Text(
                  '${formatDuration(onMountain)} on the mountain',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.textDim),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          // The headline: vertical is the number skiers compare.
          Semantics(
            label: 'Vertical descent ${formatMetres(s.verticalDescentM)} metres',
            excludeSemantics: true,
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
                        Text(formatMetres(s.verticalDescentM), maxLines: 1, style: figureStyle(size: 68)),
                        const SizedBox(width: 6),
                        Text('m', style: monoStyle(size: 24)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Padding(
                  padding: const EdgeInsets.only(bottom: 11),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.south_east, size: 16, color: AppColors.skiing),
                      const SizedBox(width: 4),
                      Text('VERTICAL', style: capsStyle(size: 12, color: AppColors.skiing)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            // Spread across the panel; if the numbers are too long for it,
            // the whole row shrinks together (never one figure on its own).
            builder: (context, box) => FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: box.maxWidth),
                child: IntrinsicHeight(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Figure(value: '${s.runCount}', label: s.runCount == 1 ? 'Run' : 'Runs', size: 28),
                      const _Rule(),
                      Figure(value: formatKm(s.skiDistanceM), unit: 'km', label: 'Distance', size: 28),
                      const _Rule(),
                      Figure(value: formatKmh(s.topSpeed), unit: 'km/h', label: 'Top speed', size: 28),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          TimeSplitBar(skiMs: s.skiMs, liftMs: s.liftMs, idleMs: s.idleMs),
        ],
      ),
    );
  }
}

class _Rule extends StatelessWidget {
  const _Rule();

  @override
  Widget build(BuildContext context) =>
      const Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: VerticalDivider(width: 1, thickness: 1, color: AppColors.hairline));
}

/// Red dot and "LIVE" while the day is still being recorded.
class _LiveTag extends StatefulWidget {
  const _LiveTag();

  @override
  State<_LiveTag> createState() => _LiveTagState();
}

class _LiveTagState extends State<_LiveTag> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pulse.stop();
      _pulse.value = 1;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Recording now',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
        decoration: BoxDecoration(
          color: AppColors.stop.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AppColors.stop.withValues(alpha: 0.7)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FadeTransition(
              opacity: Tween<double>(begin: 0.35, end: 1).animate(_pulse),
              child: Container(width: 8, height: 8, decoration: const BoxDecoration(color: AppColors.stop, shape: BoxShape.circle)),
            ),
            const SizedBox(width: 6),
            const Text('LIVE', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, letterSpacing: 1.6, color: AppColors.stop)),
          ],
        ),
      ),
    );
  }
}

/// How the time on the mountain was split: one bar, three colours.
class TimeSplitBar extends StatelessWidget {
  final int skiMs;
  final int liftMs;
  final int idleMs;
  const TimeSplitBar({super.key, required this.skiMs, required this.liftMs, required this.idleMs});

  @override
  Widget build(BuildContext context) {
    final parts = [
      (label: 'Skiing', ms: skiMs, color: AppColors.skiing),
      (label: 'Lifts', ms: liftMs, color: AppColors.lift),
      (label: 'Stopped', ms: idleMs, color: AppColors.idle.withValues(alpha: 0.55)),
    ];
    final total = skiMs + liftMs + idleMs;
    return Semantics(
      label: 'Time: ${[for (final p in parts) '${p.label} ${formatDuration(p.ms)}'].join(', ')}',
      excludeSemantics: true,
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              height: 8,
              child: total <= 0
                  ? const ColoredBox(color: AppColors.hairline, child: SizedBox.expand())
                  : Row(
                      children: [
                        for (int i = 0; i < parts.length; i++)
                          if (parts[i].ms > 0)
                            Expanded(
                              flex: (parts[i].ms / total * 1000).round().clamp(1, 1000),
                              child: Container(
                                margin: EdgeInsets.only(left: i == 0 ? 0 : 2),
                                color: parts[i].color,
                              ),
                            ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                for (final p in parts)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(width: 8, height: 8, decoration: BoxDecoration(color: p.color, shape: BoxShape.circle)),
                      const SizedBox(width: 6),
                      Text(p.label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textDim)),
                      const SizedBox(width: 6),
                      Text(formatDuration(p.ms), style: figureStyle(size: 13, weight: FontWeight.w700)),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The secondary numbers of the day, small and tabular.
class DayNumbers extends StatelessWidget {
  final DayStats stats;

  /// Longest single run of the day in metres, when there is one.
  final double? longestRunM;
  const DayNumbers({super.key, required this.stats, this.longestRunM});

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final avg = s.skiMs > 0 ? s.skiDistanceM / (s.skiMs / 1000) : 0.0;
    final cells = [
      (label: 'Lifts', value: '${s.liftCount}', unit: null),
      (label: 'Lift vertical', value: formatMetres(s.liftVerticalM), unit: 'm'),
      (label: 'Highest point', value: formatMetres(s.maxAltitudeM), unit: 'm'),
      (label: 'Lowest point', value: formatMetres(s.minAltitudeM), unit: 'm'),
      (label: 'Average speed', value: formatKmh(avg), unit: 'km/h'),
      if (longestRunM != null)
        (label: 'Longest run', value: formatKm(longestRunM!), unit: 'km')
      else
        (label: 'Lift distance', value: formatKm(s.liftDistanceM), unit: 'km'),
    ];
    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: LayoutBuilder(
        builder: (context, box) {
          // Two columns, one on very narrow or very large-text screens.
          final scale = MediaQuery.textScalerOf(context).scale(1);
          final columns = box.maxWidth / scale >= 270 ? 2 : 1;
          final rows = <Widget>[];
          for (int i = 0; i < cells.length; i += columns) {
            rows.add(Row(
              children: [
                for (int c = 0; c < columns; c++) ...[
                  if (c > 0) const SizedBox(width: 22),
                  Expanded(child: i + c < cells.length ? _cell(cells[i + c]) : const SizedBox()),
                ],
              ],
            ));
            if (i + columns < cells.length) rows.add(const Divider(height: 1, thickness: 1, color: AppColors.hairline));
          }
          return Column(children: rows);
        },
      ),
    );
  }

  Widget _cell(({String label, String value, String? unit}) c) {
    return Semantics(
      label: '${c.label} ${c.value} ${c.unit ?? ''}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            Expanded(
              child: Text(c.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textDim)),
            ),
            const SizedBox(width: 6),
            Text(c.value, maxLines: 1, style: figureStyle(size: 15, weight: FontWeight.w700)),
            if (c.unit != null) ...[
              const SizedBox(width: 3),
              Text(c.unit!, style: monoStyle(size: 11)),
            ],
          ],
        ),
      ),
    );
  }
}

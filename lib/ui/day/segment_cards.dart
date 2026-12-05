import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day_profile.dart';
import '../../core/format.dart';
import '../../core/motion_classifier.dart';
import '../theme.dart';
import 'day_style.dart';
import 'run_chart.dart';

String _clock(int ms) => DateFormat('HH:mm').format(DateTime.fromMillisecondsSinceEpoch(ms));

/// Duration of a run or lift with seconds: "3m 12s", "45s", "1h 02m".
String formatShortDuration(int ms) {
  final s = (ms / 1000).round();
  if (s >= 3600) return formatDuration(ms);
  if (s >= 60) return '${s ~/ 60}m ${(s % 60).toString().padLeft(2, '0')}s';
  return '${s}s';
}

/// A run: number, piste, the numbers of the descent, and when selected its
/// own speed and altitude profile.
class RunCard extends StatelessWidget {
  final int number;
  final Segment run;
  final DayBests bests;
  final bool selected;
  final VoidCallback onTap;

  /// The detail has finished unfolding.
  final VoidCallback? onOpened;

  /// Built only while selected.
  final SegmentProfile Function() profile;
  final ValueNotifier<int?> scrub;
  final int flatStart;
  final VoidCallback? onShowOnMap;

  const RunCard({
    super.key,
    required this.number,
    required this.run,
    required this.bests,
    required this.selected,
    required this.onTap,
    this.onOpened,
    required this.profile,
    required this.scrub,
    required this.flatStart,
    this.onShowOnMap,
  });

  @override
  Widget build(BuildContext context) {
    final name = run.name;
    final colour = difficultyName(run.difficulty);
    final tags = [
      if (identical(bests.fastest, run)) (text: 'Fastest', icon: Icons.bolt),
      if (identical(bests.mostVertical, run)) (text: 'Most vertical', icon: Icons.south_east),
      if (identical(bests.longest, run)) (text: 'Longest', icon: Icons.straighten),
    ];
    final label = StringBuffer('Run $number');
    if (name != null) label.write(', $name');
    if (colour.isNotEmpty) label.write(', $colour piste');
    label.write(', started ${_clock(run.startTime)}, ${formatShortDuration(run.movingMs)}, '
        '${formatMetres(run.verticalDropM)} metres vertical, ${formatKm(run.distanceM)} kilometres, '
        'top speed ${formatKmh(run.maxSpeed)}, average ${formatKmh(run.avgSpeed)} kilometres per hour');
    for (final t in tags) {
      label.write(', ${t.text.toLowerCase()} run of the day');
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GlassPanel(
        radius: 16,
        tint: selected ? AppColors.skiing : null,
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              selected: selected,
              label: label.toString(),
              hint: selected ? 'Double tap to close' : 'Double tap for details',
              onTap: onTap,
              excludeSemantics: true,
              child: InkWell(
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _NumberBadge(number: number, selected: selected),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (colour.isNotEmpty) ...[
                                  Padding(padding: const EdgeInsets.only(top: 5), child: DifficultyDot(run.difficulty)),
                                  const SizedBox(width: 7),
                                ],
                                Expanded(
                                  child: Text(
                                    name ?? 'Run $number',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 16.5, height: 1.2, fontWeight: FontWeight.w700),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(_clock(run.startTime), style: monoStyle(size: 13, color: AppColors.text)),
                                ),
                                AnimatedRotation(
                                  turns: selected ? 0.5 : 0,
                                  duration: motion(context),
                                  child: const Icon(Icons.expand_more, size: 20, color: AppColors.textDim),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            _metrics(context),
                            if (tags.isNotEmpty) ...[
                              const SizedBox(height: 9),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [for (final t in tags) Tag(t.text, icon: t.icon)],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            AnimatedSize(
              duration: motion(context, 260),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              onEnd: selected ? onOpened : null,
              child: selected ? _detail(context) : const SizedBox(width: double.infinity),
            ),
          ],
        ),
      ),
    );
  }

  /// The five numbers of the run: one row, or three and two when the card
  /// is narrow or the text large.
  Widget _metrics(BuildContext context) {
    final cells = [
      _Metric(value: formatMetres(run.verticalDropM), unit: 'm', label: 'Vertical'),
      _Metric(value: formatKm(run.distanceM), unit: 'km', label: 'Distance'),
      _Metric(value: formatShortDuration(run.movingMs), label: 'Time'),
      _Metric(value: formatKmh(run.maxSpeed), label: 'Max km/h', color: speedColor(run.maxSpeed)),
      _Metric(value: formatKmh(run.avgSpeed), label: 'Avg km/h'),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
        if (box.maxWidth / scale >= 270) {
          return Row(children: [for (final c in cells) Expanded(flex: identical(c, cells[2]) ? 5 : 4, child: c)]);
        }
        return Column(
          children: [
            Row(children: [for (final c in cells.take(3)) Expanded(child: c)]),
            const SizedBox(height: 8),
            Row(children: [for (final c in cells.skip(3)) Expanded(child: c), const Spacer()]),
          ],
        );
      },
    );
  }

  Widget _detail(BuildContext context) {
    final p = profile();
    final stopped = run.durationMs - run.movingMs;
    final facts = [
      (label: 'From', value: '${formatMetres(run.startAlt)} m to ${formatMetres(run.endAlt)} m'),
      (label: 'Top speed at', value: '${(p.topSpeedDistance / 1000).toStringAsFixed(1)} km'),
      (label: 'Average slope', value: '${(p.gradient * 100).round()} %'),
      if (stopped >= 60000) (label: 'Stopped', value: formatDuration(stopped)),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(height: 1, thickness: 1, color: AppColors.hairline),
          const SizedBox(height: 10),
          RunChart(profile: p, scrub: scrub, flatStart: flatStart),
          const SizedBox(height: 8),
          Wrap(
            spacing: 18,
            runSpacing: 6,
            children: [
              for (final f in facts)
                Semantics(
                  label: '${f.label} ${f.value}',
                  excludeSemantics: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('${f.label} ', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textDim)),
                      Flexible(
                        child: Text(f.value,
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: figureStyle(size: 13, weight: FontWeight.w700)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          if (onShowOnMap != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: onShowOnMap,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.accent,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  minimumSize: const Size(48, 48),
                ),
                icon: const Icon(Icons.map_outlined, size: 18),
                label: const Text('Show on map', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              ),
            )
          else
            const SizedBox(height: 8),
        ],
      ),
    );
  }
}

class _NumberBadge extends StatelessWidget {
  final int number;
  final bool selected;
  const _NumberBadge({required this.number, required this.selected});

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: motion(context),
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: selected ? AppColors.skiing : AppColors.skiing.withValues(alpha: 0.16),
        shape: BoxShape.circle,
      ),
      child: Text(
        '$number',
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          fontSize: number > 99 ? 13 : 17,
          fontWeight: FontWeight.w900,
          color: selected ? Colors.black : AppColors.skiing,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// One number of a run with its caps label. Never wraps: it shrinks.
class _Metric extends StatelessWidget {
  final String value;
  final String? unit;
  final String label;
  final Color color;
  const _Metric({required this.value, required this.label, this.unit, this.color = AppColors.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(value, maxLines: 1, style: figureStyle(size: 16, color: color, weight: FontWeight.w700)),
                if (unit != null) Padding(padding: const EdgeInsets.only(left: 3), child: Text(unit!, style: monoStyle(size: 11))),
              ],
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(label.toUpperCase(), maxLines: 1, style: capsStyle(size: 9.5).copyWith(letterSpacing: 0.8)),
          ),
        ],
      ),
    );
  }
}

/// A lift: quieter than a run. Name, climb and how long it took.
class LiftRow extends StatelessWidget {
  final Segment lift;
  final bool selected;
  final VoidCallback onTap;
  const LiftRow({super.key, required this.lift, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final down = lift.verticalGainM < 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        button: true,
        selected: selected,
        label: '${lift.name ?? 'Lift'}, ${_clock(lift.startTime)}, ${down ? 'down' : 'up'} ${formatMetres(lift.verticalGainM.abs())} metres '
            'in ${formatShortDuration(lift.durationMs)}',
        hint: 'Double tap to show on the map',
        onTap: onTap,
        excludeSemantics: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(14),
            child: AnimatedContainer(
              duration: motion(context),
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.fromLTRB(20, 6, 14, 6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: selected ? AppColors.lift.withValues(alpha: 0.10) : null,
                border: Border.all(color: selected ? AppColors.lift.withValues(alpha: 0.75) : AppColors.hairline.withValues(alpha: 0.6)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.cable, size: 20, color: AppColors.lift),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Text(
                      lift.name ?? 'Lift',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, height: 1.2, fontWeight: FontWeight.w600, color: AppColors.textDim),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Icon(down ? Icons.south_east : Icons.north_east, size: 14, color: AppColors.textDim),
                  const SizedBox(width: 3),
                  Text(formatMetres(lift.verticalGainM.abs()), style: figureStyle(size: 14, weight: FontWeight.w700)),
                  Padding(padding: const EdgeInsets.only(left: 3), child: Text('m', style: monoStyle(size: 11))),
                  const SizedBox(width: 12),
                  ConstrainedBox(
                    // Durations line up down the list.
                    constraints: BoxConstraints(minWidth: MediaQuery.textScalerOf(context).scale(52)),
                    child: Text(
                      formatShortDuration(lift.durationMs),
                      textAlign: TextAlign.end,
                      style: figureStyle(size: 14, weight: FontWeight.w600, color: AppColors.textDim),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A long stop between the cards: "Lunch · 45m · 12:10".
class StopRow extends StatelessWidget {
  final DaySpan stop;
  const StopRow({super.key, required this.stop});

  @override
  Widget build(BuildContext context) {
    final name = stopName(stop);
    return Semantics(
      label: '$name, ${formatDuration(stop.durationMs)}, from ${_clock(stop.startTime)}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Expanded(child: Divider(height: 1, thickness: 1, color: AppColors.hairline)),
            const SizedBox(width: 12),
            Icon(name == 'Lunch' ? Icons.restaurant : Icons.local_cafe, size: 15, color: AppColors.textDim),
            const SizedBox(width: 7),
            Flexible(
              flex: 8,
              child: Text(
                '$name  ·  ${formatDuration(stop.durationMs)}  ·  ${_clock(stop.startTime)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textDim),
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(child: Divider(height: 1, thickness: 1, color: AppColors.hairline)),
          ],
        ),
      ),
    );
  }
}

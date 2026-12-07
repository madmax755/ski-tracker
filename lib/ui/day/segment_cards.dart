import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day_profile.dart';
import '../../core/format.dart';
import '../../core/heart_zones.dart';
import '../../core/motion_classifier.dart';
import '../../services/app.dart';
import '../theme.dart';
import '../widgets.dart';
import 'day_style.dart';
import 'run_chart.dart';

/// The hardest heart-rate zone reached on [run]; null without a maximum
/// heart rate or a watch.
HeartZone? _topZone(Segment run) {
  final app = App.instance;
  final max = app.settings.heartMax;
  if (max == null || !app.health.enabled) return null;
  final series = app.health.dayOf(dayKey(DateTime.fromMillisecondsSinceEpoch(run.startTime)));
  return zoneTimes(series, run.startTime, run.endTime, max).top;
}

/// The watch's heart rate over [run]; null without a watch or readings.
({int avg, int max, int samples})? _heartOf(Segment run) {
  final health = App.instance.health;
  if (!health.enabled) return null;
  final h = health.dayOf(dayKey(DateTime.fromMillisecondsSinceEpoch(run.startTime))).between(run.startTime, run.endTime);
  return h == null || h.samples < 2 ? null : h;
}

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
    final bestOf = [
      if (identical(bests.fastest, run)) (text: 'Fastest', icon: Icons.bolt),
      if (identical(bests.mostVertical, run)) (text: 'Most vertical', icon: Icons.south_east),
      if (identical(bests.longest, run)) (text: 'Longest', icon: Icons.straighten),
    ];
    final label = StringBuffer('Run $number');
    if (name != null) label.write(', $name');
    if (colour.isNotEmpty) label.write(', $colour piste');
    label.write(', started ${_clock(run.startTime)}, ${formatShortDuration(run.movingMs)}, '
        '${formatMetres(run.verticalDropM)} metres vertical, ${formatDistance(run.distanceM)} $distanceUnitSpoken, '
        'top speed ${formatSpeed(run.maxSpeed)}, average ${formatSpeed(run.avgSpeed)} $speedUnitSpoken');
    for (final b in bestOf) {
      label.write(', ${b.text.toLowerCase()} run of the day');
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.sm),
      // The card is the surface only: the header is the button, so the chart
      // and the button in the unfolded detail keep their own gestures and
      // their own place in the screen reader's order.
      child: SurfaceCard(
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
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: onTap,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(Space.md, Space.md, 10, Space.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LayoutBuilder(builder: (context, box) {
                          // When it started: beside the name, or under it on
                          // a narrow card so the name keeps its room.
                          final beside = box.maxWidth / ReadoutScale.of(context) >= 330;
                          final clock = Text(_clock(run.startTime), maxLines: 1, style: monoStyle(size: 13, color: AppColors.textDim));
                          final title = Text(name ?? 'Run $number',
                              maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.heading.copyWith(height: 1.2));
                          return Row(
                            children: [
                              IconDisc(text: '$number', color: AppColors.skiing, size: 38),
                              const SizedBox(width: Space.md),
                              if (colour.isNotEmpty) ...[
                                DifficultyDot(run.difficulty),
                                const SizedBox(width: Space.sm),
                              ],
                              Expanded(
                                child: beside
                                    ? title
                                    : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [title, clock]),
                              ),
                              if (beside) ...[
                                const SizedBox(width: Space.sm),
                                clock,
                              ],
                              const SizedBox(width: Space.xs),
                              AnimatedRotation(
                                turns: selected ? 0.5 : 0,
                                duration: Motion.of(context),
                                curve: Motion.standard,
                                child: const Icon(Icons.expand_more, size: Sizes.icon, color: AppColors.textDim),
                              ),
                            ],
                          );
                        }),
                        const SizedBox(height: Space.md),
                        // The four numbers runs are compared by; the rest
                        // is in the detail.
                        _RunFigures(run),
                        if (bestOf.isNotEmpty) ...[
                          const SizedBox(height: Space.md),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [for (final b in bestOf) Pill(label: b.text.toUpperCase(), icon: b.icon, color: AppColors.accent)],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            EaseSize(
              onEnd: selected ? onOpened : null,
              child: selected
                  ? RunDetail(
                      run: run, profile: profile(), scrub: scrub, flatStart: flatStart, onShowOnMap: onShowOnMap, showAverage: true)
                  : const SizedBox(width: double.infinity),
            ),
          ],
        ),
      ),
    );
  }
}

/// The four numbers runs are compared by, on one line (two on a narrow card).
class _RunFigures extends StatelessWidget {
  final Segment run;
  const _RunFigures(this.run);

  @override
  Widget build(BuildContext context) {
    const size = StatSize.compact;
    final cells = <Widget>[
      InlineStat(label: 'Vertical', value: formatMetres(run.verticalDropM), unit: 'm', size: size),
      // White like every other stat cell: a green 32.7 beside a green piste
      // dot reads as the piste's colour. The chart carries the speed scale.
      InlineStat(label: 'Top speed', value: formatSpeed(run.maxSpeed), unit: speedUnit, size: size),
      InlineStat(label: 'Distance', value: formatDistance(run.distanceM), unit: distanceUnit, size: size),
      InlineStat(label: 'Time', value: formatShortDuration(run.movingMs), size: size),
    ];
    return LayoutBuilder(builder: (context, box) {
      final columns = box.maxWidth / ReadoutScale.of(context) >= 330 ? 4 : 2;
      return Column(
        children: [
          for (int i = 0; i < cells.length; i += columns) ...[
            if (i > 0) const SizedBox(height: Space.sm + 2),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (int c = 0; c < columns; c++) ...[
                  if (c > 0) const SizedBox(width: Space.sm),
                  Expanded(flex: c == 1 && columns == 4 ? 6 : 5, child: cells[i + c]),
                ],
              ],
            ),
          ],
        ],
      );
    });
  }
}

/// The numbers of a run. Also on the Track screen, for the run just skied.
class RunStats extends StatelessWidget {
  final Segment run;
  const RunStats(this.run, {super.key});

  /// The numbers of the run, three to a row (two when the card is narrow
  /// or the text large).
  @override
  Widget build(BuildContext context) {
    const size = StatSize.compact;
    final cells = <Widget>[
      InlineStat(label: 'Vertical', value: formatMetres(run.verticalDropM), unit: 'm', size: size),
      InlineStat(label: 'Distance', value: formatDistance(run.distanceM), unit: distanceUnit, size: size),
      InlineStat(label: 'Time', value: formatShortDuration(run.movingMs), size: size),
      InlineStat(label: 'Max speed', value: formatSpeed(run.maxSpeed), unit: speedUnit, color: speedColor(run.maxSpeed), size: size),
      InlineStat(label: 'Avg speed', value: formatSpeed(run.avgSpeed), unit: speedUnit, size: size),
      InlineStat(label: 'Start', value: _clock(run.startTime), size: size),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth / ReadoutScale.of(context) >= 280 ? 3 : 2;
        return Column(
          children: [
            for (int i = 0; i < cells.length; i += columns) ...[
              if (i > 0) const SizedBox(height: Space.sm + 2),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (int c = 0; c < columns; c++) ...[
                    if (c > 0) const SizedBox(width: Space.md),
                    Expanded(child: i + c < cells.length ? cells[i + c] : const SizedBox.shrink()),
                  ],
                ],
              ),
            ],
          ],
        );
      },
    );
  }
}

/// The chart and the finer facts of a run.
class RunDetail extends StatelessWidget {
  final Segment run;
  final SegmentProfile profile;
  final ValueNotifier<int?> scrub;
  final int flatStart;
  final VoidCallback? onShowOnMap;

  /// Space around it; the Day card's own by default.
  final EdgeInsets padding;

  /// Name the average speed among the facts (where no [RunStats] above does).
  final bool showAverage;
  const RunDetail({
    super.key,
    required this.run,
    required this.profile,
    required this.scrub,
    required this.flatStart,
    this.onShowOnMap,
    this.padding = const EdgeInsets.fromLTRB(Space.md, 0, Space.md, Space.md),
    this.showAverage = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final stopped = run.durationMs - run.movingMs;
    // Where the top speed was is on the chart, flagged.
    final heart = _heartOf(run);
    final facts = [
      (label: 'From', value: '${formatMetres(run.startAlt)} m to ${formatMetres(run.endAlt)} m'),
      if (showAverage) (label: 'Avg speed', value: '${formatSpeed(run.avgSpeed)} $speedUnit'),
      (label: 'Avg slope', value: '${(p.gradient * 100).round()}%'),
      if (stopped >= 60000) (label: 'Stopped', value: formatDuration(stopped)),
      // The peak is named in the chart's heart lane.
      if (heart != null) (label: 'Heart avg', value: '${heart.avg} bpm'),
      if (_topZone(run) case final z?) (label: 'Top zone', value: z.label),
    ];
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Hairline(),
          const SizedBox(height: Space.md),
          RunChart(profile: p, scrub: scrub, flatStart: flatStart),
          const SizedBox(height: Space.sm),
          Wrap(
            spacing: Space.lg,
            runSpacing: Space.xs,
            children: [
              for (final f in facts)
                Semantics(
                  label: '${f.label} ${f.value}',
                  excludeSemantics: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('${f.label} ', style: AppType.caption),
                      Flexible(
                        child: Text(f.value,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.caption.copyWith(
                                fontWeight: FontWeight.w700, color: AppColors.text, fontFeatures: AppType.tabular)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          if (onShowOnMap != null) ...[
            const SizedBox(height: Space.md),
            Align(
              alignment: Alignment.centerLeft,
              child: SecondaryButton(
                label: 'Show on map',
                icon: Icons.map_outlined,
                size: ButtonSize.compact,
                expand: false,
                onPressed: onShowOnMap,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A lift: quieter than a run. A plain row with no card of its own and dim
/// text (the list row of the design system only comes with a heading-weight
/// title): name, climb and how long it took.
class LiftRow extends StatelessWidget {
  final Segment lift;
  final bool selected;
  final VoidCallback onTap;
  const LiftRow({super.key, required this.lift, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final down = lift.verticalGainM < 0;
    final figures = AppType.caption.copyWith(fontWeight: FontWeight.w700, fontFeatures: AppType.tabular);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.sm),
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
            onTap: () {
              Haptics.tick();
              onTap();
            },
            borderRadius: BorderRadius.circular(Radii.md),
            child: AnimatedContainer(
              duration: Motion.of(context),
              curve: Motion.standard,
              constraints: const BoxConstraints(minHeight: Sizes.tap),
              // The icon sits under the run cards' number discs.
              padding: const EdgeInsets.fromLTRB(20, 6, 14, 6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Radii.md),
                color: selected ? AppColors.tintFill(AppColors.lift) : Colors.transparent,
                border: Border.all(color: selected ? AppColors.tintEdge(AppColors.lift) : Colors.transparent, width: 1.2),
              ),
              child: LayoutBuilder(
                builder: (context, box) {
                  final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
                  final name = Text(lift.name ?? 'Lift',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.body.copyWith(height: 1.2, fontWeight: FontWeight.w600, color: AppColors.textDim));
                  final climb = [
                    Icon(down ? Icons.south_east : Icons.north_east, size: Sizes.iconSm, color: AppColors.textDim),
                    const SizedBox(width: Space.xs),
                    Text('${formatMetres(lift.verticalGainM.abs())} m', style: figures.copyWith(color: AppColors.text)),
                    const SizedBox(width: Space.md),
                  ];
                  // The figures beside the name, or under it when the name
                  // would be squeezed to a few letters.
                  final beside = box.maxWidth / scale >= 300;
                  return Row(
                    children: [
                      const Icon(Icons.cable, size: Sizes.icon, color: AppColors.lift),
                      const SizedBox(width: 20),
                      Expanded(
                        child: beside
                            ? name
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  name,
                                  const SizedBox(height: Space.xxs),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Row(children: [...climb, Text(formatShortDuration(lift.durationMs), style: figures)]),
                                  ),
                                ],
                              ),
                      ),
                      if (beside) ...[
                        const SizedBox(width: Space.md),
                        ...climb,
                        ConstrainedBox(
                          // Durations line up down the list.
                          constraints: BoxConstraints(minWidth: 56 * scale),
                          child: Text(formatShortDuration(lift.durationMs), textAlign: TextAlign.end, style: figures),
                        ),
                      ],
                    ],
                  );
                },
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
        padding: const EdgeInsets.fromLTRB(Space.sm, Space.xs, Space.sm, Space.md),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Expanded(child: Hairline()),
            const SizedBox(width: Space.md),
            Icon(name == 'Lunch' ? Icons.restaurant : Icons.local_cafe, size: Sizes.iconSm, color: AppColors.textDim),
            const SizedBox(width: Space.sm),
            Flexible(
              flex: 8,
              child: Text(
                '$name  ·  ${formatDuration(stop.durationMs)}  ·  ${_clock(stop.startTime)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.caption.copyWith(fontWeight: FontWeight.w600, fontFeatures: AppType.tabular),
              ),
            ),
            const SizedBox(width: Space.md),
            const Expanded(child: Hairline()),
          ],
        ),
      ),
    );
  }
}

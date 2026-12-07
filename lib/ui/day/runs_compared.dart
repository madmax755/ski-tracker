import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/day_profile.dart';
import '../../core/format.dart';
import '../../core/motion_classifier.dart';
import '../theme.dart';
import '../widgets.dart';
import 'chart_paint.dart';
import 'day_style.dart';

/// What the runs are compared by.
enum RunMetric { vertical, speed, distance }

/// "1st", "2nd", "23rd".
String ordinal(int n) {
  final teen = n % 100 >= 11 && n % 100 <= 13;
  final suffix = teen ? 'th' : switch (n % 10) { 1 => 'st', 2 => 'nd', 3 => 'rd', _ => 'th' };
  return '$n$suffix';
}

/// Every run of the day side by side, in the order skied: which was the best,
/// how this one stood against the rest, whether the legs gave out by the
/// afternoon. One column per run; tap one to open it everywhere.
class RunsCompared extends StatefulWidget {
  final DayProfile profile;
  final Segment? selected;
  final ValueChanged<Segment> onSelect;
  const RunsCompared({super.key, required this.profile, required this.selected, required this.onSelect});

  @override
  State<RunsCompared> createState() => _RunsComparedState();
}

class _RunsComparedState extends State<RunsCompared> {
  RunMetric _metric = RunMetric.vertical;

  /// Run under the finger while dragging across the columns.
  int? _hover;

  static double valueOf(Segment run, RunMetric m) => switch (m) {
        RunMetric.vertical => run.verticalDropM,
        RunMetric.speed => run.maxSpeed,
        RunMetric.distance => run.distanceM,
      };

  static String format(double v, RunMetric m) => switch (m) {
        RunMetric.vertical => formatMetres(v),
        RunMetric.speed => formatSpeed(v),
        RunMetric.distance => formatDistance(v),
      };

  static String unit(RunMetric m) => switch (m) {
        RunMetric.vertical => 'm',
        RunMetric.speed => speedUnit,
        RunMetric.distance => distanceUnit,
      };

  static String _noun(RunMetric m) => switch (m) {
        RunMetric.vertical => 'vertical',
        RunMetric.speed => 'top speed',
        RunMetric.distance => 'distance',
      };

  int _indexAt(double dx, double width, int n) => (dx / width * n).floor().clamp(0, n - 1);

  @override
  Widget build(BuildContext context) {
    final runs = widget.profile.runs;
    final n = runs.length;
    final values = [for (final r in runs) valueOf(r, _metric)];
    final best = values.isEmpty ? 0 : values.indexOf(values.reduce(math.max));
    final avg = values.isEmpty ? 0.0 : values.reduce((a, b) => a + b) / n;
    final selectedIndex = widget.selected == null ? -1 : runs.indexWhere((r) => identical(r, widget.selected));
    final focus = _hover ?? (selectedIndex >= 0 ? selectedIndex : best);
    final scale = ReadoutScale.of(context);
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: Sizes.maxReadoutScale);
    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(14, Space.md, 14, Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedControl<RunMetric>(
            options: const [
              SegmentOption(value: RunMetric.vertical, label: 'Vertical'),
              SegmentOption(value: RunMetric.speed, label: 'Top speed'),
              SegmentOption(value: RunMetric.distance, label: 'Distance'),
            ],
            value: _metric,
            onChanged: (m) => setState(() => _metric = m),
          ),
          const SizedBox(height: Space.md),
          if (n > 0) _headline(runs[focus], focus, values, best),
          const SizedBox(height: Space.md),
          LayoutBuilder(builder: (context, box) {
            final width = box.maxWidth;
            final plot = 112.0;
            final axis = 18.0 * scale;
            return Semantics(
              label: 'Runs compared by ${_noun(_metric)}. Best: run ${best + 1}, '
                  '${format(n == 0 ? 0 : values[best], _metric)} ${unit(_metric)}. '
                  'Average ${format(avg, _metric)} ${unit(_metric)}.',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: n == 0
                    ? null
                    : (d) {
                        Haptics.tick();
                        setState(() => _hover = null);
                        widget.onSelect(runs[_indexAt(d.localPosition.dx, width, n)]);
                      },
                onHorizontalDragStart: n == 0 ? null : (d) => _hoverAt(d.localPosition.dx, width, n),
                onHorizontalDragUpdate: n == 0 ? null : (d) => _hoverAt(d.localPosition.dx, width, n),
                onHorizontalDragEnd: (_) => setState(() => _hover = null),
                onHorizontalDragCancel: () => setState(() => _hover = null),
                child: SizedBox(
                  height: plot + axis,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: _ColumnsPainter(
                      values: values,
                      best: best,
                      focus: _hover ?? (selectedIndex >= 0 ? selectedIndex : null),
                      average: avg,
                      averageText: format(avg, _metric),
                      plotHeight: plot,
                      scaler: scaler,
                      base: DefaultTextStyle.of(context).style,
                    ),
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  void _hoverAt(double dx, double width, int n) {
    final i = _indexAt(dx, width, n);
    if (i == _hover) return;
    Haptics.tick();
    setState(() => _hover = i);
  }

  /// The run in focus: its value, its name, and where it ranks.
  Widget _headline(Segment run, int index, List<double> values, int best) {
    final n = values.length;
    final v = values[index];
    final rank = 1 + values.where((x) => x > v).length;
    final isBest = index == best;
    final name = run.name;
    final rankText = isBest
        ? (n == 1 ? 'The only run' : 'Best of $n runs')
        : '${ordinal(rank)} of $n · best ${format(values[best], _metric)} ${unit(_metric)}';
    return Semantics(
      liveRegion: true,
      label: 'Run ${index + 1}${name == null ? '' : ', $name'}: ${format(v, _metric)} ${unit(_metric)}, $rankText',
      excludeSemantics: true,
      child: ReadoutScale(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(format(v, _metric), style: figureStyle(size: 28, color: isBest ? AppColors.skiing : AppColors.text)),
                const SizedBox(width: 4),
                Text(unit(_metric), style: AppType.unit.copyWith(fontSize: 13)),
              ],
            ),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      if (difficultyName(run.difficulty).isNotEmpty) ...[
                        DifficultyDot(run.difficulty, size: 9),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(name == null ? 'Run ${index + 1}' : 'Run ${index + 1} · $name',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.body.copyWith(fontSize: 15, height: 1.25, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
                  Text(rankText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.caption.copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: isBest ? AppColors.skiing : AppColors.textDim,
                          fontFeatures: AppType.tabular)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ColumnsPainter extends CustomPainter {
  final List<double> values;
  final int best;
  final int? focus;
  final double average;
  final String averageText;
  final double plotHeight;
  final TextScaler scaler;
  final TextStyle base;

  _ColumnsPainter({
    required this.values,
    required this.best,
    required this.focus,
    required this.average,
    required this.averageText,
    required this.plotHeight,
    required this.scaler,
    required this.base,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final n = values.length;
    if (n == 0) return;
    // The average is named in a gutter at the right, clear of the columns.
    final avgLabel = layoutText('avg', monoStyle(size: 10, color: AppColors.textDim), scaler);
    final avgValue = layoutText(averageText, monoStyle(size: 11, weight: FontWeight.w800, color: AppColors.text), scaler);
    final gutter = math.max(avgLabel.width, avgValue.width) + 8;
    final w = size.width - gutter;
    final top = values.reduce(math.max);
    final ceiling = top <= 0 ? 1.0 : top * 1.06;
    double y(double v) => plotHeight - (v / ceiling) * (plotHeight - 4);
    final slot = w / n;
    final barW = math.min(slot * (n > 12 ? 0.62 : 0.56), 30.0);
    final grid = Paint()
      ..color = AppColors.hairline
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, plotHeight), Offset(size.width, plotHeight), grid);

    for (int i = 0; i < n; i++) {
      final cx = slot * (i + 0.5);
      final rect = Rect.fromLTRB(cx - barW / 2, y(values[i]), cx + barW / 2, plotHeight);
      final corner = Radius.circular(math.min(5, barW / 2));
      final r = RRect.fromRectAndCorners(rect, topLeft: corner, topRight: corner);
      final hot = i == best;
      final focused = i == focus;
      final dim = focus != null && !focused && !hot;
      const color = AppColors.skiing;
      canvas.drawRRect(
        r,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: hot || focused
                ? [color, color.withValues(alpha: 0.55)]
                : [color.withValues(alpha: dim ? 0.30 : 0.45), color.withValues(alpha: dim ? 0.10 : 0.16)],
          ).createShader(rect),
      );
      if (focused) {
        canvas.drawRRect(
            r.inflate(1.5),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5
              ..color = Colors.white);
      }
    }

    final ay = y(average);
    drawDashedLine(canvas, Offset(0, ay), Offset(w + 2, ay), Paint()..color = AppColors.textDim.withValues(alpha: 0.7), dash: 3, gap: 3);
    final gx = size.width - gutter + 6;
    final block = avgLabel.height + avgValue.height;
    final gy = (ay - block / 2).clamp(0.0, plotHeight - block);
    avgLabel.paint(canvas, Offset(gx, gy));
    avgValue.paint(canvas, Offset(gx, gy + avgLabel.height));

    // Run numbers: the best and the one in focus first, then the first run
    // and round numbers wherever they do not crowd them.
    final probe = layoutText('${n}0', monoStyle(size: 11), scaler);
    final every = probe.width + 2 <= slot ? 1 : (probe.width * 2 <= slot * 5 ? 5 : 10);
    final order = [
      best,
      if (focus != null && focus != best) focus!,
      for (int i = 0; i < n; i++)
        if (i != best && i != focus && (i == 0 || (i + 1) % every == 0)) i,
    ];
    final taken = <Rect>[];
    for (final i in order) {
      final strong = i == best || i == focus;
      final tp = layoutText('${i + 1}',
          monoStyle(size: 11, weight: strong ? FontWeight.w800 : FontWeight.w600, color: strong ? AppColors.text : AppColors.textDim),
          scaler);
      final cx = slot * (i + 0.5);
      final box = Offset((cx - tp.width / 2).clamp(0.0, w - tp.width), plotHeight + 4) & tp.size;
      if (taken.any((t) => t.inflate(3).overlaps(box))) continue;
      taken.add(box);
      tp.paint(canvas, box.topLeft);
    }
  }

  @override
  bool shouldRepaint(_ColumnsPainter old) =>
      old.values != values || old.best != best || old.focus != focus || old.scaler != scaler || old.plotHeight != plotHeight;
}

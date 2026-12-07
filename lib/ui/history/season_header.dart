import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/season.dart';
import '../day/chart_paint.dart';
import '../day/day_hero.dart';
import '../day/day_style.dart';
import '../theme.dart';
import '../widgets.dart';

/// The season so far: its totals, how the vertical added up week by week,
/// and how it stands against the season before.
class SeasonHeader extends StatelessWidget {
  final Season season;
  final SeasonComparison? comparison;

  /// Earlier seasons further down the list get a quieter card: totals only.
  final bool compact;

  const SeasonHeader({super.key, required this.season, this.comparison, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final t = season.totals;
    final cumulative = season.cumulativeVertical;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text('SEASON ${season.label}', style: AppType.label.copyWith(color: AppColors.accent)),
        ),
        SizedBox(height: compact ? Space.xs : Space.sm),
        BigVertical(metres: t.verticalM, size: compact ? 36 : 54, semanticLabel: 'Vertical descent in season ${season.label}'),
        SizedBox(height: compact ? Space.sm : Space.md),
        const Hairline(),
        const SizedBox(height: Space.md),
        _totals(t),
        if (!compact && cumulative.length >= 2) ...[
          const SizedBox(height: Space.lg),
          Semantics(
            label: 'Chart of vertical metres adding up through the season'
                '${comparison == null ? '' : ', with season ${comparison!.previous.label} for comparison'}',
            excludeSemantics: true,
            child: SizedBox(
              height: 78,
              width: double.infinity,
              child: CustomPaint(
                painter: _SeasonChartPainter(
                  current: cumulative,
                  previous: comparison?.previous.cumulativeVertical ?? const [],
                  startYear: season.startYear,
                  previousLabel: comparison?.previous.label,
                  scaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: Sizes.maxReadoutScale),
                ),
              ),
            ),
          ),
        ],
        if (!compact && comparison != null) ...[
          const SizedBox(height: Space.md),
          const Hairline(),
          const SizedBox(height: Space.md),
          _Comparison(current: t, comparison: comparison!),
        ],
      ],
    );
    const padding = EdgeInsets.fromLTRB(18, Space.lg, 18, Space.lg);
    return compact ? SurfaceCard(padding: padding, child: content) : GlassPanel(padding: padding, child: content);
  }

  /// Days, runs, distance, top speed: four across, or two rows of two when
  /// the labels would not fit.
  Widget _totals(SeasonTotals t) {
    const size = StatSize.compact;
    final stats = <Widget>[
      InlineStat(label: t.days == 1 ? 'Day' : 'Days', value: '${t.days}', size: size),
      InlineStat(label: t.runs == 1 ? 'Run' : 'Runs', value: '${t.runs}', color: AppColors.skiing, size: size),
      InlineStat(label: 'Distance', value: formatDistance(t.distanceM), unit: distanceUnit, size: size),
      InlineStat(label: 'Top speed', value: formatSpeed(t.topSpeed), unit: speedUnit, size: size),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth / ReadoutScale.of(context) >= 330) {
          return StatStrip(framed: false, flex: const [4, 4, 6, 7], stats: stats);
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            StatStrip(framed: false, stats: stats.sublist(0, 2)),
            const SizedBox(height: Space.md),
            StatStrip(framed: false, stats: stats.sublist(2)),
          ],
        );
      },
    );
  }
}

/// "2025/26 by this date: 10 days and 41,900 m" with the difference.
class _Comparison extends StatelessWidget {
  final SeasonTotals current;
  final SeasonComparison comparison;
  const _Comparison({required this.current, required this.comparison});

  @override
  Widget build(BuildContext context) {
    final then = comparison.previousToDate;
    final whole = comparison.previous.totals;
    final label = comparison.previous.label;
    String daysAnd(SeasonTotals t) => '${t.days} ${t.days == 1 ? 'day' : 'days'} and ${formatMetres(t.verticalM)} m';
    if (then.days == 0) {
      // Nothing to measure against yet: say where that season ended up.
      return Text('By this date in $label you had not started. That season ended at ${daysAnd(whole)}.', style: AppType.caption);
    }
    final days = current.days - then.days;
    final vertical = current.verticalM - then.verticalM;
    final lead = comparison.wholeSeason ? 'Season $label' : '$label by this date';
    // A true minus sign, not a hyphen.
    String signed(num v, String text) => '${v > 0 ? '+' : v < 0 ? '\u2212' : ''}$text';
    final deltas = [
      (up: days >= 0, text: signed(days, '${days.abs()} ${days.abs() == 1 ? 'DAY' : 'DAYS'}')),
      (up: vertical >= 0, text: signed(vertical.round(), '${formatMetres(vertical.abs())} m')),
    ];
    return Semantics(
      label: '$lead: ${daysAnd(then)}. You are ${days.abs()} days ${days >= 0 ? 'ahead' : 'behind'} and '
          '${formatMetres(vertical.abs())} metres ${vertical >= 0 ? 'ahead' : 'behind'}.',
      excludeSemantics: true,
      child: Wrap(
        spacing: Space.sm,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('$lead: ${daysAnd(then)}', style: AppType.caption),
          for (final d in deltas)
            Pill(
              label: d.text,
              icon: d.up ? Icons.trending_up : Icons.trending_down,
              color: d.up ? AppColors.start : AppColors.textDim,
            ),
        ],
      ),
    );
  }
}

/// Vertical adding up through the season as a staircase (each ski day is a
/// step), with the previous season dashed behind it.
class _SeasonChartPainter extends CustomPainter {
  final List<({int dayOfSeason, double verticalM})> current;
  final List<({int dayOfSeason, double verticalM})> previous;
  final int startYear;

  /// Names the dashed line ("2025/26"): unnamed, it is a mystery.
  final String? previousLabel;
  final TextScaler scaler;

  _SeasonChartPainter(
      {required this.current, required this.previous, required this.startYear, this.previousLabel, required this.scaler});

  @override
  void paint(Canvas canvas, Size size) {
    if (current.isEmpty) return;
    final labelStyle = monoStyle(size: 12);
    final axis = layoutText('M', labelStyle, scaler).height + 4;
    final h = size.height - axis;
    // A week of air either side, at least six weeks wide.
    int first = current.first.dayOfSeason, last = current.last.dayOfSeason;
    for (final p in previous) {
      first = math.min(first, p.dayOfSeason);
      last = math.max(last, p.dayOfSeason);
    }
    first -= 7;
    last = math.max(last + 7, first + 42);
    double top = current.last.verticalM;
    if (previous.isNotEmpty) top = math.max(top, previous.last.verticalM);
    top = math.max(top, 1) * 1.12;
    double x(num day) => (day - first) / (last - first) * size.width;
    double y(double v) => h * (1 - v / top);

    Path steps(List<({int dayOfSeason, double verticalM})> pts, {double? until}) {
      final path = Path()..moveTo(x(pts.first.dayOfSeason), y(0));
      double level = 0;
      for (final p in pts) {
        path.lineTo(x(p.dayOfSeason), y(level));
        level = p.verticalM;
        path.lineTo(x(p.dayOfSeason), y(level));
      }
      path.lineTo(until ?? x(pts.last.dayOfSeason), y(level));
      return path;
    }

    final grid = Paint()
      ..color = AppColors.hairline
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, h), Offset(size.width, h), grid);

    // Month ticks.
    final season0 = DateTime.utc(startYear, seasonStartMonth, 1);
    double lastRight = -1e9;
    for (int m = 0; m < 12; m++) {
      final month = DateTime.utc(startYear, seasonStartMonth + m, 1);
      final d = month.difference(season0).inDays;
      if (d < first || d > last) continue;
      final tx = x(d);
      canvas.drawLine(Offset(tx, h), Offset(tx, h + 3), grid);
      final tp = layoutText(DateFormat('MMM').format(month), labelStyle, scaler);
      if (tx + 3 < lastRight + 6 || tx + 3 + tp.width > size.width) continue;
      tp.paint(canvas, Offset(tx + 3, h + 4));
      lastRight = tx + 3 + tp.width;
    }

    if (previous.isNotEmpty) {
      final path = steps(previous);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..color = AppColors.textDim.withValues(alpha: 0.7);
      for (final metric in path.computeMetrics()) {
        for (double d = 0; d < metric.length; d += 7) {
          canvas.drawPath(metric.extractPath(d, math.min(d + 4, metric.length)), paint);
        }
      }
      final name = previousLabel;
      if (name != null) {
        final tp = layoutText(name, monoStyle(size: 11), scaler);
        final end = Offset(x(previous.last.dayOfSeason), y(previous.last.verticalM));
        // Over the end of its line, kept inside the chart.
        final lx = (end.dx - tp.width - 6).clamp(0.0, math.max(0.0, size.width - tp.width)).toDouble();
        final ly = math.max(0.0, end.dy - tp.height - 3);
        tp.paint(canvas, Offset(lx, ly));
      }
    }

    final line = steps(current);
    final end = Offset(x(current.last.dayOfSeason), y(current.last.verticalM));
    canvas.drawPath(
      Path.from(line)
        ..lineTo(end.dx, h)
        ..close(),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.skiing.withValues(alpha: 0.35), AppColors.skiing.withValues(alpha: 0.03)],
        ).createShader(Rect.fromLTWH(0, 0, size.width, h)),
    );
    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..color = AppColors.skiing,
    );
    drawMarker(canvas, end, AppColors.skiing, radius: 3.5);
  }

  @override
  bool shouldRepaint(_SeasonChartPainter old) =>
      !identical(old.current, current) ||
      !identical(old.previous, previous) ||
      old.previousLabel != previousLabel ||
      old.scaler != scaler;
}

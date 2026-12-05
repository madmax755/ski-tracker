import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/season.dart';
import '../day/chart_paint.dart';
import '../day/day_style.dart';
import '../theme.dart';

/// The season so far: its totals, how the vertical added up week by week,
/// and how it stands against the season before.
class SeasonHeader extends StatelessWidget {
  final Season season;
  final SeasonComparison? comparison;

  /// Earlier seasons further down the list get a smaller panel: totals only.
  final bool compact;

  const SeasonHeader({super.key, required this.season, this.comparison, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final t = season.totals;
    final figures = [
      Figure(value: '${t.days}', label: t.days == 1 ? 'Day' : 'Days', size: compact ? 20 : 24),
      Figure(value: '${t.runs}', label: t.runs == 1 ? 'Run' : 'Runs', size: compact ? 20 : 24),
      Figure(value: formatKm(t.distanceM), unit: 'km', label: 'Distance', size: compact ? 20 : 24),
      Figure(value: formatKmh(t.topSpeed), unit: 'km/h', label: 'Top speed', size: compact ? 20 : 24),
    ];
    final cumulative = season.cumulativeVertical;
    return GlassPanel(
      padding: EdgeInsets.fromLTRB(18, compact ? 14 : 16, 18, compact ? 14 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text('SEASON ${season.label}', style: capsStyle(size: 12, color: AppColors.accent)),
          ),
          SizedBox(height: compact ? 6 : 8),
          Semantics(
            label: 'Vertical descent this season ${formatMetres(t.verticalM)} metres',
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
                        Text(formatMetres(t.verticalM), maxLines: 1, style: figureStyle(size: compact ? 34 : 54)),
                        const SizedBox(width: 6),
                        Text('m', style: monoStyle(size: compact ? 16 : 22)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Padding(
                  padding: EdgeInsets.only(bottom: compact ? 5 : 9),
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
          SizedBox(height: compact ? 10 : 14),
          LayoutBuilder(
            builder: (context, box) => FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: box.maxWidth),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // A floor under the gaps for when the row has to shrink.
                    for (final (i, f) in figures.indexed) ...[if (i > 0) const SizedBox(width: 16), f],
                  ],
                ),
              ),
            ),
          ),
          if (!compact && cumulative.length >= 2) ...[
            const SizedBox(height: 16),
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
                    scaler: MediaQuery.textScalerOf(context),
                  ),
                ),
              ),
            ),
          ],
          if (!compact && comparison != null) ...[
            const SizedBox(height: 12),
            const Divider(height: 1, thickness: 1, color: AppColors.hairline),
            const SizedBox(height: 10),
            _Comparison(current: t, comparison: comparison!),
          ],
        ],
      ),
    );
  }
}

/// "Last season by this date: 10 days, 41,900 m" with the difference.
class _Comparison extends StatelessWidget {
  final SeasonTotals current;
  final SeasonComparison comparison;
  const _Comparison({required this.current, required this.comparison});

  @override
  Widget build(BuildContext context) {
    final then = comparison.previousToDate;
    final whole = comparison.previous.totals;
    final label = comparison.previous.label;
    const dim = TextStyle(fontSize: 13, height: 1.35, fontWeight: FontWeight.w600, color: AppColors.textDim);
    String daysAnd(SeasonTotals t) => '${t.days} ${t.days == 1 ? 'day' : 'days'} and ${formatMetres(t.verticalM)} m';
    if (then.days == 0) {
      // Nothing to measure against yet: say where that season ended up.
      return Text('By this date in $label you had not started. That season ended at ${daysAnd(whole)}.', style: dim);
    }
    final days = current.days - then.days;
    final vertical = current.verticalM - then.verticalM;
    final lead = comparison.wholeSeason ? 'Season $label' : '$label by this date';
    String signed(num v, String text) => '${v > 0 ? '+' : v < 0 ? '-' : ''}$text';
    final deltas = [
      (up: days >= 0, text: signed(days, '${days.abs()} ${days.abs() == 1 ? 'day' : 'days'}')),
      (up: vertical >= 0, text: signed(vertical.round(), '${formatMetres(vertical.abs())} m')),
    ];
    return Semantics(
      label: '$lead: ${daysAnd(then)}. You are ${days.abs()} days ${days >= 0 ? 'ahead' : 'behind'} and '
          '${formatMetres(vertical.abs())} metres ${vertical >= 0 ? 'ahead' : 'behind'}.',
      excludeSemantics: true,
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('$lead: ${daysAnd(then)}', style: dim),
          for (final d in deltas)
            Tag(d.text,
                caps: false,
                icon: d.up ? Icons.trending_up : Icons.trending_down,
                color: d.up ? AppColors.start : AppColors.textDim),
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
  final TextScaler scaler;

  _SeasonChartPainter({required this.current, required this.previous, required this.startYear, required this.scaler});

  @override
  void paint(Canvas canvas, Size size) {
    if (current.isEmpty) return;
    final labelStyle = monoStyle(size: 10);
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
      !identical(old.current, current) || !identical(old.previous, previous) || old.scaler != scaler;
}

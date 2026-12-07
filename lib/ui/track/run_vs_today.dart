import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/motion_classifier.dart';
import '../theme.dart';

/// "1st", "2nd", "3rd", "4th"…
String ordinal(int n) {
  if (n % 100 >= 11 && n % 100 <= 13) return '${n}th';
  return switch (n % 10) { 1 => '${n}st', 2 => '${n}nd', 3 => '${n}rd', _ => '${n}th' };
}

/// Where one run stands among today's: for vertical, top speed and average
/// speed, a bar from nothing to the day's best with a tick at the day's
/// average, and its place ("Best of 6", "3rd of 6"). Nothing with fewer
/// than two runs: there is nothing to compare with yet.
class RunVsToday extends StatelessWidget {
  final Segment run;

  /// Today's runs, [run] among them.
  final List<Segment> runs;
  const RunVsToday({super.key, required this.run, required this.runs});

  @override
  Widget build(BuildContext context) {
    if (runs.length < 2) return const SizedBox.shrink();
    final rows = [
      _row('Vertical', (s) => s.verticalDropM, formatMetres, 'metres'),
      _row('Top speed', (s) => s.maxSpeed, formatSpeed, speedUnitSpoken),
      _row('Avg speed', (s) => s.avgSpeed, formatSpeed, speedUnitSpoken),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ReadoutScale(
          child: Row(
            children: [
              Expanded(
                child: Text('AGAINST TODAY\'S ${runs.length} RUNS',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label.copyWith(fontSize: 12)),
              ),
              const SizedBox(width: Space.sm),
              Container(width: 2, height: 12, color: AppColors.text),
              const SizedBox(width: 6),
              Text('avg', style: AppType.mono.copyWith(fontSize: 12)),
            ],
          ),
        ),
        for (final r in rows) ...[const SizedBox(height: Space.xs + 2), r],
      ],
    );
  }

  Widget _row(String label, double Function(Segment) of, String Function(double) format, String unitSpoken) {
    final value = of(run);
    final values = [for (final r in runs) of(r)];
    final best = values.reduce(math.max);
    final avg = values.reduce((a, b) => a + b) / values.length;
    final place = 1 + values.where((v) => v > value).length;
    final first = place == 1;
    final placeText = first ? 'Best' : '${ordinal(place)} of ${runs.length}';
    return _Bullet(
      label: label,
      place: placeText,
      first: first,
      fraction: best <= 0 ? 0 : value / best,
      avgFraction: best <= 0 ? 0 : avg / best,
      spoken: '$label ${format(value)} $unitSpoken, ${first ? 'best' : '${ordinal(place)} of ${runs.length}'} today, '
          'average ${format(avg)} $unitSpoken',
    );
  }
}

class _Bullet extends StatelessWidget {
  final String label, place, spoken;
  final bool first;
  final double fraction, avgFraction;
  const _Bullet({
    required this.label,
    required this.place,
    required this.first,
    required this.fraction,
    required this.avgFraction,
    required this.spoken,
  });

  @override
  Widget build(BuildContext context) {
    final placeColor = first ? AppColors.skiing : AppColors.textDim;
    final scale = ReadoutScale.of(context);
    // One line: what, the bar, the place. The numbers themselves are just
    // above, in the run's stats.
    return Semantics(
      container: true,
      label: spoken,
      excludeSemantics: true,
      child: ReadoutScale(
        child: SizedBox(
          height: 24 * scale,
          child: Row(
            children: [
              SizedBox(
                width: 84 * scale,
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.caption.copyWith(fontWeight: FontWeight.w600)),
              ),
              Expanded(
                child: SizedBox(height: 14, child: CustomPaint(painter: _BulletPainter(fraction, avgFraction, first))),
              ),
              const SizedBox(width: Space.md),
              SizedBox(
                width: 72 * scale,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (first) ...[
                      const Icon(Icons.emoji_events, size: 14, color: AppColors.skiing),
                      const SizedBox(width: Space.xxs),
                    ],
                    Flexible(
                      child: Text(place,
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          softWrap: false,
                          style: AppType.mono.copyWith(fontSize: 12, fontWeight: FontWeight.w700, color: placeColor)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BulletPainter extends CustomPainter {
  final double fraction, avgFraction;
  final bool first;
  _BulletPainter(this.fraction, this.avgFraction, this.first);

  @override
  void paint(Canvas canvas, Size size) {
    const bar = 6.0;
    final y = (size.height - bar) / 2;
    final track = RRect.fromRectAndRadius(Rect.fromLTWH(0, y, size.width, bar), const Radius.circular(bar / 2));
    canvas.drawRRect(track, Paint()..color = AppColors.surfaceHigh);
    final f = fraction.clamp(0.0, 1.0);
    if (f > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, y, math.max(bar, size.width * f), bar), const Radius.circular(bar / 2)),
        Paint()..color = first ? AppColors.skiing : AppColors.skiing.withValues(alpha: 0.7),
      );
    }
    final ax = (size.width * avgFraction.clamp(0.0, 1.0)).clamp(1.0, size.width - 1);
    canvas.drawRect(Rect.fromCenter(center: Offset(ax, size.height / 2), width: 2, height: size.height),
        Paint()..color = AppColors.text);
  }

  @override
  bool shouldRepaint(_BulletPainter old) =>
      old.fraction != fraction || old.avgFraction != avgFraction || old.first != first;
}

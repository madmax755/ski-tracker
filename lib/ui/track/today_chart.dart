import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day_profile.dart';
import '../../core/format.dart';
import '../../core/motion_classifier.dart';
import '../theme.dart';

/// The day so far on a clock: one bar per run, where it was skied and as tall
/// as its vertical, over a ribbon of where the time went (skiing, lifts,
/// standing). Answers "how is the day going, and how did that run compare"
/// at a glance. The newest run is the bright one.
class TodayChart extends StatelessWidget {
  /// Today's recordings, oldest first.
  final List<TrackAnalysis> sessions;

  /// A chevron says the card around it opens the day.
  final bool opens;
  const TodayChart({super.key, required this.sessions, this.opens = false});

  @override
  Widget build(BuildContext context) {
    final runs = [for (final s in sessions) ...s.runs];
    final spans = [for (final s in sessions) ...movingSpans(s)];
    final start = sessions.isEmpty || sessions.first.points.isEmpty ? 0 : sessions.first.points.first.t;
    final end = sessions.isEmpty || sessions.last.points.isEmpty ? 0 : sessions.last.points.last.t;
    final avg = runs.isEmpty ? 0.0 : runs.fold<double>(0, (a, r) => a + r.verticalDropM) / runs.length;
    final best = runs.isEmpty ? null : runs.reduce((a, b) => b.verticalDropM > a.verticalDropM ? b : a);
    final scale = ReadoutScale.of(context);
    final spoken = StringBuffer('Vertical per run: ');
    spoken.write([
      for (int i = 0; i < runs.length; i++) 'run ${i + 1} ${formatMetres(runs[i].verticalDropM)} metres',
    ].join(', '));
    if (runs.length > 1) spoken.write('. Average ${formatMetres(avg)} metres');
    return Semantics(
      container: true,
      label: spoken.toString(),
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ReadoutScale(
            child: Row(
              children: [
                Expanded(
                  child: Text('VERTICAL PER RUN',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label.copyWith(fontSize: 12)),
                ),
                if (runs.length > 1) ...[
                  const SizedBox(width: Space.sm),
                  CustomPaint(size: const Size(14, 2), painter: _DashPainter(AppColors.textDim)),
                  const SizedBox(width: 6),
                  Text('avg ${formatMetres(avg)} m', maxLines: 1, style: AppType.mono.copyWith(fontSize: 12)),
                ],
                if (opens) ...[
                  const SizedBox(width: Space.xs),
                  const Icon(Icons.chevron_right, size: 20, color: AppColors.textFaint),
                ],
              ],
            ),
          ),
          const SizedBox(height: Space.sm),
          SizedBox(
            height: _TodayPainter.heightFor(scale),
            child: CustomPaint(
              painter: _TodayPainter(
                runs: runs,
                spans: spans,
                start: start,
                end: end,
                avg: runs.length > 1 ? avg : null,
                best: runs.length > 1 ? best : null,
                scale: scale,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One stretch of the ribbon: on a lift, or skiing.
typedef TimeSpan = ({int start, int end, bool lift});

/// When the skier was on a lift or moving on a run. A run counts from one
/// lift to the next, lunch included; only its moving parts are skiing here.
List<TimeSpan> movingSpans(TrackAnalysis a) {
  final out = <TimeSpan>[];
  for (final g in a.segments) {
    if (g.type == SegmentType.lift) {
      out.add((start: g.startTime, end: g.endTime, lift: true));
    } else if (g.type == SegmentType.run) {
      // A pause shorter than half a minute is still skiing.
      int? from, to;
      final last = math.min(g.endIndex, a.points.length - 1);
      for (int i = g.startIndex; i <= last; i++) {
        final moving = i < a.speed.length && a.speed[i] >= a.config.idleSpeed;
        if (!moving) continue;
        if (from != null && a.points[i].t - a.points[to!].t > 30000) {
          out.add((start: a.points[from].t, end: a.points[to].t, lift: false));
          from = null;
        }
        from ??= i;
        to = i;
      }
      if (from != null) out.add((start: a.points[from].t, end: a.points[to!].t, lift: false));
    }
  }
  return out;
}

class _DashPainter extends CustomPainter {
  final Color color;
  _DashPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = size.height;
    final y = size.height / 2;
    for (double x = 0; x < size.width; x += 6) {
      canvas.drawLine(Offset(x, y), Offset(math.min(x + 3, size.width), y), p);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}

class _TodayPainter extends CustomPainter {
  final List<Segment> runs;
  final List<TimeSpan> spans;
  final int start, end;
  final double? avg;
  final Segment? best;
  final double scale;

  _TodayPainter({
    required this.runs,
    required this.spans,
    required this.start,
    required this.end,
    required this.avg,
    required this.best,
    required this.scale,
  });

  static const double _bars = 64;
  static const double _ribbon = 6;
  static double _label(double scale) => 16 * scale;
  static double _ticks(double scale) => 16 * scale;
  static double heightFor(double scale) => _label(scale) + _bars + 6 + _ribbon + 4 + _ticks(scale);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    if (w <= 0 || end <= start) return;
    // Bars are a run's width in time at the least; wider where there is room.
    final barW = (w / math.max(1, runs.length) * 0.5).clamp(4.0, 16.0);
    double x(int t) => barW / 2 + (t - start) / (end - start) * (w - barW);
    final top = _label(scale);
    final floor = top + _bars;

    // Ground line.
    canvas.drawLine(Offset(0, floor + 0.5), Offset(w, floor + 0.5), Paint()..color = AppColors.hairline);

    final maxV = runs.fold<double>(1, (m, r) => math.max(m, r.verticalDropM));
    double h(double v) => math.max(3.0, v / maxV * _bars);

    // Average: dashed, under the bars so they stay crisp.
    final avg = this.avg;
    if (avg != null) {
      final y = floor - h(avg);
      final p = Paint()
        ..color = AppColors.textDim.withValues(alpha: 0.8)
        ..strokeWidth = 1;
      for (double d = 0; d < w; d += 7) {
        canvas.drawLine(Offset(d, y), Offset(math.min(d + 4, w), y), p);
      }
    }

    final latest = runs.isEmpty ? null : runs.last;
    for (final r in runs) {
      final cx = x(r.startTime);
      final bh = h(r.verticalDropM);
      final rect = RRect.fromRectAndCorners(
        Rect.fromLTWH(cx - barW / 2, floor - bh, barW, bh),
        topLeft: const Radius.circular(3),
        topRight: const Radius.circular(3),
      );
      final now = identical(r, latest);
      canvas.drawRRect(rect, Paint()..color = now ? AppColors.skiing : AppColors.skiing.withValues(alpha: 0.55));
    }

    // The newest run's vertical over its bar; the best one's too when that
    // is another run.
    final scaler = TextScaler.linear(scale);
    void label(Segment r, Color color) {
      final tp = TextPainter(
        text: TextSpan(
            text: formatMetres(r.verticalDropM),
            style: AppType.mono.copyWith(fontSize: 11, fontWeight: FontWeight.w800, color: color)),
        textDirection: ui.TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      final cx = x(r.startTime);
      final left = (cx - tp.width / 2).clamp(0.0, math.max(0.0, w - tp.width)).toDouble();
      final at = Offset(left, floor - h(r.verticalDropM) - tp.height - 2);
      // Cut out of the average line rather than drawn over it.
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(at.dx - 3, at.dy - 1, tp.width + 6, tp.height + 2), const Radius.circular(Radii.sm / 2)),
          Paint()..color = AppColors.surface);
      tp.paint(canvas, at);
    }

    final best = this.best;
    if (latest != null) label(latest, AppColors.text);
    if (best != null && !identical(best, latest)) {
      // Not when the two labels would collide.
      if ((x(best.startTime) - x(latest!.startTime)).abs() > 44 * scale) label(best, AppColors.textDim);
    }

    // Ribbon: where the time went. Standing is the ribbon itself.
    final ribbonTop = floor + 6;
    final ribbon = RRect.fromRectAndRadius(
        Rect.fromLTWH(barW / 2, ribbonTop, w - barW, _ribbon), const Radius.circular(_ribbon / 2));
    canvas.drawRRect(ribbon, Paint()..color = AppColors.surfaceHigh);
    canvas.save();
    canvas.clipRRect(ribbon);
    for (final s in spans) {
      final l = x(s.start), r = math.max(x(s.end), l + 1.5);
      canvas.drawRect(Rect.fromLTRB(l, ribbonTop, r, ribbonTop + _ribbon),
          Paint()..color = s.lift ? AppColors.lift : AppColors.skiing);
    }
    canvas.restore();

    // Clock times along the bottom, never cut at the edges.
    final ticks = timeTicks(start, end, math.max(2, (w / (64 * scale)).floor()));
    final hm = DateFormat('HH:mm');
    final style = AppType.mono.copyWith(fontSize: 11, color: AppColors.textFaint);
    double lastRight = -double.infinity;
    for (final t in ticks) {
      final tp = TextPainter(
        text: TextSpan(text: hm.format(DateTime.fromMillisecondsSinceEpoch(t)), style: style),
        textDirection: ui.TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      final left = (x(t) - tp.width / 2).clamp(0.0, math.max(0.0, w - tp.width)).toDouble();
      if (left < lastRight + 8) continue;
      tp.paint(canvas, Offset(left, ribbonTop + _ribbon + 4));
      lastRight = left + tp.width;
    }
  }

  @override
  bool shouldRepaint(_TodayPainter old) =>
      old.runs.length != runs.length ||
      old.spans.length != spans.length ||
      old.start != start ||
      old.end != end ||
      old.avg != avg ||
      old.scale != scale ||
      (runs.isNotEmpty && old.runs.isNotEmpty && old.runs.last.verticalDropM != runs.last.verticalDropM);
}

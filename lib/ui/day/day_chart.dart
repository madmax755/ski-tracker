import 'dart:math' as math;
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day_profile.dart';
import '../../core/format.dart';
import '../../core/heart_rate.dart';
import '../../core/heart_zones.dart';
import '../../core/motion_classifier.dart';
import '../../core/pistes.dart';
import '../../core/track_point.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'chart_paint.dart';
import 'day_style.dart';
import 'heart_card.dart' show heartColor;
import 'heart_zones_view.dart' show zoneColor;

/// The whole day on one time axis: the altitude profile shaded by what was
/// happening, under it a timeline strip of runs, lifts and stops, and when a
/// watch recorded it, the heart rate.
///
/// Dragging across it scrubs through the day ([scrub] holds the index of the
/// fix under the finger); tapping a run or lift selects it.
class DayChart extends StatefulWidget {
  final DayProfile profile;
  final Segment? selected;
  final ValueChanged<Segment?> onSelect;

  /// Index into [DayProfile.points] of the scrubbed fix, null when idle.
  final ValueNotifier<int?> scrub;

  const DayChart({super.key, required this.profile, required this.selected, required this.onSelect, required this.scrub});

  @override
  State<DayChart> createState() => _DayChartState();
}

/// A span's curve, already reduced for the current width: x as a fraction of
/// the day, y in metres.
class _SpanCurve {
  final DaySpan span;
  final Float32List xy;
  const _SpanCurve(this.span, this.xy);
}

class _DayChartState extends State<DayChart> with AppState<DayChart> {
  List<_SpanCurve> _curves = const [];
  DayProfile? _curvesFor;
  int _curvesWidth = -1;
  DaySpan? _lastSpan;

  List<_SpanCurve> _curvesAt(double width) {
    final p = widget.profile;
    final w = width.ceil();
    if (identical(_curvesFor, p) && _curvesWidth == w) return _curves;
    final t0 = p.startTime;
    final total = math.max(1, p.endTime - t0).toDouble();
    final out = <_SpanCurve>[];
    for (final span in p.spans) {
      if (span.kind == SpanKind.gap) continue;
      final columns = math.max(2, (span.durationMs / total * w).ceil());
      final idx = downsample(span.start, span.end, columns, (i) => p.points[i].t.toDouble(), (i) => p.altitude[i]);
      final xy = Float32List(idx.length * 2);
      for (int k = 0; k < idx.length; k++) {
        xy[2 * k] = (p.points[idx[k]].t - t0) / total;
        xy[2 * k + 1] = p.altitude[idx[k]];
      }
      out.add(_SpanCurve(span, xy));
    }
    _curvesFor = p;
    _curvesWidth = w;
    return _curves = out;
  }

  int _timeAt(double dx, double width) {
    final p = widget.profile;
    final f = (dx / width).clamp(0.0, 1.0);
    return p.startTime + ((p.endTime - p.startTime) * f).round();
  }

  void _scrubTo(double dx, double width) {
    final p = widget.profile;
    if (p.isEmpty) return;
    final i = p.indexAtTime(_timeAt(dx, width));
    if (widget.scrub.value == i) return;
    // A light tick each time the finger crosses into another run, lift or stop.
    final span = p.spanAtIndex(i);
    if (span != null && !identical(span, _lastSpan) && _lastSpan != null) Haptics.tick();
    _lastSpan = span;
    widget.scrub.value = i;
  }

  void _tap(double dx, double width) {
    final p = widget.profile;
    final seg = p.spanAtTime(_timeAt(dx, width))?.segment;
    widget.scrub.value = null;
    _lastSpan = null;
    Haptics.tick();
    widget.onSelect(seg == null || identical(seg, widget.selected) ? null : seg);
  }

  /// The day's runs and lifts in order (screen readers step through these).
  List<Segment> _steps() {
    final out = <Segment>[];
    for (final s in widget.profile.spans) {
      final seg = s.segment;
      if (seg != null && (s.kind == SpanKind.run || s.kind == SpanKind.lift) && (out.isEmpty || !identical(out.last, seg))) {
        out.add(seg);
      }
    }
    return out;
  }

  /// Where a step of [by] from the current selection lands.
  Segment? _stepTarget(List<Segment> steps, int by) {
    if (steps.isEmpty) return null;
    final at = widget.selected == null ? -1 : steps.indexWhere((s) => identical(s, widget.selected));
    return steps[at < 0 ? (by > 0 ? 0 : steps.length - 1) : (at + by).clamp(0, steps.length - 1)];
  }

  String _describe(Segment? seg) {
    if (seg == null) return 'Nothing selected';
    if (seg.type == SegmentType.run) {
      final n = widget.profile.runNumber(seg);
      return seg.name == null ? 'Run $n' : 'Run $n, ${seg.name}';
    }
    return seg.name ?? 'Lift';
  }

  /// The watch's heart rate over the day; empty without one.
  HeartSeries _heart() {
    final p = widget.profile;
    final health = app.health;
    if (p.isEmpty || !health.enabled) return HeartSeries.empty;
    final s = health.dayOf(dayKey(DateTime.fromMillisecondsSinceEpoch(p.startTime)));
    return s.between(p.startTime, p.endTime) == null ? HeartSeries.empty : s;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([app.health, app.settings]),
        builder: (context, _) => _chart(context, _heart()),
      );

  Widget _chart(BuildContext context, HeartSeries heart) {
    final p = widget.profile;
    final scaler = MediaQuery.textScalerOf(context);
    final scale = scaler.scale(10) / 10;
    final stripHeight = 24.0 * scale.clamp(1.0, 1.4);
    final axisHeight = 20.0 * scale.clamp(1.0, 1.4);
    const plotHeight = 132.0;
    final heartHeight = heart.isEmpty ? 0.0 : 8 + 44.0;
    final clock = DateFormat('HH:mm');
    final selected = widget.selected;
    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(14, Space.md, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ValueListenableBuilder<int?>(
            valueListenable: widget.scrub,
            builder: (context, index, _) => _Readout(profile: p, index: index),
          ),
          const SizedBox(height: Space.sm),
          LayoutBuilder(
            builder: (context, box) {
              final width = box.maxWidth;
              final curves = _curvesAt(width);
              final steps = _steps();
              return Semantics(
                label: 'Altitude profile and timeline, ${clock.format(DateTime.fromMillisecondsSinceEpoch(p.startTime))} '
                    'to ${clock.format(DateTime.fromMillisecondsSinceEpoch(p.endTime))}, '
                    '${formatMetres(p.minAltitude)} to ${formatMetres(p.maxAltitude)} metres',
                value: _describe(selected),
                increasedValue: _describe(_stepTarget(steps, 1)),
                decreasedValue: _describe(_stepTarget(steps, -1)),
                hint: 'Drag to read time, altitude and speed. Swipe up or down to step through runs and lifts.',
                onIncrease: () => widget.onSelect(_stepTarget(steps, 1)),
                onDecrease: () => widget.onSelect(_stepTarget(steps, -1)),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) => _tap(d.localPosition.dx, width),
                  onHorizontalDragStart: (d) => _scrubTo(d.localPosition.dx, width),
                  onHorizontalDragUpdate: (d) => _scrubTo(d.localPosition.dx, width),
                  onLongPressStart: (d) => _scrubTo(d.localPosition.dx, width),
                  onLongPressMoveUpdate: (d) => _scrubTo(d.localPosition.dx, width),
                  child: SizedBox(
                    height: plotHeight + 8 + stripHeight + heartHeight + axisHeight,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        RepaintBoundary(
                          child: CustomPaint(
                            painter: _DayChartPainter(
                              profile: p,
                              curves: curves,
                              selected: selected,
                              plotHeight: plotHeight,
                              stripHeight: stripHeight,
                              heart: heart,
                              heartHeight: heartHeight,
                              heartMax: app.settings.heartMax,
                              scaler: scaler,
                              base: DefaultTextStyle.of(context).style,
                            ),
                          ),
                        ),
                        CustomPaint(
                          painter: _CursorPainter(
                            profile: p,
                            scrub: widget.scrub,
                            plotHeight: plotHeight,
                            stripBottom: plotHeight + 8 + stripHeight,
                            heart: heart,
                            heartHeight: heartHeight,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Altitude range drawn for a profile: padded, and never so tight that GPS
/// wander on a flat day looks like a mountain.
({double lo, double hi}) _altRange(double minAlt, double maxAlt) {
  double lo = minAlt, hi = maxAlt;
  if (hi - lo < 60) {
    final mid = (hi + lo) / 2;
    lo = mid - 30;
    hi = mid + 30;
  }
  final pad = (hi - lo) * 0.08;
  return (lo: lo - pad, hi: hi + pad * 1.6);
}

final TextStyle _legend = AppType.caption.copyWith(fontSize: 13, fontWeight: FontWeight.w600);

/// Line above the chart: a legend when idle, the values under the finger
/// while scrubbing. Fixed height so the chart does not jump.
class _Readout extends StatelessWidget {
  final DayProfile profile;
  final int? index;
  const _Readout({required this.profile, required this.index});

  /// "Gaston · Run 3": the piste under the cursor, which changes along a run
  /// that links several; the run's own name where the map has nothing close.
  static String _runLabel(PisteIndex? index, int number, Segment run, TrackPoint at) {
    final here = index?.nearest(at.lat, at.lon, MapWayKind.piste, maxDistanceM: 60)?.name;
    final name = here != null && here.isNotEmpty ? here : run.name;
    // The name first: on a narrow screen it is the run number that gives way.
    return name == null || name.isEmpty ? 'Run $number' : '$name · Run $number';
  }

  @override
  Widget build(BuildContext context) {
    final i = index;
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    final Widget child;
    if (i == null || i < 0 || i >= profile.points.length) {
      child = LayoutBuilder(
        key: const ValueKey('legend'),
        // The hint only where the legend still reads at full size.
        builder: (context, box) => FitLine(
          child: Row(
            children: [
              for (final k in const [SpanKind.run, SpanKind.lift, SpanKind.stop]) ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration:
                      BoxDecoration(color: spanColor(k).withValues(alpha: k == SpanKind.stop ? 0.55 : 1), shape: BoxShape.circle),
                ),
                const SizedBox(width: 5),
                // "Stopped", as the read-out says when the finger is on one.
                Text(switch (k) { SpanKind.run => 'Run', SpanKind.lift => 'Lift', _ => 'Stopped' }, style: _legend),
                const SizedBox(width: 12),
              ],
              const Spacer(),
              if (box.maxWidth / scale >= 300) ...[
                const Icon(Icons.swipe, size: Sizes.iconSm, color: AppColors.textDim),
                const SizedBox(width: 5),
                Text('Drag to explore', maxLines: 1, style: _legend),
              ],
            ],
          ),
        ),
      );
    } else {
      final span = profile.spanAtIndex(i);
      final kind = span?.kind ?? SpanKind.stop;
      final seg = span?.segment;
      final what = switch (kind) {
        SpanKind.run =>
          _runLabel(AppScope.of(context).pistes.index, profile.runNumber(seg!), seg, profile.points[i]),
        SpanKind.lift => seg?.name ?? 'Lift',
        SpanKind.stop => 'Stopped',
        SpanKind.gap => 'Not recording',
      };
      final time = DateFormat('HH:mm').format(DateTime.fromMillisecondsSinceEpoch(profile.points[i].t));
      child = Row(
        key: const ValueKey('values'),
        children: [
          Text(time, style: monoStyle(size: 14, weight: FontWeight.w800, color: AppColors.text)),
          const SizedBox(width: Space.md),
          Text('${formatMetres(profile.altitude[i])} m', style: monoStyle(size: 14, color: AppColors.text)),
          const SizedBox(width: Space.md),
          Text('${formatSpeed(profile.speed[i])} $speedUnit', style: monoStyle(size: 14, color: AppColors.text)),
          if (AppScope.of(context).health.at(profile.points[i].t) case final bpm?) ...[
            const SizedBox(width: Space.md),
            const Icon(Icons.favorite, size: 12, color: heartColor),
            const SizedBox(width: 3),
            Text('$bpm', style: monoStyle(size: 14, color: AppColors.text)),
          ],
          const SizedBox(width: 10),
          Expanded(
            child: Text(what,
                maxLines: 1,
                textAlign: TextAlign.end,
                overflow: TextOverflow.ellipsis,
                style: _legend.copyWith(fontWeight: FontWeight.w800, color: spanColor(kind == SpanKind.gap ? SpanKind.stop : kind))),
          ),
        ],
      );
    }
    return SizedBox(
      height: 22 * scale,
      child: ExcludeSemantics(child: child is LayoutBuilder ? child : FitLine(child: child)),
    );
  }
}

class _DayChartPainter extends CustomPainter {
  final DayProfile profile;
  final List<_SpanCurve> curves;
  final Segment? selected;
  final double plotHeight;
  final double stripHeight;
  final HeartSeries heart;

  /// Room for the heart-rate lane under the strip; 0 without one.
  final double heartHeight;

  /// Maximum heart rate, to colour the line by zone; null leaves it plain.
  final int? heartMax;
  final TextScaler scaler;

  /// The ambient text style: painted labels use the app's font, not the
  /// engine's fallback.
  final TextStyle base;

  _DayChartPainter({
    required this.profile,
    required this.curves,
    required this.selected,
    required this.plotHeight,
    required this.stripHeight,
    required this.heart,
    required this.heartHeight,
    this.heartMax,
    required this.scaler,
    required this.base,
  });

  bool _dim(DaySpan s) => selected != null && !identical(s.segment, selected);

  @override
  void paint(Canvas canvas, Size size) {
    if (profile.isEmpty) return;
    final w = size.width;
    final range = _altRange(profile.minAltitude, profile.maxAltitude);
    double y(double alt) => plotHeight * (1 - (alt - range.lo) / (range.hi - range.lo));
    final t0 = profile.startTime;
    final total = math.max(1, profile.endTime - t0).toDouble();
    double xt(int t) => (t - t0) / total * w;

    // Altitude grid.
    final step = niceStep(range.hi - range.lo, 3);
    final grid = Paint()
      ..color = AppColors.hairline
      ..strokeWidth = 1;
    final labelStyle = monoStyle(size: 12);
    final labels = <(TextPainter, double)>[];
    for (double a = (range.lo / step).ceil() * step; a < range.hi; a += step) {
      final gy = y(a);
      if (gy < 12 || gy > plotHeight - 2) continue;
      canvas.drawLine(Offset(0, gy), Offset(w, gy), grid);
      labels.add((layoutText('${formatMetres(a)} m', labelStyle, scaler), gy));
    }
    canvas.drawLine(Offset(0, plotHeight), Offset(w, plotHeight), grid);

    // Profile, one filled piece per span.
    for (final c in curves) {
      final n = c.xy.length ~/ 2;
      if (n < 2) continue;
      final color = spanColor(c.span.kind);
      final stop = c.span.kind == SpanKind.stop;
      final fade = _dim(c.span) ? 0.28 : 1.0;
      final line = Path()..moveTo(c.xy[0] * w, y(c.xy[1]));
      for (int k = 1; k < n; k++) {
        line.lineTo(c.xy[2 * k] * w, y(c.xy[2 * k + 1]));
      }
      final area = Path.from(line)
        ..lineTo(c.xy[2 * (n - 1)] * w, plotHeight)
        ..lineTo(c.xy[0] * w, plotHeight)
        ..close();
      canvas.drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [color.withValues(alpha: (stop ? 0.16 : 0.42) * fade), color.withValues(alpha: (stop ? 0.04 : 0.05) * fade)],
          ).createShader(Rect.fromLTWH(0, 0, w, plotHeight)),
      );
      canvas.drawPath(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stop ? 1.2 : 1.8
          ..strokeJoin = StrokeJoin.round
          ..color = color.withValues(alpha: (stop ? 0.5 : 1.0) * fade),
      );
    }

    // Altitude labels go over the curve, on a patch dark enough to read.
    for (final (tp, gy) in labels) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, gy - tp.height - 3, tp.width + 8, tp.height + 2), const Radius.circular(4)),
        Paint()..color = AppColors.surface.withValues(alpha: 0.78),
      );
      tp.paint(canvas, Offset(4, gy - tp.height - 2));
    }

    // Timeline strip.
    final top = plotHeight + 8;
    final stops = profile.longStops();
    int lastRun = 0;
    Segment? lastSeg;
    for (final s in profile.spans) {
      final left = xt(s.startTime), right = xt(s.endTime);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTRB(left + 0.75, top, math.max(left + 1.5, right - 0.75), top + stripHeight),
        const Radius.circular(3),
      );
      final fade = _dim(s) ? 0.3 : 1.0;
      switch (s.kind) {
        case SpanKind.gap:
          drawDashedLine(canvas, Offset(left + 2, top + stripHeight / 2), Offset(right - 2, top + stripHeight / 2),
              Paint()..color = AppColors.textDim.withValues(alpha: 0.5), dash: 2, gap: 4);
        case SpanKind.stop:
          canvas.drawRRect(rect, Paint()..color = AppColors.idle.withValues(alpha: 0.22 * fade));
        case SpanKind.run || SpanKind.lift:
          canvas.drawRRect(rect, Paint()..color = spanColor(s.kind).withValues(alpha: fade));
      }
      // Number each run once, on its first piece wide enough to hold it.
      if (s.kind == SpanKind.run && !identical(s.segment, lastSeg)) {
        lastRun++;
        lastSeg = s.segment;
        final tp = layoutText('$lastRun', base.copyWith(fontSize: 12, fontWeight: FontWeight.w900, color: Colors.black), scaler);
        if (tp.width + 6 <= right - left) {
          tp.paint(canvas, Offset((left + right - tp.width) / 2, top + (stripHeight - tp.height) / 2));
        }
      }
      if (s.kind == SpanKind.stop && stops.contains(s)) _stopLabel(canvas, s, left, right, top);
    }
    final sel = selected;
    if (sel != null) {
      final a = xt(sel.startTime), b = xt(sel.endTime);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTRB(a - 1, top - 2, math.max(a + 3, b + 1), top + stripHeight + 2), const Radius.circular(5)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = Colors.white,
      );
    }

    if (heartHeight > 0) _heartLane(canvas, w, top + stripHeight + 8, heartHeight - 8, xt, labelStyle);

    // Clock times.
    final axisTop = top + stripHeight + heartHeight + 4;
    final probe = layoutText('00:00', labelStyle, scaler);
    final ticks = timeTicks(profile.startTime, profile.endTime, math.max(2, (w / (probe.width + 18)).floor()));
    final clock = DateFormat('HH:mm');
    double lastRight = -1e9;
    for (final t in ticks) {
      final tx = xt(t);
      final tp = layoutText(clock.format(DateTime.fromMillisecondsSinceEpoch(t)), labelStyle, scaler);
      final lx = (tx - tp.width / 2).clamp(0.0, w - tp.width);
      if (lx < lastRight + 6) continue;
      canvas.drawLine(Offset(tx, axisTop - 4), Offset(tx, axisTop - 1), grid);
      tp.paint(canvas, Offset(lx, axisTop));
      lastRight = lx + tp.width;
    }
  }

  /// The heart rate as a line in its own lane, the day's peak named; breaks
  /// where the watch said nothing for a while.
  void _heartLane(Canvas canvas, double w, double top, double height, double Function(int) xt, TextStyle labelStyle) {
    final t0 = profile.startTime, t1 = profile.endTime;
    int lo = 1 << 30, hi = 0, hiAt = 0;
    for (int i = 0; i < heart.length; i++) {
      if (heart.t[i] < t0 || heart.t[i] > t1) continue;
      final b = heart.bpm[i];
      if (b < lo) lo = b;
      if (b > hi) {
        hi = b;
        hiAt = heart.t[i];
      }
    }
    if (hi == 0) return;
    final range = math.max(20, hi - lo).toDouble();
    final floor = (hi + lo) / 2 - range / 2;
    double y(int b) => top + height - 3 - (b - floor) / range * (height - 8);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, top, w, height), const Radius.circular(4)),
        Paint()..color = heartColor.withValues(alpha: 0.05));
    final line = Path();
    final fill = Path();
    double? lastX;
    int lastT = 0;
    void close() {
      final x = lastX;
      if (x == null) return;
      fill
        ..lineTo(x, top + height)
        ..close();
    }

    for (int i = 0; i < heart.length; i++) {
      final t = heart.t[i];
      if (t < t0 || t > t1) continue;
      final x = xt(t), yy = y(heart.bpm[i]);
      if (lastX == null || t - lastT > 5 * 60 * 1000) {
        close();
        line.moveTo(x, yy);
        fill
          ..moveTo(x, top + height)
          ..lineTo(x, yy);
      } else {
        line.lineTo(x, yy);
        fill.lineTo(x, yy);
      }
      lastX = x;
      lastT = t;
    }
    close();
    canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [heartColor.withValues(alpha: 0.35), heartColor.withValues(alpha: 0.02)],
          ).createShader(Rect.fromLTWH(0, top, w, height)));
    final max = heartMax;
    if (max == null) {
      canvas.drawPath(
          line,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..strokeJoin = StrokeJoin.round
            ..color = heartColor);
    } else {
      _zoneLine(canvas, t0, t1, max, xt, y);
    }
    // The peak, marked where it happened.
    final px = xt(hiAt), py = y(hi);
    canvas.drawCircle(Offset(px, py), 2.5, Paint()..color = Colors.white);
    final peak = layoutText('$hi', monoStyle(size: 11, weight: FontWeight.w800, color: AppColors.text), scaler);
    final lx = (px - peak.width / 2).clamp(0.0, w - peak.width);
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(lx - 3, top + 1, peak.width + 6, peak.height), const Radius.circular(3)),
        Paint()..color = AppColors.surface.withValues(alpha: 0.85));
    peak.paint(canvas, Offset(lx, top + 1));
    final icon = layoutIcon(Icons.favorite, 11, heartColor);
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, top + height - icon.height - 6, icon.width + 8, icon.height + 4), const Radius.circular(3)),
        Paint()..color = AppColors.surface.withValues(alpha: 0.85));
    icon.paint(canvas, Offset(4, top + height - icon.height - 4));
  }

  /// The heart-rate line coloured by zone, each stretch by the zone of the
  /// reading it starts from; below the zones it stays faint.
  void _zoneLine(Canvas canvas, int t0, int t1, int max, double Function(int) xt, double Function(int) y) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    Path? path;
    Color? color;
    void flush() {
      if (path != null) canvas.drawPath(path!, paint..color = color!);
      path = null;
    }

    int? lastT;
    for (int i = 0; i < heart.length; i++) {
      final t = heart.t[i];
      if (t < t0 || t > t1) continue;
      final x = xt(t), yy = y(heart.bpm[i]);
      final z = HeartZone.of(heart.bpm[i], max);
      final c = z == null ? AppColors.textFaint : zoneColor(z);
      if (lastT == null || t - lastT > 5 * 60 * 1000) {
        flush();
        path = Path()..moveTo(x, yy);
        color = c;
      } else {
        path!.lineTo(x, yy);
        if (c != color) {
          flush();
          path = Path()..moveTo(x, yy);
          color = c;
        }
      }
      lastT = t;
    }
    flush();
  }

  /// "Lunch 45m" inside a long stop, as much of it as fits.
  void _stopLabel(Canvas canvas, DaySpan s, double left, double right, double top) {
    final room = right - left - 8;
    final color = AppColors.text.withValues(alpha: _dim(s) ? 0.4 : 0.9);
    final style = base.copyWith(fontSize: 12, fontWeight: FontWeight.w700, color: color);
    final name = stopName(s);
    final icon = layoutIcon(name == 'Lunch' ? Icons.restaurant : Icons.local_cafe, 12, color);
    TextPainter? text;
    for (final candidate in ['$name ${formatDuration(s.durationMs)}', formatDuration(s.durationMs)]) {
      final tp = layoutText(candidate, style, scaler);
      if (icon.width + 4 + tp.width <= room) {
        text = tp;
        break;
      }
    }
    if (text == null) {
      if (icon.width <= room) icon.paint(canvas, Offset((left + right - icon.width) / 2, top + (stripHeight - icon.height) / 2));
      return;
    }
    final x = (left + right - icon.width - 4 - text.width) / 2;
    icon.paint(canvas, Offset(x, top + (stripHeight - icon.height) / 2));
    text.paint(canvas, Offset(x + icon.width + 4, top + (stripHeight - text.height) / 2));
  }

  @override
  bool shouldRepaint(_DayChartPainter old) =>
      !identical(old.profile, profile) ||
      !identical(old.curves, curves) ||
      !identical(old.selected, selected) ||
      old.stripHeight != stripHeight ||
      !identical(old.heart, heart) ||
      old.heartHeight != heartHeight ||
      old.heartMax != heartMax ||
      old.scaler != scaler;
}

/// The scrub cursor: repaints alone while the finger moves.
class _CursorPainter extends CustomPainter {
  final DayProfile profile;
  final ValueNotifier<int?> scrub;
  final double plotHeight;
  final double stripBottom;
  final HeartSeries heart;
  final double heartHeight;

  _CursorPainter({
    required this.profile,
    required this.scrub,
    required this.plotHeight,
    required this.stripBottom,
    required this.heart,
    required this.heartHeight,
  }) : super(repaint: scrub);

  @override
  void paint(Canvas canvas, Size size) {
    final i = scrub.value;
    if (i == null || i < 0 || i >= profile.points.length) return;
    final range = _altRange(profile.minAltitude, profile.maxAltitude);
    final total = math.max(1, profile.endTime - profile.startTime).toDouble();
    final x = (profile.points[i].t - profile.startTime) / total * size.width;
    final y = plotHeight * (1 - (profile.altitude[i] - range.lo) / (range.hi - range.lo));
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, stripBottom + heartHeight),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.8)
        ..strokeWidth = 1,
    );
    final kind = profile.spanAtIndex(i)?.kind ?? SpanKind.stop;
    drawMarker(canvas, Offset(x, y), spanColor(kind == SpanKind.gap ? SpanKind.stop : kind));
  }

  @override
  bool shouldRepaint(_CursorPainter old) =>
      !identical(old.profile, profile) ||
      old.plotHeight != plotHeight ||
      old.stripBottom != stripBottom ||
      !identical(old.heart, heart) ||
      old.heartHeight != heartHeight;
}

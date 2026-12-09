import 'dart:math' as math;
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day_profile.dart';
import '../../core/format.dart';
import '../../core/heart_rate.dart';
import '../app_scope.dart';
import '../theme.dart';
import 'chart_paint.dart';
import 'day_style.dart';
import 'heart_card.dart';

final TextStyle _legend = AppType.caption.copyWith(fontSize: 13, fontWeight: FontWeight.w600);

/// One run against distance: its speed (coloured on the map's speed scale)
/// over the shape of the slope, with the top speed marked. Dragging reads
/// off distance, altitude, speed and time at the finger.
class RunChart extends StatefulWidget {
  final SegmentProfile profile;

  /// Index into the day's flat point list of the scrubbed fix (shared with
  /// the day chart and the map marker), and where this run starts in it.
  final ValueNotifier<int?> scrub;
  final int flatStart;

  const RunChart({super.key, required this.profile, required this.scrub, required this.flatStart});

  /// The time now (tests set it): how fresh a run is decides whether a heart
  /// rate that ends early is still on its way from the watch.
  static DateTime Function() clock = DateTime.now;

  @override
  State<RunChart> createState() => _RunChartState();
}

class _RunChartState extends State<RunChart> with AppState<RunChart> {
  SegmentProfile? _reducedFor;
  int _reducedWidth = -1;
  Float32List _alt = Float32List(0);
  Float32List _speed = Float32List(0);

  // Heart rate along the run as (distance, bpm) pairs; NaN bpm where the
  // watch said nothing. Empty without the health link or a synced watch.
  HeartSeries? _heartFor;
  Float32List _heart = Float32List(0);
  _HeartScale? _heartScale;

  /// The watch has not reported the end of this run yet, and the run is
  /// fresh enough that it still may.
  bool _heartPending = false;

  SegmentProfile? _heartProfile;

  void _reduceHeart(HeartSeries series) {
    const width = 240.0;
    if (identical(_heartProfile, widget.profile) && identical(_heartFor, series)) return;
    _heartProfile = widget.profile;
    _heartFor = series;
    _heart = Float32List(0);
    _heartScale = null;
    _heartPending = false;
    final p = widget.profile;
    if (series.isEmpty || p.length < 2) return;
    final a = p.analysis;
    final s = p.segment.startIndex;
    final n = math.min(p.length, math.max(2, width.ceil()));
    final out = Float32List(n * 2);
    int lo = 1 << 30, hi = 0, peakAt = -1, sum = 0, count = 0;
    for (int j = 0; j < n; j++) {
      final k = (j * (p.length - 1) / (n - 1)).round();
      final bpm = series.at(a.points[s + k].t);
      out[2 * j] = p.distance[k];
      out[2 * j + 1] = bpm?.toDouble() ?? double.nan;
      if (bpm == null) continue;
      if (bpm < lo) lo = bpm;
      if (bpm > hi) {
        hi = bpm;
        peakAt = j;
      }
      sum += bpm;
      count++;
    }
    if (count < 2) return;
    final end = a.points[s + p.length - 1].t, lastHeard = series.lastTime;
    final age = RunChart.clock().millisecondsSinceEpoch - end;
    _heartPending = lastHeard != null && lastHeard < end - 45000 && age >= 0 && age < const Duration(hours: 6).inMilliseconds;
    _heart = out;
    _heartScale = _HeartScale(lo: lo, hi: hi, avg: (sum / count).round(), peakDistance: out[2 * peakAt]);
  }

  /// Reduce the run to what [width] pixels can show: (distance, value) pairs.
  void _reduce(double width) {
    final p = widget.profile;
    final w = width.ceil();
    if (identical(_reducedFor, p) && _reducedWidth == w) return;
    final a = p.analysis;
    final s = p.segment.startIndex;
    Float32List pairs(List<double> values) {
      final idx = downsample(0, p.length - 1, w, (k) => p.distance[k], (k) => values[s + k]);
      final out = Float32List(idx.length * 2);
      for (int k = 0; k < idx.length; k++) {
        out[2 * k] = p.distance[idx[k]];
        out[2 * k + 1] = values[s + idx[k]];
      }
      return out;
    }

    _alt = pairs(a.altitude);
    _speed = pairs(a.speed);
    _reducedFor = p;
    _reducedWidth = w;
  }

  void _scrubTo(double dx, double width) {
    final p = widget.profile;
    if (p.length == 0) return;
    final local = p.indexAtDistance((dx / width).clamp(0.0, 1.0) * p.totalDistance);
    widget.scrub.value = widget.flatStart + local;
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    final scaler = MediaQuery.textScalerOf(context);
    final scale = scaler.scale(10) / 10;
    const plotHeight = 118.0;
    final axisHeight = 18.0 * scale.clamp(1.0, 1.4);
    final health = app.health;
    return ListenableBuilder(
      listenable: health,
      builder: (context, _) => _chart(context, p, scaler, plotHeight, axisHeight,
          p.length == 0 ? HeartSeries.empty : health.dayOf(dayKey(DateTime.fromMillisecondsSinceEpoch(p.segment.startTime)))),
    );
  }

  Widget _chart(
      BuildContext context, SegmentProfile p, TextScaler scaler, double plotHeight, double axisHeight, HeartSeries series) {
    _reduceHeart(series);
    // The heart rate has a lane of its own under the plot, as on the day's
    // chart: on the plot it would cross the speed line and its flag.
    final laneHeight = _heartScale == null ? 0.0 : _HeartScale.gap + _HeartScale.lane;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ValueListenableBuilder<int?>(
          valueListenable: widget.scrub,
          builder: (context, flat, _) =>
              _RunReadout(profile: p, local: _local(flat), heart: _heartScale == null ? null : series),
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, box) {
            final width = box.maxWidth;
            _reduce(width);
            return Semantics(
              label: 'Speed and altitude along the run. Top speed ${formatSpeed(p.topSpeed)} $speedUnitSpoken '
                  'after ${formatDistance(p.topSpeedDistance)} $distanceUnitSpoken.',
              hint: 'Drag to read distance, altitude and speed.',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => _scrubTo(d.localPosition.dx, width),
                onHorizontalDragStart: (d) => _scrubTo(d.localPosition.dx, width),
                onHorizontalDragUpdate: (d) => _scrubTo(d.localPosition.dx, width),
                onLongPressStart: (d) => _scrubTo(d.localPosition.dx, width),
                onLongPressMoveUpdate: (d) => _scrubTo(d.localPosition.dx, width),
                child: SizedBox(
                  height: plotHeight + laneHeight + axisHeight,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RepaintBoundary(
                        child: CustomPaint(
                          painter: _RunChartPainter(
                            profile: p,
                            alt: _alt,
                            speed: _speed,
                            heart: _heart,
                            heartScale: _heartScale,
                            heartPending: _heartPending,
                            plotHeight: plotHeight,
                            laneHeight: laneHeight,
                            scaler: scaler,
                            base: DefaultTextStyle.of(context).style,
                          ),
                        ),
                      ),
                      CustomPaint(
                        painter: _RunCursorPainter(
                          profile: p,
                          scrub: widget.scrub,
                          flatStart: widget.flatStart,
                          plotHeight: plotHeight,
                          laneHeight: laneHeight,
                          heart: _heartScale == null ? null : series,
                          heartScale: _heartScale,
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
    );
  }

  int? _local(int? flat) {
    if (flat == null) return null;
    final k = flat - widget.flatStart;
    return k < 0 || k >= widget.profile.length ? null : k;
  }
}

/// The run's heart rate and where it is drawn: a lane of its own under the
/// plot, its range filling the lane.
class _HeartScale {
  final int lo, hi, avg;
  final double peakDistance;
  const _HeartScale({required this.lo, required this.hi, required this.avg, required this.peakDistance});

  /// Space above the lane, and the lane itself.
  static const double gap = 8, lane = 36;

  double y(num bpm, double plotHeight) {
    final range = math.max(20, hi - lo).toDouble();
    final floor = (hi + lo) / 2 - range / 2;
    final top = plotHeight + gap;
    return top + lane - 3 - (bpm - floor) / range * (lane - 8);
  }
}

/// Speed axis top: the run's top speed rounded up to a round number.
double _speedTop(SegmentProfile p) {
  final kmh = toSpeedUnit(p.topSpeed);
  final step = niceStep(math.max(kmh, 10), 3);
  return (kmh / step).ceil() * step + step * 0.25;
}

({double lo, double hi}) _altRange(SegmentProfile p) {
  double lo = p.minAltitude, hi = p.maxAltitude;
  if (hi - lo < 40) {
    final mid = (hi + lo) / 2;
    lo = mid - 20;
    hi = mid + 20;
  }
  return (lo: lo - (hi - lo) * 0.05, hi: hi + (hi - lo) * 0.05);
}

class _RunReadout extends StatelessWidget {
  final SegmentProfile profile;
  final int? local;
  final HeartSeries? heart;
  const _RunReadout({required this.profile, required this.local, this.heart});

  @override
  Widget build(BuildContext context) {
    final k = local;
    final a = profile.analysis;
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    final Widget child;
    if (k == null) {
      child = LayoutBuilder(builder: (context, box) {
        // The hint only where the series still read at full size.
        final hint = box.maxWidth / scale >= (heart == null ? 300 : 400);
        return FitLine(
          child: Row(
            children: [
          Container(
            width: 18,
            height: 4,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(2), gradient: LinearGradient(colors: speedGradientColors)),
          ),
          const SizedBox(width: 6),
          Text('Speed', style: _legend),
          const SizedBox(width: 14),
          Container(width: 12, height: 8, color: AppColors.textDim.withValues(alpha: 0.3)),
          const SizedBox(width: 6),
          Text('Altitude', style: _legend),
              if (heart != null) ...[
                const SizedBox(width: 14),
                const Icon(Icons.favorite, size: 12, color: HeartRateCard.heart),
                const SizedBox(width: 5),
                Text('Heart rate', style: _legend),
              ],
              const SizedBox(width: 14),
              const Spacer(),
              if (hint) ...[
                const Icon(Icons.swipe, size: Sizes.iconSm, color: AppColors.textDim),
                const SizedBox(width: 5),
                Text('Drag to explore', style: _legend),
              ],
            ],
          ),
        );
      });
    } else {
      final i = profile.segment.startIndex + k;
      final time = DateFormat('HH:mm:ss').format(DateTime.fromMillisecondsSinceEpoch(a.points[i].t));
      final white = monoStyle(size: 14, color: AppColors.text);
      child = Row(
        children: [
          Text('${(profile.distance[k] / metresPerDistanceUnit).toStringAsFixed(2)} $distanceUnit', style: monoStyle(size: 14, weight: FontWeight.w800, color: AppColors.text)),
          const SizedBox(width: 12),
          Text('${formatMetres(a.altitude[i])} m', style: white),
          const SizedBox(width: 12),
          Text('${formatSpeed(a.speed[i])} $speedUnit', style: monoStyle(size: 14, weight: FontWeight.w800, color: speedColor(a.speed[i]))),
          if (heart?.at(a.points[i].t) case final bpm?) ...[
            const SizedBox(width: 12),
            const Icon(Icons.favorite, size: 12, color: HeartRateCard.heart),
            const SizedBox(width: 4),
            Text('$bpm', style: monoStyle(size: 14, weight: FontWeight.w800, color: HeartRateCard.heart)),
          ],
          const SizedBox(width: 12),
          const Spacer(),
          Text(time, style: monoStyle(size: 13)),
        ],
      );
    }
    return SizedBox(
      height: 22 * scale,
      child: ExcludeSemantics(child: k == null ? child : FitLine(child: child)),
    );
  }
}

class _RunChartPainter extends CustomPainter {
  final SegmentProfile profile;
  final Float32List alt;
  final Float32List speed;
  final Float32List heart;
  final _HeartScale? heartScale;

  /// The end of the heart rate is still to come from the watch.
  final bool heartPending;
  final double plotHeight;

  /// Room for the heart-rate lane under the plot; 0 without one.
  final double laneHeight;
  final TextScaler scaler;
  final TextStyle base;

  _RunChartPainter({
    required this.profile,
    required this.alt,
    required this.speed,
    required this.heart,
    required this.heartScale,
    this.heartPending = false,
    required this.plotHeight,
    required this.laneHeight,
    required this.scaler,
    required this.base,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final total = profile.totalDistance;
    if (total <= 0 || alt.length < 4) return;
    double x(double d) => d / total * w;
    final range = _altRange(profile);
    double ya(double a) => plotHeight * (1 - (a - range.lo) / (range.hi - range.lo));
    final top = _speedTop(profile);
    double ys(double metresPerSecond) => plotHeight * (1 - toSpeedUnit(metresPerSecond) / top);

    // The slope as a quiet backdrop.
    final slope = Path()..moveTo(x(alt[0]), ya(alt[1]));
    for (int k = 1; k < alt.length ~/ 2; k++) {
      slope.lineTo(x(alt[2 * k]), ya(alt[2 * k + 1]));
    }
    canvas.drawPath(
      Path.from(slope)
        ..lineTo(w, plotHeight)
        ..lineTo(0, plotHeight)
        ..close(),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.textDim.withValues(alpha: 0.26), AppColors.textDim.withValues(alpha: 0.05)],
        ).createShader(Rect.fromLTWH(0, 0, w, plotHeight)),
    );
    canvas.drawPath(
      slope,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = AppColors.textDim.withValues(alpha: 0.55),
    );

    // Speed grid and labels (km/h).
    final grid = Paint()
      ..color = AppColors.hairline
      ..strokeWidth = 1;
    final labelStyle = monoStyle(size: 12);
    final labels = <(TextPainter, double)>[];
    final step = niceStep(top, 3);
    for (double v = step; v < top; v += step) {
      final gy = plotHeight * (1 - v / top);
      if (gy < 10) continue;
      canvas.drawLine(Offset(0, gy), Offset(w, gy), grid);
      labels.add((layoutText(v == step ? '${v.round()} $speedUnit' : '${v.round()}', labelStyle, scaler), gy));
    }
    canvas.drawLine(Offset(0, plotHeight), Offset(w, plotHeight), grid);

    // Speed, each piece in its colour on the map's scale.
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    for (int k = 1; k < speed.length ~/ 2; k++) {
      final v0 = speed[2 * k - 1], v1 = speed[2 * k + 1];
      line.color = speedColor((v0 + v1) / 2);
      canvas.drawLine(Offset(x(speed[2 * k - 2]), ys(v0)), Offset(x(speed[2 * k]), ys(v1)), line);
    }

    // Speed labels go over the curves, on a patch dark enough to read.
    for (final (tp, gy) in labels) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, gy - tp.height - 3, tp.width + 8, tp.height + 2), const Radius.circular(4)),
        Paint()..color = AppColors.surface.withValues(alpha: 0.78),
      );
      tp.paint(canvas, Offset(4, gy - tp.height - 2));
    }

    // Where the top speed happened.
    final tx = x(profile.topSpeedDistance), ty = ys(profile.topSpeed);
    drawMarker(canvas, Offset(tx, ty), speedColor(profile.topSpeed), radius: 3.5);
    final flag = layoutText(
        formatSpeed(profile.topSpeed), base.copyWith(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.text), scaler);
    final double fx = (tx - flag.width / 2).clamp(6.0, math.max(6.0, w - flag.width - 6));
    final above = ty - flag.height - 9 >= 0;
    final fy = above ? ty - flag.height - 9 : ty + 9;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(fx - 5, fy - 2, flag.width + 10, flag.height + 4), const Radius.circular(6)),
      Paint()..color = Colors.black.withValues(alpha: 0.7),
    );
    flag.paint(canvas, Offset(fx, fy));

    final hs = heartScale;
    if (hs != null) _heartLane(canvas, w, x, hs);

    // Distance axis, under the lane.
    final axisTop = plotHeight + laneHeight;
    final probe = layoutText('0.0 $distanceUnit', labelStyle, scaler);
    // Stepped in thousandths of the unit shown, so miles get round numbers too.
    final per = metresPerDistanceUnit / 1000;
    final dStep = niceStep(total / per, math.max(2, (w / (probe.width + 26)).floor()));
    final decimals = dStep >= 1000 ? 0 : (dStep >= 100 ? 1 : 2);
    for (double d = 0; d * per <= total + 1; d += dStep) {
      final dx = x(d * per);
      canvas.drawLine(Offset(dx, axisTop), Offset(dx, axisTop + 3), grid);
      final tp = layoutText(d == 0 ? '0' : '${(d / 1000).toStringAsFixed(decimals)} $distanceUnit', labelStyle, scaler);
      final lx = (dx - tp.width / 2).clamp(0.0, w - tp.width);
      tp.paint(canvas, Offset(lx, axisTop + 5));
    }
  }

  /// The heart rate in its lane: a filled line broken where the watch was
  /// silent, its peak named where it happened.
  void _heartLane(Canvas canvas, double w, double Function(double) x, _HeartScale hs) {
    final top = plotHeight + _HeartScale.gap;
    const h = _HeartScale.lane;
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, top, w, h), const Radius.circular(4)),
        Paint()..color = heartColor.withValues(alpha: 0.05));
    final line = Path(), fill = Path();
    double? first, last;
    Offset? end;
    void close() {
      if (first == null || last == null) return;
      fill
        ..lineTo(last, top + h)
        ..lineTo(first!, top + h)
        ..close();
      first = null;
    }

    for (int k = 0; k < heart.length ~/ 2; k++) {
      final bpm = heart[2 * k + 1];
      if (bpm.isNaN) {
        close();
        continue;
      }
      final o = Offset(x(heart[2 * k]), hs.y(bpm, plotHeight));
      if (first == null) {
        first = o.dx;
        line.moveTo(o.dx, o.dy);
        fill.moveTo(o.dx, o.dy);
      } else {
        line.lineTo(o.dx, o.dy);
        fill.lineTo(o.dx, o.dy);
      }
      last = o.dx;
      end = o;
    }
    close();
    canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [heartColor.withValues(alpha: 0.32), heartColor.withValues(alpha: 0.02)],
          ).createShader(Rect.fromLTWH(0, top, w, h)));
    canvas.drawPath(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..color = heartColor);
    // Still to come from the watch: the line thins out into dots that fade,
    // and says so where there is room.
    final e = end;
    if (heartPending && e != null && w - e.dx > 12) {
      final tail = w - e.dx;
      final note = layoutText('waiting for your watch', base.copyWith(fontSize: 10.5, color: AppColors.textDim), scaler);
      final said = tail >= note.width + 56;
      final dots = math.min(90.0, said ? tail - note.width - 16 : tail);
      final fade = Paint()
        ..shader = LinearGradient(colors: [heartColor.withValues(alpha: 0.7), heartColor.withValues(alpha: 0)])
            .createShader(Rect.fromLTWH(e.dx, top, dots, h));
      for (double dx = 5; dx < dots; dx += 6) {
        canvas.drawCircle(Offset(e.dx + dx, e.dy), 1.1, fade);
      }
      if (said) note.paint(canvas, Offset(w - note.width - 6, top + (h - note.height) / 2));
    }
    // The peak: a dot on the line, its figure beside it.
    final px = x(hs.peakDistance), py = hs.y(hs.hi, plotHeight);
    canvas.drawCircle(Offset(px, py), 2.5, Paint()..color = Colors.white);
    final peak = layoutText('${hs.hi}', monoStyle(size: 11, weight: FontWeight.w800, color: AppColors.text), scaler);
    final right = px + 7 + peak.width + 3 <= w;
    final lx = right ? px + 7 : math.max(3.0, px - 7 - peak.width);
    final ly = (py - peak.height / 2).clamp(top, top + h - peak.height);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(lx - 3, ly, peak.width + 6, peak.height), const Radius.circular(3)),
        Paint()..color = AppColors.surface.withValues(alpha: 0.85));
    peak.paint(canvas, Offset(lx, ly));
  }

  @override
  bool shouldRepaint(_RunChartPainter old) =>
      !identical(old.profile, profile) ||
      !identical(old.alt, alt) ||
      !identical(old.speed, speed) ||
      !identical(old.heart, heart) ||
      old.heartPending != heartPending ||
      old.laneHeight != laneHeight ||
      old.scaler != scaler;
}

class _RunCursorPainter extends CustomPainter {
  final SegmentProfile profile;
  final ValueNotifier<int?> scrub;
  final int flatStart;
  final double plotHeight;
  final double laneHeight;
  final HeartSeries? heart;
  final _HeartScale? heartScale;

  _RunCursorPainter({
    required this.profile,
    required this.scrub,
    required this.flatStart,
    required this.plotHeight,
    required this.laneHeight,
    this.heart,
    this.heartScale,
  }) : super(repaint: scrub);

  @override
  void paint(Canvas canvas, Size size) {
    final flat = scrub.value;
    if (flat == null || profile.totalDistance <= 0) return;
    final k = flat - flatStart;
    if (k < 0 || k >= profile.length) return;
    final i = profile.segment.startIndex + k;
    final a = profile.analysis;
    final x = profile.distance[k] / profile.totalDistance * size.width;
    final range = _altRange(profile);
    final ya = plotHeight * (1 - (a.altitude[i] - range.lo) / (range.hi - range.lo));
    final ys = plotHeight * (1 - toSpeedUnit(a.speed[i]) / _speedTop(profile));
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, plotHeight + laneHeight),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.8)
        ..strokeWidth = 1,
    );
    canvas.drawCircle(Offset(x, ya), 3, Paint()..color = AppColors.textDim);
    if (heart?.at(a.points[i].t) case final bpm?) {
      drawMarker(canvas, Offset(x, heartScale!.y(bpm, plotHeight)), HeartRateCard.heart, radius: 3);
    }
    drawMarker(canvas, Offset(x, ys), speedColor(a.speed[i]));
  }

  @override
  bool shouldRepaint(_RunCursorPainter old) =>
      !identical(old.profile, profile) ||
      old.flatStart != flatStart ||
      old.plotHeight != plotHeight ||
      old.laneHeight != laneHeight ||
      !identical(old.heart, heart);
}

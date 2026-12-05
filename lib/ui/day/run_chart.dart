import 'dart:math' as math;
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day_profile.dart';
import '../../core/format.dart';
import '../theme.dart';
import 'chart_paint.dart';
import 'day_style.dart';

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

  @override
  State<RunChart> createState() => _RunChartState();
}

class _RunChartState extends State<RunChart> {
  SegmentProfile? _reducedFor;
  int _reducedWidth = -1;
  Float32List _alt = Float32List(0);
  Float32List _speed = Float32List(0);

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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ValueListenableBuilder<int?>(
          valueListenable: widget.scrub,
          builder: (context, flat, _) => _RunReadout(profile: p, local: _local(flat)),
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, box) {
            final width = box.maxWidth;
            _reduce(width);
            return Semantics(
              label: 'Speed and altitude along the run. Top speed ${formatKmh(p.topSpeed)} kilometres per hour '
                  'after ${formatKm(p.topSpeedDistance)} kilometres.',
              hint: 'Drag to read distance, altitude and speed.',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => _scrubTo(d.localPosition.dx, width),
                onHorizontalDragStart: (d) => _scrubTo(d.localPosition.dx, width),
                onHorizontalDragUpdate: (d) => _scrubTo(d.localPosition.dx, width),
                onLongPressStart: (d) => _scrubTo(d.localPosition.dx, width),
                onLongPressMoveUpdate: (d) => _scrubTo(d.localPosition.dx, width),
                child: SizedBox(
                  height: plotHeight + axisHeight,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RepaintBoundary(
                        child: CustomPaint(
                          painter: _RunChartPainter(
                            profile: p,
                            alt: _alt,
                            speed: _speed,
                            plotHeight: plotHeight,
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

/// Speed axis top: the run's top speed rounded up to a round number.
double _speedTop(SegmentProfile p) {
  final kmh = msToKmh(p.topSpeed);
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
  const _RunReadout({required this.profile, required this.local});

  @override
  Widget build(BuildContext context) {
    final k = local;
    final a = profile.analysis;
    final Widget child;
    if (k == null) {
      child = Row(
        children: [
          Container(
            width: 18,
            height: 4,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(2), gradient: LinearGradient(colors: speedGradientColors)),
          ),
          const SizedBox(width: 6),
          const Text('Speed', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textDim)),
          const SizedBox(width: 14),
          Container(width: 12, height: 8, color: AppColors.textDim.withValues(alpha: 0.3)),
          const SizedBox(width: 6),
          const Text('Altitude', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textDim)),
          const Spacer(),
          const Icon(Icons.swipe, size: 14, color: AppColors.textDim),
          const SizedBox(width: 5),
          const Text('Drag to explore', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textDim)),
        ],
      );
    } else {
      final i = profile.segment.startIndex + k;
      final time = DateFormat('HH:mm:ss').format(DateTime.fromMillisecondsSinceEpoch(a.points[i].t));
      final white = monoStyle(size: 13.5, color: AppColors.text);
      child = Row(
        children: [
          Text('${(profile.distance[k] / 1000).toStringAsFixed(2)} km', style: monoStyle(size: 14, weight: FontWeight.w800, color: AppColors.text)),
          const SizedBox(width: 12),
          Text('${formatMetres(a.altitude[i])} m', style: white),
          const SizedBox(width: 12),
          Text('${formatKmh(a.speed[i])} km/h', style: monoStyle(size: 13.5, weight: FontWeight.w800, color: speedColor(a.speed[i]))),
          const Spacer(),
          Text(time, style: monoStyle(size: 12.5)),
        ],
      );
    }
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    return SizedBox(
      height: 22 * scale,
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, box) => FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: SizedBox(width: math.max(box.maxWidth, 320 * scale), child: child),
          ),
        ),
      ),
    );
  }
}

class _RunChartPainter extends CustomPainter {
  final SegmentProfile profile;
  final Float32List alt;
  final Float32List speed;
  final double plotHeight;
  final TextScaler scaler;
  final TextStyle base;

  _RunChartPainter({
    required this.profile,
    required this.alt,
    required this.speed,
    required this.plotHeight,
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
    double ys(double metresPerSecond) => plotHeight * (1 - msToKmh(metresPerSecond) / top);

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
    final labelStyle = monoStyle(size: 10, color: AppColors.textDim);
    final labels = <(TextPainter, double)>[];
    final step = niceStep(top, 3);
    for (double v = step; v < top; v += step) {
      final gy = plotHeight * (1 - v / top);
      if (gy < 10) continue;
      canvas.drawLine(Offset(0, gy), Offset(w, gy), grid);
      labels.add((layoutText(v == step ? '${v.round()} km/h' : '${v.round()}', labelStyle, scaler), gy));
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
        formatKmh(profile.topSpeed), base.copyWith(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.text), scaler);
    final double fx = (tx - flag.width / 2).clamp(6.0, math.max(6.0, w - flag.width - 6));
    final above = ty - flag.height - 9 >= 0;
    final fy = above ? ty - flag.height - 9 : ty + 9;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(fx - 5, fy - 2, flag.width + 10, flag.height + 4), const Radius.circular(6)),
      Paint()..color = Colors.black.withValues(alpha: 0.7),
    );
    flag.paint(canvas, Offset(fx, fy));

    // Distance axis.
    final probe = layoutText('0.0 km', labelStyle, scaler);
    final dStep = niceStep(total, math.max(2, (w / (probe.width + 26)).floor()));
    final decimals = dStep >= 1000 ? 0 : (dStep >= 100 ? 1 : 2);
    for (double d = 0; d <= total + 1; d += dStep) {
      final dx = x(d);
      canvas.drawLine(Offset(dx, plotHeight), Offset(dx, plotHeight + 3), grid);
      final tp = layoutText(d == 0 ? '0' : '${(d / 1000).toStringAsFixed(decimals)} km', labelStyle, scaler);
      final lx = (dx - tp.width / 2).clamp(0.0, w - tp.width);
      tp.paint(canvas, Offset(lx, plotHeight + 5));
    }
  }

  @override
  bool shouldRepaint(_RunChartPainter old) =>
      !identical(old.profile, profile) || !identical(old.alt, alt) || !identical(old.speed, speed) || old.scaler != scaler;
}

class _RunCursorPainter extends CustomPainter {
  final SegmentProfile profile;
  final ValueNotifier<int?> scrub;
  final int flatStart;
  final double plotHeight;

  _RunCursorPainter({required this.profile, required this.scrub, required this.flatStart, required this.plotHeight})
      : super(repaint: scrub);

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
    final ys = plotHeight * (1 - msToKmh(a.speed[i]) / _speedTop(profile));
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, plotHeight),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.8)
        ..strokeWidth = 1,
    );
    canvas.drawCircle(Offset(x, ya), 3, Paint()..color = AppColors.textDim);
    drawMarker(canvas, Offset(x, ys), speedColor(a.speed[i]));
  }

  @override
  bool shouldRepaint(_RunCursorPainter old) =>
      !identical(old.profile, profile) || old.flatStart != flatStart || old.plotHeight != plotHeight;
}

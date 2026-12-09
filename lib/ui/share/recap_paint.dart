import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/day_profile.dart';
import '../../core/format.dart';
import '../../core/map_way.dart';
import '../theme.dart';
import '../widgets.dart';
import 'recap_model.dart';

/// The colours of one [RecapStyle].
class RecapPalette {
  final List<Color> background;
  final Color ink, dim, faint, accent, hairline, lift, gold, goldInk;
  final bool dark;

  const RecapPalette({
    required this.background,
    required this.ink,
    required this.dim,
    required this.faint,
    required this.accent,
    required this.hairline,
    required this.lift,
    required this.gold,
    required this.goldInk,
    required this.dark,
  });

  static const night = RecapPalette(
    background: [Color(0xFF0E1E2A), Color(0xFF060B10), Color(0xFF000000)],
    ink: Color(0xFFFFFFFF),
    dim: Color(0xFFA9B4C0),
    faint: Color(0xFF6B7682),
    accent: AppColors.accent,
    hairline: Color(0xFF26313C),
    lift: AppColors.lift,
    gold: StarRating.gold,
    goldInk: StarRating.gold,
    dark: true,
  );

  static const snow = RecapPalette(
    background: [Color(0xFFFFFFFF), Color(0xFFF1F5F8), Color(0xFFDCE6EE)],
    ink: Color(0xFF07131D),
    dim: Color(0xFF4D5B68),
    faint: Color(0xFF8B98A5),
    accent: Color(0xFF0077C8),
    hairline: Color(0xFFCFD9E2),
    lift: Color(0xFFC98A00),
    gold: Color(0xFFFFC53D),
    goldInk: Color(0xFF8A5A00),
    dark: false,
  );

  static RecapPalette of(RecapStyle style) => switch (style) {
        RecapStyle.night => night,
        RecapStyle.snow => snow,
      };

  /// A piste colour as a dot on this background: a black piste is a dark
  /// core with a light rim on the night, plain ink on snow.
  void dot(Canvas canvas, Offset c, Difficulty? difficulty, double r) {
    final black = difficulty == Difficulty.advanced;
    if (black && dark) {
      canvas.drawCircle(c, r, Paint()..color = const Color(0xFFE8E8E8));
      canvas.drawCircle(c, r - 1.1, Paint()..color = Colors.black);
      return;
    }
    final colour = black ? ink : difficulty == null ? faint : difficultyColor(difficulty);
    canvas.drawCircle(c, r, Paint()..color = colour);
  }
}

/// The picture's own type: Roboto (the app's sans) at fixed sizes. Figures are
/// proportional, not tabular: on a poster "1" must not stand in a wide box.
TextStyle recapText(double size, Color color, {FontWeight weight = FontWeight.w700, double? spacing, double? height}) =>
    TextStyle(
      fontSize: size,
      fontWeight: weight,
      color: color,
      letterSpacing: spacing,
      height: height,
      decoration: TextDecoration.none,
    );

/// Small capitals, spaced out.
TextStyle recapCaps(double size, Color color, {FontWeight weight = FontWeight.w800}) =>
    recapText(size, color, weight: weight, spacing: size * 0.14);

/// Units and clock times: the app's mono.
TextStyle recapMono(double size, Color color, {FontWeight weight = FontWeight.w600}) => AppType.mono.copyWith(
      fontSize: size,
      fontWeight: weight,
      color: color,
      decoration: TextDecoration.none,
    );

/// "Fall Line": the fall line itself (the straight way down a slope) cut
/// through a peak, and the name set tight.
class Wordmark extends StatelessWidget {
  final RecapPalette palette;
  final double size;
  const Wordmark({super.key, required this.palette, this.size = 12});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        CustomPaint(size: Size.square(size * 1.35), painter: WordmarkGlyph(palette.ink, palette.accent)),
        SizedBox(width: size * 0.42),
        Text(
          'Fall Line',
          maxLines: 1,
          style: recapText(size * 1.08, palette.ink, weight: FontWeight.w900, spacing: -0.02 * size, height: 1),
        ),
      ],
    );
  }
}

/// The mark alone: a peak in [ink], the fall line in [accent].
class WordmarkGlyph extends CustomPainter {
  final Color ink, accent;
  const WordmarkGlyph(this.ink, this.accent);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final peak = Offset(w * 0.40, h * 0.12);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.11
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      Path()
        ..moveTo(w * 0.04, h * 0.88)
        ..lineTo(peak.dx, peak.dy)
        ..lineTo(w * 0.96, h * 0.88),
      stroke..color = ink,
    );
    // Straight down from the top, as skis go when they are let run.
    canvas.drawLine(peak, Offset(w * 0.78, h * 0.88), stroke..color = accent);
  }

  @override
  bool shouldRepaint(WordmarkGlyph old) => old.ink != ink || old.accent != accent;
}

/// The track projected once per day, in a 0..1 box with its aspect kept:
/// runs with their speeds, lifts, where the day started and ended, and its
/// highest point.
class TraceShape {
  /// Width over height of the track's extent.
  final double aspect;

  /// Runs: x, y in 0..1 of the box and the speed there (m/s), thinned to
  /// what can be seen.
  final List<List<({double x, double y, double v})>> runs;
  final List<List<Offset>> lifts;
  final Offset start, end, peak;
  final double peakAltitude;

  const TraceShape._(this.aspect, this.runs, this.lifts, this.start, this.end, this.peak, this.peakAltitude);

  static final Expando<TraceShape> _cache = Expando();

  static TraceShape? of(DayProfile profile) {
    if (profile.points.length < 2) return null;
    return _cache[profile] ??= _build(profile);
  }

  static TraceShape _build(DayProfile profile) {
    final pts = profile.points;
    double south = 90, north = -90, west = 180, east = -180;
    int top = 0;
    for (int i = 0; i < pts.length; i++) {
      final q = pts[i];
      south = math.min(south, q.lat);
      north = math.max(north, q.lat);
      west = math.min(west, q.lon);
      east = math.max(east, q.lon);
      if (profile.altitude[i] > profile.altitude[top]) top = i;
    }
    // Equirectangular is plenty over a ski area.
    final kx = math.cos((south + north) / 2 * math.pi / 180);
    final spanX = math.max((east - west) * kx, 1e-6), spanY = math.max(north - south, 1e-6);
    final span = math.max(spanX, spanY);
    // Normalised on the longer side; the shorter is centred in its 0..1.
    final ox = (1 - spanX / span) / 2, oy = (1 - spanY / span) / 2;
    Offset at(int i) => Offset(ox + (pts[i].lon - west) * kx / span, oy + (north - pts[i].lat) / span);
    // Fixes closer than a 1/1500 of the drawing add nothing but work.
    const minStep = 1 / 1500;

    final runs = <List<({double x, double y, double v})>>[];
    final lifts = <List<Offset>>[];
    for (final s in profile.spans) {
      if (s.kind != SpanKind.run && s.kind != SpanKind.lift) continue;
      if (s.kind == SpanKind.lift) {
        final line = <Offset>[at(s.start)];
        for (int i = s.start + 1; i <= s.end; i++) {
          final o = at(i);
          if (i == s.end || (o - line.last).distance >= minStep * 4) line.add(o);
        }
        lifts.add(line);
        continue;
      }
      final line = <({double x, double y, double v})>[];
      Offset last = at(s.start);
      double vSum = profile.speed[s.start];
      int vN = 1;
      line.add((x: last.dx, y: last.dy, v: vSum));
      for (int i = s.start + 1; i <= s.end; i++) {
        final o = at(i);
        vSum += profile.speed[i];
        vN++;
        if (i == s.end || (o - last).distance >= minStep) {
          line.add((x: o.dx, y: o.dy, v: vSum / vN));
          last = o;
          vSum = 0;
          vN = 0;
        }
      }
      if (line.length > 1) runs.add(line);
    }
    return TraceShape._(
      spanX / spanY,
      runs,
      lifts,
      at(0),
      at(pts.length - 1),
      at(top),
      profile.altitude[top],
    );
  }
}

/// How the runs are coloured.
enum TraceInk {
  /// One colour with a soft glow: the shape.
  glow,

  /// The map's speed scale: where it was fast.
  speed,
}

/// The day's track drawn as the picture: runs bright (by speed or glowing),
/// lifts as quiet dashes, a ring where the day began, a dot where it ended,
/// and the highest point marked.
class TracePainter extends CustomPainter {
  final TraceShape shape;
  final RecapPalette palette;
  final TraceInk ink;

  /// Line weight; the drawing's own size decides the rest.
  final double weight;
  final bool markPeak;

  /// Whether the start and end of the day are marked.
  final bool markEnds;

  const TracePainter(this.shape, this.palette,
      {this.ink = TraceInk.speed, this.weight = 2.6, this.markPeak = true, this.markEnds = true});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final s = shape;
    // Fit the track's own extent (not the square box) into the space.
    final w = size.width, h = size.height;
    const padFrac = 0.06;
    final pad = math.min(w, h) * padFrac + weight * 2;
    final room = Size(w - 2 * pad, h - 2 * pad);
    final extW = s.aspect >= 1 ? 1.0 : s.aspect, extH = s.aspect >= 1 ? 1 / s.aspect : 1.0;
    final scale = math.min(room.width / extW, room.height / extH);
    // The box's used part starts at (1 - ext) / 2 on each axis.
    final origin = Offset(w / 2 - scale / 2, h / 2 - scale / 2);
    Offset px(double x, double y) => origin + Offset(x * scale, y * scale);

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;

    // Lifts: thin dashes, under everything.
    final liftPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, weight * 0.45)
      ..strokeCap = StrokeCap.round
      ..color = palette.lift.withValues(alpha: palette.dark ? 0.55 : 0.75);
    final dash = weight * 1.6, gap = weight * 1.9;
    for (final line in s.lifts) {
      final path = Path()..moveTo(px(line.first.dx, line.first.dy).dx, px(line.first.dx, line.first.dy).dy);
      for (final o in line.skip(1)) {
        final p = px(o.dx, o.dy);
        path.lineTo(p.dx, p.dy);
      }
      for (final m in path.computeMetrics()) {
        for (double d = 0; d < m.length; d += dash + gap) {
          canvas.drawPath(m.extractPath(d, math.min(d + dash, m.length)), liftPaint);
        }
      }
    }

    final all = Path();
    for (final line in s.runs) {
      final first = px(line.first.x, line.first.y);
      all.moveTo(first.dx, first.dy);
      for (final q in line.skip(1)) {
        final p = px(q.x, q.y);
        all.lineTo(p.dx, p.dy);
      }
    }
    // A halo that lifts the line off the background.
    canvas.drawPath(
      all,
      stroke
        ..strokeWidth = weight * 3.4
        ..color = (palette.dark ? palette.accent : Colors.white).withValues(alpha: palette.dark ? 0.22 : 0.9)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, weight * (palette.dark ? 2.6 : 1.2)),
    );
    stroke.maskFilter = null;
    switch (ink) {
      case TraceInk.glow:
        canvas.drawPath(all, stroke..strokeWidth = weight..color = palette.dark ? palette.accent : palette.ink);
        if (palette.dark) {
          canvas.drawPath(all, stroke..strokeWidth = weight * 0.36..color = Colors.white.withValues(alpha: 0.8));
        }
      case TraceInk.speed:
        // One path per colour step: a few draws, however long the day.
        const steps = 24;
        final paths = List.generate(steps, (_) => Path());
        for (final line in s.runs) {
          for (int i = 1; i < line.length; i++) {
            final a = line[i - 1], b = line[i];
            final v = (a.v + b.v) / 2;
            final k = ((v / speedScaleMax).clamp(0.0, 1.0) * (steps - 1)).round();
            final pa = px(a.x, a.y), pb = px(b.x, b.y);
            paths[k]
              ..moveTo(pa.dx, pa.dy)
              ..lineTo(pb.dx, pb.dy);
          }
        }
        stroke.strokeWidth = weight;
        for (int k = 0; k < steps; k++) {
          final c = speedColor(k / (steps - 1) * speedScaleMax);
          canvas.drawPath(paths[k], stroke..color = palette.dark ? c : _deepen(c));
        }
    }

    // Highest point: a small peak mark and its height beside the point.
    if (markPeak) {
      final peak = px(s.peak.dx, s.peak.dy);
      final label = TextPainter(
        text: TextSpan(text: '${formatMetres(s.peakAltitude)} m', style: recapMono(weight * 3.6, palette.ink, weight: FontWeight.w700)),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      final mark = weight * 2.6, gap = weight * 1.2;
      final lw = mark + gap + label.width;
      // Away from the middle of the drawing, so it does not sit on the track.
      final right = peak.dx >= w / 2;
      double lx = right ? peak.dx + weight * 3 : peak.dx - weight * 3 - lw;
      if (lx < 2 || lx + lw > w - 2) lx = (peak.dx - lw / 2).clamp(2.0, math.max(2.0, w - lw - 2));
      final above = lx == (peak.dx - lw / 2).clamp(2.0, math.max(2.0, w - lw - 2));
      final double ly = (above ? peak.dy - weight * 3 - label.height : peak.dy - label.height / 2).clamp(0.0, math.max(0.0, h - label.height));
      final my = ly + label.height / 2;
      canvas.drawPath(
        Path()
          ..moveTo(lx, my + mark * 0.42)
          ..lineTo(lx + mark / 2, my - mark * 0.5)
          ..lineTo(lx + mark, my + mark * 0.42)
          ..close(),
        Paint()..color = palette.ink,
      );
      label.paint(canvas, Offset(lx + mark + gap, ly));
      label.dispose();
      canvas.drawCircle(peak, weight * 1.1, Paint()..color = palette.ink);
    }

    if (!markEnds) return;
    // Start: a ring. End: a solid dot.
    final start = px(s.start.dx, s.start.dy), end = px(s.end.dx, s.end.dy);
    canvas.drawCircle(start, weight * 1.7, Paint()..color = palette.background[1]);
    canvas.drawCircle(
      start,
      weight * 1.7,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = weight * 0.7
        ..color = palette.ink,
    );
    canvas.drawCircle(end, weight * 2.1, Paint()..color = palette.background[1]);
    canvas.drawCircle(end, weight * 1.6, Paint()..color = palette.ink);
  }

  /// Speed colours a step darker, to hold on white.
  static Color _deepen(Color c) {
    final hsl = HSLColor.fromColor(c);
    return hsl.withLightness((hsl.lightness * 0.78).clamp(0.0, 1.0)).withSaturation(math.min(1.0, hsl.saturation * 1.05)).toColor();
  }

  @override
  bool shouldRepaint(TracePainter old) =>
      !identical(old.shape, shape) || old.palette != palette || old.ink != ink || old.weight != weight || old.markPeak != markPeak || old.markEnds != markEnds;
}

/// A soft light behind the drawing and a faint instrument grid.
class RecapBackdrop extends CustomPainter {
  final RecapPalette palette;

  /// Centre of the light, as a fraction of the size.
  final Offset light;
  const RecapBackdrop(this.palette, {this.light = const Offset(0.55, 0.34)});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width * light.dx, size.height * light.dy);
    final r = size.width * 0.75;
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(colors: [
          (palette.dark ? palette.accent : Colors.white).withValues(alpha: palette.dark ? 0.11 : 0.9),
          (palette.dark ? palette.accent : Colors.white).withValues(alpha: 0),
        ]).createShader(Rect.fromCircle(center: c, radius: r)),
    );
    const step = 24.0;
    final limit = size.height * 0.7;
    for (double y = step; y < limit; y += step) {
      final fade = 1 - y / limit;
      final paint = Paint()..color = palette.ink.withValues(alpha: (palette.dark ? 0.05 : 0.06) * fade);
      for (double x = step; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 0.7, paint);
      }
    }
  }

  @override
  bool shouldRepaint(RecapBackdrop old) => old.palette != palette || old.light != light;
}

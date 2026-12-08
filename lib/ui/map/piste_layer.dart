import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/pistes.dart';
import 'geometry.dart';
import 'map_style.dart';
import 'piste_scene.dart';

/// Below this zoom a resort is a smudge: nothing is drawn.
const double pisteMinZoom = 9.5;

/// Pistes (coloured by difficulty, cased) and lifts, drawn from vector data.
class PisteLayer extends StatelessWidget {
  final PisteScene scene;
  final MapPalette palette;

  /// 0..1: how much the pistes step back (a highlighted run is on show).
  final double dim;

  /// Ids of the ways known not to be open right now: drawn barred and grey.
  final Set<int> closed;
  const PisteLayer({super.key, required this.scene, required this.palette, this.dim = 0, this.closed = const {}});

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    return MobileLayerTransformer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: camera.size,
          painter: PistePainter(scene, palette, camera.zoom, camera.pixelOrigin, camera.size, dim, closed: closed),
          isComplex: true,
        ),
      ),
    );
  }
}

/// Piste and lift names, above the track so my own line does not hide them.
class PisteLabelLayer extends StatelessWidget {
  final PisteScene scene;
  final MapPalette palette;

  /// My ratings, by way id: drawn as small gold stars after the name.
  final Map<int, int> stars;

  /// Ids of the ways known not to be open: their names step back too.
  final Set<int> closed;
  const PisteLabelLayer({super.key, required this.scene, required this.palette, this.stars = const {}, this.closed = const {}});

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    if (camera.zoom < PisteScene.liftLabelZoom) return const SizedBox.shrink();
    return MobileLayerTransformer(
      child: IgnorePointer(
        child: CustomPaint(
          size: camera.size,
          painter: PisteLabelPainter(scene, palette, camera.zoom, camera.pixelOrigin, camera.size,
              rotationRad: camera.rotationRad,
              stars: stars,
              closed: closed,
              fontFamily: DefaultTextStyle.of(context).style.fontFamily),
        ),
      ),
    );
  }
}

class PistePainter extends CustomPainter {
  final PisteScene scene;
  final MapPalette palette;
  final double zoom;
  final Offset origin;
  final Size size;
  final double dim;
  final Set<int> closed;
  PistePainter(this.scene, this.palette, this.zoom, this.origin, this.size, this.dim, {this.closed = const {}});

  /// Ways drawn by the last [paint] (for the performance test).
  int drawnWays = 0;
  int drawnPoints = 0;

  @override
  void paint(Canvas canvas, Size _) {
    drawnWays = 0;
    drawnPoints = 0;
    if (zoom < pisteMinZoom) return;
    final scale = worldScale(zoom);
    final ox = origin.dx, oy = origin.dy;
    const margin = 12.0;
    final ways = scene.query(
      (ox - margin) / scale,
      (oy - margin) / scale,
      (ox + size.width + margin) / scale,
      (oy + size.height + margin) / scale,
    );
    if (ways.isEmpty) return;
    final z = zoom.floor();
    final width = pisteLineWidth(zoom);
    final liftWidth = liftLineWidth(zoom);
    // Fade in over the first half zoom level instead of popping.
    final fade = ((zoom - pisteMinZoom) * 2).clamp(0.0, 1.0) * (1 - 0.55 * dim);

    final areas = List<Path?>.filled(6, null);
    final lines = List<Path?>.filled(6, null);
    final casing = Path(), advancedCasing = Path();
    final liftLine = Path(), liftTicks = Path(), liftCabins = Path();
    final closedLifts = Path(), closedBars = Path(), closedCasing = Path();
    final closedLines = List<Path?>.filled(6, null);
    final anyClosed = closed.isNotEmpty;
    final stations = <double>[];
    final arrows = Path();
    final showArrows = zoom >= 15;
    final showLiftDetail = zoom >= 13.5;
    final buf = _Buffer();

    for (final w in ways) {
      final idx = w.lod(z);
      final n = idx.length;
      if (n < 2) continue;
      drawnWays++;
      drawnPoints += n;
      final pts = buf.take(n);
      final xy = w.xy;
      for (int i = 0; i < n; i++) {
        final k = idx[i] * 2;
        pts[2 * i] = xy[k] * scale - ox;
        pts[2 * i + 1] = xy[k + 1] * scale - oy;
      }
      final shut = anyClosed && closed.contains(w.way.id);
      if (w.isLift && shut) {
        // A closed lift: a faint broken line, no cabins or chairs on it.
        _dashed(closedLifts, pts, n, 6, 5);
      } else if (w.isLift) {
        // Lifts are drawn the way they carry (first point to last), and the
        // marks along them say so: a chair is an open chevron, a cabin a
        // round dot with a chevron ahead of it, a drag a broken line with a
        // chevron now and then.
        final h = liftWidth * 0.5 + 2.4;
        void chevron(double x, double y, double dx, double dy) {
          liftTicks
            ..moveTo(x - dx * h * 0.55 - dy * h, y - dy * h * 0.55 + dx * h)
            ..lineTo(x + dx * h * 0.55, y + dy * h * 0.55)
            ..lineTo(x - dx * h * 0.55 + dy * h, y - dy * h * 0.55 - dx * h);
        }

        if (w.lift == LiftClass.surface) {
          _dashed(liftLine, pts, n, 5, 3.5);
          if (showLiftDetail) _along(pts, n, 42, 21, chevron);
        } else {
          _polyline(liftLine, pts, n);
          if (showLiftDetail) {
            if (w.lift == LiftClass.cabin) {
              // A full round cabin, and just ahead of it a chevron: the
              // way it is going.
              final r = liftWidth * 0.5 + 2.1;
              _along(pts, n, 40, 20, (x, y, dx, dy) {
                final cx = x - dx * r, cy = y - dy * r;
                liftCabins.addOval(Rect.fromCircle(center: Offset(cx, cy), radius: r));
                final bx = cx + dx * r * 1.9, by = cy + dy * r * 1.9, a = r * 1.25;
                liftTicks
                  ..moveTo(bx - dy * a, by + dx * a)
                  ..lineTo(bx + dx * a, by + dy * a)
                  ..lineTo(bx + dy * a, by - dx * a);
              });
            } else {
              _along(pts, n, 16, 8, chevron);
            }
          }
        }
        if (zoom >= 12.5) {
          stations
            ..add(pts[0])
            ..add(pts[1])
            ..add(pts[2 * n - 2])
            ..add(pts[2 * n - 1]);
        }
      } else if (w.isArea) {
        if (zoom < 11 || shut) continue;
        final path = areas[w.rank] ??= Path();
        _polyline(path, pts, n);
        path.close();
      } else {
        if (shut && !w.freeride) {
          // Not for today: the colour faded and barred, so it still says
          // which piste it is and plainly that it is shut.
          _polyline(closedLines[w.rank] ??= Path(), pts, n);
          _polyline(closedCasing, pts, n);
          _dashed(closedBars, pts, n, 4.5, 4.5);
          continue;
        }
        final path = lines[w.rank] ??= Path();
        // Ski routes (marked, not groomed) are dotted: round caps turn the
        // tiny dashes into dots.
        // They get no casing and no arrows either: they are the quietest
        // lines on the map, not the loudest.
        if (w.freeride) {
          _dashed(path, pts, n, 0.5, width * 1.9);
          continue;
        }
        _polyline(path, pts, n);
        _polyline(w.rank == 4 ? advancedCasing : casing, pts, n);
        if (showArrows) {
          final a = width * 0.5 + 1.2;
          _along(pts, n, 120, 60, (x, y, dx, dy) {
            // A chevron pointing down the piste (ways are drawn top to bottom).
            arrows
              ..moveTo(x - dx * a - dy * a, y - dy * a + dx * a)
              ..lineTo(x + dx * a * 0.4, y + dy * a * 0.4)
              ..lineTo(x - dx * a + dy * a, y - dy * a - dx * a);
          });
        }
      }
    }

    Color f(Color c, [double a = 1]) => c.withValues(alpha: c.a * a * fade);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    // Groomed surfaces: a wash of the piste colour under everything.
    final fill = Paint()..style = PaintingStyle.fill;
    for (int rank = 0; rank < 6; rank++) {
      final path = areas[rank];
      if (path == null) continue;
      canvas.drawPath(path, fill..color = f(_rankColor(rank), palette.dark ? 0.30 : 0.26));
    }

    final casingWidth = width + (zoom < 12 ? 1.2 : 2.2);
    if (anyClosed) {
      // Under the open ones: where a shut piste meets an open one, the open
      // one is what shows.
      stroke.strokeCap = StrokeCap.butt;
      canvas.drawPath(
          closedCasing,
          stroke
            ..strokeWidth = casingWidth
            ..color = f(palette.pisteCasing, 0.6));
      for (int rank = 0; rank < 6; rank++) {
        final path = closedLines[rank];
        if (path == null) continue;
        canvas.drawPath(
            path,
            stroke
              ..strokeWidth = width
              ..color = f(rank == 4 && palette.dark ? palette.advancedCasing : _rankColor(rank), 0.5));
      }
      canvas.drawPath(
          closedBars,
          stroke
            ..strokeWidth = width + 0.6
            ..color = f(palette.background, 0.85));
      stroke.strokeCap = StrokeCap.round;
    }
    canvas.drawPath(
        casing,
        stroke
          ..strokeWidth = casingWidth
          ..color = f(palette.pisteCasing));
    for (final rank in const [0, 1, 2, 3, 5]) {
      final path = lines[rank];
      if (path == null) continue;
      canvas.drawPath(
          path,
          stroke
            ..strokeWidth = rank == 5 ? width * 0.8 : width
            ..color = f(_rankColor(rank), rank == 5 ? 0.9 : 1));
    }
    if (lines[4] != null) {
      canvas.drawPath(
          advancedCasing,
          stroke
            ..strokeWidth = casingWidth
            ..color = f(palette.advancedCasing));
      canvas.drawPath(
          lines[4]!,
          stroke
            ..strokeWidth = width
            ..color = f(palette.advanced));
    }
    if (showArrows) {
      canvas.drawPath(
          arrows,
          stroke
            ..strokeWidth = math.max(1.1, width * 0.26)
            ..color = f(Colors.white, 0.9));
    }

    // Lifts over the pistes they cross.
    stroke.strokeCap = StrokeCap.butt;
    if (anyClosed) {
      canvas.drawPath(
          closedLifts,
          stroke
            ..strokeWidth = liftWidth
            ..color = f(palette.lift, 0.38));
    }
    canvas.drawPath(
        liftLine,
        stroke
          ..strokeWidth = liftWidth + 2
          ..color = f(palette.liftCasing, 0.8));
    canvas.drawPath(
        liftLine,
        stroke
          ..strokeWidth = liftWidth
          ..color = f(palette.lift));
    if (showLiftDetail) {
      canvas.drawPath(
          liftTicks,
          stroke
            ..strokeWidth = math.max(1.2, liftWidth * 0.8)
            ..color = f(palette.lift));
      canvas.drawPath(liftCabins, fill..color = f(palette.lift));
    }
    if (stations.isNotEmpty) {
      final r = _stationRadius(zoom);
      final ring = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.2, r * 0.45)
        ..color = f(palette.lift);
      fill.color = f(palette.liftCasing);
      for (int i = 0; i < stations.length; i += 2) {
        final c = Offset(stations[i], stations[i + 1]);
        canvas.drawCircle(c, r, fill);
        canvas.drawCircle(c, r, ring);
      }
    }
  }

  Color _rankColor(int rank) => switch (rank) {
        1 => palette.novice,
        2 => palette.easy,
        3 => palette.intermediate,
        4 => palette.advanced,
        5 => palette.expert,
        _ => palette.unknown,
      };

  static double _stationRadius(double zoom) => (1.6 + (zoom - 12.5) * 0.75).clamp(1.6, 4.6);

  @override
  bool shouldRepaint(PistePainter old) =>
      old.zoom != zoom ||
      old.origin != origin ||
      old.size != size ||
      old.dim != dim ||
      !identical(old.closed, closed) ||
      !identical(old.scene, scene) ||
      !identical(old.palette, palette);
}

/// Reused scratch space for projected points (one frame, one way at a time).
class _Buffer {
  Float64List _data = Float64List(512);
  Float64List take(int points) {
    if (_data.length < points * 2) _data = Float64List(points * 2);
    return _data;
  }
}

void _polyline(Path path, Float64List pts, int n) {
  path.moveTo(pts[0], pts[1]);
  for (int i = 1; i < n; i++) {
    path.lineTo(pts[2 * i], pts[2 * i + 1]);
  }
}

/// Dashes of [on] pixels with [off] gaps along the polyline.
void _dashed(Path path, Float64List pts, int n, double on, double off) {
  bool drawing = true;
  double left = on;
  for (int i = 1; i < n; i++) {
    double x = pts[2 * i - 2], y = pts[2 * i - 1];
    final x1 = pts[2 * i], y1 = pts[2 * i + 1];
    double d = math.sqrt((x1 - x) * (x1 - x) + (y1 - y) * (y1 - y));
    if (d == 0) continue;
    final ux = (x1 - x) / d, uy = (y1 - y) / d;
    if (drawing) path.moveTo(x, y);
    while (d > left) {
      x += ux * left;
      y += uy * left;
      d -= left;
      if (drawing) {
        path.lineTo(x, y);
      } else {
        path.moveTo(x, y);
      }
      drawing = !drawing;
      left = drawing ? on : off;
    }
    left -= d;
    if (drawing) path.lineTo(x1, y1);
  }
}

/// Calls [mark] every [every] pixels along the polyline (first at [first])
/// with the position and the unit direction there.
void _along(Float64List pts, int n, double every, double first,
    void Function(double x, double y, double dx, double dy) mark) {
  double next = first;
  for (int i = 1; i < n; i++) {
    final x0 = pts[2 * i - 2], y0 = pts[2 * i - 1];
    final x1 = pts[2 * i], y1 = pts[2 * i + 1];
    final d = math.sqrt((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0));
    if (d == 0) continue;
    final ux = (x1 - x0) / d, uy = (y1 - y0) / d;
    while (next <= d) {
      mark(x0 + ux * next, y0 + uy * next, ux, uy);
      next += every;
    }
    next -= d;
  }
}

/// Laid-out label text, kept between frames: laying out text is the costly
/// part of drawing a name, and names do not change.
class _LabelText {
  final TextPainter halo, fill;
  _LabelText(this.halo, this.fill);

  static final Map<String, _LabelText> _cache = {};
  static const _base = TextStyle(fontSize: 11.5, height: 1.15, fontWeight: FontWeight.w700, letterSpacing: 0.1);
  static const _liftBase = TextStyle(fontSize: 11.5, height: 1.15, fontWeight: FontWeight.w800, letterSpacing: 0.3);

  static TextPainter _layout(String text, TextStyle style) =>
      TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, maxLines: 1)..layout();

  // Names repeat (a piste is many ways) and are measured again at every zoom
  // level labels are placed for.
  static final Map<String, double> _widths = {};

  static double measure(String text, bool lift, [String? family]) {
    final key = '$lift|$family|$text';
    final hit = _widths[key];
    if (hit != null) return hit;
    if (_widths.length > 4000) _widths.clear();
    final painter = _layout(text, (lift ? _liftBase : _base).copyWith(fontFamily: family));
    final width = painter.width;
    painter.dispose();
    return _widths[key] = width;
  }

  static _LabelText of(String text, bool lift, Color color, Color halo, String? family) {
    final key = '$lift|${color.toARGB32()}|${halo.toARGB32()}|$family|$text';
    final hit = _cache[key];
    if (hit != null) return hit;
    if (_cache.length > 800) _cache.clear();
    final base = (lift ? _liftBase : _base).copyWith(fontFamily: family);
    return _cache[key] = _LabelText(
      _layout(
          text,
          base.copyWith(
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3.2
              ..strokeJoin = StrokeJoin.round
              ..color = halo,
          )),
      _layout(text, base.copyWith(color: color)),
    );
  }
}

class PisteLabelPainter extends CustomPainter {
  final PisteScene scene;
  final MapPalette palette;
  final double zoom;
  final Offset origin;
  final Size size;

  /// The app's text font (the engine default when null).
  final String? fontFamily;
  PisteLabelPainter(this.scene, this.palette, this.zoom, this.origin, this.size, {this.fontFamily, this.rotationRad = 0, this.stars = const {}, this.closed = const {}});

  final Map<int, int> stars;
  final Set<int> closed;

  /// How far the map is turned: a name that would read upside down is flipped.
  final double rotationRad;

  static const double textHeight = 13.5;
  int drawn = 0;

  @override
  void paint(Canvas canvas, Size _) {
    drawn = 0;
    final z = zoom.floor().clamp(0, 18);
    final labels = scene.labels(z, (text, lift) => _LabelText.measure(text, lift, fontFamily), height: textHeight);
    if (labels.isEmpty) return;
    final scale = worldScale(zoom);
    final side = pisteLineWidth(zoom) / 2 + textHeight / 2 + 1.5;
    final turnCos = math.cos(rotationRad), turnSin = math.sin(rotationRad);
    for (final l in labels) {
      final x = l.x * scale - origin.dx + l.nx * side;
      final y = l.y * scale - origin.dy + l.ny * side;
      final reach = l.width / 2 + 8;
      if (x < -reach || y < -reach || x > size.width + reach || y > size.height + reach) continue;
      final lift = l.way.isLift;
      final colour = lift ? palette.liftLabel : palette.pisteLabel(l.way.way.detail);
      final text = _LabelText.of(
        l.text,
        lift,
        closed.isNotEmpty && closed.contains(l.way.way.id) ? colour.withValues(alpha: 0.5) : colour,
        palette.labelHalo,
        fontFamily,
      );
      drawn++;
      canvas.save();
      canvas.translate(x, y);
      final flip = l.cos * turnCos - l.sin * turnSin < -1e-6;
      canvas.transform(flip ? _rotation(-l.cos, -l.sin) : _rotation(l.cos, l.sin));
      final o = Offset(-text.fill.width / 2, -text.fill.height / 2);
      text.halo.paint(canvas, o);
      text.fill.paint(canvas, o);
      final given = stars.isEmpty ? null : stars[l.way.way.id];
      if (given != null) {
        for (int i = 0; i < given; i++) {
          final c = Offset(text.fill.width / 2 + 8 + i * 9.0, 0);
          canvas.drawPath(_star(c, 5.6), _starHalo..color = palette.labelHalo);
          canvas.drawPath(_star(c, 4.2), _starFill);
        }
      }
      canvas.restore();
    }
  }

  static final Paint _starFill = Paint()..color = const Color(0xFFFFC53D);
  static final Paint _starHalo = Paint();

  static Path _star(Offset c, double r) {
    final path = Path();
    for (int i = 0; i < 10; i++) {
      final a = -math.pi / 2 + i * math.pi / 5;
      final d = i.isEven ? r : r * 0.45;
      final x = c.dx + math.cos(a) * d, y = c.dy + math.sin(a) * d;
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    return path..close();
  }

  static Float64List _rotation(double cos, double sin) => Float64List(16)
    ..[0] = cos
    ..[1] = sin
    ..[4] = -sin
    ..[5] = cos
    ..[10] = 1
    ..[15] = 1;

  @override
  bool shouldRepaint(PisteLabelPainter old) =>
      old.zoom != zoom ||
      old.origin != origin ||
      old.rotationRad != rotationRad ||
      !identical(old.stars, stars) ||
      !identical(old.closed, closed) ||
      old.size != size ||
      !identical(old.scene, scene) ||
      !identical(old.palette, palette);
}

/// Exposed for tests and benchmarks.
double measureLabel(String text, {bool lift = false}) => _LabelText.measure(text, lift);

/// A flat picture of the piste layers, for benchmarks.
ui.Picture recordPistes(PisteScene scene, MapPalette palette, double zoom, Offset origin, Size size) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  PistePainter(scene, palette, zoom, origin, size, 0).paint(canvas, size);
  PisteLabelPainter(scene, palette, zoom, origin, size).paint(canvas, size);
  return recorder.endRecording();
}

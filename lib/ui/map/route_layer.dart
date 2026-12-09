import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';

import '../../core/geo.dart';
import '../../core/route_guide.dart';
import '../../core/tile_math.dart';
import '../design/tokens.dart';
import 'geometry.dart';
import 'map_style.dart';

/// A route of directions on the map: a violet line in a white casing that is
/// neither a piste colour nor on my track's speed scale. Pistes solid, lifts
/// dashed, walks dotted; behind me (while guiding) in grey.

/// The route's own colour on [palette].
Color routeColor(MapPalette palette) => palette.dark ? routeInk : const Color(0xFF6A2EE8);

/// The route's colour on the dark panels over the map, whatever the map style:
/// light enough to read as text, and black reads on it.
const Color routeInk = AppColors.route;

/// Width of the route's core at [zoom], logical pixels.
double routeWidth(double zoom) => (4.6 + (zoom - 12) * 0.7).clamp(4.6, 8.0);

/// Legs projected once per route: world x,y (zoom 0) per point.
class _Projected {
  final List<Float64List> legs;
  final List<int> kinds; // 0 piste, 1 lift, 2 walk
  final Float64List line; // the whole way, for "behind me"
  final Float64List cum;
  _Projected(this.legs, this.kinds, this.line, this.cum);

  static final Expando<_Projected> _cache = Expando();

  static _Projected of(PlannedRoute r) => _cache[r] ??= _build(r);

  static _Projected _build(PlannedRoute r) {
    final legs = <Float64List>[];
    final kinds = <int>[];
    for (final l in r.route.legs) {
      final p = l.path;
      if (p.length < 4) continue;
      final xy = Float64List(p.length);
      for (var i = 0; i + 1 < p.length; i += 2) {
        xy[i] = mercatorX(p[i + 1]);
        xy[i + 1] = mercatorY(p[i]);
      }
      legs.add(xy);
      kinds.add(switch (l.kind) {
        LegKind.piste => 0,
        LegKind.lift || LegKind.liftDown => 1,
        LegKind.walk => 2,
      });
    }
    final n = r.pointCount;
    final line = Float64List(n * 2);
    final cum = Float64List(n);
    for (var i = 0; i < n; i++) {
      final p = r.pointAt(i);
      line[2 * i] = mercatorX(p.lon);
      line[2 * i + 1] = mercatorY(p.lat);
      if (i > 0) {
        final a = r.pointAt(i - 1);
        final dy = (p.lat - a.lat) * metresPerDegree, dx = (p.lon - a.lon) * metresPerDegree * math.cos(a.lat * math.pi / 180);
        cum[i] = cum[i - 1] + math.sqrt(dx * dx + dy * dy);
      }
    }
    return _Projected(legs, kinds, line, cum);
  }
}

class RouteLayer extends StatelessWidget {
  final PlannedRoute route;
  final MapPalette palette;

  /// A step to show off (tapped in the list).
  final int? focusStep;

  /// While guiding: metres along already behind me.
  final double? doneM;
  const RouteLayer({super.key, required this.route, required this.palette, this.focusStep, this.doneM});

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    return MobileLayerTransformer(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            size: camera.size,
            painter: RoutePainter(route, palette, camera.zoom, camera.pixelOrigin, focusStep: focusStep, doneM: doneM),
          ),
        ),
      ),
    );
  }
}

class RoutePainter extends CustomPainter {
  final PlannedRoute route;
  final MapPalette palette;
  final double zoom;
  final Offset origin;
  final int? focusStep;
  final double? doneM;
  RoutePainter(this.route, this.palette, this.zoom, this.origin, {this.focusStep, this.doneM});

  @override
  void paint(Canvas canvas, Size size) {
    final p = _Projected.of(route);
    final scale = worldScale(zoom);
    final ox = origin.dx, oy = origin.dy;
    Offset at(Float64List xy, int i) => Offset(xy[i] * scale - ox, xy[i + 1] * scale - oy);

    final solid = Path(), dashed = Path(), dotted = Path(), all = Path();
    for (var k = 0; k < p.legs.length; k++) {
      final xy = p.legs[k];
      final kind = p.kinds[k];
      if (kind == 2) {
        _dots(dotted, xy, scale, ox, oy, 9);
        continue;
      }
      final path = Path()..moveTo(at(xy, 0).dx, at(xy, 0).dy);
      for (var i = 2; i + 1 < xy.length; i += 2) {
        final o = at(xy, i);
        path.lineTo(o.dx, o.dy);
      }
      all.addPath(path, Offset.zero);
      if (kind == 0) {
        solid.addPath(path, Offset.zero);
      } else {
        _dashes(dashed, xy, scale, ox, oy, 11, 7);
      }
    }

    final w = routeWidth(zoom);
    final color = routeColor(palette);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // A step picked from the list: a soft halo under the line.
    final f = focusStep;
    if (f != null && f >= 0 && f < route.steps.length) {
      final halo = _stretch(p, route.stepStartM[f], route.stepEndM(f), scale, ox, oy);
      canvas.drawPath(
        halo,
        stroke
          ..strokeWidth = w + 20
          ..color = color.withValues(alpha: 0.28),
      );
      canvas.drawPath(
        halo,
        stroke
          ..strokeWidth = w + 11
          ..color = color.withValues(alpha: 0.45),
      );
    }

    // Shadow and casing under every kind; the walks only as dots.
    canvas.drawPath(
      all,
      stroke
        ..strokeWidth = w + 7
        ..color = const Color(0x66000000),
    );
    canvas.drawPath(
      dotted,
      stroke
        ..strokeWidth = w + 6
        ..color = const Color(0x66000000),
    );
    canvas.drawPath(
      all,
      stroke
        ..strokeWidth = w + 4
        ..color = Colors.white,
    );
    canvas.drawPath(
      dotted,
      stroke
        ..strokeWidth = w + 3.5
        ..color = Colors.white,
    );
    canvas.drawPath(
      solid,
      stroke
        ..strokeWidth = w
        ..color = color,
    );
    canvas.drawPath(
      dashed,
      stroke
        ..strokeCap = StrokeCap.butt
        ..strokeWidth = w
        ..color = color,
    );
    stroke.strokeCap = StrokeCap.round;
    canvas.drawPath(
      dotted,
      stroke
        ..strokeWidth = w * 0.9
        ..color = color,
    );

    // Behind me: grey, on its own casing.
    final done = doneM;
    if (done != null && done > 1) {
      final behind = _stretch(p, 0, done, scale, ox, oy);
      canvas.drawPath(
        behind,
        stroke
          ..strokeWidth = w + 4
          ..color = const Color(0xFF59616B),
      );
      canvas.drawPath(
        behind,
        stroke
          ..strokeWidth = w
          ..color = const Color(0xFFB5BDC6),
      );
    }
  }

  /// The way from [fromM] to [toM] metres along, as one path.
  Path _stretch(_Projected p, double fromM, double toM, double scale, double ox, double oy) {
    final path = Path();
    final cum = p.cum, xy = p.line;
    var started = false;
    for (var i = 0; i + 1 < cum.length; i++) {
      final a = cum[i], b = cum[i + 1];
      if (b < fromM || a > toM) continue;
      final len = b - a;
      final t0 = len <= 0 ? 0.0 : ((fromM - a) / len).clamp(0.0, 1.0);
      final t1 = len <= 0 ? 1.0 : ((toM - a) / len).clamp(0.0, 1.0);
      final x0 = xy[2 * i], y0 = xy[2 * i + 1], x1 = xy[2 * i + 2], y1 = xy[2 * i + 3];
      if (!started) {
        path.moveTo((x0 + (x1 - x0) * t0) * scale - ox, (y0 + (y1 - y0) * t0) * scale - oy);
        started = true;
      }
      path.lineTo((x0 + (x1 - x0) * t1) * scale - ox, (y0 + (y1 - y0) * t1) * scale - oy);
    }
    return path;
  }

  @override
  bool shouldRepaint(RoutePainter old) =>
      !identical(old.route, route) ||
      old.zoom != zoom ||
      old.origin != origin ||
      old.focusStep != focusStep ||
      old.doneM != doneM ||
      !identical(old.palette, palette);
}

/// Dots every [every] pixels along the line (zero-length strokes, drawn
/// round by the paint).
void _dots(Path path, Float64List xy, double scale, double ox, double oy, double every) {
  var left = 0.0;
  for (var i = 2; i + 1 < xy.length; i += 2) {
    var x = xy[i - 2] * scale - ox, y = xy[i - 1] * scale - oy;
    final x1 = xy[i] * scale - ox, y1 = xy[i + 1] * scale - oy;
    var d = math.sqrt((x1 - x) * (x1 - x) + (y1 - y) * (y1 - y));
    if (d == 0) continue;
    final ux = (x1 - x) / d, uy = (y1 - y) / d;
    while (d >= left) {
      x += ux * left;
      y += uy * left;
      d -= left;
      path
        ..moveTo(x, y)
        ..lineTo(x + 0.01, y);
      left = every;
    }
    left -= d;
  }
}

void _dashes(Path path, Float64List xy, double scale, double ox, double oy, double on, double off) {
  var drawing = true;
  var left = on;
  for (var i = 2; i + 1 < xy.length; i += 2) {
    var x = xy[i - 2] * scale - ox, y = xy[i - 1] * scale - oy;
    final x1 = xy[i] * scale - ox, y1 = xy[i + 1] * scale - oy;
    var d = math.sqrt((x1 - x) * (x1 - x) + (y1 - y) * (y1 - y));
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

/// Where the route starts: a white dot ringed in the route's colour.
class RouteStartMarker extends StatelessWidget {
  final Color color;
  const RouteStartMarker({super.key, required this.color});

  static const double size = 20;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: color, width: 5),
        boxShadow: const [BoxShadow(color: Color(0x99000000), blurRadius: 6, offset: Offset(0, 1))],
      ),
    );
  }
}

/// Where it ends (or a dropped pin): a pin whose tip is the place.
class RoutePin extends StatelessWidget {
  final Color color;
  final IconData icon;
  const RoutePin({super.key, required this.color, this.icon = Icons.flag_rounded});

  static const Size size = Size(40, 52);

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: size,
      painter: _PinPainter(color),
      child: SizedBox.fromSize(
        size: size,
        child: Align(
          alignment: const Alignment(0, -0.42),
          child: Icon(icon, size: 20, color: Colors.white),
        ),
      ),
    );
  }
}

class _PinPainter extends CustomPainter {
  final Color color;
  const _PinPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2 - 3;
    final c = Offset(size.width / 2, r + 3);
    final tip = Offset(size.width / 2, size.height - 1);
    // The two sides run from the tip to where they touch the circle.
    final phi = math.acos(r / (tip.dy - c.dy));
    final pin = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(c.dx + r * math.cos(math.pi / 2 - phi), c.dy + r * math.sin(math.pi / 2 - phi))
      ..arcTo(Rect.fromCircle(center: c, radius: r), math.pi / 2 - phi, -(2 * math.pi - 2 * phi), false)
      ..close();
    canvas.drawShadow(pin, Colors.black, 3, false);
    canvas.drawPath(pin, Paint()..color = Colors.white);
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.scale((r - 2.5) / r);
    canvas.translate(-c.dx, -c.dy);
    canvas.drawPath(pin, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PinPainter old) => old.color != color;
}

/// The start and end of [route] (or only a pin at [pin]) as markers that
/// stay upright when the map turns.
List<Marker> routeMarkers({PlannedRoute? route, LatLng? pin, required Color color}) {
  final out = <Marker>[];
  if (route != null && route.pointCount > 0) {
    final s = route.pointAt(0);
    out.add(
      Marker(
        point: LatLng(s.lat, s.lon),
        width: RouteStartMarker.size,
        height: RouteStartMarker.size,
        rotate: true,
        child: IgnorePointer(child: RouteStartMarker(color: color)),
      ),
    );
  }
  final end = pin ?? (route == null ? null : LatLng(route.toLat, route.toLon));
  if (end != null) {
    out.add(
      Marker(
        point: end,
        width: RoutePin.size.width,
        height: RoutePin.size.height,
        rotate: true,
        alignment: Alignment.topCenter,
        child: IgnorePointer(
          child: RoutePin(color: color, icon: route == null ? Icons.place_rounded : Icons.flag_rounded),
        ),
      ),
    );
  }
  return out;
}

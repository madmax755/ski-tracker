import 'dart:math' as math;
import 'dart:typed_data';

/// Shared line maths for the map layers. Positions are "world" coordinates:
/// Web-Mercator as a fraction of the whole world (see `mercatorX/Y`), so one
/// multiply by `256 * 2^zoom` gives map pixels at any zoom.

/// Map pixels per world unit at [zoom].
double worldScale(double zoom) => 256.0 * math.pow(2.0, zoom);

/// Douglas-Peucker over flat x,y pairs: the indexes of the points to keep so
/// that nothing moves by more than [tolerance]. Always keeps both ends.
Int32List simplifyIndices(Float64List xy, double tolerance, {int start = 0, int? end}) {
  final last = end ?? (xy.length ~/ 2 - 1);
  final n = last - start + 1;
  if (n <= 2 || tolerance <= 0) {
    return Int32List.fromList([for (int i = start; i <= last; i++) i]);
  }
  final keep = Uint8List(n);
  keep[0] = 1;
  keep[n - 1] = 1;
  final tol2 = tolerance * tolerance;
  final stack = <int>[start, last];
  while (stack.isNotEmpty) {
    final b = stack.removeLast(), a = stack.removeLast();
    if (b - a < 2) continue;
    final ax = xy[2 * a], ay = xy[2 * a + 1];
    final dx = xy[2 * b] - ax, dy = xy[2 * b + 1] - ay;
    final len2 = dx * dx + dy * dy;
    double worst = -1;
    int worstI = -1;
    for (int i = a + 1; i < b; i++) {
      final px = xy[2 * i] - ax, py = xy[2 * i + 1] - ay;
      double d2;
      if (len2 == 0) {
        d2 = px * px + py * py;
      } else {
        final t = ((px * dx + py * dy) / len2).clamp(0.0, 1.0);
        final ex = px - t * dx, ey = py - t * dy;
        d2 = ex * ex + ey * ey;
      }
      if (d2 > worst) {
        worst = d2;
        worstI = i;
      }
    }
    if (worst > tol2) {
      keep[worstI - start] = 1;
      stack
        ..add(a)
        ..add(worstI)
        ..add(worstI)
        ..add(b);
    }
  }
  int count = 0;
  for (int i = 0; i < n; i++) {
    count += keep[i];
  }
  final out = Int32List(count);
  for (int i = 0, k = 0; i < n; i++) {
    if (keep[i] == 1) out[k++] = start + i;
  }
  return out;
}

/// Squared distance from (px, py) to the segment a-b.
double distanceSqToSegment(double px, double py, double ax, double ay, double bx, double by) {
  final dx = bx - ax, dy = by - ay;
  final len2 = dx * dx + dy * dy;
  final t = len2 == 0 ? 0.0 : (((px - ax) * dx + (py - ay) * dy) / len2).clamp(0.0, 1.0);
  final ex = px - (ax + t * dx), ey = py - (ay + t * dy);
  return ex * ex + ey * ey;
}

/// Do two rotated rectangles overlap? Each is centre, half extents and the
/// direction of its long axis (cos, sin).
bool orientedBoxesOverlap(
  double ax, double ay, double ahw, double ahh, double ac, double as, //
  double bx, double by, double bhw, double bhh, double bc, double bs,
) {
  final dx = bx - ax, dy = by - ay;
  // Separating axis test on the four edge directions.
  bool separated(double ux, double uy) {
    final dist = (dx * ux + dy * uy).abs();
    final ra = ahw * (ac * ux + as * uy).abs() + ahh * (-as * ux + ac * uy).abs();
    final rb = bhw * (bc * ux + bs * uy).abs() + bhh * (-bs * ux + bc * uy).abs();
    return dist > ra + rb;
  }

  return !(separated(ac, as) || separated(-as, ac) || separated(bc, bs) || separated(-bs, bc));
}

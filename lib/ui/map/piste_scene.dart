import 'dart:math' as math;
import 'dart:typed_data';

import '../../core/pistes.dart';
import '../../core/tile_math.dart';
import 'geometry.dart';

/// One piste or lift prepared for drawing: projected once, simplified per zoom
/// on demand.
class SceneWay {
  final MapWay way;

  /// World x,y pairs (see geometry.dart).
  final Float64List xy;
  final double minX, minY, maxX, maxY;

  /// Length along the line in world units.
  final double length;
  final bool isArea;
  final bool isLift;

  /// A piste's difficulty; null for a lift, or when the map does not say.
  final Difficulty? difficulty;

  /// How a lift carries people; null for a piste.
  final LiftClass? lift;

  SceneWay._(this.way, this.xy, this.minX, this.minY, this.maxX, this.maxY, this.length)
      : isArea = way.isArea,
        isLift = way is Lift,
        difficulty = switch (way) { Piste(:final difficulty) => difficulty, Lift() => null },
        lift = switch (way) { Lift(:final type) => type.liftClass, Piste() => null };

  /// Difficulty rank 0..5 for pistes (0 for lifts).
  int get rank => difficultyRank(difficulty);
  bool get freeride => difficulty == Difficulty.freeride;

  factory SceneWay(MapWay way) {
    final n = way.pointCount;
    final xy = Float64List(n * 2);
    double minX = double.infinity, minY = double.infinity, maxX = -double.infinity, maxY = -double.infinity;
    double length = 0;
    for (int i = 0; i < n; i++) {
      final x = mercatorX(way.coords[2 * i + 1]), y = mercatorY(way.coords[2 * i]);
      xy[2 * i] = x;
      xy[2 * i + 1] = y;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
      if (i > 0) {
        final dx = x - xy[2 * i - 2], dy = y - xy[2 * i - 1];
        length += math.sqrt(dx * dx + dy * dy);
      }
    }
    return SceneWay._(way, xy, minX, minY, maxX, maxY, length);
  }

  static const int _maxLod = 17;
  final List<Int32List?> _lods = List.filled(_maxLod + 1, null);

  /// Indexes into [xy] of the points worth drawing at integer zoom [z]
  /// (nothing moves by more than about half a pixel).
  Int32List lod(int z) {
    final zi = z.clamp(0, _maxLod);
    return _lods[zi] ??= simplifyIndices(xy, zi >= _maxLod ? 0 : 0.6 / worldScale(zi.toDouble()));
  }
}

/// A name placed on the map.
class SceneLabel {
  final SceneWay way;
  final String text;

  /// Point on the line (world) the label belongs to.
  final double x, y;

  /// Direction of the text (unit vector, left to right) and which side of the
  /// line it sits on (unit normal, pointing up the screen where possible).
  final double cos, sin;
  final double nx, ny;

  /// Text width in pixels, as measured when placing.
  final double width;
  const SceneLabel(this.way, this.text, this.x, this.y, this.cos, this.sin, this.nx, this.ny, this.width);
}

/// Every piste and lift of the downloaded regions, ready for the map layer:
/// a grid to find what is on screen, per-zoom simplification, and name labels
/// placed once per zoom level so they do not jump around while panning.
class PisteScene {
  final List<SceneWay> ways;

  // z13 tiles: about 3.5 km in the Alps, a handful per screen at resort zooms.
  static const int _gridZoom = 13;
  static const int _gridN = 1 << _gridZoom;
  final Map<int, List<int>> _grid = {};

  PisteScene(List<MapWay> source) : ways = [for (final w in source) if (w.pointCount >= 2) SceneWay(w)] {
    for (int i = 0; i < ways.length; i++) {
      final w = ways[i];
      final c0 = (w.minX * _gridN).floor(), c1 = (w.maxX * _gridN).floor();
      final r0 = (w.minY * _gridN).floor(), r1 = (w.maxY * _gridN).floor();
      // A way spanning half a country is bad data, not a piste.
      if (c1 - c0 > 64 || r1 - r0 > 64) continue;
      for (int r = r0; r <= r1; r++) {
        for (int c = c0; c <= c1; c++) {
          (_grid[r * _gridN + c] ??= []).add(i);
        }
      }
    }
  }

  static final Expando<PisteScene> _scenes = Expando();

  /// The scene for an index, built on first use and kept with it.
  static PisteScene of(PisteIndex index) => _scenes[index] ??= PisteScene(index.ways);

  Uint32List _stamp = Uint32List(0);
  int _stampNo = 0;

  /// Ways whose box touches the world rectangle, in a stable order.
  List<SceneWay> query(double minX, double minY, double maxX, double maxY) {
    final out = <SceneWay>[];
    final c0 = (minX * _gridN).floor(), c1 = (maxX * _gridN).floor();
    final r0 = (minY * _gridN).floor(), r1 = (maxY * _gridN).floor();
    bool hit(SceneWay w) => w.maxX >= minX && w.minX <= maxX && w.maxY >= minY && w.minY <= maxY;
    if ((c1 - c0 + 1) * (r1 - r0 + 1) > 2048) {
      // Zoomed far out: looking at every way is cheaper than walking the grid.
      for (final w in ways) {
        if (hit(w)) out.add(w);
      }
      return out;
    }
    if (_stamp.length != ways.length) _stamp = Uint32List(ways.length);
    final stampNo = ++_stampNo;
    final found = <int>[];
    for (int r = r0; r <= r1; r++) {
      for (int c = c0; c <= c1; c++) {
        final cell = _grid[r * _gridN + c];
        if (cell == null) continue;
        for (final i in cell) {
          if (_stamp[i] == stampNo) continue;
          _stamp[i] = stampNo;
          if (hit(ways[i])) found.add(i);
        }
      }
    }
    found.sort();
    for (final i in found) {
      out.add(ways[i]);
    }
    return out;
  }

  /// Lowest zoom at which names appear.
  static const int liftLabelZoom = 13;
  static const int pisteLabelZoom = 13;

  final Map<int, List<SceneLabel>> _labels = {};

  /// Names for integer zoom [z]. [measure] gives the width of a name in
  /// pixels; [height] is the text height. Computed once per zoom.
  List<SceneLabel> labels(int z, double Function(String text, bool lift) measure, {double height = 14}) =>
      _labels[z] ??= _placeLabels(z, measure, height);

  List<SceneLabel> _placeLabels(int z, double Function(String, bool) measure, double height) {
    if (z < liftLabelZoom) return const [];
    final scale = worldScale(z.toDouble());
    final candidates = <SceneWay>[
      for (final w in ways)
        if (w.way.name.isNotEmpty && !w.isArea && (w.isLift || z >= pisteLabelZoom)) w,
    ];
    // Lifts are how people find their way; then the longest pistes.
    int klass(SceneWay w) => switch (w.lift) {
          LiftClass.cabin => 0,
          LiftClass.chair => 1,
          LiftClass.surface => 2,
          null => 3,
        };
    candidates.sort((a, b) {
      final k = klass(a).compareTo(klass(b));
      return k != 0 ? k : b.length.compareTo(a.length);
    });

    final placed = <_Box>[];
    final grid = <int, List<int>>{};
    const cell = 128.0;
    final byName = <String, List<_Box>>{};
    final out = <SceneLabel>[];

    for (final w in candidates) {
      final text = w.way.name;
      final width = measure(text, w.isLift);
      final lengthPx = w.length * scale;
      // The name has to fit along the line (lifts are straight: a little
      // overhang is fine).
      if (lengthPx < width * (w.isLift ? 0.8 : 0.95)) continue;
      final hw = width / 2 + 4, hh = height / 2 + 2;
      // The label is drawn beside the line: its box centre is off the line.
      final side = _lineWidthFor(z) / 2 + height / 2 + 2;
      for (final fraction in const [0.5, 0.38, 0.62, 0.26, 0.74, 0.14, 0.86, 0.2, 0.8, 0.44, 0.56]) {
        final spot = _spot(w, fraction * w.length, width / scale, scale, tolerance: w.isLift ? 20 : 9);
        if (spot == null) continue;
        final cx = spot.x * scale + spot.nx * side, cy = spot.y * scale + spot.ny * side;
        // The same name again only a good way further on.
        final same = byName['${w.isLift}:$text'];
        if (same != null && same.any((b) => (b.x - cx).abs() < 300 && (b.y - cy).abs() < 300)) continue;
        final box = _Box(cx, cy, hw, hh, spot.cos, spot.sin);
        final r = math.sqrt(hw * hw + hh * hh);
        final gx0 = ((cx - r) / cell).floor(), gx1 = ((cx + r) / cell).floor();
        final gy0 = ((cy - r) / cell).floor(), gy1 = ((cy + r) / cell).floor();
        bool clash = false;
        for (int gy = gy0; gy <= gy1 && !clash; gy++) {
          for (int gx = gx0; gx <= gx1 && !clash; gx++) {
            for (final i in grid[gy * 0x100000 + gx] ?? const <int>[]) {
              final o = placed[i];
              if (orientedBoxesOverlap(cx, cy, hw, hh, box.cos, box.sin, o.x, o.y, o.hw, o.hh, o.cos, o.sin)) {
                clash = true;
                break;
              }
            }
          }
        }
        if (clash) continue;
        final index = placed.length;
        placed.add(box);
        for (int gy = gy0; gy <= gy1; gy++) {
          for (int gx = gx0; gx <= gx1; gx++) {
            (grid[gy * 0x100000 + gx] ??= []).add(index);
          }
        }
        (byName['${w.isLift}:$text'] ??= []).add(box);
        out.add(SceneLabel(w, text, spot.x, spot.y, spot.cos, spot.sin, spot.nx, spot.ny, width));
        break;
      }
    }
    return out;
  }

  /// Where a text of [span] world units fits along [w] centred at [along]:
  /// the chord under it, if the line stays within [tolerance] pixels of it.
  static ({double x, double y, double cos, double sin, double nx, double ny})? _spot(
      SceneWay w, double along, double span, double scale,
      {required double tolerance}) {
    final from = math.max(0.0, along - span / 2), to = math.min(w.length, along + span / 2);
    if (to <= from) return null;
    final xy = w.xy;
    final n = xy.length ~/ 2;
    double walked = 0;
    double? ax, ay, bx, by;
    int ia = 0, ib = 0;
    for (int i = 1; i < n; i++) {
      final x0 = xy[2 * i - 2], y0 = xy[2 * i - 1], x1 = xy[2 * i], y1 = xy[2 * i + 1];
      final d = math.sqrt((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0));
      if (ax == null && walked + d >= from) {
        final t = d == 0 ? 0.0 : (from - walked) / d;
        ax = x0 + (x1 - x0) * t;
        ay = y0 + (y1 - y0) * t;
        ia = i;
      }
      if (walked + d >= to) {
        final t = d == 0 ? 0.0 : (to - walked) / d;
        bx = x0 + (x1 - x0) * t;
        by = y0 + (y1 - y0) * t;
        ib = i;
        break;
      }
      walked += d;
    }
    if (ax == null || ay == null || bx == null || by == null) return null;
    final dx = bx - ax, dy = by - ay;
    final chord = math.sqrt(dx * dx + dy * dy);
    // A hairpin: the ends of the stretch are close together.
    if (chord < (to - from) * 0.8) return null;
    final tol = tolerance / scale;
    for (int i = ia; i < ib; i++) {
      if (distanceSqToSegment(xy[2 * i], xy[2 * i + 1], ax, ay, bx, by) > tol * tol) return null;
    }
    double cos = dx / chord, sin = dy / chord;
    // Keep the text upright (reading left to right).
    if (cos < 0) {
      cos = -cos;
      sin = -sin;
    }
    // Normal pointing up the screen (y grows downwards).
    return (x: (ax + bx) / 2, y: (ay + by) / 2, cos: cos, sin: sin, nx: sin, ny: -cos);
  }

  /// Piste line width in pixels at a zoom (the layer draws with the same).
  static double _lineWidthFor(int z) => pisteLineWidth(z + 0.5);
}

class _Box {
  final double x, y, hw, hh, cos, sin;
  const _Box(this.x, this.y, this.hw, this.hh, this.cos, this.sin);
}

/// Width of a piste line in logical pixels at [zoom].
double pisteLineWidth(double zoom) => _ramp(zoom, const [10, 1.1, 12, 1.7, 13, 2.3, 14, 3.0, 15, 3.9, 16, 4.8, 18, 6.5]);

/// Width of a lift line in logical pixels at [zoom].
double liftLineWidth(double zoom) => _ramp(zoom, const [10, 0.8, 12, 1.2, 14, 1.7, 16, 2.3, 18, 3.0]);

/// Piecewise-linear value over zoom from (zoom, value) pairs.
double _ramp(double zoom, List<double> stops) {
  if (zoom <= stops[0]) return stops[1];
  for (int i = 2; i < stops.length; i += 2) {
    if (zoom <= stops[i]) {
      final t = (zoom - stops[i - 2]) / (stops[i] - stops[i - 2]);
      return stops[i - 1] + (stops[i + 1] - stops[i - 1]) * t;
    }
  }
  return stops.last;
}

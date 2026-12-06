import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';

import '../../core/motion_classifier.dart';
import '../../core/tile_math.dart';
import '../theme.dart';
import 'geometry.dart';
import 'map_style.dart';

/// Number of colours the speed scale is drawn with. Neighbouring steps are
/// indistinguishable by eye, so the track reads as a continuous gradient while
/// the whole day still needs only this many draw calls.
const int speedLevels = 32;

/// A run or lift of my track prepared for drawing: projected once, simplified
/// per zoom on demand. Segments never change once built (the live analysis
/// keeps the finished ones), so this is cached with the [Segment].
class SegmentGeometry {
  /// World x,y pairs, one per recorded fix of the segment.
  final Float64List xy;
  final double minX, minY, maxX, maxY;

  /// Running sum of the speeds (m/s), for the mean over any stretch.
  final Float64List _speedSum;

  /// Index (within the segment) of the fastest fix.
  final int fastest;

  SegmentGeometry._(this.xy, this.minX, this.minY, this.maxX, this.maxY, this._speedSum, this.fastest);

  factory SegmentGeometry(TrackAnalysis a, Segment seg) {
    final n = math.max(0, seg.endIndex - seg.startIndex + 1);
    final xy = Float64List(n * 2);
    final sum = Float64List(n + 1);
    double minX = double.infinity, minY = double.infinity, maxX = -double.infinity, maxY = -double.infinity;
    int fastest = 0;
    double top = -1;
    for (int i = 0; i < n; i++) {
      final p = a.points[seg.startIndex + i];
      final x = mercatorX(p.lon), y = mercatorY(p.lat);
      xy[2 * i] = x;
      xy[2 * i + 1] = y;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
      final v = a.speed[seg.startIndex + i];
      sum[i + 1] = sum[i] + v;
      if (v > top) {
        top = v;
        fastest = i;
      }
    }
    return SegmentGeometry._(xy, minX, minY, maxX, maxY, sum, fastest);
  }

  static final Expando<SegmentGeometry> _cache = Expando();

  static SegmentGeometry of(TrackAnalysis a, Segment seg) => _cache[seg] ??= SegmentGeometry(a, seg);

  int get pointCount => xy.length ~/ 2;

  static const int _maxLod = 18;
  final List<Int32List?> _lods = List.filled(_maxLod + 1, null);

  /// Indexes of the fixes worth drawing at integer zoom [z]. GPS jitter of a
  /// metre or two is far below a pixel at resort zooms, so a 20,000-fix day
  /// draws as a few thousand points.
  Int32List lod(int z) {
    final zi = z.clamp(0, _maxLod);
    return _lods[zi] ??= simplifyIndices(xy, 0.5 / worldScale(zi.toDouble()));
  }

  /// Speed level (0..[speedLevels]-1) of the stretch between fixes [i] and [j].
  int level(int i, int j) {
    final mean = j > i ? (_speedSum[j + 1] - _speedSum[i]) / (j - i + 1) : _speedSum[i + 1] - _speedSum[i];
    return ((mean / speedScaleMax).clamp(0.0, 1.0) * (speedLevels - 1)).round();
  }

  LatLng latLng(int i) => LatLng(latFromMercatorY(xy[2 * i + 1]), lonFromMercatorX(xy[2 * i]));

  LatLngBounds get bounds => LatLngBounds(
        LatLng(latFromMercatorY(maxY), lonFromMercatorX(minX)),
        LatLng(latFromMercatorY(minY), lonFromMercatorX(maxX)),
      );
}

/// The colours of the speed scale, one per level.
final List<Color> speedLevelColors = [
  for (int i = 0; i < speedLevels; i++) speedColor(i / (speedLevels - 1) * speedScaleMax),
];

/// What stays the same about a run or lift from one analysis to the next.
/// While recording, the end of the day is classified afresh every few seconds
/// and comes back as new [Segment] objects, so "the run I tapped" cannot be
/// remembered as an object.
typedef SegmentKey = ({SegmentType type, int startTime, int endTime});

SegmentKey segmentKey(Segment s) => (type: s.type, startTime: s.startTime, endTime: s.endTime);

/// Whether [a] and [b] are the same stretch of the day: the same kind of
/// thing at the same time. (A run in progress grows, and its start can shift
/// by a fix or two, so the times only have to overlap.)
bool sameSegment(Segment a, Segment b) =>
    identical(a, b) || (a.type == b.type && a.startTime < b.endTime && b.startTime < a.endTime);

/// The segment of [analyses] that [key] stands for now, if it is still there.
Segment? resolveSegment(List<TrackAnalysis> analyses, SegmentKey key) {
  Segment? best;
  int bestOverlap = 0;
  for (final a in analyses) {
    for (final s in a.segments) {
      if (s.type != key.type) continue;
      if (s.startTime == key.startTime) return s;
      final overlap = math.min<int>(s.endTime, key.endTime) - math.max<int>(s.startTime, key.startTime);
      if (overlap > bestOverlap) {
        best = s;
        bestOverlap = overlap;
      }
    }
  }
  return best;
}

/// The run being skied right now: the newest run or lift of the newest
/// recording, unless the day has moved on to something else.
Segment? currentSegment(List<TrackAnalysis> analyses) {
  if (analyses.isEmpty) return null;
  for (final s in analyses.last.segments.reversed) {
    if (s.type != SegmentType.idle) return s;
  }
  return null;
}

/// The run or lift of the track nearest to [point] (pixels relative to the
/// map's top-left), if one passes within [radius] pixels.
Segment? hitTestTrack(List<TrackAnalysis> analyses, double zoom, Offset origin, Offset point, {double radius = 22}) {
  final scale = worldScale(zoom);
  final wx = (point.dx + origin.dx) / scale, wy = (point.dy + origin.dy) / scale;
  final r = radius / scale;
  Segment? best;
  double bestD = r * r;
  final z = zoom.floor();
  for (final a in analyses) {
    for (final seg in a.segments) {
      if (seg.type == SegmentType.idle || seg.endIndex <= seg.startIndex) continue;
      final g = SegmentGeometry.of(a, seg);
      if (wx < g.minX - r || wx > g.maxX + r || wy < g.minY - r || wy > g.maxY + r) continue;
      final idx = g.lod(z);
      for (int k = 1; k < idx.length; k++) {
        final i = idx[k - 1] * 2, j = idx[k] * 2;
        final d = distanceSqToSegment(wx, wy, g.xy[i], g.xy[i + 1], g.xy[j], g.xy[j + 1]);
        // On a tie the later segment wins: it is drawn on top.
        if (d <= bestD) {
          bestD = d;
          best = seg;
        }
      }
    }
  }
  return best;
}

/// Geometry of [seg], wherever in [analyses] it lives.
SegmentGeometry? geometryOf(List<TrackAnalysis> analyses, Segment seg) {
  for (final a in analyses) {
    for (final s in a.segments) {
      if (identical(s, seg)) return SegmentGeometry.of(a, s);
    }
  }
  return null;
}

/// My track: runs coloured by speed, lifts dashed.
class TrackLayer extends StatelessWidget {
  final List<TrackAnalysis> analyses;
  final MapPalette palette;

  /// Drawn bold with the rest dimmed.
  final Segment? highlight;

  /// Drawn bold with the rest as usual (the run in progress while recording).
  final Segment? current;

  const TrackLayer({super.key, required this.analyses, required this.palette, this.highlight, this.current});

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    return MobileLayerTransformer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: camera.size,
          painter: TrackPainter(analyses, palette, camera.zoom, camera.pixelOrigin, camera.size,
              highlight: highlight, current: current),
          isComplex: true,
        ),
      ),
    );
  }
}

enum _Look { dim, normal, bold }

class TrackPainter extends CustomPainter {
  final List<TrackAnalysis> analyses;
  final MapPalette palette;
  final double zoom;
  final Offset origin;
  final Size size;
  final Segment? highlight;
  final Segment? current;

  /// The newest fix count, so a growing live recording repaints.
  final int _pointCount;

  TrackPainter(this.analyses, this.palette, this.zoom, this.origin, this.size, {this.highlight, this.current})
      : _pointCount = analyses.fold(0, (n, a) => n + a.points.length);

  /// Points sent to the canvas by the last [paint] (for the performance test).
  int drawnPoints = 0;

  @override
  void paint(Canvas canvas, Size _) {
    drawnPoints = 0;
    final scale = worldScale(zoom);
    final ox = origin.dx, oy = origin.dy;
    const margin = 16.0;
    final minX = (ox - margin) / scale, maxX = (ox + size.width + margin) / scale;
    final minY = (oy - margin) / scale, maxY = (oy + size.height + margin) / scale;
    final z = zoom.floor();

    final runCasing = [Path(), Path(), Path()];
    final runLevels = [
      for (int i = 0; i < 3; i++) List<Path?>.filled(speedLevels, null),
    ];
    final liftPaths = [Path(), Path(), Path()];
    bool any = false;

    for (final a in analyses) {
      for (final seg in a.segments) {
        if (seg.type == SegmentType.idle || seg.endIndex <= seg.startIndex) continue;
        final g = SegmentGeometry.of(a, seg);
        if (g.maxX < minX || g.minX > maxX || g.maxY < minY || g.minY > maxY) continue;
        final look = highlight != null
            ? (identical(seg, highlight) ? _Look.bold : _Look.dim)
            : (identical(seg, current) ? _Look.bold : _Look.normal);
        final idx = g.lod(z);
        final n = idx.length;
        if (n < 2) continue;
        any = true;
        final xy = g.xy;
        if (seg.type == SegmentType.lift) {
          drawnPoints += n;
          final path = liftPaths[look.index];
          if (look == _Look.bold) {
            path.moveTo(xy[idx[0] * 2] * scale - ox, xy[idx[0] * 2 + 1] * scale - oy);
            for (int k = 1; k < n; k++) {
              path.lineTo(xy[idx[k] * 2] * scale - ox, xy[idx[k] * 2 + 1] * scale - oy);
            }
          } else {
            _dashes(path, xy, idx, scale, ox, oy, 7, 5);
          }
          continue;
        }
        final casing = runCasing[look.index];
        final levels = runLevels[look.index];
        // Zoomed in, most of a run is off screen: a stretch whose two ends
        // are beyond the same edge of the view is not sent to the canvas.
        int side(double x, double y) =>
            (x < -margin ? 1 : (x > size.width + margin ? 2 : 0)) | (y < -margin ? 4 : (y > size.height + margin ? 8 : 0));
        double px = xy[idx[0] * 2] * scale - ox, py = xy[idx[0] * 2 + 1] * scale - oy;
        int pSide = side(px, py);
        bool penDown = false;
        int lastLevel = -1;
        for (int k = 1; k < n; k++) {
          final x = xy[idx[k] * 2] * scale - ox, y = xy[idx[k] * 2 + 1] * scale - oy;
          final s = side(x, y);
          if (pSide & s != 0) {
            penDown = false;
            lastLevel = -1;
          } else {
            if (!penDown) {
              casing.moveTo(px, py);
              penDown = true;
              drawnPoints++;
            }
            casing.lineTo(x, y);
            drawnPoints++;
            final level = g.level(idx[k - 1], idx[k]);
            final path = levels[level] ??= Path();
            // Consecutive stretches of one colour continue the same sub-path.
            if (level != lastLevel) path.moveTo(px, py);
            path.lineTo(x, y);
            lastLevel = level;
          }
          px = x;
          py = y;
          pSide = s;
        }
      }
    }
    if (!any) return;

    final w = trackWidth(zoom);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final look in _Look.values) {
      final i = look.index;
      final core = switch (look) { _Look.dim => w * 0.7, _Look.normal => w, _Look.bold => w * 1.3 };
      // Lifts under the runs: where a run crosses the lift line the run wins.
      final liftColor = look == _Look.dim ? Color.lerp(AppColors.lift, palette.trackFade, 0.72)! : AppColors.lift;
      if (look == _Look.bold) {
        canvas.drawPath(
            liftPaths[i],
            stroke
              ..strokeWidth = core + 3.4
              ..color = palette.trackCasing);
      } else if (look == _Look.normal) {
        canvas.drawPath(
            liftPaths[i],
            stroke
              ..strokeCap = StrokeCap.butt
              ..strokeWidth = core * 0.62 + 2
              ..color = const Color(0xB3000000));
      }
      canvas.drawPath(
          liftPaths[i],
          stroke
            ..strokeCap = look == _Look.bold ? StrokeCap.round : StrokeCap.butt
            ..strokeWidth = look == _Look.bold ? core : core * 0.62
            ..color = liftColor);
      stroke.strokeCap = StrokeCap.round;

      switch (look) {
        case _Look.dim:
          break;
        case _Look.normal:
          canvas.drawPath(
              runCasing[i],
              stroke
                ..strokeWidth = core + 2
                ..color = const Color(0xCC000000));
        case _Look.bold:
          // A soft dark edge, then the bright outline: reads on rock and snow.
          canvas.drawPath(
              runCasing[i],
              stroke
                ..strokeWidth = core + 6
                ..color = const Color(0x59000000));
          canvas.drawPath(
              runCasing[i],
              stroke
                ..strokeWidth = core + 3.4
                ..color = palette.trackCasing);
      }
      final levels = runLevels[i];
      for (int level = 0; level < speedLevels; level++) {
        final path = levels[level];
        if (path == null) continue;
        final c = speedLevelColors[level];
        canvas.drawPath(
            path,
            stroke
              ..strokeWidth = core
              ..color = look == _Look.dim ? Color.lerp(c, palette.trackFade, 0.72)! : c);
      }
    }
  }

  @override
  bool shouldRepaint(TrackPainter old) =>
      old.zoom != zoom ||
      old.origin != origin ||
      old.size != size ||
      old._pointCount != _pointCount ||
      !identical(old.highlight, highlight) ||
      !identical(old.current, current) ||
      !identical(old.palette, palette) ||
      old.analyses.length != analyses.length ||
      (analyses.isNotEmpty && !identical(old.analyses.last, analyses.last));
}

/// Width of a run of my track in logical pixels at [zoom].
double trackWidth(double zoom) => (2.6 + (zoom - 11) * 0.55).clamp(2.6, 5.6);

void _dashes(Path path, Float64List xy, Int32List idx, double scale, double ox, double oy, double on, double off) {
  bool drawing = true;
  double left = on;
  for (int k = 1; k < idx.length; k++) {
    double x = xy[idx[k - 1] * 2] * scale - ox, y = xy[idx[k - 1] * 2 + 1] * scale - oy;
    final x1 = xy[idx[k] * 2] * scale - ox, y1 = xy[idx[k] * 2 + 1] * scale - oy;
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

/// Where the day's markers go: start, finish and the fastest moment.
class TrackMarks {
  final LatLng? start, end, fastest;

  /// Top speed at [fastest], m/s.
  final double topSpeed;
  const TrackMarks({this.start, this.end, this.fastest, this.topSpeed = 0});

  /// Marks for the whole day, or for [highlight] alone when one is set.
  factory TrackMarks.of(List<TrackAnalysis> analyses, {Segment? highlight, bool live = false}) {
    if (highlight != null) {
      final g = geometryOf(analyses, highlight);
      if (g == null || g.pointCount < 2) return const TrackMarks();
      final run = highlight.type == SegmentType.run;
      return TrackMarks(
        start: g.latLng(0),
        end: g.latLng(g.pointCount - 1),
        fastest: run ? g.latLng(g.fastest) : null,
        topSpeed: highlight.maxSpeed,
      );
    }
    LatLng? start, end, fastest;
    double top = 0;
    for (final a in analyses) {
      if (a.points.isEmpty) continue;
      start ??= LatLng(a.points.first.lat, a.points.first.lon);
      end = LatLng(a.points.last.lat, a.points.last.lon);
      for (final seg in a.segments) {
        if (seg.type != SegmentType.run || seg.maxSpeed <= top || seg.endIndex <= seg.startIndex) continue;
        final g = SegmentGeometry.of(a, seg);
        top = seg.maxSpeed;
        fastest = g.latLng(g.fastest);
      }
    }
    // While recording, the end of the track is where I am.
    return TrackMarks(start: start, end: live ? null : end, fastest: fastest, topSpeed: top);
  }
}

/// Bounds of the recordings, padded so a single point still has a size.
LatLngBounds? boundsOfAnalyses(List<TrackAnalysis> analyses) {
  double? s, w, n, e;
  for (final a in analyses) {
    for (final p in a.points) {
      s = s == null || p.lat < s ? p.lat : s;
      n = n == null || p.lat > n ? p.lat : n;
      w = w == null || p.lon < w ? p.lon : w;
      e = e == null || p.lon > e ? p.lon : e;
    }
  }
  if (s == null) return null;
  const pad = 0.0015;
  return LatLngBounds(LatLng(s - pad, w! - pad), LatLng(n! + pad, e! + pad));
}

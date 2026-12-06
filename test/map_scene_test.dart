import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/tile_math.dart';
import 'package:skitracker/ui/map/geometry.dart';
import 'package:skitracker/ui/map/piste_scene.dart';

import 'support/piste_fixture.dart';

/// Stand-in for text measuring: 7 px a letter.
double _measure(String text, bool lift) => text.length * 7.0;

void main() {
  test('simplification keeps the ends and the corners, drops what is within tolerance', () {
    // A straight line with a 0.4 wobble, then a right-angle corner.
    final xy = Float64List.fromList([
      0, 0, 10, 0.4, 20, -0.4, 30, 0.3, 40, 0, //
      40, 10, 40, 20, 40, 30,
    ]);
    final kept = simplifyIndices(xy, 1.0);
    expect(kept, [0, 4, 7]);
    // Nothing may end up further from the simplified line than the tolerance.
    for (int i = 0; i < xy.length ~/ 2; i++) {
      double best = double.infinity;
      for (int k = 1; k < kept.length; k++) {
        final a = kept[k - 1], b = kept[k];
        best = math.min(
            best, distanceSqToSegment(xy[2 * i], xy[2 * i + 1], xy[2 * a], xy[2 * a + 1], xy[2 * b], xy[2 * b + 1]));
      }
      expect(math.sqrt(best), lessThanOrEqualTo(1.0));
    }
    expect(simplifyIndices(xy, 0), [0, 1, 2, 3, 4, 5, 6, 7]); // tolerance 0 keeps everything
    expect(simplifyIndices(xy, 1.0, start: 4, end: 7), [4, 7]);
    expect(simplifyIndices(Float64List.fromList([1, 1, 2, 2]), 5), [0, 1]);
  });

  test('rotated boxes: overlap is found by the separating-axis test', () {
    const c45 = 0.70710678, s45 = 0.70710678;
    // Two long thin boxes crossing like an X overlap; side by side they do not.
    expect(orientedBoxesOverlap(0, 0, 30, 5, c45, s45, 0, 0, 30, 5, c45, -s45), isTrue);
    expect(orientedBoxesOverlap(0, 0, 30, 5, 1, 0, 0, 12, 30, 5, 1, 0), isFalse);
    expect(orientedBoxesOverlap(0, 0, 30, 5, 1, 0, 0, 9, 30, 5, 1, 0), isTrue);
    // Axis-aligned boxes whose bounding circles overlap but which are apart
    // along the diagonal.
    expect(orientedBoxesOverlap(0, 0, 30, 5, c45, s45, 30, -30, 30, 5, c45, s45), isFalse);
  });

  test('our projection puts a point where flutter_map puts it', () {
    const size = math.Point<double>(412, 892);
    for (final zoom in [9.0, 13.0, 14.6, 17.0]) {
      final camera = MapCamera(
        crs: const Epsg3857(),
        center: const LatLng(45.3215, 6.5375),
        zoom: zoom,
        rotation: 0,
        nonRotatedSize: Size(size.x, size.y),
      );
      for (final p in const [LatLng(45.3215, 6.5375), LatLng(45.3391, 6.5127), LatLng(45.2807, 6.5811)]) {
        final theirs = camera.latLngToScreenOffset(p);
        final scale = worldScale(zoom);
        final ours = Offset(
          mercatorX(p.longitude) * scale - camera.pixelOrigin.dx,
          mercatorY(p.latitude) * scale - camera.pixelOrigin.dy,
        );
        expect((ours - theirs).distance, lessThan(0.01), reason: 'zoom $zoom, $p');
      }
    }
  });

  group('piste scene from real OpenStreetMap data', () {
    late List<MapWay> ways;
    late PisteScene scene;
    setUpAll(() {
      ways = fixtureWays();
      scene = PisteScene(ways);
    });

    test('the fixture is a real resort: hundreds of pistes and lifts, areas among them', () {
      expect(ways.length, greaterThan(800));
      expect(ways.where((w) => w.kind == MapWayKind.lift).length, greaterThan(60));
      expect(ways.where((w) => w.isArea).length, greaterThan(50));
      expect(scene.ways.length, ways.where((w) => w.pointCount >= 2).length);
      final ranks = {for (final w in scene.ways) if (!w.isLift) w.rank};
      expect(ranks.length, greaterThanOrEqualTo(4)); // green, blue, red, black at least
      expect(scene.ways.any((w) => w.lift == LiftClass.cabin), isTrue);
      expect(scene.ways.any((w) => w.lift == LiftClass.chair), isTrue);
      expect(scene.ways.any((w) => w.lift == LiftClass.surface), isTrue);
    });

    test('what is on screen is found through the grid exactly as by looking at every way', () {
      final rng = math.Random(4);
      for (int i = 0; i < 60; i++) {
        final lat = 45.24 + rng.nextDouble() * 0.13, lon = 6.44 + rng.nextDouble() * 0.20;
        final span = [0.002, 0.01, 0.05, 0.4, 20.0][i % 5];
        final minX = mercatorX(lon - span), maxX = mercatorX(lon + span);
        final minY = mercatorY(lat + span * 0.7), maxY = mercatorY(lat - span * 0.7);
        final brute = [
          for (final w in scene.ways)
            if (w.maxX >= minX && w.minX <= maxX && w.maxY >= minY && w.minY <= maxY) w,
        ];
        expect(scene.query(minX, minY, maxX, maxY), brute, reason: 'box $i');
      }
      // Somewhere else entirely there is nothing to draw.
      expect(scene.query(mercatorX(10.0), mercatorY(47.0), mercatorX(10.1), mercatorY(46.9)), isEmpty);
    });

    test('ways are simplified by zoom and never by more than a fraction of a pixel', () {
      int total(int z) => scene.ways.fold(0, (n, w) => n + w.lod(z).length);
      final full = scene.ways.fold<int>(0, (n, w) => n + w.xy.length ~/ 2);
      expect(total(17), full);
      expect(total(14), lessThan(full));
      expect(total(11), lessThan(total(14) * 0.6));
      for (final z in [11, 13, 15]) {
        final scale = worldScale(z.toDouble());
        for (final w in scene.ways.take(150)) {
          final idx = w.lod(z);
          expect(idx.first, 0);
          expect(idx.last, w.xy.length ~/ 2 - 1);
          expect(identical(w.lod(z), idx), isTrue); // cached
          int k = 1;
          for (int i = 0; i < w.xy.length ~/ 2; i++) {
            while (idx[k] < i) {
              k++;
            }
            final a = idx[k - 1], b = idx[k];
            final d = math.sqrt(distanceSqToSegment(
                    w.xy[2 * i], w.xy[2 * i + 1], w.xy[2 * a], w.xy[2 * a + 1], w.xy[2 * b], w.xy[2 * b + 1])) *
                scale;
            expect(d, lessThanOrEqualTo(0.61));
          }
        }
      }
    });

    test('names: none overlap, lifts come first, the same name is not repeated close by', () {
      expect(scene.labels(12, _measure), isEmpty);
      final z13 = scene.labels(13, _measure);
      expect(z13, isNotEmpty);
      // Lifts first; the long pistes are named from here too.
      expect(z13.where((l) => l.way.isLift).length, greaterThan(20));
      expect(z13.where((l) => !l.way.isLift), isNotEmpty);

      for (final z in [13, 14, 15, 16]) {
        final labels = scene.labels(z, _measure);
        expect(identical(scene.labels(z, _measure), labels), isTrue); // placed once per zoom
        expect(labels.where((l) => l.way.isLift), isNotEmpty);
        expect(labels.where((l) => !l.way.isLift), isNotEmpty);
        final scale = worldScale(z.toDouble());
        final side = pisteLineWidth(z + 0.5) / 2 + 14 / 2 + 2;
        // The text boxes themselves (without the placement margin).
        final boxes = [
          for (final l in labels)
            (
              x: l.x * scale + l.nx * side,
              y: l.y * scale + l.ny * side,
              hw: l.width / 2,
              hh: 7.0,
              l: l,
            ),
        ];
        for (int i = 0; i < boxes.length; i++) {
          final a = boxes[i];
          expect(a.l.cos, greaterThanOrEqualTo(0)); // upright, left to right
          expect(a.l.width, _measure(a.l.text, a.l.way.isLift));
          for (int j = i + 1; j < boxes.length; j++) {
            final b = boxes[j];
            expect(
              orientedBoxesOverlap(a.x, a.y, a.hw, a.hh, a.l.cos, a.l.sin, b.x, b.y, b.hw, b.hh, b.l.cos, b.l.sin),
              isFalse,
              reason: 'zoom $z: "${a.l.text}" over "${b.l.text}"',
            );
            if (a.l.text == b.l.text && a.l.way.isLift == b.l.way.isLift) {
              expect(math.max((a.x - b.x).abs(), (a.y - b.y).abs()), greaterThanOrEqualTo(300));
            }
          }
        }
      }

      // Every named gondola long enough for its name carries it at zoom 15.
      final z15 = scene.labels(15, _measure);
      final scale = worldScale(15);
      final cabins = {
        for (final w in scene.ways)
          if (w.lift == LiftClass.cabin && w.way.name.isNotEmpty && w.length * scale > _measure(w.way.name, true) * 2)
            w.way.name,
      };
      expect(cabins, isNotEmpty);
      expect({for (final l in z15) if (l.way.lift == LiftClass.cabin) l.text}, containsAll(cabins));
    });

    test('line widths grow with zoom', () {
      for (double z = 10; z < 18; z += 0.5) {
        expect(pisteLineWidth(z + 0.5), greaterThanOrEqualTo(pisteLineWidth(z)));
        expect(liftLineWidth(z + 0.5), greaterThanOrEqualTo(liftLineWidth(z)));
        expect(pisteLineWidth(z), greaterThan(liftLineWidth(z)));
      }
    });
  });
}

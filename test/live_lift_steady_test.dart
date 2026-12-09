import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/incremental_analyzer.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/core/lift_lines.dart';

import 'support/track_sketch.dart';

void main() {
  // In a gondola cabin the altitude the phone reports swings by tens of
  // metres for minutes on end. Riding dead along a mapped lift line, what the
  // screen says must not swing with it.
  for (final amp in [0.0, 30.0, 90.0]) {
    test('a gondola ride stays a lift while the altitude swings by $amp m', () {
      final k = TrackSketch(seed: 3);
      k.stand(60);
      k.ski(dropM: 255, speed: 5, bearing: 200);
      k.walk(120, bearing: 200);
      final bottom = k.here;
      final t0 = k.timeMs;
      k.straight(alongM: 2900, gainM: 900, speed: 4.6, bearing: 220);
      final top = k.here;
      final ways = <MapWay>[
        liftLine('Pointe de la Masse', LiftType.gondola, [bottom, top]),
      ];
      final an = IncrementalAnalyzer()..lines = LiftLines(ways);
      final r = math.Random(5);
      Activity? prev;
      int lateFlips = 0;
      bool? prevOpen;
      final log = StringBuffer();
      for (final p in k.points) {
        var alt = p.alt;
        if (p.t >= t0) {
          final s = (p.t - t0) / 1000;
          alt += amp * math.sin(s / 12) + amp * 0.3 * (r.nextDouble() - 0.5);
        }
        an.add(TrackPoint(t: p.t, lat: p.lat, lon: p.lon, alt: alt, speed: p.speed, accuracy: p.accuracy));
        final live = an.update();
        if (p.t < t0) continue;
        final a = live.liveActivity(p.t);
        final last = live.segments.isEmpty ? null : live.segments.last;
        final open = last != null && last.type == SegmentType.lift && p.t - last.endTime <= 12000;
        final late = p.t - t0 > 45000;
        if (prev != null && a != prev) {
          if (late) lateFlips++;
          log.write('${(p.t - t0) ~/ 1000}s ${a.name} ');
        }
        if (prevOpen != null && open != prevOpen) {
          if (late) lateFlips++;
          log.write('[${(p.t - t0) ~/ 1000}s open=$open] ');
        }
        prev = a;
        prevOpen = open;
      }
      // Settled within the first 45 s of the ride and never left again.
      expect(lateFlips, 0, reason: log.toString());
      expect(prev, Activity.lift);
      expect(prevOpen, isTrue);
    });
  }
}

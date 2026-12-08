import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/track_point.dart';

void main() {
  // Seen on a real phone: after minutes in the queue the reported speed stays
  // at 0.15 m/s for half a minute while the lift carries the fixes away at
  // 4 m/s. The speed worked out must follow the positions.
  TrackPoint at(int s, double alongM, double speed, {double alt = 1700}) =>
      TrackPoint(t: s * 1000, lat: 45.3 + alongM / 111320, lon: 6.55, alt: alt, speed: speed, accuracy: 5);

  test('a reported speed stuck at nothing gives way to the positions', () {
    final pts = <TrackPoint>[];
    for (int s = 0; s <= 300; s += 20) {
      pts.add(at(s, (s ~/ 20) * 0.5, 0.2));
    }
    for (int s = 302; s <= 420; s += 2) {
      final along = 8 + (s - 300) * 4.2;
      pts.add(at(s, along, s < 330 ? 0.15 : 4.2, alt: 1700 + (s - 300) * 1.5));
    }
    final a = MotionClassifier().analyzeClean(pts);
    for (int i = 0; i < pts.length; i++) {
      final s = pts[i].t ~/ 1000;
      if (s >= 306 && s < 330) expect(a.speed[i], greaterThan(3.0), reason: 'at $s s');
      if (s <= 280) expect(a.speed[i], lessThan(1.0), reason: 'standing at $s s');
    }
  });

  test('standing still with a wandering position stays still', () {
    final r = math.Random(1);
    final pts = [
      for (int s = 0; s <= 600; s += 5) at(s, r.nextDouble() * 6, 0.1),
    ];
    final a = MotionClassifier().analyzeClean(pts);
    expect(a.speed.reduce(math.max), lessThan(1.0));
  });
}

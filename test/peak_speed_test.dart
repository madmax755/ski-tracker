import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/track_point.dart';

void main() {
  // A straight schuss down a steady slope, a fix a second, positions that
  // follow [speeds] (m/s) and reported speeds that may differ from them.
  List<TrackPoint> track(List<double> speeds, {Map<int, double> reported = const {}}) {
    final pts = <TrackPoint>[];
    var along = 0.0;
    for (int s = 0; s < speeds.length; s++) {
      along += speeds[s];
      pts.add(TrackPoint(
        t: s * 1000,
        lat: 45.3 + along / 111320,
        lon: 6.55,
        alt: 2800 - along * 0.35,
        speed: reported[s] ?? speeds[s],
        accuracy: 4,
      ));
    }
    return pts;
  }

  // As recorded on a real run: about 21 m/s, then 26.5 and 26.2 for two
  // seconds, then back. Five fixes' median made 24.9 of it.
  final base = [
    for (int s = 0; s < 40; s++) 12.0 + s * 0.2,
    20.7, 24.4, 26.5, 26.2, 24.0, 24.9, 20.2,
    for (int s = 0; s < 40; s++) 15.0,
  ];

  test('a top speed held for two seconds is the top speed', () {
    final a = const MotionClassifier().analyzeClean(track(base));
    expect(a.speed.reduce(math.max), closeTo(26.2, 0.05));
  });

  test('a single wild reading is not', () {
    // One fix claims 45 m/s; the positions never moved that fast.
    final a = const MotionClassifier().analyzeClean(track(base, reported: {20: 45.0}));
    expect(a.speed.reduce(math.max), closeTo(26.2, 0.05));
    // Nor does a single dropout dent the line.
    final b = const MotionClassifier().analyzeClean(track(base, reported: {60: 0.0}));
    expect(b.speed[60], greaterThan(14));
  });

  test('two wild readings in a row are held to what the positions allow', () {
    final a = const MotionClassifier().analyzeClean(track(base, reported: {20: 45.0, 21: 45.0}));
    expect(a.speed[20], lessThan(16.3 * 1.2 + 1.6));
    expect(a.speed.reduce(math.max), closeTo(26.2, 0.05));
  });
}

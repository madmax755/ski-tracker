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

  // Those speeds are over the map; down the slope of 0.35 they are this
  // much more.
  final slope = math.sqrt(1 + 0.35 * 0.35);

  // As recorded on a real run: about 21 m/s, then 26.5 and 26.2 for two
  // seconds, then back. Five fixes' median made 24.9 of it.
  final base = [
    for (int s = 0; s < 40; s++) 12.0 + s * 0.2,
    20.7, 24.4, 26.5, 26.2, 24.0, 24.9, 20.2,
    for (int s = 0; s < 40; s++) 15.0,
  ];

  test('a top speed held for two seconds is the top speed', () {
    final a = const MotionClassifier().analyzeClean(track(base));
    expect(a.speed.reduce(math.max), closeTo(26.2 * slope, 0.05));
  });

  test('a single wild reading is not', () {
    // One fix claims 45 m/s; the positions never moved that fast.
    final a = const MotionClassifier().analyzeClean(track(base, reported: {20: 45.0}));
    expect(a.speed.reduce(math.max), closeTo(26.2 * slope, 0.05));
    // Nor does a single dropout dent the line.
    final b = const MotionClassifier().analyzeClean(track(base, reported: {60: 0.0}));
    expect(b.speed[60], greaterThan(14));
  });

  test('the fastest second stands when speed rises to it and falls from it', () {
    // 31.7, 32.7 and 32.1 m/s, a second each: the middle one is the top.
    final rising = [
      for (int s = 0; s < 40; s++) 12.0 + s * 0.45,
      30.0, 31.0, 31.7, 32.7, 32.1, 31.2, 29.0,
      for (int s = 0; s < 40; s++) 15.0,
    ];
    final a = const MotionClassifier().analyzeClean(track(rising));
    expect(a.speed.reduce(math.max), closeTo(32.7 * slope, 0.05));
    // One that stands 3 m/s above the second before it is taken down to the
    // higher of its neighbours.
    final jumpy = [...rising]..[42] = 28.7;
    final b = const MotionClassifier().analyzeClean(track(jumpy));
    expect(b.speed.reduce(math.max), closeTo(32.1 * slope, 0.05));
  });

  test('on the level the speed is the one over the map', () {
    final pts = [
      for (int s = 0; s < 60; s++)
        TrackPoint(t: s * 1000, lat: 45.3 + s * 20 / 111320, lon: 6.55, alt: 2000, speed: 20, accuracy: 4),
    ];
    final a = const MotionClassifier().analyzeClean(pts);
    expect(a.speed.reduce(math.max), closeTo(20, 0.01));
  });

  test('an altitude that sticks and then jumps adds nothing to the speed', () {
    // As a phone with a faulty fused altitude has it: the same number for
    // ten fixes, then 80 m lower at once.
    final honest = track(base);
    final stuck = [
      for (int i = 0; i < honest.length; i++)
        TrackPoint(
          t: honest[i].t,
          lat: honest[i].lat,
          lon: honest[i].lon,
          alt: honest[i - i % 10].alt,
          speed: honest[i].speed,
          accuracy: 4,
        ),
    ];
    final a = const MotionClassifier().analyzeClean(stuck);
    expect(a.speed.reduce(math.max), closeTo(26.2, 0.05));
  });

  test('one wild altitude does not make a slope', () {
    final pts = [
      for (int s = 0; s < 60; s++)
        TrackPoint(
            t: s * 1000, lat: 45.3 + s * 20 / 111320, lon: 6.55, alt: s == 30 ? 2120 : 2000, speed: 20, accuracy: 4),
    ];
    final a = const MotionClassifier().analyzeClean(pts);
    expect(a.speed.reduce(math.max), closeTo(20, 0.01));
  });

  test('slow fixes say too little about the slope', () {
    // Walking down a steep path: 1.5 m/s, 4 m lower each second by a noisy altitude.
    final pts = [
      for (int s = 0; s < 60; s++)
        TrackPoint(t: s * 1000, lat: 45.3 + s * 1.5 / 111320, lon: 6.55, alt: 2000.0 - s * 4, speed: 1.5, accuracy: 4),
    ];
    final a = const MotionClassifier().analyzeClean(pts);
    expect(a.speed.reduce(math.max), closeTo(1.5, 0.01));
  });

  test('two wild readings in a row are held to what the positions allow', () {
    final a = const MotionClassifier().analyzeClean(track(base, reported: {20: 45.0, 21: 45.0}));
    expect(a.speed[20], lessThan((16.3 * 1.2 + 1.6) * slope));
    expect(a.speed.reduce(math.max), closeTo(26.2 * slope, 0.05));
  });
}

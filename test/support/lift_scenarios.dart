// Rides on mapped lifts for the Track screen's lift progress: the track so
// far, classified with the lift lines as the app does, and the lines.
import 'package:skitracker/core/lift_lines.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/track_point.dart';

import 'real_lifts.dart';
import 'track_sketch.dart';

typedef LiftMoment = ({TrackAnalysis live, List<MapWay> ways});

TrackAnalysis _classify(List<TrackPoint> pts, int tMs, List<MapWay> ways) => const MotionClassifier().analyze([
      for (final p in pts)
        if (p.t <= tMs) p,
    ], lines: LiftLines(ways));

/// A chair of 1800 m and +540 m ridden twice: [fraction] of the way up the
/// second ride, after a run back down to its bottom station. With [twice]
/// false only the one ride, the first of the day.
LiftMoment chairRide({double fraction = 0.6, bool twice = true, String name = 'Mont de la Chambre', int seed = 3}) {
  final k = TrackSketch(seed: seed)
    ..stand(60)
    ..walk(40)
    ..stand(60);
  final bottom = k.here;
  void ride() => k.straight(alongM: 1800, gainM: 540, speed: 5, bearing: 200);
  if (twice) {
    ride();
    k.walk(20, speed: 1.5);
    k.stand(40);
    k.skiTo(bottom, dropM: 540, speed: 11);
    k.stand(60);
  }
  final board = k.timeMs;
  ride();
  final ways = [liftLine(name, LiftType.chairLift, [bottom, k.here])];
  return (live: _classify(k.points, board + (360000 * fraction).round(), ways), ways: ways);
}

/// Up the valley gondola in three sections, [intoSecond] seconds up the
/// second.
LiftMoment gondolaSections({int intoSecond = 200, int seed = 3}) {
  final k = TrackSketch(seed: seed)
    ..stand(60)
    ..walk(40)
    ..stand(60);
  final ways = <MapWay>[];
  final r = valleyGondolaUp(k, ways);
  final t = r.startMs + (2524 / 4.9 * 1000).round() + 48000 + intoSecond * 1000;
  return (live: _classify(k.points, t, ways), ways: ways);
}

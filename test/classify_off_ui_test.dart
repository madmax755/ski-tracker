// Stored days are classified on a helper isolate in the app. Everything sent
// there and back must survive the trip, and the answer must be the same.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/lift_lines.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/services/tracking_service.dart';

import 'support/real_lifts.dart';
import 'support/synthetic_day.dart';
import 'support/track_sketch.dart';

const _classifier = MotionClassifier();

String _shape(TrackAnalysis a) => jsonEncode({
      'stats': a.stats.toJson(),
      'segments': [
        for (final s in a.segments) [s.type.name, s.startTime, s.endTime, s.name, s.verticalDropM, s.verticalGainM],
      ],
      'points': a.points.length,
    });

void main() {
  test('a whole day classified on a helper isolate equals the same day classified here', () async {
    final day = SyntheticDayGenerator.fullDay(seed: 3).points;
    final there = await TrackingService.classifyOffUi(_classifier, day, null);
    expect(_shape(there), _shape(_classifier.analyze(day)));
    expect(there.runs, isNotEmpty);
  });

  test('the same with the lift lines of the map', () async {
    final ways = <MapWay>[];
    final k = TrackSketch(seed: 5)
      ..stand(60)
      ..walk(40)
      ..stand(60);
    final ride = valleyGondolaUp(k, ways);
    k
      ..walk(20, speed: 1.5)
      ..stand(40)
      ..ski(dropM: 200, speed: 13, bearing: 30)
      ..stand(90);
    final lines = LiftLines(ways);
    final here = _classifier.analyze(k.points, lines: lines);
    final there = await TrackingService.classifyOffUi(_classifier, k.points, lines);
    expect(_shape(there), _shape(here));
    expect(there.lifts.map((l) => l.name), contains(ride.name));
  });
}

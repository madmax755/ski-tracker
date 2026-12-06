import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/day_profile.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/track_point.dart';

import 'support/day_fixtures.dart';
import 'support/synthetic_day.dart';

void main() {
  group('day profile of the synthetic day', () {
    final day = syntheticDay();
    final a = day.sessions.single;
    final profile = DayProfile.of(day.sessions);

    test('one recording is used as it is', () {
      expect(identical(profile.points, a.points), isTrue);
      expect(profile.runs.length, 4);
      expect(profile.lifts.length, 4);
      expect(profile.startTime, a.points.first.t);
      expect(profile.endTime, a.points.last.t);
      expect(profile.minAltitude, lessThan(1900));
      expect(profile.maxAltitude, greaterThan(2700));
    });

    test('spans cover the day in order without overlap', () {
      expect(profile.spans.first.start, 0);
      expect(profile.spans.last.end, a.points.length - 1);
      for (int i = 1; i < profile.spans.length; i++) {
        expect(profile.spans[i].start, profile.spans[i - 1].end, reason: 'span $i starts where the last ended');
        expect(profile.spans[i].startTime, profile.spans[i - 1].endTime);
      }
      for (final s in profile.spans) {
        expect(s.end, greaterThan(s.start));
        expect(s.kind == SpanKind.gap, isFalse);
      }
    });

    test('lunch in the middle of a run reads as a stop that belongs to the run', () {
      final long = profile.longStops();
      expect(long.length, 1);
      final lunch = long.single;
      expect(lunch.kind, SpanKind.stop);
      expect(lunch.durationMs, closeTo(45 * 60000, 3 * 60000));
      expect(identical(lunch.segment, profile.runs[1]), isTrue);
      // The run carries on after it.
      final pieces = profile.spans.where((s) => identical(s.segment, profile.runs[1])).toList();
      expect(pieces.first.kind, SpanKind.run);
      expect(pieces.last.kind, SpanKind.run);
      expect(pieces.where((s) => s.kind == SpanKind.stop).length, greaterThanOrEqualTo(1));
      // A run without a pause stays in one piece.
      expect(profile.spans.where((s) => identical(s.segment, profile.runs[2])).map((s) => s.kind), [SpanKind.run]);
    });

    test('lookups by time, index and segment agree', () {
      final run = profile.runs[2];
      final range = profile.rangeOf(run)!;
      expect(range.start, run.startIndex);
      expect(range.end, run.endIndex);
      expect(profile.runNumber(run), 3);
      expect(profile.runNumber(profile.lifts.first), 0);
      expect(identical(profile.analysisOf(run), a), isTrue);
      final mid = (range.start + range.end) ~/ 2;
      expect(profile.indexAtTime(a.points[mid].t), mid);
      expect(profile.indexAtTime(a.points[mid].t + 1), mid);
      expect(profile.indexAtTime(-5), 0);
      expect(profile.indexAtTime(a.points.last.t + 99999), a.points.length - 1);
      expect(identical(profile.spanAtIndex(mid)!.segment, run), isTrue);
      expect(identical(profile.spanAtTime(a.points[mid].t)!.segment, run), isTrue);
      expect(profile.spanAtTime(a.points.first.t - 1), isNull);
      // A shared boundary point belongs to the span that starts there.
      expect(profile.spanAtIndex(range.start)!.start, range.start);
    });

    test('bests point at the right runs', () {
      final b = profile.bests;
      expect(b.fastest!.maxSpeed, profile.runs.map((r) => r.maxSpeed).reduce(math.max));
      expect(b.longest!.distanceM, profile.runs.map((r) => r.distanceM).reduce(math.max));
      expect(b.mostVertical!.verticalDropM, profile.runs.map((r) => r.verticalDropM).reduce(math.max));
      expect(DayBests.of([profile.runs.first]).fastest, isNull);
      expect(DayBests.of(const []).longest, isNull);
    });

    test('a run against distance: monotone, scaled to the run, top speed located', () {
      final run = profile.runs[3];
      final p = SegmentProfile.of(a, run);
      expect(p.length, run.endIndex - run.startIndex + 1);
      expect(p.distance.first, 0);
      for (int k = 1; k < p.length; k++) {
        expect(p.distance[k], greaterThanOrEqualTo(p.distance[k - 1]));
      }
      expect(p.totalDistance, closeTo(run.distanceM, 0.01));
      expect(p.topSpeedIndex, inInclusiveRange(run.startIndex, run.endIndex));
      for (int i = run.startIndex; i <= run.endIndex; i++) {
        expect(a.speed[i], lessThanOrEqualTo(p.topSpeed));
      }
      expect(p.topSpeedDistance, inInclusiveRange(0, p.totalDistance));
      expect(p.indexAtDistance(-10), 0);
      expect(p.indexAtDistance(1e9), p.length - 1);
      final k = p.length ~/ 2;
      expect(p.distance[p.indexAtDistance(p.distance[k])], p.distance[k]);
      // A red run: somewhere between a road and a cliff.
      expect(p.gradient, inInclusiveRange(0.1, 0.6));
      expect(p.minAltitude, lessThan(p.maxAltitude));
    });
  });

  test('two recordings in a day are laid end to end with a gap between', () {
    final morning = SyntheticDayGenerator.fullDay(seed: 3).points;
    final shift = morning.last.t - morning.first.t + 30 * 60000;
    final afternoon = [
      for (final p in SyntheticDayGenerator.fullDay(seed: 5).points)
        TrackPoint(t: p.t + shift, lat: p.lat, lon: p.lon, alt: p.alt, speed: p.speed, accuracy: p.accuracy, heading: p.heading),
    ];
    const classifier = MotionClassifier();
    final a = classifier.analyze(morning), b = classifier.analyze(afternoon);
    // Out of order on purpose: the profile sorts recordings by time.
    final profile = DayProfile.of([b, a]);
    expect(profile.points.length, a.points.length + b.points.length);
    expect(profile.altitude.length, profile.points.length);
    expect(profile.speed.length, profile.points.length);
    expect(profile.runs.length, 8);
    final gaps = profile.spans.where((s) => s.kind == SpanKind.gap).toList();
    expect(gaps.length, 1);
    expect(gaps.single.durationMs, 30 * 60000);
    expect(gaps.single.segment, isNull);
    for (int i = 1; i < profile.points.length; i++) {
      expect(profile.points[i].t, greaterThan(profile.points[i - 1].t));
    }
    // A run of the second recording sits after the first one's points.
    final run = b.runs.first;
    final range = profile.rangeOf(run)!;
    expect(range.start, run.startIndex + a.points.length);
    expect(identical(profile.points[range.start], b.points[run.startIndex]), isTrue);
    expect(identical(profile.analysisOf(run), b), isTrue);
    expect(profile.runNumber(run), 5);
  });

  test('an empty day is empty, not an error', () {
    final p = DayProfile.of(const []);
    expect(p.isEmpty, isTrue);
    expect(p.spans, isEmpty);
    expect(p.indexAtTime(0), -1);
    expect(p.spanAtIndex(0), isNull);
    expect(p.longStops(), isEmpty);
    expect(DayProfile.of([TrackAnalysis.empty]).isEmpty, isTrue);
  });

  test('long stops are named by the time of day', () {
    DaySpan stop(DateTime from, int minutes) {
      final t = from.millisecondsSinceEpoch;
      return DaySpan(SpanKind.stop, 0, 1, t, t + minutes * 60000);
    }

    expect(stopName(stop(DateTime(2026, 12, 7, 12, 10), 45)), 'Lunch');
    expect(stopName(stop(DateTime(2026, 12, 7, 12, 10), 15)), 'Break');
    expect(stopName(stop(DateTime(2026, 12, 7, 9, 30), 45)), 'Break');
    expect(stopName(stop(DateTime(2026, 12, 7, 15, 30), 40)), 'Break');
  });

  group('downsample', () {
    test('keeps every point when there are few', () {
      expect(downsample(3, 9, 100, (i) => i.toDouble(), (i) => 0), [3, 4, 5, 6, 7, 8, 9]);
      expect(downsample(5, 4, 10, (i) => i.toDouble(), (i) => 0), isEmpty);
    });

    test('a long series keeps its ends, every peak and trough, in order, within budget', () {
      const n = 25000;
      final rng = math.Random(7);
      final y = [for (int i = 0; i < n; i++) math.sin(i / 300) * 400 + rng.nextDouble() * 5];
      y[12345] = 5000; // a spike one sample wide
      y[20001] = -5000;
      const columns = 380;
      final idx = downsample(0, n - 1, columns, (i) => i.toDouble(), (i) => y[i]);
      expect(idx.first, 0);
      expect(idx.last, n - 1);
      expect(idx.length, lessThanOrEqualTo(columns * 4));
      expect(idx.length, greaterThan(columns));
      expect(idx, contains(12345));
      expect(idx, contains(20001));
      for (int k = 1; k < idx.length; k++) {
        expect(idx[k], greaterThan(idx[k - 1]));
      }
    });

    test('uneven spacing in x (a GPS gap) does not lose the points around it', () {
      final x = [for (int i = 0; i < 4000; i++) i < 2000 ? i.toDouble() : i + 50000.0];
      final idx = downsample(0, 3999, 50, (i) => x[i], (i) => (i % 7).toDouble());
      expect(idx, contains(1999));
      expect(idx, contains(2000));
      expect(idx.last, 3999);
    });

    test('all samples at the same x collapse to the ends', () {
      expect(downsample(0, 999, 10, (i) => 5, (i) => i.toDouble()), [0, 999]);
    });
  });

  test('nice steps are round', () {
    expect(niceStep(900, 3), 500);
    expect(niceStep(1000, 4), 250);
    expect(niceStep(87, 3), 50);
    expect(niceStep(2.1, 4), 1);
    expect(niceStep(0.3, 3), 0.1);
    expect(niceStep(0, 3), 1);
  });

  test('time ticks fall on round clock times inside the range', () {
    final start = DateTime(2026, 12, 7, 8, 52).millisecondsSinceEpoch;
    final end = DateTime(2026, 12, 7, 16, 10).millisecondsSinceEpoch;
    final ticks = timeTicks(start, end, 5).map(DateTime.fromMillisecondsSinceEpoch).toList();
    expect(ticks.map((t) => t.hour), [10, 12, 14, 16]);
    expect(ticks.every((t) => t.minute == 0), isTrue);
    final short = timeTicks(start, DateTime(2026, 12, 7, 9, 40).millisecondsSinceEpoch, 4).map(DateTime.fromMillisecondsSinceEpoch);
    expect(short.map((t) => '${t.hour}:${t.minute}'), ['9:0', '9:15', '9:30']);
    expect(timeTicks(end, start, 5), isEmpty);
  });
}

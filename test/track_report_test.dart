import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/gpx.dart';
import 'package:skitracker/core/gpx_import.dart';
import 'package:skitracker/core/lift_oracle.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/core/track_report.dart';

import 'support/synthetic_day.dart';

GpxImport _import(SyntheticDay day) => parseGpx(buildGpx([GpxTrack('Day', day.points)]));

/// Lift lines as a map would have them: straight from the bottom to the top
/// of each lift of the noise-free day.
List<MapWay> _liftLines() {
  final clean = const MotionClassifier().analyze(SyntheticDayGenerator.fullDay(seed: 5, noise: false).points);
  int n = 0;
  return [
    for (final s in clean.lifts)
      MapWay(
        id: ++n,
        kind: MapWayKind.lift,
        name: 'Lift $n',
        detail: 'chair_lift',
        coords: [
          clean.points[s.startIndex].lat,
          clean.points[s.startIndex].lon,
          clean.points[s.endIndex].lat,
          clean.points[s.endIndex].lon,
        ],
      ),
  ];
}

String _hm(int ms, Duration offset) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).add(offset);
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

void main() {
  const cet = Duration(hours: 1);
  final day = SyntheticDayGenerator.fullDay(seed: 5);
  final gpx = _import(day);

  group('report', () {
    final report = TrackReport.of(gpx, utcOffset: cet);

    test('totals are the classifier\'s, the table has one row per segment', () {
      final direct = const MotionClassifier().analyze(day.points);
      expect(report.stats.runCount, 4);
      expect(report.stats.liftCount, 4);
      expect(report.segments.length, direct.segments.length);
      expect(report.rejected, day.points.length - direct.points.length);
      expect(report.withSpeed, 1);
      expect(report.withAccuracy, 1);

      final text = report.format(title: 'day.gpx');
      final lines = text.trimRight().split('\n');
      expect(lines[0], 'day.gpx  Fall Line: Ski Tracker  GPX 1.1');
      expect(lines[1], contains('${day.points.length} fixes: ${direct.points.length} used, 0 without time'));
      expect(lines[1], contains('speed from receiver, accuracy known'));
      expect(lines[2], '2026-12-07 09:00 to ${report.clock(report.stats.lastTime).substring(0, 5)} (UTC+01:00)');
      expect(lines[3], startsWith('runs 4 · lifts 4 · vertical '));
      final rows = lines.skip(6).toList();
      expect(rows.length, report.segments.length);
      final firstLift = rows.firstWhere((r) => r.contains(' lift '));
      expect(firstLift, matches(RegExp(r'^ +\d+  \d\d:\d\d:\d\d  lift +\d+:\d\d +\+\d+ +\d+\.\d\d +\d+\.\d$')));
      final firstRun = rows.firstWhere((r) => r.contains(' run '));
      expect(firstRun, matches(RegExp(r'^ +\d+  \d\d:\d\d:\d\d  run +\d+:\d\d +\d+:\d\d +-\d+ +\d+\.\d\d +\d+\.\d$')));
      expect(text, isNot(contains('lift lines on the map')));
    });

    test('JSON output round-trips through jsonEncode', () {
      final j = jsonDecode(jsonEncode(report.toJson())) as Map<String, dynamic>;
      expect(j['utcOffset'], '+01:00');
      expect((j['stats'] as Map)['runCount'], 4);
      expect((j['segments'] as List).length, report.segments.length);
      expect(((j['segments'] as List).first as Map)['start'], endsWith('+01:00'));
      expect(j.containsKey('mapLifts'), isFalse);
    });

    test('a file without usable fixes still gives a report', () {
      final empty = TrackReport.of(parseGpx('<gpx creator="x"><trk><trkseg>'
          '<trkpt lat="45" lon="6"><ele>1</ele></trkpt></trkseg></trk></gpx>'));
      expect(empty.stats.isEmpty, isTrue);
      expect(empty.format(), contains('1 fixes: 0 used, 1 without time'));
      expect(empty.format(), contains('nothing to classify'));
    });
  });

  group('expectations', () {
    final report = TrackReport.of(gpx, utcOffset: cet);
    final s = report.stats;
    Map<String, dynamic> truth() => {
          'runs': 4,
          'lifts': 4,
          'verticalM': day.truth.verticalDescentM.round(),
          'topSpeedKmh': 86,
          'maxTopSpeedKmh': 95,
          'utcOffset': '+01:00',
          'liftList': [
            for (final l in report.lifts) {'at': _hm((l.startTime + l.endTime) ~/ 2, cet)},
          ],
          'notes': 'synthetic',
        };

    test('a correct description of the day passes', () {
      final e = TrackExpectations.fromJson(truth());
      expect(e.utcOffset, cet);
      expect(e.check(report), isEmpty);
    });

    test('each wrong number is reported in words', () {
      final e = TrackExpectations.fromJson({
        'runs': 6,
        'lifts': 3,
        'verticalM': 3000,
        'topSpeedKmh': 60,
        'maxTopSpeedKmh': 50,
      });
      final problems = e.check(report);
      expect(problems, hasLength(5));
      expect(problems[0], 'runs: expected 6, got 4');
      expect(problems[1], 'lifts: expected 3, got 4');
      expect(problems[2], 'vertical: expected 3000 m ±10 %, got ${s.verticalDescentM.round()} m');
      expect(problems[3], startsWith('top speed: expected 60 ±8 km/h, got 8'));
      expect(problems[4], contains('above the stated maximum of 50 km/h'));
    });

    test('tolerances widen the checks', () {
      final e = TrackExpectations.fromJson({
        'runs': 5,
        'lifts': 3,
        'verticalM': 2500,
        'topSpeedKmh': 75,
        'tolerance': {'runs': 1, 'lifts': 1, 'verticalPct': 20, 'topSpeedKmh': 15},
      });
      expect(e.check(report), isEmpty);
    });

    test('lift times: a partial list is fine, a time with no lift is not', () {
      final lifts = report.lifts;
      String mid(int i) => _hm((lifts[i].startTime + lifts[i].endTime) ~/ 2, cet);
      expect(
          TrackExpectations.fromJson({
            'liftList': [
              {'at': mid(1)},
              {'at': mid(3)},
            ],
          }).check(report),
          isEmpty);
      // During lunch nobody was on a lift.
      final lunch = report.runs.firstWhere((r) => r.durationMs - r.movingMs > 40 * 60000);
      final noon = _hm(lunch.startTime + lunch.durationMs ~/ 2, cet);
      expect(
          TrackExpectations.fromJson({
            'liftList': [
              {'at': mid(0)},
              {'at': noon, 'name': 'Phantom'},
            ],
          }).check(report),
          ['lift 2 (Phantom): no lift detected at $noon']);
      // Out of order: the second entry can only match a lift after the first.
      expect(
          TrackExpectations.fromJson({
            'liftList': [
              {'at': mid(2)},
              {'at': mid(0)},
            ],
          }).check(report),
          hasLength(1));
      // Names alone must cover the whole day.
      expect(TrackExpectations.fromJson({'liftList': ['A', 'B']}).check(report), ['liftList: 2 listed, 4 detected']);
      expect(TrackExpectations.fromJson({'runList': ['A', 'B', 'C', 'D']}).check(report), isEmpty);
    });

    test('typos are errors, not silently skipped checks', () {
      expect(() => TrackExpectations.fromJson({'run': 4}), throwsFormatException);
      expect(() => TrackExpectations.fromJson({'runs': '4'}), throwsFormatException);
      expect(() => TrackExpectations.fromJson({'tolerance': {'vertical': 5}}), throwsFormatException);
      expect(() => TrackExpectations.fromJson({'liftList': [{'at': '9h12'}]}), throwsFormatException);
      expect(() => TrackExpectations.fromJson({'liftList': [{'time': '09:12'}]}), throwsFormatException);
      expect(() => TrackExpectations.fromJson({'utcOffset': 'CET'}), throwsFormatException);
      expect(() => TrackExpectations.fromJson([]), throwsFormatException);
      expect(TrackExpectations.fromJson({'pending': true}).pending, isTrue);
    });

    test('UTC offsets parse and print', () {
      expect(parseUtcOffset('+01:00'), cet);
      expect(parseUtcOffset('-0330'), const Duration(hours: -3, minutes: -30));
      expect(parseUtcOffset('+2'), const Duration(hours: 2));
      expect(parseUtcOffset('Z'), Duration.zero);
      expect(parseUtcOffset('Paris'), isNull);
      expect(formatUtcOffset(const Duration(hours: -3, minutes: -30)), '-03:30');
    });
  });

  group('lift lines from the map as ground truth', () {
    final lines = _liftLines();

    test('every lift of the day follows its line and is named after it', () {
      expect(lines, hasLength(4));
      final report = TrackReport.of(gpx, map: lines, utcOffset: cet);
      final checks = report.oracle!.single;
      expect(checks.checks.map((c) => c.verdict), everyElement(LiftVerdict.matched));
      expect(checks.checks.map((c) => c.ride.way.name), ['Lift 1', 'Lift 2', 'Lift 3', 'Lift 4']);
      expect(checks.unconfirmed, isEmpty);
      expect(checks.clean, isTrue);
      expect(report.lifts.map((l) => l.name), ['Lift 1', 'Lift 2', 'Lift 3', 'Lift 4']);
      expect(report.format(), contains('lift lines on the map: 4 rides; 4 detected, 0 missed, 0 partly, 0 split, 0 merged; 0 detected'));
      expect((report.toJson()['mapLifts'] as List).length, 4);
      // Rides start and end with the detected lift, give or take the station.
      for (final c in checks.checks) {
        expect((c.ride.startTime - c.detected.single.startTime).abs(), lessThan(45000));
        expect((c.ride.endTime - c.detected.single.endTime).abs(), lessThan(45000));
        expect(c.ride.gainM, closeTo(c.detected.single.verticalGainM, 30));
      }
      final e = TrackExpectations.fromJson({
        'liftsMatchMap': true,
        'liftList': ['Lift 1', 'lift 2', 'Lift 3', 'Lift 4'],
      });
      expect(e.check(report), isEmpty);
      expect(TrackExpectations.fromJson({'liftList': ['Lift 1', 'Other', 'Lift 3', 'Lift 4']}).check(report),
          ['lift 2 (Other): detected as "Lift 2"']);
    });

    test('a classifier that sees no lifts is caught: all rides missed', () {
      // The classifier is kept from using the lines itself: this is about the
      // check, which must not depend on what it checks.
      final blind = TrackReport.of(gpx,
          classifier: const MotionClassifier(ClassifierConfig(minLiftVerticalM: 1e9)),
          map: lines,
          liftLines: false,
          utcOffset: cet);
      expect(blind.stats.liftCount, 0);
      final checks = blind.oracle!.single;
      expect(checks.checks, hasLength(4));
      expect(checks.count(LiftVerdict.missed), 4);
      expect(blind.format(), contains('MISSED'));
      final problems = TrackExpectations.fromJson({'liftsMatchMap': true}).check(blind);
      expect(problems, hasLength(4));
      expect(problems.first, startsWith('map lift Lift 1 at '));
      // Without map data the requirement cannot be met either.
      expect(TrackExpectations.fromJson({'liftsMatchMap': true}).check(TrackReport.of(gpx)), hasLength(1));
    });

    test('skiing down under a lift line is not a ride; nor is a line elsewhere', () {
      final a = const MotionClassifier().analyze(day.points);
      final run = a.runs.first;
      final under = MapWay(id: 9, kind: MapWayKind.lift, name: 'Under', detail: 'chair_lift', coords: [
        a.points[run.endIndex].lat, a.points[run.endIndex].lon, //
        a.points[run.startIndex].lat, a.points[run.startIndex].lon,
      ]);
      const far = MapWay(id: 10, kind: MapWayKind.lift, name: 'Far', detail: 'gondola', coords: [46.0, 7.0, 46.01, 7.0]);
      const piste = MapWay(id: 11, kind: MapWayKind.piste, name: 'P', detail: 'easy', coords: [45.3, 6.5, 45.4, 6.6]);
      // The day's lifts go back up the lines of its runs, so look at the run alone.
      final pts = a.points.sublist(run.startIndex, run.endIndex + 1);
      final alt = a.altitude.sublist(run.startIndex, run.endIndex + 1);
      expect(findLiftRides(pts, [under, far, piste], altitude: alt), isEmpty);
      // The same fixes ridden upwards (time reversed) are a ride.
      final up = [
        for (int i = pts.length - 1; i >= 0; i--)
          TrackPoint(t: pts.first.t + pts.last.t - pts[i].t, lat: pts[i].lat, lon: pts[i].lon, alt: pts[i].alt),
      ];
      expect(findLiftRides(up, [under, far, piste]).single.way.name, 'Under');
      final cmp = compareLifts(a, const []);
      expect(cmp.checks, isEmpty);
      expect(cmp.unconfirmed, hasLength(4));
      expect(cmp.clean, isFalse);
    });

    test('split and merged lifts are told apart', () {
      final a = const MotionClassifier().analyze(day.points);
      final rides = findLiftRides(a.points, lines, altitude: a.altitude);
      expect(rides, hasLength(4));
      Segment lift(int from, int to) => Segment(
          type: SegmentType.lift, startIndex: 0, endIndex: 0, startTime: from, endTime: to, verticalGainM: 100);
      TrackAnalysis withLifts(List<Segment> lifts) => TrackAnalysis(
          points: a.points, altitude: a.altitude, speed: a.speed, segments: lifts, stats: a.stats, config: a.config);
      final r0 = rides[0], r1 = rides[1];
      final mid = (r0.startTime + r0.endTime) ~/ 2;
      final split = compareLifts(
          withLifts([lift(r0.startTime, mid - 20000), lift(mid + 20000, r0.endTime), lift(r1.startTime, r1.endTime)]),
          rides.sublist(0, 2));
      expect(split.checks.map((c) => c.verdict), [LiftVerdict.split, LiftVerdict.matched]);
      final merged = compareLifts(withLifts([lift(r0.startTime, r1.endTime)]), rides.sublist(0, 2));
      expect(merged.checks.map((c) => c.verdict), [LiftVerdict.merged, LiftVerdict.merged]);
      // A lift that covers only a part of the ride does not count as detected.
      final part = compareLifts(withLifts([lift(r0.startTime, r0.startTime + r0.durationMs ~/ 3)]), [r0]);
      expect(part.checks.single.verdict, LiftVerdict.partial);
      expect(part.checks.single.covered, closeTo(1 / 3, 0.01));
    });

    test('map files: Overpass JSON and the app\'s stored form are both read', () {
      const overpass = '{"version":0.6,"elements":[{"type":"way","id":7,"tags":{"aerialway":"gondola","name":"G"},'
          '"geometry":[{"lat":45.1,"lon":6.1},{"lat":45.2,"lon":6.2}]}]}';
      expect(readMapWays(overpass).single.name, 'G');
      expect(readMapWays(encodeWays(lines)).map((w) => w.name), ['Lift 1', 'Lift 2', 'Lift 3', 'Lift 4']);
      expect(() => readMapWays('{"foo":1}'), throwsFormatException);
    });
  });
}

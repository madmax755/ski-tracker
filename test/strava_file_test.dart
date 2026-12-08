import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/gpx_import.dart';
import 'package:skitracker/core/heart_rate.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/strava_file.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:xml/xml.dart';

import 'support/synthetic_day.dart';

const _gpx = 'http://www.topografix.com/GPX/1/1';
const _tpx = 'http://www.garmin.com/xmlschemas/TrackPointExtension/v1';

/// Two recordings of a morning: lift, run, lift, run; then after lunch a
/// lift and a run, the second with pressure on every fix.
({List<TrackAnalysis> sessions, DayStats stats}) _day() {
  const classifier = MotionClassifier();
  final am = SyntheticDayGenerator(seed: 5, start: DateTime.utc(2026, 1, 15, 8, 30))
    ..idle(60)
    ..lift(gainM: 400, speed: 4, vertRate: 2)
    ..idle(30)
    ..ski(dropM: 400, speed: 12)
    ..idle(30)
    ..lift(gainM: 400, speed: 4, vertRate: 2)
    ..idle(30)
    ..ski(dropM: 400, speed: 12)
    ..idle(60);
  final pm = SyntheticDayGenerator(seed: 6, start: DateTime.utc(2026, 1, 15, 13, 0))
    ..idle(60)
    ..lift(gainM: 300, speed: 4, vertRate: 2)
    ..idle(30)
    ..ski(dropM: 300, speed: 10)
    ..idle(60);
  final pmPoints = [
    for (final p in pm.build().points)
      TrackPoint(t: p.t, lat: p.lat, lon: p.lon, alt: p.alt, speed: p.speed, accuracy: p.accuracy, heading: p.heading,
          pressure: 1013.25 * math.pow(1 - p.alt / 44330.77, 5.255)),
  ];
  final sessions = [classifier.analyze(am.build().points), classifier.analyze(pmPoints)];
  return (sessions: sessions, stats: DayStats.combine(sessions.map((s) => s.stats)));
}

void main() {
  final day = _day();
  final tracks = [for (final s in day.sessions) StravaTrack.of(s)];
  final first = day.sessions.first.points.first.t;
  final heart = HeartSeries.of([
    // Only the morning: the watch was off after lunch.
    for (int t = first; t < day.sessions.first.points.last.t; t += 30000) (t, 120 + (t - first) % 7),
  ]);

  group('the file', () {
    final built = buildStravaGpx(tracks, name: 'Les Menuires · 3 runs · 1,100 m', description: 'Line one\nLine & two',
        heart: heart);
    final doc = XmlDocument.parse(built.gpx);
    final gpx = doc.rootElement;

    test('is GPX 1.1 with one track and a segment per recording', () {
      expect(gpx.name.local, 'gpx');
      expect(gpx.getAttribute('version'), '1.1');
      expect(gpx.name.namespaceUri, _gpx);
      final trks = gpx.findElements('trk', namespaceUri: _gpx).toList();
      expect(trks, hasLength(1), reason: 'one activity for the day');
      final segs = trks.single.findElements('trkseg', namespaceUri: _gpx).toList();
      expect(segs, hasLength(2));
      for (int i = 0; i < 2; i++) {
        expect(segs[i].findElements('trkpt', namespaceUri: _gpx).length, day.sessions[i].points.length);
      }
      expect(built.facts.points, tracks.fold<int>(0, (n, t) => n + t.points.length));
    });

    test('every point has a time (Strava requires it), a position and the app\'s height', () {
      final pts = gpx.findAllElements('trkpt', namespaceUri: _gpx).toList();
      final all = [for (final s in day.sessions) for (int i = 0; i < s.points.length; i++) (s.points[i], s.altitude[i])];
      expect(pts.length, all.length);
      for (int i = 0; i < pts.length; i += 97) {
        final e = pts[i];
        final time = e.getElement('time', namespaceUri: _gpx)!.innerText;
        expect(time, endsWith('Z'), reason: 'UTC; Strava shows it in the local time of the place');
        expect(DateTime.parse(time).millisecondsSinceEpoch, all[i].$1.t);
        expect(double.parse(e.getAttribute('lat')!), closeTo(all[i].$1.lat, 1e-7));
        expect(double.parse(e.getElement('ele', namespaceUri: _gpx)!.innerText), closeTo(all[i].$2, 0.05),
            reason: 'the smoothed, barometer-fused height, not the raw GPS one');
      }
    });

    test('lifts stay in: the whole day is there, lift stretches included', () {
      final lift = day.sessions.first.lifts.first;
      final times = {for (final e in gpx.findAllElements('time', namespaceUri: _gpx)) e.innerText};
      final p = day.sessions.first.points;
      for (int i = lift.startIndex; i <= lift.endIndex; i += 10) {
        expect(times, contains(p[i].time.toIso8601String()));
      }
    });

    test('heart rate in Garmin\'s TrackPointExtension v1, only where the watch measured', () {
      final hr = gpx.findAllElements('hr', namespaceUri: _tpx).toList();
      expect(hr, isNotEmpty);
      expect(hr.length, built.facts.heartPoints);
      expect(hr.length, lessThan(built.facts.points), reason: 'nothing after lunch');
      for (final e in hr) {
        expect(int.parse(e.innerText), inInclusiveRange(120, 126));
        expect(e.parentElement!.name.local, 'TrackPointExtension');
        expect(e.parentElement!.parentElement!.name.local, 'extensions');
      }
      final noHeart = buildStravaGpx(tracks, name: 'x');
      expect(noHeart.gpx, isNot(contains('gpxtpx:hr')));
      expect(noHeart.facts.heartPoints, 0);
    });

    test('name and description, escaped', () {
      final meta = gpx.getElement('metadata', namespaceUri: _gpx)!;
      expect(meta.getElement('name', namespaceUri: _gpx)!.innerText, 'Les Menuires · 3 runs · 1,100 m');
      final trk = gpx.getElement('trk', namespaceUri: _gpx)!;
      expect(trk.getElement('name', namespaceUri: _gpx)!.innerText, 'Les Menuires · 3 runs · 1,100 m');
      expect(trk.getElement('desc', namespaceUri: _gpx)!.innerText, 'Line one\nLine & two');
      expect(built.gpx, contains('Line &amp; two'));
    });

    test('says "with barometer" only when the heights come from one', () {
      expect(gpx.getAttribute('creator'), 'Fall Line with barometer');
      expect(built.facts.barometer, isTrue);
      final gpsOnly = buildStravaGpx([tracks.first], name: 'x');
      expect(XmlDocument.parse(gpsOnly.gpx).rootElement.getAttribute('creator'), 'Fall Line');
      expect(gpsOnly.facts.barometer, isFalse);
    });

    test('reads back as the same day', () {
      final back = parseGpx(built.gpx);
      expect(back.pointsInFile, built.facts.points);
      expect(back.droppedNoTime, 0);
      expect(back.droppedBadPosition, 0);
    });
  });

  group('name and description', () {
    const stats = DayStats(runCount: 12, liftCount: 11, verticalDescentM: 6480.4, skiDistanceM: 41230, topSpeed: 24.3,
        maxAltitudeM: 2850, liftMs: 6300000);

    test('place, runs and vertical', () {
      expect(stravaActivityName(stats, place: 'Les Menuires'), 'Les Menuires · 12 runs · 6,480 m');
      expect(stravaActivityName(stats), 'Ski day · 12 runs · 6,480 m');
      expect(stravaActivityName(stats, place: '  '), 'Ski day · 12 runs · 6,480 m');
      expect(stravaActivityName(stats, sport: StravaSport.snowboard), 'Snowboard day · 12 runs · 6,480 m');
      expect(stravaActivityName(const DayStats(runCount: 1, verticalDescentM: 310), place: 'Val Thorens'),
          'Val Thorens · 1 run · 310 m');
    });

    test('the description carries the app\'s own numbers, in the chosen units', () {
      useMiles = false;
      expect(stravaDescription(stats), '12 runs · 6,480 m vertical · 41.2 km skied\n'
          'Top speed 87.5 km/h · Highest 2,850 m\n'
          '11 lifts · 1h 45m on lifts\n'
          'Recorded with Fall Line');
      useMiles = true;
      addTearDown(() => useMiles = false);
      expect(stravaDescription(stats), contains('25.6 mi skied'));
      expect(stravaDescription(stats), contains('54.4 mph'));
      expect(stravaDescription(const DayStats(runCount: 1)), isNot(contains('lifts')));
    });

    test('sport, external id and file name', () {
      expect(StravaSport.alpineSki.apiName, 'AlpineSki');
      expect(StravaSport.snowboard.apiName, 'Snowboard');
      expect(StravaSport.parse('snowboard'), StravaSport.snowboard);
      expect(StravaSport.parse(null), StravaSport.alpineSki);
      expect(StravaSport.parse('nonsense'), StravaSport.alpineSki);
      expect(stravaExternalId(20260115, 1768465800000), 'fall-line-20260115-1768465800000');
      expect(stravaFileName(20260115), 'ski-2026-01-15-strava.gpx');
    });
  });
}

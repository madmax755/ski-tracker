import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/gpx.dart';
import 'package:skitracker/core/gpx_import.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/track_point.dart';

import 'support/synthetic_day.dart';

int utc(int y, int mo, int d, int h, int mi, int s, [int ms = 0]) =>
    DateTime.utc(y, mo, d, h, mi, s, ms).millisecondsSinceEpoch;

void main() {
  group('round trip of our own export', () {
    test('every field of every fix comes back to the printed precision', () {
      final t0 = utc(2026, 12, 7, 9, 30, 15);
      final pts = [
        TrackPoint(
            t: t0, lat: 45.32512344, lon: 6.53987654, alt: 1851.26, speed: 12.345, accuracy: 4.74, heading: 181.26, pressure: 812.347),
        TrackPoint(t: t0 + 1000, lat: 45.3250, lon: 6.5399, alt: 1849.0, speed: 0, accuracy: 6, heading: 0),
        TrackPoint(t: t0 + 2500, lat: -45.5, lon: -6.25, alt: -3.2), // nothing optional
        TrackPoint(t: t0 + 3123, lat: 45.1, lon: 6.1, alt: 2000, pressure: 795),
      ];
      final back = parseGpx(buildGpx([GpxTrack('Morning <1> & "more"', pts)], name: 'Mon 7 Dec'));
      expect(back.isOwnExport, isTrue);
      expect(back.version, '1.1');
      expect(back.name, 'Mon 7 Dec');
      expect(back.truncated, isFalse);
      expect(back.pointsInFile, 4);
      expect(back.droppedNoTime + back.droppedBadPosition + back.missingElevation, 0);
      expect(back.tracks.single.name, 'Morning <1> & "more"');
      expect(back.tracks.single.type, 'skiing');
      final got = back.tracks.single.segments.single;
      expect(got.length, pts.length);
      double r(double v, int digits) => double.parse(v.toStringAsFixed(digits));
      for (int i = 0; i < pts.length; i++) {
        final a = pts[i], b = got[i];
        expect(b.t, a.t);
        expect(b.lat, r(a.lat, 7));
        expect(b.lon, r(a.lon, 7));
        expect(b.alt, r(a.alt, 1));
        expect(b.speed, a.speed < 0 ? -1 : r(a.speed, 2));
        expect(b.heading, a.heading < 0 ? -1 : r(a.heading, 1));
        expect(b.accuracy, a.accuracy < 0 ? -1 : r(a.accuracy, 1));
        expect(b.pressure, a.pressure < 0 ? -1 : r(a.pressure, 2));
      }
      // A second trip through changes nothing at all.
      expect(buildGpx([GpxTrack('x', got)]), buildGpx([GpxTrack('x', parseGpx(buildGpx([GpxTrack('x', got)])).tracks.single.points)]));
    });

    test('a full day exported as two recordings classifies exactly as before', () {
      final day = SyntheticDayGenerator.fullDay(seed: 11);
      final half = day.points.length ~/ 2;
      final parts = [day.points.sublist(0, half), day.points.sublist(half)];
      final back = parseGpx(buildGpx([
        GpxTrack('Session 1', parts[0]),
        const GpxTrack('Empty', []),
        GpxTrack('Session 2', parts[1]),
      ]));
      expect(back.recordings.length, 2);
      const classifier = MotionClassifier();
      for (int i = 0; i < 2; i++) {
        expect(back.recordings[i].length, parts[i].length);
        // Coordinates lose sub-centimetre digits in the file, so compare what
        // matters: the same fixes survive cleaning and the day reads the same.
        final a = classifier.analyze(parts[i]), b = classifier.analyze(back.recordings[i]);
        expect(b.points.length, a.points.length);
        expect(b.segments.map((s) => s.type).toList(), a.segments.map((s) => s.type).toList());
        expect(b.stats.runCount, a.stats.runCount);
        expect(b.stats.liftCount, a.stats.liftCount);
        expect(b.stats.verticalDescentM, closeTo(a.stats.verticalDescentM, 2));
        expect(b.stats.topSpeed, closeTo(a.stats.topSpeed, 0.02));
      }
    });
  });

  group('files from other apps', () {
    test('Garmin: TrackPointExtension v1 under another prefix, long decimals', () {
      final g = parseGpx('''<?xml version="1.0" encoding="UTF-8"?>
<gpx creator="Garmin Connect" version="1.1"
  xmlns:ns3="http://www.garmin.com/xmlschemas/TrackPointExtension/v1"
  xmlns="http://www.topografix.com/GPX/1/1">
  <metadata><link href="connect.garmin.com"><text>Garmin Connect</text></link><time>2024-12-24T10:45:36.000Z</time></metadata>
  <trk>
    <name>Resort Skiing</name>
    <type>resort_skiing</type>
    <trkseg>
      <trkpt lat="45.39648220874369144439697265625" lon="6.58693796955049037933349609375">
        <ele>1895.5999755859375</ele>
        <time>2024-12-24T10:45:30.000Z</time>
        <extensions><ns3:TrackPointExtension><ns3:hr>91</ns3:hr><ns3:atemp>3.0</ns3:atemp></ns3:TrackPointExtension></extensions>
      </trkpt>
      <trkpt lat="45.3966" lon="6.5872">
        <ele>1893.4</ele>
        <time>2024-12-24T10:45:35.000Z</time>
        <extensions><ns3:TrackPointExtension><ns3:speed>7.25</ns3:speed><ns3:course>312.5</ns3:course></ns3:TrackPointExtension></extensions>
      </trkpt>
    </trkseg>
  </trk>
</gpx>''');
      expect(g.creator, 'Garmin Connect');
      expect(g.isOwnExport, isFalse);
      expect(g.name, isNull);
      expect(g.tracks.single.name, 'Resort Skiing');
      expect(g.tracks.single.type, 'resort_skiing');
      final p = g.tracks.single.points;
      expect(p[0].t, utc(2024, 12, 24, 10, 45, 30));
      expect(p[0].lat, closeTo(45.396482208743, 1e-12));
      expect(p[0].alt, closeTo(1895.6, 1e-3));
      expect([p[0].speed, p[0].heading, p[0].accuracy, p[0].pressure], [-1, -1, -1, -1]);
      expect(p[1].speed, 7.25);
      expect(p[1].heading, 312.5);
    });

    test('GPX 1.0 logger: bare speed/course, hdop, several tracks and segments', () {
      final g = parseGpx('''<?xml version="1.0"?>
<gpx version="1.0" creator="GPSLogger" xmlns="http://www.topografix.com/GPX/1/0">
<name>Tuesday</name>
<time>2025-02-11T08:00:00Z</time>
<wpt lat="45.0" lon="6.0"><name>Hut</name><time>2025-02-11T12:00:00Z</time></wpt>
<trk><name>am</name><trkseg>
<trkpt lat="45.30" lon="6.58"><ele>2300.5</ele><time>2025-02-11T08:00:00Z</time><course>12.5</course><speed>3.5</speed><hdop>0.9</hdop><sat>14</sat></trkpt>
<trkpt lat="45.31" lon="6.58"><time>2025-02-11T08:00:05Z</time><speed>4</speed></trkpt>
</trkseg><trkseg/><trkseg>
<trkpt lat="45.32" lon="6.58"><ele>2290</ele><time>2025-02-11T08:10:00Z</time><course>360</course><hdop>12</hdop></trkpt>
</trkseg></trk>
<trk><name>pm</name><trkseg>
<trkpt lat="45.33" lon="6.58"><ele>2280</ele><time>2025-02-11T13:00:00Z</time></trkpt>
</trkseg></trk>
</gpx>''');
      expect(g.version, '1.0');
      expect(g.name, 'Tuesday');
      expect(g.tracks.map((t) => t.name), ['am', 'pm']);
      expect(g.tracks[0].segments.map((s) => s.length), [2, 1]); // the empty <trkseg/> is not kept
      expect(g.pointsInFile, 4); // the waypoint is not a track point
      expect(g.missingElevation, 1);
      final a = g.tracks[0].segments[0];
      expect(a[0].speed, 3.5);
      expect(a[0].heading, 12.5);
      expect(a[0].accuracy, closeTo(4.5, 1e-9)); // hdop 0.9 x 5 m
      expect(a[1].alt.isNaN, isTrue);
      expect(a[1].speed, 4);
      expect(g.tracks[0].segments[1][0].heading, 0); // 360 is north
      expect(g.tracks[0].segments[1][0].accuracy, closeTo(60, 1e-9));
      // Not ours: the whole file is one recording.
      expect(g.recordings.single.length, 4);
      // hdop can be ignored altogether.
      expect(parseGpx('<gpx><trk><trkseg><trkpt lat="1" lon="1"><time>2025-02-11T08:00:00Z</time><hdop>3</hdop></trkpt></trkseg></trk></gpx>',
              hdopToMetres: 0)
          .tracks
          .single
          .points
          .single
          .accuracy,
          -1);
    });

    test('OsmAnd stores accuracy in metres under hdop and speed in its own extension', () {
      final g = parseGpx('''<gpx version="1.1" creator="OsmAnd~ 4.6.6" xmlns="http://www.topografix.com/GPX/1/1" xmlns:osmand="https://osmand.net">
<trk><trkseg>
<trkpt lat="47.12" lon="10.25"><ele>1800</ele><time>2025-01-05T09:00:00Z</time><hdop>7.5</hdop>
<extensions><osmand:speed>9.1</osmand:speed><osmand:heading>271</osmand:heading></extensions></trkpt>
</trkseg></trk></gpx>''');
      final p = g.tracks.single.points.single;
      expect(p.accuracy, 7.5);
      expect(p.speed, 9.1);
      expect(p.heading, 271);
    });

    test('time formats: fractions, offsets, no zone; unusable times are dropped and counted', () {
      String pt(String time) => '<trkpt lat="45.3" lon="6.5"><ele>1</ele>$time</trkpt>';
      final g = parseGpx('<gpx version="1.1" creator="x"><trk><trkseg>'
          '${pt('<time>2025-01-05T09:00:00Z</time>')}'
          '${pt('<time>2025-01-05T09:00:01.5Z</time>')}'
          '${pt('<time>2025-01-05T09:00:02.123456Z</time>')}'
          '${pt('<time>2025-01-05T10:00:03+01:00</time>')}'
          '${pt('<time>2025-01-05T04:00:04.250-0500</time>')}'
          '${pt('<time> 2025-01-05T09:00:05 </time>')}' // no zone: UTC
          '${pt('<time>2025-01-05 09:00:06</time>')}'
          '${pt('')}'
          '${pt('<time></time>')}'
          '${pt('<time>2025-01-05</time>')}'
          '${pt('<time>yesterday</time>')}'
          '${pt('<extensions><time>2025-01-05T09:00:07Z</time></extensions>')}' // not the fix time
          '</trkseg></trk></gpx>');
      final base = utc(2025, 1, 5, 9, 0, 0);
      expect(g.tracks.single.points.map((p) => p.t - base), [0, 1500, 2123, 3000, 4250, 5000, 6000]);
      expect(g.pointsInFile, 12);
      expect(g.droppedNoTime, 5);
      expect(g.utcOffset, isNull); // first fix is in UTC
      expect(parseGpx('<gpx><trk><trkseg>${pt('<time>2025-01-05T10:00:03.000+01:00</time>')}</trkseg></trk></gpx>').utcOffset,
          const Duration(hours: 1));
      expect(parseGpx('<gpx><trk><trkseg>${pt('<time>2025-01-05T04:00:04-0330</time>')}</trkseg></trk></gpx>').utcOffset,
          const Duration(hours: -3, minutes: -30));
      expect(parseGpxTime('2025-01-05T09:00:00z'), base);
      expect(parseGpxTime('2025-01-05T10:00:00+01'), base);
    });

    test('bad positions are dropped; odd values become unknown', () {
      String pt(String lat, String lon, [String body = '']) =>
          '<trkpt lat="$lat" lon="$lon"><time>2025-01-05T09:00:00Z</time>$body</trkpt>';
      final g = parseGpx('<gpx><trk><trkseg>'
          '${pt('45,3', '6,5', '<ele>1800,5</ele>')}' // decimal commas
          '${pt('0', '0')}'
          '${pt('91', '6')}'
          '${pt('NaN', '6')}'
          '${pt('', '6')}'
          '<trkpt lon="6"><time>2025-01-05T09:00:00Z</time></trkpt>'
          '${pt('45.3', '6.5', '<ele>NaN</ele><speed>-1</speed><course>-5</course><hdop>0</hdop>')}'
          '${pt('45.3', '6.5', '<ele>123456</ele><speed>fast</speed>')}'
          '</trkseg></trk></gpx>');
      expect(g.droppedBadPosition, 5);
      final p = g.tracks.single.points;
      expect(p.length, 3);
      expect(p[0].lat, 45.3);
      expect(p[0].alt, 1800.5);
      expect(p[1].alt.isNaN, isTrue);
      expect([p[1].speed, p[1].heading, p[1].accuracy], [-1, -1, -1]);
      expect(p[2].alt.isNaN, isTrue);
      expect(p[2].speed, -1);
      expect(g.missingElevation, 2);
    });

    test('tracks stored out of order are put in time order for classification', () {
      String trk(String name, List<int> secs) => '<trk><name>$name</name><trkseg>${[
            for (final s in secs)
              '<trkpt lat="45.3" lon="6.5"><ele>$s</ele><time>${DateTime.utc(2025, 1, 5, 9, 0, s).toIso8601String()}</time></trkpt>'
          ].join()}</trkseg></trk>';
      final g = parseGpx('<gpx creator="Other">${trk('late', [20, 21, 22])}${trk('early', [1, 2, 20])}</gpx>');
      expect(g.tracks.map((t) => t.name), ['late', 'early']); // as stored
      expect(g.recordings.single.map((p) => p.alt.round()), [1, 2, 20, 20, 21, 22]);
    });

    test('a file cut off mid-way keeps every complete fix', () {
      final day = SyntheticDayGenerator.fullDay(seed: 4);
      final full = buildGpx([GpxTrack('Day', day.points.sublist(0, 500))]);
      final cut = full.substring(0, full.indexOf('<trkpt', full.length ~/ 2) + 30); // inside a start tag
      final g = parseGpx(cut);
      expect(g.truncated, isTrue);
      expect(g.tracks.single.points.length, inInclusiveRange(240, 260));
      expect(g.tracks.single.points.last.t, day.points[g.tracks.single.points.length - 1].t);
      // Cut cleanly between two fixes: still flagged, nothing lost.
      final clean = full.substring(0, full.indexOf('      <trkpt', full.length ~/ 2));
      final c = parseGpx(clean);
      expect(c.truncated, isTrue);
      expect(c.pointCount, c.pointsInFile);
      expect(parseGpx(full).truncated, isFalse);
    });

    test('text that is not GPX is refused', () {
      expect(() => parseGpx(''), throwsFormatException);
      expect(() => parseGpx('hello'), throwsFormatException);
      expect(() => parseGpx('<kml><Document/></kml>'), throwsFormatException);
      expect(() => parseGpx('{"type":"FeatureCollection"}'), throwsFormatException);
    });

    test('a UTF-8 byte-order mark and CDATA names are fine', () {
      final g = parseGpxBytes([
        0xEF, 0xBB, 0xBF, //
        ...'<gpx creator="x"><trk><name><![CDATA[Combe & Vallon]]></name><trkseg/></trk></gpx>'.codeUnits,
      ]);
      expect(g.tracks.single.name, 'Combe & Vallon');
      expect(g.pointCount, 0);
      expect(g.recordings, isEmpty);
    });
  });
}

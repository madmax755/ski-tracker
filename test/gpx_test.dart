import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/gpx.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:xml/xml.dart';

import 'support/synthetic_day.dart';

void main() {
  test('GPX export is well-formed GPX 1.1 with every point, time, elevation and speed', () {
    final t0 = DateTime.utc(2026, 12, 7, 9, 30, 15).millisecondsSinceEpoch;
    final pts = [
      TrackPoint(t: t0, lat: 45.3251234, lon: 6.5398765, alt: 1851.26, speed: 12.345, accuracy: 5, heading: 181.2),
      TrackPoint(t: t0 + 1000, lat: 45.3250, lon: 6.5399, alt: 1849.0, speed: 0, accuracy: 6, heading: 0),
      TrackPoint(t: t0 + 2500, lat: -45.5, lon: -6.25, alt: -3.2), // no speed/heading
    ];
    final gpx = buildGpx([GpxTrack('Morning <1> & "more"', pts)], name: 'Mon 7 Dec');
    final doc = XmlDocument.parse(gpx); // throws if malformed
    final root = doc.rootElement;
    expect(root.name.local, 'gpx');
    expect(root.getAttribute('version'), '1.1');
    expect(root.getAttribute('creator'), 'Ski Tracker');
    expect(root.getAttribute('xmlns'), 'http://www.topografix.com/GPX/1/1');
    expect(doc.findAllElements('metadata').single.findElements('name').single.innerText, 'Mon 7 Dec');
    expect(doc.findAllElements('trk').single.findElements('name').single.innerText, 'Morning <1> & "more"');

    final trkpts = doc.findAllElements('trkpt').toList();
    expect(trkpts.length, 3);
    expect(trkpts[0].getAttribute('lat'), '45.3251234');
    expect(trkpts[0].getAttribute('lon'), '6.5398765');
    expect(trkpts[0].findElements('ele').single.innerText, '1851.3');
    expect(trkpts[0].findElements('time').single.innerText, '2026-12-07T09:30:15.000Z');
    expect(trkpts[0].findAllElements('gpxtpx:speed').single.innerText, '12.35');
    expect(trkpts[0].findAllElements('gpxtpx:course').single.innerText, '181.2');
    expect(trkpts[1].findAllElements('gpxtpx:speed').single.innerText, '0.00');
    expect(trkpts[2].getAttribute('lat'), '-45.5000000');
    expect(trkpts[2].findElements('ele').single.innerText, '-3.2');
    expect(trkpts[2].findElements('time').single.innerText, '2026-12-07T09:30:17.500Z');
    expect(trkpts[2].findElements('extensions'), isEmpty);
    // ele must come before time (GPX schema order).
    final children = trkpts[0].childElements.map((e) => e.name.local).toList();
    expect(children, ['ele', 'time', 'extensions']);
  });

  test('one trk per recording; empty recordings are skipped', () {
    final day = SyntheticDayGenerator.fullDay(seed: 3);
    final half = day.points.length ~/ 2;
    final gpx = buildGpx([
      GpxTrack('Session 1', day.points.sublist(0, half)),
      const GpxTrack('Empty', []),
      GpxTrack('Session 2', day.points.sublist(half)),
    ]);
    final doc = XmlDocument.parse(gpx);
    final trks = doc.findAllElements('trk').toList();
    expect(trks.length, 2);
    expect(trks[0].findAllElements('trkpt').length, half);
    expect(trks[1].findAllElements('trkpt').length, day.points.length - half);
    // Times are strictly increasing and parse back to the originals.
    final times = doc.findAllElements('time').skip(1).map((e) => DateTime.parse(e.innerText)).toList();
    expect(times.length, day.points.length);
    expect(times.first.millisecondsSinceEpoch, day.points.first.t);
    expect(times.last.millisecondsSinceEpoch, day.points.last.t);
  });

  test('empty export is still valid XML', () {
    final doc = XmlDocument.parse(buildGpx(const []));
    expect(doc.findAllElements('trk'), isEmpty);
  });
}

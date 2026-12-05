import 'track_point.dart';

String _xmlEscape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

/// One `<trk>` in the exported file.
class GpxTrack {
  final String name;
  final List<TrackPoint> points;
  const GpxTrack(this.name, this.points);
}

/// Serialise recordings as GPX 1.1 (one `<trk>` per recording).
///
/// Speed and course go into Garmin's TrackPointExtension v2, which most tools
/// (Strava, GPXSee, QGIS, Slopes import) understand; plain GPX 1.1 has no
/// speed element.
String buildGpx(List<GpxTrack> tracks, {String creator = 'Ski Tracker', String? name}) {
  final b = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<gpx version="1.1" creator="${_xmlEscape(creator)}"'
        ' xmlns="http://www.topografix.com/GPX/1/1"'
        ' xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v2"'
        ' xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"'
        ' xsi:schemaLocation="http://www.topografix.com/GPX/1/1 http://www.topografix.com/GPX/1/1/gpx.xsd">');
  TrackPoint? first;
  for (final t in tracks) {
    if (t.points.isNotEmpty) {
      first = t.points.first;
      break;
    }
  }
  b.writeln('  <metadata>');
  if (name != null) b.writeln('    <name>${_xmlEscape(name)}</name>');
  if (first != null) b.writeln('    <time>${first.time.toIso8601String()}</time>');
  b.writeln('  </metadata>');
  for (final t in tracks) {
    if (t.points.isEmpty) continue;
    b
      ..writeln('  <trk>')
      ..writeln('    <name>${_xmlEscape(t.name)}</name>')
      ..writeln('    <type>skiing</type>')
      ..writeln('    <trkseg>');
    for (final p in t.points) {
      b.write('      <trkpt lat="${p.lat.toStringAsFixed(7)}" lon="${p.lon.toStringAsFixed(7)}">');
      b.write('<ele>${p.alt.toStringAsFixed(1)}</ele>');
      b.write('<time>${p.time.toIso8601String()}</time>');
      final hasSpeed = p.speed >= 0;
      final hasCourse = p.heading >= 0;
      if (hasSpeed || hasCourse) {
        b.write('<extensions><gpxtpx:TrackPointExtension>');
        if (hasSpeed) b.write('<gpxtpx:speed>${p.speed.toStringAsFixed(2)}</gpxtpx:speed>');
        if (hasCourse) b.write('<gpxtpx:course>${p.heading.toStringAsFixed(1)}</gpxtpx:course>');
        b.write('</gpxtpx:TrackPointExtension></extensions>');
      }
      b.writeln('</trkpt>');
    }
    b
      ..writeln('    </trkseg>')
      ..writeln('  </trk>');
  }
  b.writeln('</gpx>');
  return b.toString();
}

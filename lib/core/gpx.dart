import 'track_point.dart';

/// `creator` attribute of files written by [buildGpx]; the importer uses it to
/// recognise our own exports.
const String gpxCreator = 'Fall Line: Ski Tracker';

/// Namespace of the two per-fix values no common GPX extension carries:
/// `<skt:accuracy>` (horizontal accuracy, m) and `<skt:pressure>` (barometer,
/// hPa). Other tools ignore elements they do not know inside `<extensions>`.
const String gpxExtensionNamespace = 'urn:skitracker:gpx:1';

/// [s] as XML text or attribute value.
String xmlEscape(String s) => s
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

bool _known(double v) => v >= 0 && v.isFinite;

/// Serialise recordings as GPX 1.1 (one `<trk>` per recording).
///
/// Speed and course go into Garmin's TrackPointExtension v2, which most tools
/// (Strava, GPXSee, QGIS, Slopes import) understand; plain GPX 1.1 has no
/// speed element. Accuracy and pressure follow in our own namespace, so that
/// `parseGpx` gets back every field of every fix: an exported day can be
/// re-classified exactly as the phone saw it.
String buildGpx(List<GpxTrack> tracks, {String creator = gpxCreator, String? name}) {
  final b = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<gpx version="1.1" creator="${xmlEscape(creator)}"'
        ' xmlns="http://www.topografix.com/GPX/1/1"'
        ' xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v2"'
        ' xmlns:skt="$gpxExtensionNamespace"'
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
  if (name != null) b.writeln('    <name>${xmlEscape(name)}</name>');
  if (first != null) b.writeln('    <time>${first.time.toIso8601String()}</time>');
  b.writeln('  </metadata>');
  for (final t in tracks) {
    if (t.points.isEmpty) continue;
    b
      ..writeln('  <trk>')
      ..writeln('    <name>${xmlEscape(t.name)}</name>')
      ..writeln('    <type>skiing</type>')
      ..writeln('    <trkseg>');
    for (final p in t.points) {
      b.write('      <trkpt lat="${p.lat.toStringAsFixed(7)}" lon="${p.lon.toStringAsFixed(7)}">');
      if (p.alt.isFinite) b.write('<ele>${p.alt.toStringAsFixed(1)}</ele>');
      b.write('<time>${p.time.toIso8601String()}</time>');
      final hasSpeed = _known(p.speed);
      final hasCourse = _known(p.heading);
      final hasAccuracy = _known(p.accuracy);
      final hasPressure = _known(p.pressure);
      if (hasSpeed || hasCourse || hasAccuracy || hasPressure) {
        b.write('<extensions>');
        if (hasSpeed || hasCourse) {
          b.write('<gpxtpx:TrackPointExtension>');
          if (hasSpeed) b.write('<gpxtpx:speed>${p.speed.toStringAsFixed(2)}</gpxtpx:speed>');
          if (hasCourse) b.write('<gpxtpx:course>${p.heading.toStringAsFixed(1)}</gpxtpx:course>');
          b.write('</gpxtpx:TrackPointExtension>');
        }
        if (hasAccuracy) b.write('<skt:accuracy>${p.accuracy.toStringAsFixed(1)}</skt:accuracy>');
        if (hasPressure) b.write('<skt:pressure>${p.pressure.toStringAsFixed(2)}</skt:pressure>');
        b.write('</extensions>');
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

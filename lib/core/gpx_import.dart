import 'dart:convert';

import 'package:xml/xml.dart' show XmlException;
import 'package:xml/xml_events.dart';

import 'gpx.dart';
import 'track_point.dart';

/// One `<trk>` of an imported file. Fixes without a usable time or position
/// are already gone; an empty `<trkseg>` is not kept.
class ImportedTrack {
  final String name;

  /// `<type>` as written (`skiing`, Garmin's `resort_skiing`, ...); may be empty.
  final String type;
  final List<List<TrackPoint>> segments;

  const ImportedTrack({required this.name, required this.type, required this.segments});

  List<TrackPoint> get points => [for (final s in segments) ...s];
}

/// A parsed GPX file plus what had to be thrown away to get there.
class GpxImport {
  final String creator;
  final String version;

  /// File-level name (`<metadata><name>`, or `<gpx><name>` in GPX 1.0).
  final String? name;
  final List<ImportedTrack> tracks;

  /// `<trkpt>` elements seen, including the dropped ones.
  final int pointsInFile;

  /// Dropped: no `<time>`, or one that is not an ISO 8601 date and time.
  final int droppedNoTime;

  /// Dropped: latitude/longitude missing, out of range or exactly 0,0.
  final int droppedBadPosition;

  /// Kept, with [TrackPoint.alt] set to NaN (the classifier skips them).
  final int missingElevation;

  /// The file stops before `</gpx>` (cut-off transfer, phone died while
  /// writing). Everything up to the last complete `<trkpt>` is returned.
  final bool truncated;

  /// The offset from UTC written on the first fix's time (Ski Tracks and
  /// OpenTracks write local time, e.g. `08:06:48+01:00`); null when the file
  /// is in plain UTC, as ours is.
  final Duration? utcOffset;

  const GpxImport({
    required this.creator,
    required this.version,
    required this.name,
    required this.tracks,
    required this.pointsInFile,
    required this.droppedNoTime,
    required this.droppedBadPosition,
    required this.missingElevation,
    required this.truncated,
    this.utcOffset,
  });

  bool get isOwnExport => creator == gpxCreator;

  int get pointCount => tracks.fold(0, (n, t) => n + t.segments.fold(0, (m, s) => m + s.length));

  /// The fixes grouped the way they should be classified.
  ///
  /// Our own export has one `<trk>` per recording and the app classifies each
  /// recording on its own, so that is kept. Other apps split tracks and
  /// segments as they please (per pause, per lap, per signal loss): their
  /// whole file is one recording, in time order.
  List<List<TrackPoint>> get recordings {
    if (isOwnExport) {
      return [
        for (final t in tracks)
          if (t.segments.isNotEmpty) t.points,
      ];
    }
    final all = <TrackPoint>[for (final t in tracks) ...t.points];
    if (all.isEmpty) return const [];
    bool ordered = true;
    for (int i = 1; i < all.length && ordered; i++) {
      ordered = all[i].t >= all[i - 1].t;
    }
    if (!ordered) {
      // Tracks stored newest-first, or segments shuffled. List.sort is not
      // stable, so tie-break on the original position.
      final order = List<int>.generate(all.length, (i) => i)
        ..sort((a, b) {
          final c = all[a].t.compareTo(all[b].t);
          return c != 0 ? c : a.compareTo(b);
        });
      return [
        [for (final i in order) all[i]],
      ];
    }
    return [all];
  }
}

/// Parse a GPX time to epoch milliseconds, or null when it is not a full
/// date and time.
///
/// GPX says times are UTC, but loggers write `Z`, numeric offsets, fractional
/// seconds or no zone at all; a time without a zone is read as UTC rather
/// than in whatever zone this machine happens to be in.
int? parseGpxTime(String text) {
  String s = text.trim();
  final sep = s.indexOf(RegExp('[Tt ]'));
  if (sep < 0) return null;
  if (!_zone.hasMatch(s.substring(sep + 1))) s = '${s}Z';
  return DateTime.tryParse(s)?.millisecondsSinceEpoch;
}

final _zone = RegExp(r'([zZ]|([+-])(\d{2})(?::?(\d{2}))?)$');

/// The numeric UTC offset a GPX time was written with, if any.
Duration? _writtenOffset(String time) {
  final s = time.trim();
  final sep = s.indexOf(RegExp('[Tt ]'));
  final m = sep < 0 ? null : _zone.firstMatch(s.substring(sep + 1));
  if (m == null || m[2] == null) return null;
  final minutes = int.parse(m[3]!) * 60 + int.parse(m[4] ?? '0');
  return Duration(minutes: m[2] == '-' ? -minutes : minutes);
}

/// Parse GPX 1.0 / 1.1 as written by this app and by others (Garmin, Strava,
/// Slopes, Ski Tracks, OsmAnd, phone loggers).
///
/// Elements are matched on their local name, whatever prefix or namespace
/// the writer used. Speed (m/s) and course are taken from Garmin's
/// TrackPointExtension v1/v2, from bare `<speed>`/`<course>` (GPX 1.0) or
/// from any other extension using those names. Accuracy comes from our own
/// extension or, failing that, from `<hdop>` times [hdopToMetres] (pass 0 to
/// ignore hdop). Values a file does not have are -1; a missing elevation is
/// NaN.
///
/// Throws a [FormatException] when the text is not GPX at all. A file that is
/// merely cut off returns what it had, with [GpxImport.truncated] set.
GpxImport parseGpx(String xml, {double hdopToMetres = 5}) {
  if (xml.startsWith('﻿')) xml = xml.substring(1);
  final tracks = <ImportedTrack>[];
  String creator = '', version = '';
  String? fileName;
  int seen = 0, noTime = 0, badPos = 0, noEle = 0;
  bool sawRoot = false, closed = false, first = true;
  Duration? utcOffset;

  // Open elements, outermost first (lower-case local names).
  final path = <String>[];
  String? trkName, trkType;
  List<List<TrackPoint>>? segments;
  List<TrackPoint>? segment;
  // Per <trkpt>: text of its direct children, and of leaves at any depth.
  int ptDepth = -1;
  String? latAttr, lonAttr;
  final direct = <String, String>{};
  final nested = <String, String>{};
  final text = StringBuffer();
  bool leaf = false;
  // OsmAnd stores the fix accuracy in metres under <hdop>.
  double hdopFactor = hdopToMetres;

  void closeTrack() {
    final segs = segments;
    if (segs == null) return;
    segs.removeWhere((s) => s.isEmpty);
    tracks.add(ImportedTrack(name: trkName ?? '', type: trkType ?? '', segments: segs));
    segments = null;
    segment = null;
    trkName = null;
    trkType = null;
  }

  void closePoint() {
    seen++;
    final lat = _number(latAttr), lon = _number(lonAttr);
    if (lat == null || lon == null || lat.abs() > 90 || lon.abs() > 180 || (lat == 0 && lon == 0)) {
      badPos++;
      return;
    }
    final t = parseGpxTime(direct['time'] ?? '');
    if (t == null) {
      noTime++;
      return;
    }
    if (first) {
      first = false;
      utcOffset = _writtenOffset(direct['time']!);
    }
    double alt = _number(direct['ele']) ?? double.nan;
    if (alt < -1000 || alt > 10000) alt = double.nan;
    if (alt.isNaN) noEle++;
    double speed = _number(direct['speed'] ?? nested['speed']) ?? -1;
    if (speed < 0) speed = -1;
    final courseText = direct['course'] ?? nested['course'] ?? nested['heading'] ?? nested['bearing'];
    double course = _number(courseText) ?? -1;
    if (course >= 0) course %= 360;
    if (course < 0) course = -1;
    double accuracy = _number(nested['accuracy'] ?? nested['hacc'] ?? nested['h_acc']) ?? -1;
    if (accuracy < 0) {
      final hdop = _number(direct['hdop']);
      accuracy = hdop != null && hdop > 0 && hdopFactor > 0 ? hdop * hdopFactor : -1;
    }
    double pressure = _number(nested['pressure']) ?? -1;
    if (pressure <= 0) pressure = -1;
    // A <trkpt> outside any <trkseg> (seen in hand-edited files) still counts.
    var seg = segment;
    if (seg == null) {
      seg = [];
      (segments ??= []).add(seg);
      segment = seg;
    }
    seg.add(TrackPoint(
      t: t,
      lat: lat,
      lon: lon,
      alt: alt,
      speed: speed,
      accuracy: accuracy,
      heading: course,
      pressure: pressure,
    ));
  }

  void endElement(String name) {
    if (path.isEmpty) return;
    // Tolerate a stray end tag: only pop when it matches something open.
    final at = path.lastIndexOf(name);
    if (at < 0) return;
    while (path.length > at + 1) {
      path.removeLast();
    }
    final depth = path.length;
    final value = text.toString().trim();
    text.clear();
    if (ptDepth > depth) {
      // The enclosing element ended with the <trkpt> still open.
      closePoint();
      ptDepth = -1;
    }
    if (ptDepth >= 0) {
      if (depth == ptDepth) {
        closePoint();
        ptDepth = -1;
      } else if (leaf && value.isNotEmpty) {
        if (depth == ptDepth + 1) direct.putIfAbsent(name, () => value);
        nested.putIfAbsent(name, () => value);
      }
    } else if (leaf) {
      final parent = depth >= 2 ? path[depth - 2] : '';
      if (name == 'name' && parent == 'trk') {
        trkName ??= value;
      } else if (name == 'type' && parent == 'trk') {
        trkType ??= value;
      } else if (name == 'name' && (parent == 'metadata' || parent == 'gpx')) {
        fileName ??= value;
      }
    }
    leaf = false;
    path.removeLast();
    if (name == 'trkseg') {
      segment = null;
    } else if (name == 'trk') {
      closeTrack();
    } else if (name == 'gpx') {
      closed = true;
    }
  }

  try {
    for (final event in parseEvents(xml)) {
      if (event is XmlStartElementEvent) {
        final name = event.localName.toLowerCase();
        if (!sawRoot) {
          if (name != 'gpx') throw const FormatException('Not a GPX file: no <gpx> element');
          sawRoot = true;
          creator = event.getAttribute('creator') ?? '';
          version = event.getAttribute('version') ?? '';
          if (creator.toLowerCase().startsWith('osmand')) hdopFactor = hdopToMetres > 0 ? 1 : 0;
        }
        path.add(name);
        text.clear();
        leaf = true;
        if (ptDepth < 0) {
          if (name == 'trk') {
            closeTrack(); // an unclosed previous <trk>
            segments = [];
          } else if (name == 'trkseg') {
            final segs = segments ??= [];
            segs.add(segment = []);
          } else if (name == 'trkpt') {
            ptDepth = path.length;
            latAttr = event.getAttribute('lat');
            lonAttr = event.getAttribute('lon');
            direct.clear();
            nested.clear();
          }
        }
        if (event.isSelfClosing) endElement(name);
      } else if (event is XmlEndElementEvent) {
        endElement(event.localName.toLowerCase());
      } else if (event is XmlTextEvent) {
        text.write(event.value);
      } else if (event is XmlCDATAEvent) {
        text.write(event.value);
      }
    }
  } on XmlException {
    // Malformed from here on (usually a file cut off mid-tag): keep what
    // was complete.
    closed = false;
  }
  if (!sawRoot) throw const FormatException('Not a GPX file: no <gpx> element');
  closeTrack();

  return GpxImport(
    creator: creator,
    version: version,
    name: fileName,
    tracks: tracks,
    pointsInFile: seen,
    droppedNoTime: noTime,
    droppedBadPosition: badPos,
    missingElevation: noEle,
    truncated: !closed,
    utcOffset: utcOffset,
  );
}

/// [parseGpx] for a file's bytes (UTF-8; invalid sequences are replaced
/// rather than fatal, since they can only sit in names).
GpxImport parseGpxBytes(List<int> bytes, {double hdopToMetres = 5}) =>
    parseGpx(utf8.decode(bytes, allowMalformed: true), hdopToMetres: hdopToMetres);

double? _number(String? s) {
  if (s == null) return null;
  // A few loggers write decimal commas.
  final v = double.tryParse(s.trim().replaceAll(',', '.'));
  return v != null && v.isFinite ? v : null;
}

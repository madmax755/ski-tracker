import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import '../day_import.dart';
import '../gpx_import.dart';
import '../track_point.dart';
import 'models.dart';

/// A day's GPX export as the server stores it: gzipped.
Uint8List packDayFile(String gpx) => Uint8List.fromList(gzip.encode(utf8.encode(gpx)));

/// The recordings in a downloaded day file, as the importer takes them: one
/// list of fixes per recording, only those the database can hold.
///
/// Throws a [FormatException] when the bytes are not a gzipped GPX file.
List<List<TrackPoint>> unpackDayFile(List<int> bytes) {
  final List<int> xml;
  try {
    xml = gzip.decode(bytes);
  } catch (_) {
    throw const FormatException('Not a gzip file');
  }
  return [
    for (final r in parseGpxBytes(xml).recordings)
      if (r.where(isStorable).toList() case final pts when pts.isNotEmpty) pts,
  ];
}

/// The fingerprint a day made of [recordings] has once stored.
String? fingerprintOf(List<List<TrackPoint>> recordings) {
  int n = 0, first = 0, last = 0;
  for (final r in recordings) {
    for (final p in r) {
      if (n == 0 || p.t < first) first = p.t;
      if (n == 0 || p.t > last) last = p.t;
      n++;
    }
  }
  return n == 0 ? null : dayFingerprint(points: n, firstTime: first, lastTime: last);
}

/// Whether a fix at [t] (epoch ms) can have been recorded on [day], wherever
/// in the world: a local day lies within a day and a half of its noon in UTC.
/// A file that claims a day its fixes are nowhere near is not that day.
bool fixBelongsToDay(int day, int t) {
  final noon = DateTime.utc(day ~/ 10000, (day ~/ 100) % 100, day % 100, 12).millisecondsSinceEpoch;
  return (t - noon).abs() <= const Duration(hours: 36).inMilliseconds;
}

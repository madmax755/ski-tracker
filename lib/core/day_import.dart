import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'format.dart';
import 'gpx_import.dart';
import 'motion_classifier.dart';
import 'track_point.dart';

/// What is stored of one recording on one day.
class StoredSpan {
  final int sessionId;
  final int firstTime;
  final int lastTime;
  final int pointCount;

  /// The recording is still running.
  final bool active;
  const StoredSpan(this.sessionId, this.firstTime, this.lastTime, this.pointCount, {this.active = false});
}

/// Whether the part of an imported file that falls on one day can be stored.
enum ImportDayStatus {
  /// Nothing in the way.
  ok,

  /// Its time range touches a recording already stored on that day (which is
  /// also what importing the same file a second time looks like).
  alreadyStored,

  /// The day is being recorded right now.
  recordingNow,
}

/// A fix the database can hold: its altitude column takes no "unknown".
bool isStorable(TrackPoint p) => p.alt.isFinite && p.lat.isFinite && p.lon.isFinite;

/// [points] grouped by the local day they fall on (as the recorder stores
/// them), days and fixes in time order.
Map<int, List<TrackPoint>> splitByDay(List<TrackPoint> points) {
  final out = <int, List<TrackPoint>>{};
  for (final p in points) {
    (out[dayKey(DateTime.fromMillisecondsSinceEpoch(p.t))] ??= []).add(p);
  }
  return out;
}

/// The one rule of importing: never on top of what is already there.
///
/// [parts] are the stretches of the file on [day] (one per recording in it),
/// [stored] what the database has on that day, and [activeStarts] the start
/// times of recordings still running.
ImportDayStatus importDayStatus({
  required int day,
  required Iterable<List<TrackPoint>> parts,
  required List<StoredSpan> stored,
  List<int> activeStarts = const [],
}) {
  final ranges = [
    for (final p in parts)
      if (p.isNotEmpty) (first: p.first.t, last: p.last.t),
  ];
  if (stored.any((s) => s.active)) return ImportDayStatus.recordingNow;
  for (final start in activeStarts) {
    // A recording that has no fix on this day yet, or began before it.
    if (dayKey(DateTime.fromMillisecondsSinceEpoch(start)) == day || ranges.any((r) => r.last >= start)) {
      return ImportDayStatus.recordingNow;
    }
  }
  for (final r in ranges) {
    if (stored.any((s) => r.first <= s.lastTime && s.firstTime <= r.last)) return ImportDayStatus.alreadyStored;
  }
  return ImportDayStatus.ok;
}

/// One day of an imported file, as shown before anything is written.
class ImportDay {
  final int day;
  final int points;
  final int firstTime;
  final int lastTime;

  /// The day's part of the file classified as the app would classify it.
  final DayStats stats;

  /// Set when the import is planned against what is stored.
  ImportDayStatus status = ImportDayStatus.ok;

  /// The stored recording in the way, when there is one.
  StoredSpan? clash;

  ImportDay({required this.day, required this.points, required this.firstTime, required this.lastTime, required this.stats});

  int get durationMs => lastTime - firstTime;

  /// The recording in the way is this very stretch: the file was imported before.
  bool get isDuplicate {
    final c = clash;
    return c != null && c.firstTime == firstTime && c.lastTime == lastTime;
  }
}

/// A GPX file read for import: either a reason why none of it can be used,
/// or its recordings and what they amount to day by day.
class ImportFile {
  final String name;

  /// Why nothing in this file can be imported; null when it can.
  final String? rejection;

  /// Things the user should know that do not stop the import.
  final List<String> notes;

  /// The fixes to store, one list per recording, in time order.
  final List<List<TrackPoint>> recordings;
  final List<ImportDay> days;

  const ImportFile({
    required this.name,
    this.rejection,
    this.notes = const [],
    this.recordings = const [],
    this.days = const [],
  });

  const ImportFile.rejected(this.name, String this.rejection)
      : notes = const [],
        recordings = const [],
        days = const [];

  bool get isRejected => rejection != null;

  Iterable<ImportDay> get importable => days.where((d) => d.status == ImportDayStatus.ok);
}

/// Fewer usable fixes than this is not a recording worth a day in History.
const int minImportFixes = 20;

bool _isZip(List<int> b) => b.length > 3 && b[0] == 0x50 && b[1] == 0x4B && b[2] == 0x03 && b[3] == 0x04;

String _baseName(String path) => path.split(RegExp(r'[/\\]')).last;

/// Read a picked file: a GPX file, or a zip of them (this app's "Export all
/// days", where everything that is not a `.gpx` is ignored). Never throws:
/// what cannot be read comes back rejected, with the reason.
List<ImportFile> readImport(String name, List<int> bytes, {MotionClassifier classifier = const MotionClassifier()}) {
  if (!_isZip(bytes)) return [readImportFile(name, bytes, classifier: classifier)];
  try {
    final archive = ZipDecoder().decodeBytes(bytes);
    final out = <ImportFile>[];
    for (final entry in archive.files) {
      if (!entry.isFile || !entry.name.toLowerCase().endsWith('.gpx')) continue;
      final Uint8List? data = entry.readBytes();
      out.add(data == null
          ? ImportFile.rejected(_baseName(entry.name), 'Could not be unpacked')
          : readImportFile(_baseName(entry.name), data, classifier: classifier));
    }
    if (out.isEmpty) return [ImportFile.rejected(name, 'No GPX files in this zip')];
    return out..sort((a, b) => a.name.compareTo(b.name));
  } catch (_) {
    return [ImportFile.rejected(name, 'This zip file is damaged')];
  }
}

/// Read one GPX file for import. Never throws.
ImportFile readImportFile(String name, List<int> bytes, {MotionClassifier classifier = const MotionClassifier()}) {
  final GpxImport gpx;
  try {
    gpx = parseGpxBytes(bytes);
  } on FormatException {
    return ImportFile.rejected(name, 'Not a GPX file');
  } catch (_) {
    return ImportFile.rejected(name, 'Could not be read');
  }
  if (gpx.pointsInFile == 0) {
    return ImportFile.rejected(name, 'No track in this file (it may hold only waypoints or a route)');
  }
  if (gpx.pointCount == 0) {
    return ImportFile.rejected(
        name,
        gpx.droppedNoTime > 0
            ? 'No timestamps: without the time of each point, runs and speeds cannot be worked out'
            : 'No usable positions');
  }
  if (gpx.missingElevation == gpx.pointCount) {
    return ImportFile.rejected(name, 'No elevation: without the height of each point there is no vertical to count');
  }

  final recordings = <List<TrackPoint>>[];
  for (final r in gpx.recordings) {
    final pts = r.where(isStorable).toList();
    bool ordered = true;
    for (int i = 1; i < pts.length && ordered; i++) {
      ordered = pts[i].t >= pts[i - 1].t;
    }
    if (!ordered) pts.sort((a, b) => a.t.compareTo(b.t));
    if (pts.isNotEmpty) recordings.add(pts);
  }
  final usable = recordings.fold<int>(0, (n, r) => n + r.length);
  if (usable < minImportFixes) {
    return ImportFile.rejected(name, 'Too short: only $usable usable ${usable == 1 ? 'point' : 'points'}');
  }

  // Day by day, each recording's stretch classified on its own, as stored
  // days are.
  final parts = <int, List<List<TrackPoint>>>{};
  for (final r in recordings) {
    splitByDay(r).forEach((day, pts) => (parts[day] ??= []).add(pts));
  }
  final days = <ImportDay>[];
  for (final day in parts.keys.toList()..sort()) {
    final list = parts[day]!;
    int first = list.first.first.t, last = list.first.last.t, n = 0;
    final stats = <DayStats>[];
    for (final pts in list) {
      if (pts.first.t < first) first = pts.first.t;
      if (pts.last.t > last) last = pts.last.t;
      n += pts.length;
      stats.add(classifier.analyze(pts).stats);
    }
    days.add(ImportDay(day: day, points: n, firstTime: first, lastTime: last, stats: DayStats.combine(stats)));
  }

  final notes = <String>[
    if (gpx.truncated) 'The file is cut off at the end; everything up to there is used',
    if (gpx.missingElevation > 0)
      '${gpx.missingElevation} ${gpx.missingElevation == 1 ? 'point' : 'points'} without elevation left out',
    if (gpx.droppedNoTime > 0) '${gpx.droppedNoTime} ${gpx.droppedNoTime == 1 ? 'point' : 'points'} without a time left out',
  ];
  return ImportFile(name: name, notes: notes, recordings: recordings, days: days);
}

/// Decide, for every day of every file, whether it can be stored: against
/// what the database has ([storedOn], asked once per day), against a
/// recording that is running ([activeStarts], and [liveDay] if the app knows
/// the day being recorded), and against the files earlier in the same batch
/// (the same file picked twice, or once on its own and once inside a zip).
Future<void> planImport(
  List<ImportFile> files, {
  required Future<List<StoredSpan>> Function(int day) storedOn,
  List<int> activeStarts = const [],
  int? liveDay,
}) async {
  final stored = <int, List<StoredSpan>>{};
  for (final file in files) {
    if (file.isRejected) continue;
    final parts = <int, List<List<TrackPoint>>>{};
    for (final r in file.recordings) {
      splitByDay(r).forEach((day, pts) => (parts[day] ??= []).add(pts));
    }
    for (final d in file.days) {
      final onDay = stored[d.day] ??= List.of(await storedOn(d.day));
      d.status = d.day == liveDay
          ? ImportDayStatus.recordingNow
          : importDayStatus(day: d.day, parts: parts[d.day] ?? const [], stored: onDay, activeStarts: activeStarts);
      d.clash = null;
      if (d.status == ImportDayStatus.alreadyStored) {
        for (final s in onDay) {
          if (d.firstTime <= s.lastTime && s.firstTime <= d.lastTime) {
            d.clash = s;
            break;
          }
        }
      } else if (d.status == ImportDayStatus.ok) {
        // Later files in this batch see it as stored.
        for (final pts in parts[d.day] ?? const <List<TrackPoint>>[]) {
          onDay.add(StoredSpan(-1, pts.first.t, pts.last.t, pts.length));
        }
      }
    }
  }
}

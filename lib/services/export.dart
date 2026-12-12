import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../core/format.dart';
import '../core/gpx.dart';
import '../data/database.dart';
import 'app.dart';
import 'diagnostics.dart';

/// A file written for the share sheet, with what went into it.
class ExportFile {
  final File file;
  final int days;
  final int points;
  const ExportFile(this.file, {this.days = 0, this.points = 0});

  String get name => p.basename(file.path);
}

const _diagnosticsPrefix = 'ski-tracker-diagnostics-';
const _archivePrefix = 'ski-tracker-export-';

String _fileStamp(DateTime now) => DateFormat('yyyy-MM-dd-HHmm').format(now);

/// Earlier exports in [dir] are only copies of what is in the database.
void _removeOld(Directory dir, String prefix) {
  try {
    for (final f in dir.listSync().whereType<File>()) {
      if (p.basename(f.path).startsWith(prefix)) f.deleteSync();
    }
  } catch (_) {
    // A leftover file in the cache directory is harmless.
  }
}

/// The diagnostics text for this phone as it is now.
Future<String> appDiagnosticsText(App app) async {
  final s = app.settings;
  final extra = <String>[
    'Settings: altitude correction '
        '${s.geoidOffsetIsManual ? 'fixed at ${s.geoidOffsetM.toStringAsFixed(0)} m' : 'automatic'}, '
        'position sharing ${s.sharingEnabled ? 'on' : 'off'}, ${s.group == null ? 'not in a group' : 'in a group'}',
    if (Platform.isAndroid) 'Location source: the GPS receiver itself (not the fused provider)',
  ];
  try {
    final days = await app.db.listDays();
    final points = days.fold<int>(0, (n, d) => n + d.pointCount);
    extra.add('Stored: ${days.length} days, $points points');
  } catch (e) {
    extra.add('Stored days could not be read: $e');
  }
  try {
    final u = await app.tiles.usage();
    extra.add('Offline map: ${u.files} tiles, ${(u.bytes / 1048576).toStringAsFixed(1)} MB');
  } catch (e) {
    extra.add('Offline map could not be measured: $e');
  }
  return buildDiagnosticsReport(app.db, extra: extra);
}

/// Write [text] as the diagnostics file in [dir].
Future<ExportFile> writeDiagnosticsFile(Directory dir, String text, {DateTime? now}) async {
  _removeOld(dir, _diagnosticsPrefix);
  final file = File(p.join(dir.path, '$_diagnosticsPrefix${_fileStamp(now ?? DateTime.now())}.txt'));
  await file.writeAsString(text, flush: true);
  return ExportFile(file);
}

String gpxFileName(int day) => 'ski-${DateFormat('yyyy-MM-dd').format(dayFromKey(day))}.gpx';

/// The GPX of one stored day: the raw stored points (not the cleaned ones),
/// one track per recording, so nothing is lost.
Future<({String gpx, int points})> buildDayGpx(AppDatabase db, int day) async {
  final tracks = await db.tracksForDay(day);
  return (gpx: dayGpx(day, tracks), points: tracks.fold<int>(0, (n, t) => n + t.points.length));
}

/// [buildDayGpx] of recordings already read. No database, so it can run on a
/// helper isolate.
String dayGpx(int day, List<SessionTrack> tracks) {
  final title = DateFormat('EEE d MMM yyyy').format(dayFromKey(day));
  return buildGpx(
    [for (int i = 0; i < tracks.length; i++) GpxTrack('$title – recording ${i + 1}', tracks[i].points)],
    name: 'Ski day $title',
  );
}

/// Write every stored day into one zip in [dir]: a GPX file per day plus
/// `diagnostics.txt`. Days are read and compressed one at a time, so a long
/// season does not have to fit in memory at once.
Future<ExportFile> writeExportArchive({
  required AppDatabase db,
  required Directory dir,
  required String diagnostics,
  DateTime? now,
  void Function(int done, int total)? onProgress,
}) async {
  final at = now ?? DateTime.now();
  _removeOld(dir, _archivePrefix);
  final file = File(p.join(dir.path, '$_archivePrefix${_fileStamp(at)}.zip'));
  final days = await db.dayKeys();
  final stamp = at.millisecondsSinceEpoch ~/ 1000;
  final zip = ZipFileEncoder()..create(file.path);
  int points = 0;
  try {
    for (int i = 0; i < days.length; i++) {
      onProgress?.call(i, days.length);
      final day = await buildDayGpx(db, days[i]);
      points += day.points;
      zip.addArchiveFile(ArchiveFile.string(gpxFileName(days[i]), day.gpx)..lastModTime = stamp);
    }
    zip.addArchiveFile(ArchiveFile.string('diagnostics.txt', diagnostics)..lastModTime = stamp);
    onProgress?.call(days.length, days.length);
  } catch (_) {
    try {
      await zip.close();
      file.deleteSync();
    } catch (_) {
      // Nothing more to clean up; the first failure is the one reported.
    }
    rethrow;
  }
  await zip.close();
  return ExportFile(file, days: days.length, points: points);
}

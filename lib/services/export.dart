import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../core/format.dart';
import '../core/gnss_fix.dart';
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
const _comparisonPrefix = 'ski-tracker-gps-comparison-';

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
    if (Platform.isAndroid) 'Raw GPS: ${s.recordRawGps ? 'recorded as well' : 'not recorded (switched off)'}',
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

String gnssCsvFileName(int day) => 'gnss-fixes-${DateFormat('yyyy-MM-dd').format(dayFromKey(day))}.csv';

/// What is in the comparison zip of a day and how to read it, for whoever
/// opens it without the app's source at hand.
String gpsComparisonReadme(int day, Map<int, double?> altOffsets) {
  final date = DateFormat('yyyy-MM-dd').format(dayFromKey(day));
  final b = StringBuffer()
    ..writeln('Fall Line: GPS comparison for $date')
    ..writeln()
    ..writeln(gpxFileName(day))
    ..writeln('  The day as the app recorded it, the same file as "Share GPX file": the fused')
    ..writeln('  fixes it stored, one track per recording, heights corrected to sea level.')
    ..writeln('  Where the fused height was caught stuck, the height is the gps one of that')
    ..writeln('  moment; diagnostics.txt says when ("altitude").')
    ..writeln()
    ..writeln(gnssCsvFileName(day))
    ..writeln('  Every fix as each source delivered it, nothing filtered or corrected, one line')
    ..writeln('  each, recording by recording in the order they arrived.')
    ..writeln('  source           gps: the satellite receiver itself (Android LocationManager,')
    ..writeln('                   GPS provider), one fix a second.')
    ..writeln('                   fused: Google\'s fused provider as its fixes reached the recorder,')
    ..writeln('                   the ones the recorder then rejected included.')
    ..writeln('  session          the recording ("#n" in diagnostics.txt)')
    ..writeln('  time_utc, t_ms   the fix\'s own time (t_ms: milliseconds since 1970 UTC)')
    ..writeln('  received_ms      the phone\'s clock when the fix reached the recorder')
    ..writeln('  lat, lon         degrees, WGS84')
    ..writeln('  alt_ellipsoid_m  metres above the WGS84 ellipsoid, as Android reports height')
    ..writeln('  alt_msl_m        metres above sea level worked out by Android (gps, Android 14+)')
    ..writeln('  h_acc_m, v_acc_m, msl_acc_m      accuracy of position, height and sea-level height, m')
    ..writeln('  speed_mps, speed_acc_mps         speed and its accuracy, m/s')
    ..writeln('  bearing_deg, bearing_acc_deg     course over ground and its accuracy, degrees')
    ..writeln('  satellites, cn0_mean_dbhz, cn0_max_dbhz   satellites used and their signal strength (gps)')
    ..writeln('  elapsed_ms       milliseconds since the phone booted when the fix was computed (gps)')
    ..writeln('  provider         Android\'s name for the provider (gps)')
    ..writeln('  An empty field means the source did not report that value. The fused fixes come')
    ..writeln('  through a plugin that has no vertical accuracy and gives 0 for a speed or bearing')
    ..writeln('  it was not given; a height or accuracy of exactly 0 is written as empty.')
    ..writeln()
    ..writeln('diagnostics.txt')
    ..writeln('  What the recorder did, the same text as "Share diagnostics".')
    ..writeln()
    ..writeln('Altitude correction (subtracted from the ellipsoid height for the GPX):');
  if (altOffsets.isEmpty) b.writeln('  none noted');
  for (final e in altOffsets.entries) {
    final offset = e.value;
    b.writeln('  recording #${e.key}: ${offset == null ? 'not noted' : '${offset.toStringAsFixed(1)} m'}');
  }
  return b.toString();
}

/// Write what is needed to compare the two GPS sources on [day] as one zip in
/// [dir]: the day's GPX exactly as [buildDayGpx] gives it, every fix kept
/// beside it as CSV ([gnssFixesCsv]), `diagnostics.txt` and a `README.txt`
/// that explains the columns. [ExportFile.points] counts the CSV's fixes.
Future<ExportFile> writeGpsComparisonArchive({
  required AppDatabase db,
  required Directory dir,
  required int day,
  required String diagnostics,
  DateTime? now,
}) async {
  final at = now ?? DateTime.now();
  _removeOld(dir, _comparisonPrefix);
  final file =
      File(p.join(dir.path, '$_comparisonPrefix${DateFormat('yyyy-MM-dd').format(dayFromKey(day))}.zip'));
  final gpx = await buildDayGpx(db, day);
  final fixes = await db.gnssFixesForDay(day);
  final readme = gpsComparisonReadme(day, await db.altOffsetsForDay(day));
  final stamp = at.millisecondsSinceEpoch ~/ 1000;
  final zip = ZipFileEncoder()..create(file.path);
  try {
    zip.addArchiveFile(ArchiveFile.string(gpxFileName(day), gpx.gpx)..lastModTime = stamp);
    zip.addArchiveFile(ArchiveFile.string(gnssCsvFileName(day), gnssFixesCsv(fixes))..lastModTime = stamp);
    zip.addArchiveFile(ArchiveFile.string('diagnostics.txt', diagnostics)..lastModTime = stamp);
    zip.addArchiveFile(ArchiveFile.string('README.txt', readme)..lastModTime = stamp);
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
  return ExportFile(file, days: 1, points: fixes.length);
}

// An app whose database remembers imported recordings in memory, and files
// to import, for the import sheet's tests and renders.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/core/day_import.dart';
import 'package:skitracker/core/gpx.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/services/friends_service.dart';
import 'package:skitracker/services/piste_service.dart';
import 'package:skitracker/services/tile_cache.dart';
import 'package:skitracker/ui/history/import_sheet.dart';

import '../shots/support.dart';
import 'synthetic_day.dart';
import 'track_scenarios.dart';
import 'app_host.dart';

/// [FakeDb] with the import methods: the same rule as the real database
/// ([importDayStatus]), kept in lists.
class MemoryDb extends FakeDb {
  /// Imported recordings, as stored.
  final recordings = <List<TrackPoint>>[];
  final log = <String>[];

  @override
  Future<List<StoredSpan>> recordingSpans(int day) async => [
        for (int i = 0; i < recordings.length; i++)
          if (splitByDay(recordings[i])[day] case final pts?) StoredSpan(i + 1, pts.first.t, pts.last.t, pts.length),
      ];

  @override
  Future<List<int>> activeSessionStarts() async => const [];

  @override
  Future<ImportWrite> importRecordings(List<List<TrackPoint>> files) async {
    final parts = [for (final r in files) splitByDay(r.where(isStorable).toList())];
    final status = <int, ImportDayStatus>{};
    for (final day in {for (final r in parts) ...r.keys}) {
      status[day] = importDayStatus(
        day: day,
        parts: [for (final r in parts) r[day] ?? const <TrackPoint>[]],
        stored: await recordingSpans(day),
      );
    }
    int sessions = 0, points = 0;
    for (final r in parts) {
      final keep = [
        for (final e in r.entries)
          if (status[e.key] == ImportDayStatus.ok) ...e.value,
      ];
      if (keep.isEmpty) continue;
      recordings.add(keep);
      sessions++;
      points += keep.length;
      splitByDay(keep).forEach((day, pts) => days.add(DayRow(day, pts.length, pts.first.t, pts.last.t, null)));
    }
    days.sort((a, b) => b.day.compareTo(a.day));
    return ImportWrite(status, sessions: sessions, points: points);
  }

  @override
  Future<void> insertEvent(int t, String source, String kind, String message) async => log.add('$kind: $message');
}

/// Like `makeTrackApp`, with a [MemoryDb].
Future<ShotApp> makeImportApp(WidgetTester tester, {bool fonts = true}) async {
  SharedPreferences.setMockInitialValues({});
  final dir = Directory.systemTemp.createTempSync('ski-import-');
  late ShotApp out;
  await tester.runAsync(() async {
    if (fonts) await loadShotFonts();
    final settings = AppSettings();
    await settings.load();
    final db = MemoryDb();
    final tracking = LiveTracking(db, settings);
    final friends = FriendsService(settings, tracking);
    final tiles = OfflineTiles(Directory('${dir.path}/tiles'));
    final app = useApp(App.forTesting(settings, db, tracking, friends, tiles, AreaDownloader(tiles), PisteService(dir)));
    await friends.init(dir);
    out = ShotApp(app, tracking, db, tiles);
  });
  addTearDown(() {
    out.app.friends.dispose();
    dir.deleteSync(recursive: true);
  });
  return out;
}

/// The synthetic day ([seed]) [daysLater] days after its own date.
List<TrackPoint> importDayPoints({int seed = 3, int daysLater = 0}) => [
      for (final p in SyntheticDayGenerator.fullDay(seed: seed).points)
        TrackPoint(
            t: p.t + daysLater * 86400000, lat: p.lat, lon: p.lon, alt: p.alt, speed: p.speed, accuracy: p.accuracy, heading: p.heading),
    ];

/// A file as this app exports a day.
PickedImport ownGpxFile(String name, List<TrackPoint> points) {
  final bytes = Uint8List.fromList(utf8.encode(buildGpx([GpxTrack('Recording 1', points)])));
  return PickedImport(name, () async => bytes);
}

PickedImport textFile(String name, String text) {
  final bytes = Uint8List.fromList(utf8.encode(text));
  return PickedImport(name, () async => bytes);
}

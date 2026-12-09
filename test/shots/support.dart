// Shared plumbing for the screenshot renders in this folder.
//
// These are not golden tests: nothing is compared and no PNG lives in git.
// They render real screens with a synthetic ski day so a change can be looked
// at without a phone. They are skipped unless SHOT_DIR is set; run them with
// `tool/shots.sh [out-dir] [test-file...]`.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/core/day_import.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/account_service.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/services/friends_service.dart';
import 'package:skitracker/services/piste_service.dart';
import 'package:skitracker/services/tile_cache.dart';
import 'package:skitracker/services/tracking_service.dart';
import 'package:skitracker/ui/theme.dart';

import '../support/lift_notifier.dart';
import '../support/synthetic_day.dart';
import '../support/app_host.dart';

/// Where PNGs go. Null: the shot tests are skipped.
final String? shotDir = Platform.environment['SHOT_DIR'];

/// Optional directory of pre-fetched map tiles (`<layer>/<z>/<x>/<y>.png`).
/// Without it the map is drawn on its plain background.
final String? tileDir = Platform.environment['TILE_DIR'];

Object? get skipShots => shotDir == null ? 'set SHOT_DIR (see tool/shots.sh)' : null;

/// A [TrackingService] whose state is set directly by the test.
class FakeTracking extends TrackingService {
  FakeTracking(super.db, super.settings);
  bool rec = false;
  DayAnalysis day = DayAnalysis.empty(0);
  Activity act = Activity.skiing;
  double spd = 0;
  @override
  bool get isRecording => rec;
  @override
  DayAnalysis get todayAnalysis => day;
  @override
  Activity get activity => act;
  @override
  double get currentSpeed => spd;
  @override
  Future<DayAnalysis> analyseDay(int d) async => day;
  void poke() => notifyListeners();
}

/// A database that is never opened: history comes from [days].
class FakeDb extends AppDatabase {
  List<DayRow> days = [];
  @override
  Future<List<DayRow>> listDays() async => days;
  @override
  Future<List<SessionTrack>> tracksForDay(int day) async => [];

  /// Raw GPS fixes kept beside whatever day is asked about.
  int rawGpsFixes = 0;
  @override
  Future<int> gnssFixCount(int day, {String source = 'gps'}) async => rawGpsFixes;

  /// The recordings of whatever day is asked about.
  List<StoredSpan> spans = [];
  final deleted = <int>[];
  @override
  Future<List<StoredSpan>> recordingSpans(int day) async => spans;
  final restored = <int>[];
  final _bin = <int, StoredSpan>{};
  @override
  Future<int?> deleteSession(int id, {int? now}) async {
    final span = spans.where((s) => s.sessionId == id).firstOrNull;
    if (span == null || span.active) return null;
    spans = [for (final s in spans) if (s.sessionId != id) s];
    deleted.add(id);
    _bin[id] = span;
    // The deletion id is the recording's here.
    return id;
  }

  /// Days deleted with [deleteDay]; the deletion id is the day.
  final deletedDays = <int>[];
  @override
  Future<int?> deleteDay(int day, {int? now}) async {
    deletedDays.add(day);
    deletedRows = [DeletedRow(day, now ?? 0, true, day, 0, 0, 1), ...deletedRows];
    return day;
  }

  /// What Recently deleted lists.
  List<DeletedRow> deletedRows = [];
  @override
  Future<void> forgetDeleted(int id) async => deletedRows = [for (final r in deletedRows) if (r.id != id) r];
  @override
  Future<List<DeletedRow>> listDeleted() async => deletedRows;

  @override
  Future<List<int>> restoreDeleted(int id) async {
    final row = deletedRows.where((r) => r.id == id).firstOrNull;
    if (row != null) {
      deletedRows = [for (final r in deletedRows) if (r.id != id) r];
      restored.add(id);
      return [row.day];
    }
    final span = _bin.remove(id);
    if (span == null) return [];
    spans = [...spans, span]..sort((a, b) => a.firstTime.compareTo(b.firstTime));
    restored.add(id);
    return [0];
  }

  @override
  Future<int> deletedCount() async => _bin.length + deletedRows.length;

  // What the backup of an account asks.
  @override
  Future<Set<int>> openRecordingDays() async => const {};
  @override
  Future<Set<int>> recentlyDeletedDays() async => {for (final r in deletedRows) r.day};
  @override
  Future<ImportWrite> importBackedUpDay(int day, List<List<TrackPoint>> recordings) async {
    final pts = [for (final r in recordings) ...r];
    days = [DayRow(day, pts.length, pts.first.t, pts.last.t, null), ...days.where((d) => d.day != day)];
    return ImportWrite({day: ImportDayStatus.ok}, sessions: recordings.length, points: pts.length);
  }
}

/// Tiles come from disk only; anything missing is recorded, never downloaded.
class OfflineTiles extends TileStore {
  OfflineTiles(super.root);
  final missing = <String>{};
  @override
  Future<Uint8List> fetch(String url, File file, {Duration timeout = const Duration(seconds: 15)}) async {
    missing.add('$url ${file.path}');
    throw const HttpException('offline in screenshot test');
  }
}

/// Load real fonts so the PNGs are readable instead of Ahem boxes.
Future<void> loadShotFonts() async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '${Platform.environment['HOME']}/flutter';
  final material = '$flutterRoot/bin/cache/artifacts/material_fonts';
  final families = <String, List<String>>{
    'Roboto': [
      for (final w in ['Regular', 'Medium', 'Bold', 'Black']) '$material/Roboto-$w.ttf',
    ],
    'MaterialIcons': ['$material/MaterialIcons-Regular.otf'],
    monoFamily: [
      '/usr/share/fonts/truetype/sand-box/google/Roboto Mono/RobotoMono-VariableFont_wght.ttf',
      '/usr/share/fonts/truetype/jetbrains-mono/JetBrainsMono-Regular.ttf',
      '/usr/share/fonts/truetype/jetbrains-mono/JetBrainsMono-Bold.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
    ],
  };
  for (final e in families.entries) {
    final files = e.value.map(File.new).where((f) => f.existsSync()).toList();
    if (files.isEmpty) continue;
    final loader = FontLoader(e.key);
    for (final f in files) {
      loader.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
    }
    await loader.load();
  }
}

const shotCreds = GroupCredentials(
  serverUrl: 'http://127.0.0.1:9',
  code: '7KQ2-M4XD',
  groupName: 'Menuires crew',
  groupToken: 't',
  memberId: 'me',
  memberSecret: 's',
);

/// The services behind a rendered screen.
class ShotApp {
  final App app;
  final FakeTracking tracking;
  final FakeDb db;
  final OfflineTiles tiles;
  ShotApp(this.app, this.tracking, this.db, this.tiles);
}

/// Build the app's services with no plugins behind them. [account]: the
/// account service to use instead of one that never asks a server.
Future<ShotApp> makeShotApp(WidgetTester tester,
    {GroupCredentials? group, AccountService Function(AppSettings, AppDatabase)? account}) async {
  SharedPreferences.setMockInitialValues({});
  final dir = Directory.systemTemp.createTempSync('ski-shots-');
  late ShotApp out;
  await tester.runAsync(() async {
    await loadShotFonts();
    final settings = AppSettings();
    await settings.load();
    await settings.setDisplayName('Max');
    if (group != null) await settings.setGroup(group);
    final db = FakeDb();
    final tracking = FakeTracking(db, settings);
    final friends = FriendsService(settings, tracking);
    final tiles = OfflineTiles(Directory(tileDir ?? '${dir.path}/tiles'));
    final app = useApp(App.forTesting(settings, db, tracking, friends, tiles, AreaDownloader(tiles), PisteService(dir),
        liftNotifier: FakeLiftNotifier(), account: account?.call(settings, db)));
    await friends.init(dir);
    out = ShotApp(app, tracking, db, tiles);
  });
  addTearDown(() {
    out.app.friends.dispose();
    out.app.account.dispose();
    dir.deleteSync(recursive: true);
  });
  return out;
}

/// A 412 x 892 dp phone at 2x. When SHOT_WIDTH_DP / SHOT_HEIGHT_DP / SHOT_DPR
/// are set they replace only this default size, so small/tall variants stay as they are.
void shotPhone(WidgetTester tester, {Size size = const Size(412, 892)}) {
  const designed = Size(412, 892);
  final w = double.tryParse(Platform.environment['SHOT_WIDTH_DP'] ?? '');
  final h = double.tryParse(Platform.environment['SHOT_HEIGHT_DP'] ?? '');
  final envDpr = double.tryParse(Platform.environment['SHOT_DPR'] ?? '');
  final useEnv = w != null && h != null && size == designed;
  final logical = useEnv ? Size(w, h) : size;
  final dpr = useEnv ? (envDpr ?? 2.0) : 2.0;
  tester.view.physicalSize = logical * dpr;
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.reset);
}

final _shotKey = GlobalKey();

/// Pump [home] inside the app theme, ready for [shot].
Future<void> pumpShot(WidgetTester tester, Widget home) async {
  await tester.pumpWidget(inApp(RepaintBoundary(
    key: _shotKey,
    child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(), home: home),
  )));
  await tester.pump(const Duration(milliseconds: 200));
}

/// Let real async work (tile files, image decoding) and animations settle.
Future<void> settleShot(WidgetTester tester) async {
  for (int i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

/// Write the current frame to `$SHOT_DIR/<name>.png`.
Future<void> shot(WidgetTester tester, String name) async {
  await settleShot(tester);
  final boundary = _shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final png = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: tester.view.devicePixelRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final file = File('${shotDir!}/$name.png');
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(png!);
}

/// A classified synthetic ski day (4 runs, 4 lifts, lunch, GPS outage).
DayAnalysis syntheticDayAnalysis({int seed = 3}) {
  final pts = SyntheticDayGenerator.fullDay(seed: seed).points;
  final a = const MotionClassifier().analyze(pts);
  return DayAnalysis(dayKey(DateTime.fromMillisecondsSinceEpoch(pts.first.t)), [a], a.stats, pts.length);
}

/// Put [shotApp] into "recording, mid-run" with [day] behind it.
void startFakeRecording(ShotApp shotApp, DayAnalysis day) {
  final a = day.sessions.first;
  final here = a.points[a.points.length ~/ 3];
  shotApp.tracking
    ..rec = true
    ..day = day
    ..act = Activity.skiing
    ..spd = 14.3
    ..lastFix = TrackPoint(t: a.points.last.t, lat: here.lat, lon: here.lon, alt: 2104)
    ..lastFixAccuracy = 6
    ..lastFixAt = DateTime.now()
    ..poke();
}

/// Three friends around the synthetic day's area plus one who never shared.
void fakeFriends(ShotApp shotApp) {
  final now = DateTime.now().millisecondsSinceEpoch;
  final engine = shotApp.app.friends.engine;
  engine.members = [
    GroupMember(id: 'me', name: 'Max', lastSeen: now, activity: Activity.skiing, battery: 80,
        position: SharedPosition(t: now, lat: 45.32, lon: 6.54, alt: 2104)),
    GroupMember(id: 'sam', name: 'Samantha', lastSeen: now - 40000, activity: Activity.lift, battery: 15,
        position: SharedPosition(t: now - 40000, lat: 45.3180, lon: 6.5370, alt: 2500)),
    GroupMember(id: 'jo', name: 'Jo', lastSeen: now - 400000, activity: Activity.idle, battery: 62,
        position: SharedPosition(t: now - 400000, lat: 45.3105, lon: 6.5290, alt: 2210)),
    const GroupMember(id: 'new', name: 'Alex'),
  ];
  engine.lastSyncAt = DateTime.now();
  // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  shotApp.app.friends.notifyListeners();
}

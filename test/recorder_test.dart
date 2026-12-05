import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/friends/api.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/recorder.dart';
import 'package:skitracker/services/recorder_link.dart';
import 'package:skitracker/services/tracking_service.dart';

/// In-memory stand-in for the SQLite database (same contract, no plugin).
class FakeDb implements AppDatabase {
  final Map<int, List<TrackPoint>> points = {};
  final Map<int, int?> ended = {};
  final Map<int, int> summaries = {};
  int _nextId = 1;

  @override
  Future<int> createSession(int startedAt) async {
    final id = _nextId++;
    points[id] = [];
    ended[id] = null;
    return id;
  }

  @override
  Future<void> endSession(int id, int endedAt) async => ended[id] = endedAt;

  @override
  Future<SessionRow?> activeSession() async {
    for (final id in ended.keys.toList().reversed) {
      if (ended[id] == null) return SessionRow(id, 0, null);
    }
    return null;
  }

  @override
  Future<int?> lastPointTime(int sessionId) async => points[sessionId]!.isEmpty ? null : points[sessionId]!.last.t;

  @override
  Future<void> insertPoint(int sessionId, TrackPoint pt) async => points[sessionId]!.add(pt);

  @override
  Future<List<TrackPoint>> pointsForSession(int sessionId, {int afterT = -1}) async =>
      [for (final p in points[sessionId] ?? const <TrackPoint>[]) if (p.t > afterT) p];

  @override
  Future<List<SessionTrack>> tracksForDay(int day) async => [
        for (final e in points.entries)
          if (e.value.any((p) => dayKey(DateTime.fromMillisecondsSinceEpoch(p.t)) == day))
            SessionTrack(e.key, [
              for (final p in e.value)
                if (dayKey(DateTime.fromMillisecondsSinceEpoch(p.t)) == day) p
            ]),
      ];

  @override
  Future<void> saveDaySummary(int day, int rawPointCount, DayStats stats) async => summaries[day] = rawPointCount;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class CountingApi implements FriendsApi {
  final List<List<SharedPosition>> posts = [];
  int polls = 0;

  @override
  Future<MembersSnapshot> postPositions(GroupCredentials c, List<SharedPosition> positions) async {
    posts.add(List.of(positions));
    return const MembersSnapshot(serverTime: 0, members: [], groupName: 'Crew');
  }

  @override
  Future<MembersSnapshot> getMembers(GroupCredentials c) async {
    polls++;
    return const MembersSnapshot(serverTime: 0, members: [], groupName: 'Crew');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A recorder "in another isolate": the UI only gets its events, and only
/// while [delivering] (a destroyed activity receives nothing).
class FakeServiceLink extends RecorderLink {
  final Recorder Function(void Function(Map<String, Object?>) emit) build;
  Recorder? recorder;
  bool delivering = true;

  FakeServiceLink(this.build);

  void _emit(Map<String, Object?> e) {
    if (delivering) onEvent?.call(e);
  }

  @override
  Future<bool> isRunning() async => recorder?.isRunning ?? false;

  @override
  Future<String?> start() async {
    if (recorder?.isRunning ?? false) return null;
    recorder = build(_emit);
    await recorder!.start();
    return null;
  }

  @override
  Future<void> stop() async => recorder?.stop();

  @override
  Future<void> settingsChanged() async => recorder?.reloadSettings();
}

const creds = GroupCredentials(
  serverUrl: 'https://example.invalid',
  code: 'ABCD-EFGH',
  groupName: 'Crew',
  groupToken: 'gt',
  memberId: 'me',
  memberSecret: 'ms',
);

void main() {
  late Directory dir;
  late FakeDb db;
  late AppSettings settings;
  late StreamController<RawFix> gps;
  late CountingApi api;
  late int t0;

  RawFix fix(int i, {double accuracy = 5}) => RawFix(
        t: t0 + i * 1000,
        lat: 45.30 + i * 0.00008,
        lon: 6.54,
        alt: 2500.0 - i * 3,
        speed: 9,
        heading: 0,
        accuracy: accuracy,
      );

  Recorder recorder(void Function(Map<String, Object?>) emit) => Recorder(
        db: db,
        settings: settings,
        source: () => gps.stream,
        emit: emit,
        supportDir: dir,
        apiFactory: () => api,
      );

  Future<void> feed(Iterable<RawFix> fixes) async {
    for (final f in fixes) {
      gps.add(f);
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('ski-recorder-test-');
    db = FakeDb();
    settings = AppSettings();
    await settings.load();
    gps = StreamController<RawFix>.broadcast();
    api = CountingApi();
    // Recent timestamps: the recorder refuses fixes replayed from long ago.
    t0 = DateTime.now().millisecondsSinceEpoch - 100000;
  });

  tearDown(() => dir.deleteSync(recursive: true));

  group('Recorder', () {
    test('stores usable fixes as they arrive and rejects bad ones', () async {
      final events = <Map<String, Object?>>[];
      final r = recorder(events.add);
      await r.start();
      await feed([
        fix(0),
        fix(1),
        fix(2, accuracy: 80), // too inaccurate
        fix(1), // out of order
        RawFix(t: t0 - 600000, lat: 45, lon: 6, alt: 2000, speed: 1, heading: 0, accuracy: 5), // stale replay
        fix(3),
      ]);
      final sid = r.sessionId!;
      expect(db.points[sid]!.map((p) => p.t), [t0, t0 + 1000, t0 + 3000]);
      final fixes = events.where((e) => e['e'] == RecorderEvents.fix).toList();
      expect(fixes.where((e) => e['stored'] == true).map((e) => e['n']), [1, 2, 3]);
      expect(fixes.where((e) => e['stored'] == false), hasLength(3));
      await r.stop();
      expect(db.ended[sid], isNotNull);
      expect(events.last['e'], RecorderEvents.stopped);
    });

    test('a recorder torn down by the system leaves the session open and the next one continues it', () async {
      var r = recorder((_) {});
      await r.start();
      await feed([for (int i = 0; i < 10; i++) fix(i)]);
      final sid = r.sessionId!;
      await r.stop(endSession: false);
      expect(db.ended[sid], isNull);

      final events = <Map<String, Object?>>[];
      r = recorder(events.add);
      await r.start();
      expect(r.sessionId, sid);
      await feed([fix(5), fix(10), fix(11)]); // fix(5) is older than what is stored
      expect(db.points[sid], hasLength(12));
      expect(events.where((e) => e['stored'] == true).map((e) => e['n']), [11, 12]);
      expect(db.ended, hasLength(1));
      await r.stop();
    });

    test('shares at most one position per interval however fast fixes arrive, and never polls', () async {
      await settings.setGroup(creds);
      final r = recorder((_) {});
      await r.start();
      await feed([for (int i = 0; i < 60; i++) fix(i)]);
      await r.tick();
      await r.tick();
      expect(api.posts, hasLength(1));
      expect(api.polls, 0);
      await r.stop();
    });
  });

  group('TrackingService', () {
    test('picks the recording up from the database after the UI was away', () async {
      final link = FakeServiceLink(recorder);
      // A recording is running in the service.
      await link.start();
      await feed([for (int i = 0; i < 30; i++) fix(i)]);

      // The app is opened: a brand new UI attaches to it.
      final ui = TrackingService(db, settings, link: link);
      await ui.init();
      expect(ui.isRecording, isTrue);
      expect(ui.todayAnalysis.rawPointCount, 30);

      // Live fixes are followed through events.
      await feed([for (int i = 30; i < 40; i++) fix(i)]);
      expect(ui.todayAnalysis.rawPointCount, 40);
      expect(ui.lastFix!.t, t0 + 39000);

      // Events are lost for a while (activity gone); recording continues.
      link.delivering = false;
      await feed([for (int i = 40; i < 70; i++) fix(i)]);
      expect(db.points[1], hasLength(70));
      expect(ui.todayAnalysis.rawPointCount, 40);
      link.delivering = true;
      await feed([fix(70)]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ui.todayAnalysis.rawPointCount, 71);
      expect(ui.live.points.length, 71);

      await ui.stop();
      expect(ui.isRecording, isFalse);
      expect(db.ended[1], isNotNull);
      expect(db.summaries.values.single, 71);
      expect(ui.todayAnalysis.rawPointCount, 71);
      ui.dispose();
    });

    test('a stop from the notification ends the recording in the UI too', () async {
      final link = FakeServiceLink(recorder);
      await link.start();
      await feed([for (int i = 0; i < 5; i++) fix(i)]);
      final ui = TrackingService(db, settings, link: link);
      await ui.init();
      expect(ui.isRecording, isTrue);
      await link.recorder!.stop(); // what the notification's Stop button does
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ui.isRecording, isFalse);
      expect(db.summaries.values.single, 5);
      ui.dispose();
    });

    test('a stray open session with no recorder and old data is closed, not resumed', () async {
      final sid = await db.createSession(0);
      await db.insertPoint(
          sid, TrackPoint(t: t0 - 7 * 3600 * 1000, lat: 45, lon: 6, alt: 2000, speed: 1, accuracy: 5, heading: 0));
      final ui = TrackingService(db, settings, link: FakeServiceLink(recorder));
      await ui.init();
      expect(ui.isRecording, isFalse);
      expect(db.ended[sid], isNotNull);
      ui.dispose();
    });
  });

  test('notification text', () {
    expect(recordingNotificationText(runs: 0, verticalM: 0), 'Recording · 0 runs · 0 m vertical');
    expect(recordingNotificationText(runs: 1, verticalM: 412.6), 'Recording · 1 run · 413 m vertical');
    expect(recordingNotificationText(runs: 12, verticalM: 6240), 'Recording · 12 runs · 6240 m vertical');
  });
}

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/friends/api.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/core/geoid.dart';
import 'package:skitracker/core/lift_alert.dart';
import 'package:skitracker/core/lift_lines.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/barometer.dart';
import 'package:skitracker/services/diagnostics.dart';
import 'package:skitracker/services/recorder.dart';
import 'package:skitracker/services/recorder_link.dart';
import 'package:skitracker/services/tracking_service.dart';

import 'support/track_sketch.dart';

/// In-memory stand-in for the SQLite database (same contract, no plugin).
class FakeDb implements AppDatabase {
  final Map<int, List<TrackPoint>> points = {};
  final Map<int, int?> ended = {};
  final Map<int, int> summaries = {};
  final List<EventRow> log = [];
  final Map<int, double> altOffsets = {};
  bool failEvents = false;

  bool failAltOffset = false;

  @override
  Future<void> setSessionAltOffset(int id, double metres) async {
    if (failAltOffset) throw StateError('read-only');
    altOffsets[id] = metres;
  }
  int _nextId = 1;

  @override
  Future<void> insertEvent(int t, String source, String kind, String message) async {
    if (failEvents) throw StateError('events table gone');
    log.add(EventRow(t, source, kind, message));
  }

  Iterable<String> logged(String kind) => log.where((e) => e.kind == kind).map((e) => e.message);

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
      if (ended[id] == null) return SessionRow(id, 0, null, altOffset: altOffsets[id]);
    }
    return null;
  }

  @override
  Future<int?> lastPointTime(int sessionId) async => points[sessionId]!.isEmpty ? null : points[sessionId]!.last.t;

  bool failInserts = false;

  @override
  Future<void> insertPoint(int sessionId, TrackPoint pt) async {
    if (failInserts) throw StateError('disk full');
    points[sessionId]!.add(pt);
  }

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
  final Recorder Function(void Function(RecorderEvent) emit) build;
  Recorder? recorder;
  bool delivering = true;

  FakeServiceLink(this.build);

  void _emit(RecorderEvent e) {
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
  late StreamController<double> baro;
  PressureSource? pressureSource;
  GeoidModel? geoid;
  Future<LiftLines?> Function()? liftLines;
  void Function(LiftAlertDue due)? onLiftAlert;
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

  Recorder recorder(void Function(RecorderEvent) emit) => Recorder(
        db: db,
        settings: settings,
        source: () => gps.stream,
        emit: emit,
        supportDir: dir,
        apiFactory: () => api,
        pressureSource: pressureSource,
        diagnostics: Diagnostics(db, source: 'service'),
        geoid: geoid,
        liftLines: liftLines,
        onLiftAlert: onLiftAlert,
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
    baro = StreamController<double>.broadcast();
    pressureSource = null;
    geoid = null;
    liftLines = null;
    onLiftAlert = null;
    api = CountingApi();
    // Recent timestamps: the recorder refuses fixes replayed from long ago.
    t0 = DateTime.now().millisecondsSinceEpoch - 100000;
  });

  tearDown(() => dir.deleteSync(recursive: true));

  group('Recorder', () {
    test('stores usable fixes as they arrive and rejects bad ones', () async {
      final events = <RecorderEvent>[];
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
      final fixes = events.whereType<FixReceived>().toList();
      expect(fixes.where((e) => e.stored).map((e) => e.count), [1, 2, 3]);
      expect(fixes.where((e) => !e.stored), hasLength(3));
      await r.stop();
      expect(db.ended[sid], isNotNull);
      expect(events.last, isA<RecordingStopped>());
    });

    test('a recorder torn down by the system leaves the session open and the next one continues it', () async {
      var r = recorder((_) {});
      await r.start();
      await feed([for (int i = 0; i < 10; i++) fix(i)]);
      final sid = r.sessionId!;
      await r.stop(endSession: false);
      expect(db.ended[sid], isNull);

      final events = <RecorderEvent>[];
      r = recorder(events.add);
      await r.start();
      expect(r.sessionId, sid);
      await feed([fix(5), fix(10), fix(11)]); // fix(5) is older than what is stored
      expect(db.points[sid], hasLength(12));
      expect(events.whereType<FixReceived>().where((e) => e.stored).map((e) => e.count), [11, 12]);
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

  group('Recorder barometer', () {
    Future<void> reading(double hPa) async {
      baro.add(hPa);
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }

    test('the latest pressure goes into every stored fix, its event and the database', () async {
      pressureSource = () => baro.stream;
      final events = <RecorderEvent>[];
      final r = recorder(events.add);
      await r.start();
      await feed([fix(0)]); // no reading yet
      await reading(742.5);
      await feed([fix(1)]);
      await reading(742.1);
      await reading(5000); // glitch: ignored
      await feed([fix(2), fix(3, accuracy: 90)]);
      final sid = r.sessionId!;
      expect(db.points[sid]!.map((p) => p.pressure), [-1, 742.5, 742.1]);
      final fixes = events.whereType<FixReceived>().toList();
      expect(fixes.map((e) => e.point.pressure), [-1, 742.5, 742.1, 742.1]);
      expect(db.logged(DiagKind.barometer).single, 'Barometer working, first reading 742.5 hPa');
      await r.stop();
      expect(baro.hasListener, isFalse);
      expect(db.logged(DiagKind.recStop).single, contains('3 stored by this recorder (2 with pressure)'));
    });

    test('an event from a recorder that sends no pressure still reads', () {
      const sent = FixReceived(TrackPoint(t: 1, lat: 2, lon: 3, alt: 4), stored: true, count: 1);
      final read = RecorderEvent.fromWire(sent.toWire()..remove('prs')) as FixReceived;
      expect(read.point.pressure, -1);
    });

    test('every event crosses to the UI isolate as plain data and reads back the same', () {
      final events = [
        const FixReceived(TrackPoint(t: 1, lat: 2, lon: 3, alt: 4, speed: 5, pressure: 742.5), stored: true, count: 7),
        const RecordingStarted(12),
        const RecordingStopped(),
        const RecorderProblem('No GPS'),
        ShareStatus(pending: 3, memberGone: true, sharedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000)),
        const ShareStatus(pending: 0, memberGone: false, sharedAt: null),
      ];
      for (final e in events) {
        final read = RecorderEvent.fromWire(e.toWire());
        expect(read.runtimeType, e.runtimeType);
        expect(read!.toWire(), e.toWire());
      }
      expect(RecorderEvent.fromWire('stop'), isNull);
      expect(RecorderEvent.fromWire({'e': 'something later'}), isNull);
      for (final c in RecorderCommand.values) {
        expect(RecorderCommand.fromWire(c.wire), c);
      }
      expect(RecorderCommand.fromWire({'e': 'fix'}), isNull);
    });

    test('a phone without a barometer records exactly as before', () async {
      pressureSource = () => Stream<double>.error(Exception('NO_SENSOR'));
      final r = recorder((_) {});
      await r.start();
      await feed([fix(0), fix(1), fix(2)]);
      expect(db.points[r.sessionId!]!.map((p) => p.pressure), [-1, -1, -1]);
      expect(db.logged(DiagKind.barometer).single, contains('unavailable: Exception: NO_SENSOR'));
      await r.stop();
    });

    test('a barometer source that throws on start, or dies mid-recording, never stops the recording', () async {
      pressureSource = () => throw StateError('no plugin');
      var r = recorder((_) {});
      await r.start();
      await feed([fix(0), fix(1)]);
      expect(db.points[r.sessionId!], hasLength(2));
      expect(db.logged(DiagKind.barometer).single, contains('no plugin'));
      await r.stop();

      pressureSource = () => baro.stream;
      r = recorder((_) {});
      await r.start();
      await reading(800);
      await feed([fix(2)]);
      baro.addError(Exception('sensor lost'));
      await feed([fix(3), fix(4)]);
      expect(db.points[r.sessionId!]!.map((p) => p.pressure), [800, 800, 800]);
      expect(db.logged(DiagKind.barometer).last, contains('sensor lost'));
      await r.stop();
    });
  });

  group('Recorder altitude correction', () {
    final model = GeoidModel.parse(ByteData.sublistView(File('assets/geoid/egm96_30min.bin').readAsBytesSync()));
    // What the model says for where the test fixes are.
    final here = (model.undulation(45.30, 6.54) * 10).round() / 10;

    test('without a geoid model (iPhone) the platform altitude is stored as it is', () async {
      final r = recorder((_) {});
      await r.start();
      await feed([fix(0), fix(1)]);
      expect(db.points[r.sessionId!]!.map((p) => p.alt), [2500, 2497]);
      expect(db.altOffsets[r.sessionId!], 0);
      await r.stop();
    });

    test('with the model the geoid height at the first fix is subtracted for the whole recording', () async {
      geoid = model;
      expect(here, closeTo(52.5, 1));
      final r = recorder((_) {});
      await r.start();
      await feed([for (int i = 0; i < 20; i++) fix(i)]);
      final sid = r.sessionId!;
      expect(db.points[sid]!.first.alt, closeTo(2500 - here, 1e-9));
      expect(db.points[sid]!.last.alt, closeTo(2500 - 19 * 3 - here, 1e-9));
      expect(db.altOffsets[sid], here);
      expect(db.logged(DiagKind.altitude).single,
          startsWith('Altitude correction for recording #$sid: ${here.toStringAsFixed(1)} m (automatic'));
      await r.stop();
    });

    test('a first fix that is rejected (a stale position from elsewhere) does not set the correction', () async {
      geoid = model;
      final r = recorder((_) {});
      await r.start();
      await feed([
        // Cached by the OS at the last place the phone had a fix: far away, and too old.
        RawFix(t: t0 - 600000, lat: 0, lon: 0, alt: 10, speed: 0, heading: 0, accuracy: 5),
        fix(0, accuracy: 80), // too inaccurate
        for (int i = 1; i < 5; i++) fix(i),
      ]);
      final sid = r.sessionId!;
      expect(db.altOffsets[sid], here);
      expect(db.points[sid]!.first.alt, closeTo(2500 - 3 - here, 1e-9));
      expect(db.logged(DiagKind.altitude), hasLength(1));
      await r.stop();
    });

    test('a value typed into Settings overrides the model, and clearing it brings the model back', () async {
      geoid = model;
      await settings.setGeoidOffset(40);
      var r = recorder((_) {});
      await r.start();
      await feed([fix(0)]);
      expect(db.points[r.sessionId!]!.single.alt, 2460);
      expect(db.logged(DiagKind.altitude).single, contains('40.0 m (fixed value from Settings)'));
      await r.stop();

      await settings.setGeoidOffset(null);
      expect(settings.geoidOffsetIsManual, isFalse);
      r = recorder((_) {});
      await r.start();
      await feed([fix(1)]);
      expect(db.points[r.sessionId!]!.single.alt, closeTo(2497 - here, 1e-9));
      await r.stop();
    });

    test('a continued recording keeps the correction it started with', () async {
      geoid = model;
      var r = recorder((_) {});
      await r.start();
      await feed([fix(0)]);
      final sid = r.sessionId!;
      await r.stop(endSession: false);
      // The setting changes while the recorder is away.
      await settings.setGeoidOffset(10);
      r = recorder((_) {});
      await r.start();
      await feed([fix(1)]);
      expect(db.points[sid]!.map((p) => p.alt), [closeTo(2500 - here, 1e-9), closeTo(2497 - here, 1e-9)]);
      expect(db.logged(DiagKind.altitude), hasLength(1));
      await r.stop();
    });

    test('a recording begun by a build that did not note its correction continues with the setting', () async {
      await settings.setGeoidOffset(51);
      var r = recorder((_) {});
      await r.start();
      await feed([fix(0)]);
      final sid = r.sessionId!;
      await r.stop(endSession: false);
      db.altOffsets.clear(); // as the old build left it
      await settings.setGeoidOffset(null);
      await settings.setGeoidOffset(51);
      geoid = model;
      r = recorder((_) {});
      await r.start();
      await feed([fix(1)]);
      expect(db.points[sid]!.map((p) => p.alt), [2449, 2446]);
      await r.stop();
    });

    test('the correction not being saved does not stop the recording', () async {
      geoid = model;
      db.failAltOffset = true;
      final r = recorder((_) {});
      await r.start();
      await feed([fix(0), fix(1)]);
      expect(db.points[r.sessionId!], hasLength(2));
      expect(db.logged(DiagKind.dbError).single, contains('altitude correction'));
      await r.stop();
    });
  });

  group('Recorder diagnostics', () {
    test('logs who started and stopped, and resumes are told apart from new recordings', () async {
      var r = recorder((_) {});
      await r.start(by: 'the app');
      await feed([fix(0), fix(1)]);
      await r.stop(endSession: false, by: 'Android (service destroyed)');
      r = recorder((_) {});
      await r.start(by: 'Android (service restart)');
      await r.stop(by: 'Stop on the notification');
      expect(db.logged(DiagKind.recStart).single, 'Recording #1 started by the app');
      expect(db.logged(DiagKind.recResume).single, startsWith('Recording #1 continued by Android (service restart): 2 points so far'));
      final stops = db.logged(DiagKind.recStop).toList();
      expect(stops[0], startsWith('Recording #1 left open by Android (service destroyed)'));
      expect(stops[1], startsWith('Recording #1 ended by Stop on the notification'));
      expect(db.log.every((e) => e.source == 'service'), isTrue);
    });

    test('a long pause between stored fixes is logged once with what happened meanwhile; rejected fixes are only counted',
        () async {
      final r = recorder((_) {});
      await r.start();
      await feed([fix(0), fix(1)]);
      await feed([for (int i = 2; i < 40; i++) fix(i, accuracy: 55 + i.toDouble())]);
      await r.tick();
      await r.tick();
      await feed([fix(1), fix(70), fix(71)]);
      final gaps = db.logged(DiagKind.gap).toList();
      expect(gaps, hasLength(1));
      expect(gaps.single, startsWith('No stored fix for 1 min 09 s, moved '));
      expect(gaps.single, contains('meanwhile 39 fixes rejected (38 too inaccurate, best 57 m; 1 out of order)'));
      expect(gaps.single, contains('recorder ran about 10 s of it'));
      // 41 rejected or ordinary fixes, one line.
      expect(db.log.map((e) => e.kind), [DiagKind.recStart, DiagKind.altitude, DiagKind.gap]);
      await r.stop();
      expect(db.logged(DiagKind.recStop).single, contains('4 stored by this recorder'));
      expect(db.logged(DiagKind.recStop).single, contains('39 rejected (38 too inaccurate, best 57 m; 1 out of order)'));
    });

    test('a pause that spans a recorder restart says so', () async {
      var r = recorder((_) {});
      await r.start();
      await feed([fix(0)]);
      await r.stop(endSession: false);
      r = recorder((_) {});
      await r.start();
      await feed([fix(80)]);
      expect(db.logged(DiagKind.gap).single, contains('the recorder was restarted in between'));
      await r.stop();
    });

    test('location stream failures and restarts are logged, repeats are throttled', () async {
      final r = recorder((_) {});
      await r.start();
      for (int i = 0; i < 5; i++) {
        gps.addError(Exception('LOCATION_SERVICES_NOT_AVAILABLE'));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(db.logged(DiagKind.gpsError).single, contains('LOCATION_SERVICES_NOT_AVAILABLE'));
      await feed([fix(0)]);
      expect(db.points[r.sessionId!], hasLength(1));
      await r.stop();
    });

    test('low battery is logged once per level', () async {
      final r = recorder((_) {});
      await r.start();
      for (final level in [80, 21, 20, 19, 18, 10, 9, 4, 3, 60, 15]) {
        await r.tick(batteryPercent: level);
      }
      expect(db.logged(DiagKind.battery), [
        'Battery low: 20 %',
        'Battery low: 10 %',
        'Battery low: 4 %',
        'Battery low: 15 %',
      ]);
      await r.stop();
    });

    test('a storage failure is logged and reported, and later fixes are still stored', () async {
      final events = <RecorderEvent>[];
      final r = recorder(events.add);
      await r.start();
      db.failInserts = true;
      await feed([fix(0), fix(1)]);
      db.failInserts = false;
      await feed([fix(2)]);
      expect(db.points[r.sessionId!]!.map((p) => p.t), [t0 + 2000]);
      expect(db.logged(DiagKind.dbError).single, contains('disk full'));
      expect(events.whereType<RecorderProblem>().last.message, contains('2 points could not be saved'));
      await r.stop();
      expect(db.logged(DiagKind.recStop).single, contains('2 POINTS COULD NOT BE SAVED'));
    });

    test('a log that cannot be written never disturbs the recording', () async {
      db.failEvents = true;
      final r = recorder((_) {});
      await r.start();
      await feed([fix(0), fix(70)]);
      await r.tick(batteryPercent: 3);
      expect(db.points[r.sessionId!], hasLength(2));
      await r.stop();
      expect(db.ended.values.single, isNotNull);
      expect(db.log, isEmpty);
    });
  });

  group('TrackingService', () {
    test('the pressure of live fixes reaches the UI', () async {
      pressureSource = () => baro.stream;
      final link = FakeServiceLink(recorder);
      final ui = TrackingService(db, settings, link: link, diagnostics: Diagnostics(db, source: 'app'));
      await ui.init();
      // The recorder starts without the UI having asked (as after a service restart).
      await link.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ui.isRecording, isTrue);
      baro.add(701.2);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await feed([fix(0), fix(1)]);
      expect(ui.lastFix!.pressure, 701.2);
      expect(ui.todayAnalysis.rawPointCount, 2);
      expect(db.log.where((e) => e.source == 'app').single.message, contains('although the app did not start it'));
      await ui.stop();
      expect(db.log.where((e) => e.source == 'app').map((e) => e.message), contains('STOP pressed'));
      ui.dispose();
    });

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

  group('Lift lines of the map', () {
    // One run, then down to the valley in a gentle gondola (9 %): without
    // the map the ride down looks like another 135 m of skiing.
    late List<TrackPoint> day;
    late List<MapWay> ways;

    setUp(() {
      // Ending just before now: the recorder drops fixes over two minutes old,
      // so a day fixed at noon failed whenever the tests ran in the afternoon.
      final k = TrackSketch(seed: 5, start: DateTime.now().subtract(const Duration(minutes: 13)));
      k.stand(60);
      k.ski(dropM: 300, speed: 13, bearing: 240);
      k.stand(90);
      final top = k.here;
      k.straight(alongM: 1500, gainM: -135, speed: 4.5, bearing: 200);
      ways = [
        liftLine('Valley gondola', LiftType.gondola, [k.here, top]),
        liftLine('', LiftType.chairLift, [towards(top, 90, 3000), towards(top, 90, 4000)]),
      ];
      k.walk(40, bearing: 90);
      k.stand(90);
      day = k.points;
    });

    Future<int> stored({required bool open}) async {
      final sid = await db.createSession(day.first.t);
      for (final p in day) {
        await db.insertPoint(sid, p);
      }
      if (!open) await db.endSession(sid, day.last.t);
      return sid;
    }

    void expectWithLines(DayStats s) {
      expect(s.runCount, 1);
      expect(s.liftCount, 1);
      expect(s.verticalDescentM, closeTo(300, 30));
    }

    void expectWithout(DayStats s) {
      expect(s.liftCount, 0);
      expect(s.verticalDescentM, greaterThan(400));
    }

    test('the sketched day needs the map to be read right', () {
      const classifier = MotionClassifier();
      expectWithout(classifier.analyze(day).stats);
      final a = classifier.analyze(day, lines: LiftLines(ways));
      expectWithLines(a.stats);
      expect(a.lifts.single.name, 'Valley gondola');
    });

    test('the recorder and the app count a continued recording alike once both have the map', () async {
      await stored(open: true);
      liftLines = () async => LiftLines(ways);
      final link = FakeServiceLink(recorder);
      await link.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expectWithLines(link.recorder!.todayStats);

      final ui = TrackingService(db, settings, link: link);
      await ui.init();
      expect(ui.isRecording, isTrue);
      expectWithout(ui.todayAnalysis.stats);
      // The piste data finishes loading after the recording was picked up.
      ui.pisteIndex = PisteIndex(ways);
      expectWithLines(ui.todayAnalysis.stats);
      expect(ui.live.lifts.single.name, 'Valley gondola');
      expect(ui.todayAnalysis.stats.verticalDescentM, closeTo(link.recorder!.todayStats.verticalDescentM, 0.01));

      await ui.stop();
      expectWithLines(ui.todayAnalysis.stats);
      ui.dispose();
    });

    test('earlier recordings of the day are counted with the map too', () async {
      await stored(open: false);
      liftLines = () async => LiftLines(ways);
      final r = recorder((_) {});
      await r.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expectWithLines(r.todayStats);
      await r.stop();
    });

    test('the recorder reads the downloaded piste data by itself', () async {
      await stored(open: true);
      File('${dir.path}/pistes_three_valleys.json').writeAsStringSync(encodeWays(ways));
      final r = recorder((_) {});
      await r.start();
      expectWithout(r.todayStats);
      for (int i = 0; i < 100 && r.analyzer.lines == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expectWithLines(r.todayStats);
      await r.stop();
    });

    test('no piste data, a damaged file or a reader that fails: recorded and classified as without a map', () async {
      final sid = await stored(open: true);
      final readers = <Future<LiftLines?> Function()?>[
        null, // nothing downloaded
        null, // a damaged download, see below
        () async => null,
        () async => throw const FileSystemException('unreadable'),
        () => throw StateError('broken'),
        () => Completer<LiftLines?>().future, // never answers
        () async => LiftLines(const []),
      ];
      for (int i = 0; i < readers.length; i++) {
        if (i == 1) {
          File('${dir.path}/pistes_three_valleys.json').writeAsStringSync('{"v":1,"ways":[{"id":');
          Directory('${dir.path}/piste_regions').createSync();
          File('${dir.path}/piste_regions/r1.json').writeAsStringSync('not json');
        }
        liftLines = readers[i];
        final events = <RecorderEvent>[];
        final r = recorder(events.add);
        await r.start();
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(r.analyzer.lines, isNull, reason: 'reader $i');
        expectWithout(r.todayStats);
        final before = db.points[sid]!.length;
        final next = db.points[sid]!.last.t + 1000;
        await feed([
          for (int j = 0; j < 3; j++)
            RawFix(t: next + j * 1000, lat: 45.3, lon: 6.5, alt: 1300, speed: 0, heading: 0, accuracy: 5),
        ]);
        expect(db.points[sid]!.length, before + 3, reason: 'reader $i');
        await r.stop(endSession: false);
      }
    });

    test('the app classifies again when piste data arrives, changes or is removed', () async {
      await stored(open: false);
      final today = dayKey(DateTime.now());
      final ui = TrackingService(db, settings);
      await ui.init();
      expectWithout(ui.todayAnalysis.stats);
      expectWithout((await ui.analyseDay(today)).stats);

      int notified = 0;
      ui.addListener(() => notified++);
      final index = PisteIndex(ways);
      ui.pisteIndex = index;
      expect(notified, 1);
      expectWithLines(ui.todayAnalysis.stats);
      expect(ui.todayAnalysis.lifts.single.name, 'Valley gondola');
      final stored1 = await ui.analyseDay(today);
      expectWithLines(stored1.stats);
      expect(stored1.lifts.single.name, 'Valley gondola');
      // The piste service announces every change of state, not only new data.
      ui.pisteIndex = index;
      expect(notified, 1);

      // Data for somewhere else only: nothing to find lifts by here.
      ui.pisteIndex = PisteIndex([ways[1]]);
      expectWithout(ui.todayAnalysis.stats);
      ui.pisteIndex = index;
      expectWithLines(ui.todayAnalysis.stats);
      ui.pisteIndex = null;
      expectWithout(ui.todayAnalysis.stats);
      expectWithout((await ui.analyseDay(today)).stats);
      ui.dispose();
    });
  });

  group('Nearly at the top of the lift', () {
    // A chair of 1200 m at 5 m/s. The recording is picked up 55 s from its
    // top by the clock, as a recording service that was restarted would.
    late List<TrackPoint> ride;
    late List<MapWay> ways;
    late int topMs;
    late List<LiftAlert> given;

    RawFix raw(TrackPoint p) =>
        RawFix(t: p.t, lat: p.lat, lon: p.lon, alt: p.alt, speed: p.speed, heading: -1, accuracy: p.accuracy);

    setUp(() {
      final now = DateTime.now();
      final k = TrackSketch(seed: 3, start: now.subtract(const Duration(seconds: 130 + 240 - 55)));
      k.stand(60);
      k.walk(40);
      k.stand(30);
      final bottom = k.here;
      k.straight(alongM: 1200, gainM: 400, speed: 5, bearing: 200);
      topMs = k.timeMs;
      ways = [liftLine('Plan des Mains', LiftType.chairLift, [bottom, k.here])];
      ride = k.points;
      liftLines = () async => LiftLines(ways);
      // Sea level already: the recorded altitude is the sketch's.
      settings.geoidOffsetM = 0;
      given = [];
      onLiftAlert = (due) => given.add(due.alert);
    });

    /// A recorder that has the ride up to [untilBeforeTopS] before the top.
    Future<Recorder> riding(int untilBeforeTopS) async {
      final sid = await db.createSession(ride.first.t);
      await db.setSessionAltOffset(sid, 0);
      final until = topMs - untilBeforeTopS * 1000;
      for (final p in ride.where((p) => p.t <= until - 5000)) {
        await db.insertPoint(sid, p);
      }
      final r = recorder((_) {});
      await r.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await feed(ride.where((p) => p.t > until - 5000 && p.t <= until).map(raw));
      return r;
    }

    test('a minute out, then half a minute, each once, and written to the log', () async {
      await settings.setLiftAlertTiming(LiftAlertTiming.both);
      final r = await riding(55);
      await r.tick();
      expect(given, [LiftAlert.minute]);
      await r.tick();
      expect(given, [LiftAlert.minute]);

      await feed(ride.where((p) => p.t > topMs - 55000 && p.t <= topMs - 27000).map(raw));
      await r.tick();
      await r.tick();
      expect(given, [LiftAlert.minute, LiftAlert.halfMinute]);
      final logged = db.logged(DiagKind.liftAlert).toList();
      expect(logged, hasLength(2));
      expect(logged.first, startsWith('1 minute to the top of Plan des Mains: '));
      expect(logged.last, startsWith('30 seconds to the top of Plan des Mains: '));
      await r.stop();
    });

    test('only the one asked for is given: half a minute unless chosen otherwise', () async {
      expect(settings.liftAlertTiming, LiftAlertTiming.halfMinute);
      final r = await riding(55);
      await r.tick();
      expect(given, isEmpty);
      await feed(ride.where((p) => p.t > topMs - 55000 && p.t <= topMs - 27000).map(raw));
      await r.tick();
      await r.tick();
      expect(given, [LiftAlert.halfMinute]);
      expect(db.logged(DiagKind.liftAlert).single, startsWith('30 seconds to the top of Plan des Mains: '));
      await r.stop();
    });

    test('a minute only: nothing at half a minute', () async {
      await settings.setLiftAlertTiming(LiftAlertTiming.minute);
      final r = await riding(55);
      await r.tick();
      await feed(ride.where((p) => p.t > topMs - 55000 && p.t <= topMs - 27000).map(raw));
      await r.tick();
      await r.tick();
      expect(given, [LiftAlert.minute]);
      await r.stop();
    });

    test('switched off in Settings: none', () async {
      await settings.setLiftAlerts(false);
      final r = await riding(55);
      await r.tick();
      await feed(ride.where((p) => p.t > topMs - 55000 && p.t <= topMs - 27000).map(raw));
      await r.tick();
      expect(given, isEmpty);
      expect(db.logged(DiagKind.liftAlert), isEmpty);
      await r.stop();
    });

    test('without the piste map there is no telling: none', () async {
      liftLines = () async => null;
      final r = await riding(55);
      await r.tick();
      expect(given, isEmpty);
      await r.stop();
    });

    test('a listener that throws never disturbs the recording', () async {
      onLiftAlert = (_) => throw StateError('no notifications here');
      await settings.setLiftAlertTiming(LiftAlertTiming.both);
      final r = await riding(55);
      await r.tick();
      expect(r.isRunning, isTrue);
      await feed(ride.where((p) => p.t > topMs - 55000 && p.t <= topMs - 50000).map(raw));
      expect(db.points.values.single.last.t, topMs - 50000);
      await r.stop();
    });
  });

  test('notification text', () {
    expect(recordingNotificationText(runs: 0, verticalM: 0), 'Recording · 0 runs · 0 m vertical');
    expect(recordingNotificationText(runs: 1, verticalM: 412.6), 'Recording · 1 run · 413 m vertical');
    expect(recordingNotificationText(runs: 12, verticalM: 6240), 'Recording · 12 runs · 6240 m vertical');
  });
}

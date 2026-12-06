// Moments of a synthetic ski day for the Track screen's tests and renders:
// mid-run, on a lift, stopped on a run, weak GPS. Builds on the fake app in
// test/shots/support.dart, adding a controllable live recording.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/services/friends_service.dart';
import 'package:skitracker/services/piste_service.dart';
import 'package:skitracker/services/tile_cache.dart';
import 'package:skitracker/services/tracking_service.dart';

import '../shots/support.dart';
import 'synthetic_day.dart';
import 'weather_fakes.dart';

/// [FakeTracking] with a settable live recording.
class LiveTracking extends FakeTracking {
  LiveTracking(super.db, super.settings);
  TrackAnalysis liveAnalysis = TrackAnalysis.empty;
  int stops = 0;
  @override
  TrackAnalysis get live => liveAnalysis;
  @override
  Future<void> stop() async {
    stops++;
    rec = false;
    liveAnalysis = TrackAnalysis.empty;
    poke();
  }
}

/// Like `makeShotApp`, with a [LiveTracking]. [fonts] false skips loading real
/// fonts (plain widget tests).
Future<ShotApp> makeTrackApp(WidgetTester tester,
    {GroupCredentials? group, bool fonts = true, Object? forecast, DateTime? forecastNow}) async {
  SharedPreferences.setMockInitialValues({});
  final dir = Directory.systemTemp.createTempSync('ski-track-');
  late ShotApp out;
  await tester.runAsync(() async {
    if (fonts) await loadShotFonts();
    final settings = AppSettings();
    await settings.load();
    await settings.setDisplayName('Max');
    if (group != null) await settings.setGroup(group);
    final db = FakeDb();
    final tracking = LiveTracking(db, settings);
    final friends = FriendsService(settings, tracking);
    final tiles = OfflineTiles(Directory(tileDir ?? '${dir.path}/tiles'));
    // With a [forecast] the Track screen shows the conditions card; without
    // one mountain weather is off, as for a user who switched it off.
    final weather = forecast == null
        ? null
        : await weatherServiceWith(forecast, dir: dir, now: forecastNow ?? DateTime.now());
    final app = App.forTesting(settings, db, tracking, friends, tiles, AreaDownloader(tiles), PisteService(dir),
        weather: weather);
    await friends.init(dir);
    out = ShotApp(app, tracking, db, tiles);
  });
  addTearDown(() {
    out.app.friends.dispose();
    out.app.weather.dispose();
    dir.deleteSync(recursive: true);
  });
  return out;
}

/// Answer the location plugin's status calls: service on, permission granted,
/// precise. Without this the app sees "location is switched off".
void mockLocationReady(WidgetTester tester, {bool serviceOn = true, bool granted = true, bool precise = true}) {
  const channel = MethodChannel('flutter.baseflow.com/geolocator');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    channel,
    (call) async => switch (call.method) {
      'isLocationServiceEnabled' => serviceOn,
      'checkPermission' => granted ? 2 : 0,
      'getLocationAccuracy' => precise ? 1 : 0,
      _ => null,
    },
  );
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
}

final List<TrackPoint> _dayPoints = SyntheticDayGenerator.fullDay(seed: 3).points;
final TrackAnalysis _fullDay = const MotionClassifier().analyze(_dayPoints);

/// The synthetic day classified as it would be at the moment the [nth] run or
/// lift ([type]) is [fraction] done, plus [extraSeconds].
TrackAnalysis dayUntil(SegmentType type, int nth, {double fraction = 0.6, int extraSeconds = 0}) {
  final seg = _fullDay.segments.where((s) => s.type == type).elementAt(nth);
  final t = seg.startTime + (seg.durationMs * fraction).round() + extraSeconds * 1000;
  return const MotionClassifier().analyze([
    for (final p in _dayPoints)
      if (p.t <= t) p,
  ]);
}

/// Put the app into "recording" with [live] as the recording so far.
/// [earlier] are finished recordings of the same day.
void setRecording(
  ShotApp app,
  TrackAnalysis live, {
  required Activity activity,
  required double speed,
  List<TrackAnalysis> earlier = const [],
  double accuracy = 6,
  bool hasFix = true,
}) {
  final sessions = [...earlier, if (live.points.isNotEmpty) live];
  final last = live.points.isEmpty ? null : live.points.last;
  final day = last == null ? 0 : dayKey(DateTime.fromMillisecondsSinceEpoch(last.t));
  final tracking = app.tracking as LiveTracking;
  tracking
    ..rec = true
    ..liveAnalysis = live
    ..day = DayAnalysis(day, sessions, DayStats.combine(sessions.map((s) => s.stats)), sessions.fold(0, (n, s) => n + s.points.length))
    ..act = activity
    ..spd = speed
    ..lastFix = last == null || !hasFix
        ? null
        : TrackPoint(t: last.t, lat: last.lat, lon: last.lon, alt: live.altitude.last, speed: speed, accuracy: accuracy)
    ..lastFixAccuracy = hasFix ? accuracy : null
    ..lastFixAt = hasFix ? DateTime.now() : null
    ..poke();
}

/// Back to "not recording", with [sessions] already recorded today.
void setIdle(ShotApp app, {List<TrackAnalysis> sessions = const []}) {
  final tracking = app.tracking as LiveTracking;
  tracking
    ..rec = false
    ..liveAnalysis = TrackAnalysis.empty
    ..day = sessions.isEmpty
        ? DayAnalysis.empty(0)
        : DayAnalysis(0, sessions, DayStats.combine(sessions.map((s) => s.stats)), sessions.fold(0, (n, s) => n + s.points.length))
    ..act = Activity.idle
    ..spd = 0
    ..lastFix = null
    ..lastFixAccuracy = null
    ..lastFixAt = null
    ..poke();
}

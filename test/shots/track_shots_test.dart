import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/ui/widgets.dart';

import '../support/lift_scenarios.dart';
import '../support/track_scenarios.dart';
import '../support/weather_answers.dart';
import 'support.dart';

const _small = Size(320, 568);

Segment _current(TrackAnalysis a) => a.segments.lastWhere((s) => s.type != SegmentType.idle);

/// A minute and a half into the second run, on a named red piste.
TrackAnalysis _midRun() {
  final a = dayUntil(SegmentType.run, 1, fraction: 0, extraSeconds: 95);
  _current(a)
    ..name = 'Jerusalem · Biolley'
    ..difficulty = Difficulty.intermediate;
  return a;
}

/// Two thirds up the second lift.
TrackAnalysis _midLift() {
  final a = dayUntil(SegmentType.lift, 1, fraction: 0.66);
  _current(a).name = 'Télécabine des Bruyères';
  return a;
}

/// The frame as it is now, without letting animations run on (see [shot]).
Future<void> snap(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
  final png = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: tester.view.devicePixelRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  File('${shotDir!}/$name.png').writeAsBytesSync(png!);
}

void main() {
  final skip = skipShots != null;

  testWidgets('idle: location switched off', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester, serviceOn: false);
    await makeTrackApp(tester);
    await pumpShot(tester, const HomeShell());
    await shot(tester, 'track_idle_location_off');
  }, skip: skip);

  testWidgets('idle: ready, nothing recorded yet', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester);
    await makeTrackApp(tester);
    await pumpShot(tester, const HomeShell());
    await shot(tester, 'track_idle_ready');
  }, skip: skip);

  testWidgets('idle: ready, nothing today, earlier days in history', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester);
    final s = await makeTrackApp(tester);
    s.db.days = [
      DayRow(20261204, 1000, 0, 0, syntheticDayAnalysis().stats),
      DayRow(20261203, 1000, 0, 0, syntheticDayAnalysis(seed: 5).stats),
    ];
    await pumpShot(tester, const HomeShell());
    await shot(tester, 'track_idle_ready_last_day');
  }, skip: skip);

  testWidgets('idle: ready, earlier recordings today, in a group', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester);
    final s = await makeTrackApp(tester, group: shotCreds);
    await pumpShot(tester, const HomeShell());
    setIdle(s, sessions: [dayUntil(SegmentType.lift, 2, fraction: 0)]);
    await shot(tester, 'track_idle_earlier_today');
  }, skip: skip);

  testWidgets('idle: precise location off', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester, precise: false);
    await makeTrackApp(tester);
    await pumpShot(tester, const HomeShell());
    await shot(tester, 'track_idle_warning');
  }, skip: skip);

  testWidgets('recording: just started, waiting for GPS', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester);
    final s = await makeTrackApp(tester);
    await pumpShot(tester, const HomeShell());
    setRecording(s, TrackAnalysis.empty, activity: Activity.idle, speed: 0, hasFix: false);
    await shot(tester, 'track_recording_waiting_gps');
  }, skip: skip);

  testWidgets('with the mountain forecast: before the first lift, and under the day while recording', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester);
    // 07:40 in the resort on 5 December 2026.
    final s = await makeTrackApp(tester,
        forecast: powderMorningAnswer(), forecastNow: DateTime.utc(2026, 12, 5, 6, 40));
    s.db.days = [DayRow(20261204, 1000, 0, 0, syntheticDayAnalysis().stats)];
    await pumpShot(tester, const HomeShell());
    await shot(tester, 'track_idle_forecast');
    setRecording(s, _midRun(), activity: Activity.skiing, speed: 14.3);
    await settleShot(tester);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
    await shot(tester, 'track_skiing_forecast_scrolled');
  }, skip: skip);

  testWidgets('recording: skiing', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester);
    final s = await makeTrackApp(tester);
    await pumpShot(tester, const HomeShell());
    setRecording(s, _midRun(), activity: Activity.skiing, speed: 14.3);
    await shot(tester, 'track_skiing');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await shot(tester, 'track_skiing_scrolled');
  }, skip: skip);

  testWidgets('recording: on a lift', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester);
    final s = await makeTrackApp(tester);
    await pumpShot(tester, const HomeShell());
    setRecording(s, _midLift(), activity: Activity.lift, speed: 6.1);
    await shot(tester, 'track_lift');
  }, skip: skip);

  testWidgets('recording: on the last lift, four runs in', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester);
    final s = await makeTrackApp(tester);
    await pumpShot(tester, const HomeShell());
    setRecording(s, dayUntil(SegmentType.lift, 3, fraction: 0.5), activity: Activity.lift, speed: 5.8);
    await shot(tester, 'track_lift_afternoon');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -700));
    await shot(tester, 'track_lift_afternoon_last_run');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
    await shot(tester, 'track_lift_afternoon_today');
  }, skip: skip);

  testWidgets('recording: how far up a mapped lift', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester);
    final s = await makeTrackApp(tester);
    await pumpShot(tester, const HomeShell());
    final chair = chairRide();
    s.app.pistes.index = PisteIndex(chair.ways);
    setRecording(s, chair.live, activity: Activity.lift, speed: 5);
    await shot(tester, 'track_lift_progress');
    final first = chairRide(fraction: 0.25, twice: false);
    s.app.pistes.index = PisteIndex(first.ways);
    setRecording(s, first.live, activity: Activity.lift, speed: 5);
    await shot(tester, 'track_lift_progress_first_ride');
    final gondola = gondolaSections();
    s.app.pistes.index = PisteIndex(gondola.ways);
    setRecording(s, gondola.live, activity: Activity.lift, speed: 4.9);
    await shot(tester, 'track_lift_progress_mid_station');
  }, skip: skip);

  testWidgets('recording: how far up a mapped lift, small phone with large text', (tester) async {
    shotPhone(tester, size: _small);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    mockLocationReady(tester);
    final s = await makeTrackApp(tester);
    await pumpShot(tester, const HomeShell());
    final gondola = gondolaSections();
    s.app.pistes.index = PisteIndex(gondola.ways);
    setRecording(s, gondola.live, activity: Activity.lift, speed: 4.9);
    await shot(tester, 'track_small_large_text_lift_progress');
  }, skip: skip);

  testWidgets('recording: lift not yet confirmed', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester);
    final s = await makeTrackApp(tester);
    await pumpShot(tester, const HomeShell());
    setRecording(s, dayUntil(SegmentType.lift, 1, fraction: 0), activity: Activity.lift, speed: 5.4);
    await shot(tester, 'track_lift_starting');
  }, skip: skip);

  testWidgets('recording: stopped on a run', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester);
    final s = await makeTrackApp(tester);
    await pumpShot(tester, const HomeShell());
    // The 45-minute lunch sits inside the second run: two minutes into it.
    final a = dayUntil(SegmentType.run, 1, fraction: 0, extraSeconds: 125 + 120);
    setRecording(s, a, activity: Activity.idle, speed: 0);
    await shot(tester, 'track_idle_while_recording');
  }, skip: skip);

  testWidgets('recording: weak GPS', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester);
    final s = await makeTrackApp(tester);
    await pumpShot(tester, const HomeShell());
    setRecording(s, _midRun(), activity: Activity.skiing, speed: 9.2, accuracy: 85);
    await shot(tester, 'track_weak_gps');
  }, skip: skip);

  testWidgets('recording: setup warning and GPS problem banners', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester, battery: false);
    final s = await makeTrackApp(tester);
    await pumpShot(tester, const HomeShell());
    s.tracking.gpsProblem = 'GPS stopped responding. Check that location is on.';
    setRecording(s, _midRun(), activity: Activity.skiing, speed: 14.3);
    await shot(tester, 'track_recording_banners');
  }, skip: skip);

  testWidgets('recording: STOP being held', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester);
    final s = await makeTrackApp(tester);
    await pumpShot(tester, const HomeShell());
    setRecording(s, _midRun(), activity: Activity.skiing, speed: 14.3);
    await settleShot(tester);
    final gesture = await tester.startGesture(tester.getCenter(find.byType(HoldButton)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 620));
    await snap(tester, 'track_stop_holding');
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 400));
    await snap(tester, 'track_stop_released_early');
    await tester.pump(const Duration(seconds: 4));
  }, skip: skip);

  testWidgets('small phone 320x568', (tester) async {
    shotPhone(tester, size: _small);
    mockLocationReady(tester);
    final s = await makeTrackApp(tester, group: shotCreds);
    await pumpShot(tester, const HomeShell());
    await shot(tester, 'track_small_idle');
    setRecording(s, _midRun(), activity: Activity.skiing, speed: 14.3);
    await shot(tester, 'track_small_skiing');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -420));
    await shot(tester, 'track_small_skiing_scrolled');
    setRecording(s, _midLift(), activity: Activity.lift, speed: 6.1);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 420));
    await shot(tester, 'track_small_lift');
  }, skip: skip);

  testWidgets('large text (1.3)', (tester) async {
    shotPhone(tester);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    mockLocationReady(tester);
    final s = await makeTrackApp(tester, group: shotCreds);
    await pumpShot(tester, const HomeShell());
    await shot(tester, 'track_large_text_idle');
    setRecording(s, _midRun(), activity: Activity.skiing, speed: 14.3);
    await shot(tester, 'track_large_text_skiing');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await shot(tester, 'track_large_text_skiing_scrolled');
  }, skip: skip);

  testWidgets('small phone with large text', (tester) async {
    shotPhone(tester, size: _small);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    mockLocationReady(tester);
    final s = await makeTrackApp(tester);
    await pumpShot(tester, const HomeShell());
    await shot(tester, 'track_small_large_text_idle');
    setRecording(s, _midLift(), activity: Activity.lift, speed: 6.1);
    await shot(tester, 'track_small_large_text_lift');
  }, skip: skip);

  testWidgets('idle: what the checklist says, in its words', (tester) async {
    shotPhone(tester);
    // A new install that skipped the introduction: nothing granted yet.
    mockLocationReady(tester, granted: false, battery: false, notifications: false, manufacturer: 'OnePlus');
    await makeTrackApp(tester);
    await pumpShot(tester, const HomeShell());
    await shot(tester, 'track_idle_not_ready');
  }, skip: skip);

  testWidgets('idle: only by-hand phone settings left', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester, manufacturer: 'OnePlus');
    await makeTrackApp(tester);
    await pumpShot(tester, const HomeShell());
    await shot(tester, 'track_idle_nearly_ready');
  }, skip: skip);

  // What is above the fold, and what START/STOP covers, with the forecast
  // card in place, on three phones and at two text sizes.
  for (final (name, size, scale) in const [
    ('412', Size(412, 892), 1.0),
    ('360', Size(360, 640), 1.0),
    ('320', Size(320, 568), 1.0),
    ('412_large', Size(412, 892), 1.3),
    ('360_large', Size(360, 640), 1.3),
    ('320_large', Size(320, 568), 1.3),
  ]) {
    testWidgets('fold with the forecast: $name', (tester) async {
      shotPhone(tester, size: size);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      mockLocationReady(tester);
      final s = await makeTrackApp(tester,
          forecast: powderMorningAnswer(), forecastNow: DateTime.utc(2026, 12, 5, 6, 40));
      s.db.days = [DayRow(20261204, 1000, 0, 0, syntheticDayAnalysis().stats)];
      await pumpShot(tester, const HomeShell());
      await shot(tester, 'fold_${name}_idle');
      setRecording(s, _midRun(), activity: Activity.skiing, speed: 14.3);
      await shot(tester, 'fold_${name}_skiing');
    }, skip: skip);
  }

  testWidgets('shell: live strip on other tabs while recording', (tester) async {
    shotPhone(tester);
    mockLocationReady(tester);
    final s = await makeTrackApp(tester, group: shotCreds);
    await pumpShot(tester, const HomeShell());
    setRecording(s, _midRun(), activity: Activity.skiing, speed: 14.3);
    fakeFriends(s);
    await tester.tap(find.text('Friends'));
    await shot(tester, 'shell_strip_skiing');
    setRecording(s, _midLift(), activity: Activity.lift, speed: 6.1);
    await tester.tap(find.text('Settings'));
    await shot(tester, 'shell_strip_lift');
    await tester.tap(find.text('Map'));
    await shot(tester, 'shell_strip_map');
  }, skip: skip);
}

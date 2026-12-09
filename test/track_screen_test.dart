import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/services/permissions.dart';
import 'package:skitracker/ui/conditions_card.dart';
import 'package:skitracker/ui/live_strip.dart';
import 'package:skitracker/ui/setup/checklist.dart';
import 'package:skitracker/ui/setup_screen.dart';
import 'package:skitracker/ui/theme.dart';
import 'package:skitracker/ui/day/run_chart.dart';
import 'package:skitracker/ui/track/lift_progress_view.dart';
import 'package:skitracker/ui/track/run_vs_today.dart';
import 'package:skitracker/ui/track/today_chart.dart';
import 'package:skitracker/ui/track_screen.dart';
import 'package:skitracker/ui/widgets.dart';

import 'shots/support.dart' show ShotApp;
import 'support/lift_scenarios.dart';
import 'support/track_scenarios.dart';
import 'support/weather_answers.dart';
import 'support/app_host.dart';

/// The Track screen and the shell around it, driven through the states of a
/// synthetic ski day (no plugins, no GPS).
void main() {
  Future<ShotApp> pumpShell(WidgetTester tester, {Size size = const Size(412, 892), double textScale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    // Everything granted, unless the test has already set up its own phone.
    if (Permissions.fake == null) mockLocationReady(tester);
    final app = await makeTrackApp(tester, fonts: false);
    await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: const HomeShell())));
    await tester.pump(const Duration(milliseconds: 300));
    return app;
  }

  /// One frame to start the animations a change set off, one to finish them.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
  }

  /// "Now", [seconds] after the newest fix of [a].
  int after(TrackAnalysis a, [int seconds = 2]) => a.points.last.t + seconds * 1000;

  group('what the "now" card shows', () {
    test('nothing yet', () {
      expect(NowState.from(TrackAnalysis.empty, Activity.idle, 0).kind, NowKind.waiting);
      expect(NowState.from(TrackAnalysis.empty, Activity.skiing, 0).kind, NowKind.runStarting);
      expect(NowState.from(TrackAnalysis.empty, Activity.lift, 0).kind, NowKind.liftStarting);
    });

    test('skiing a run', () {
      final a = dayUntil(SegmentType.run, 1, fraction: 0, extraSeconds: 95);
      final now = NowState.from(a, Activity.skiing, after(a));
      expect(now.kind, NowKind.run);
      expect(now.paused, isFalse);
      expect(now.segment!.type, SegmentType.run);
      expect(now.segment!.verticalDropM, greaterThan(100));
    });

    test('riding a lift, and one not yet confirmed', () {
      final a = dayUntil(SegmentType.lift, 1, fraction: 0.66);
      final riding = NowState.from(a, Activity.lift, after(a));
      expect(riding.kind, NowKind.lift);
      expect(riding.segment!.verticalGainM, greaterThan(300));
      // At the bottom station the last confirmed thing is still the run before.
      final b = dayUntil(SegmentType.lift, 1, fraction: 0);
      final boarding = NowState.from(b, Activity.lift, after(b));
      expect(boarding.kind, NowKind.liftStarting);
      expect(boarding.segment, isNull);
    });

    test('standing still on a run is a pause, then becomes the last run', () {
      // The second run contains a 45-minute lunch about two minutes in.
      // Standing still produces no fixes: only the clock moves on.
      final a = dayUntil(SegmentType.run, 1, fraction: 0, extraSeconds: 125 + 120);
      final short = NowState.from(a, Activity.idle, after(a, 60));
      expect(short.kind, NowKind.run);
      expect(short.paused, isTrue);
      final long = NowState.from(a, Activity.idle, after(a, 20 * 60));
      expect(long.kind, NowKind.lastRun);
      expect(long.paused, isFalse);
    });

    test('just off a lift, standing: the last lift', () {
      final a = dayUntil(SegmentType.lift, 1, fraction: 1, extraSeconds: 20);
      expect(NowState.from(a, Activity.idle, after(a)).kind, NowKind.lastLift);
      expect(NowState.from(a, Activity.skiing, after(a)).kind, NowKind.runStarting);
    });

    test('stopwatch format', () {
      expect(formatClock(0), '0:00');
      expect(formatClock(72 * 1000), '1:12');
      expect(formatClock((3600 + 2 * 60 + 5) * 1000), '1:02:05');
    });
  });

  testWidgets('idle: ready state, no zeros', (tester) async {
    await pumpShell(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('READY'), findsOneWidget);
    expect(find.text('Start, then put it away'), findsOneWidget);
    expect(find.text('START'), findsOneWidget);
    expect(find.text('TODAY'), findsOneWidget);
    expect(find.text('RUNS'), findsNothing);
    expect(find.textContaining('km/h'), findsNothing);
  });

  testWidgets('the forecast names its mountain, and is not shown to someone known to be elsewhere', (tester) async {
    tester.view.physicalSize = const Size(412, 892);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    mockLocationReady(tester);
    final app = await makeTrackApp(tester,
        fonts: false, forecast: powderMorningAnswer(), forecastNow: DateTime.utc(2026, 12, 5, 6, 40));
    await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: const HomeShell())));
    await settle(tester);
    // Whereabouts unknown: shown, and it says where it is for.
    expect(find.byType(ConditionsCard), findsOneWidget);
    expect(find.text('LES 3 VALLÉES'), findsOneWidget);

    // A fix in the Dolomites: no card rather than another mountain's weather.
    final tracking = app.tracking as LiveTracking;
    tracking
      ..lastFix = const TrackPoint(t: 0, lat: 46.54, lon: 11.77, alt: 2000, speed: 0, accuracy: 5)
      ..poke();
    await settle(tester);
    expect(find.byType(ConditionsCard), findsNothing);

    // Back in the valley.
    tracking
      ..lastFix = const TrackPoint(t: 0, lat: 45.32, lon: 6.54, alt: 1850, speed: 0, accuracy: 5)
      ..poke();
    await settle(tester);
    expect(find.byType(ConditionsCard), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the ready panel says what the checklist says, in its words', (tester) async {
    final phone = mockLocationReady(tester, battery: false, manufacturer: 'OnePlus');
    final app = await pumpShell(tester);
    final summary = ChecklistSummary.of(phone.status, phone.device, confirmed: app.app.settings.setupConfirmed);
    expect(summary.toFix, 1);
    expect(find.text(summary.verdict), findsOneWidget);
    expect(find.text('NOT READY YET'), findsOneWidget);
    expect(find.text(summary.headline), findsOneWidget);
    expect(find.text('Turn off battery optimisation'), findsOneWidget);
    expect(find.text(summary.toCheckLine), findsOneWidget);
    expect(find.text('Location on, precise'), findsOneWidget);
    expect(find.text('Keeps recording with the screen off'), findsNothing);

    // The line leads to the checklist, which gives the same verdict.
    await tester.tap(find.text('Turn off battery optimisation'));
    await settle(tester);
    expect(find.byType(SetupScreen), findsOneWidget);
    expect(find.text('NOT READY YET'), findsOneWidget);
    expect(find.text(summary.headline), findsOneWidget);
  });

  testWidgets('by-hand phone settings left: nearly ready, and ready once they are ticked off', (tester) async {
    final phone = mockLocationReady(tester, manufacturer: 'OnePlus');
    final app = await pumpShell(tester);
    expect(find.text('NEARLY READY'), findsOneWidget);
    expect(find.text('Start, then put it away'), findsOneWidget);
    expect(find.text('2 phone settings to check by hand'), findsOneWidget);
    final list = RecordingChecklist.build(status: phone.status, device: phone.device);
    for (final step in list.manual) {
      await tester.runAsync(() => app.app.settings.setSetupConfirmed(step.id, true));
    }
    await settle(tester);
    expect(find.text('READY'), findsOneWidget);
    expect(find.textContaining('to check by hand'), findsNothing);
  });

  testWidgets('first START opens the checklist once for someone who has not seen it, never after the introduction',
      (tester) async {
    mockLocationReady(tester, battery: false);
    final app = await pumpShell(tester);
    final tracking = app.tracking as LiveTracking;
    expect(app.app.settings.setupSeen, isFalse);
    await tester.tap(find.text('START'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);
    expect(tracking.starts, 1);
    expect(find.byType(SetupScreen), findsOneWidget);
    expect(app.app.settings.setupSeen, isTrue);
    await tester.pageBack();
    await settle(tester);
    // Still recording, and the open item stays in sight on the Track screen.
    expect(find.text('Turn off battery optimisation'), findsOneWidget);
    expect(find.text('FIX'), findsOneWidget);

    await tester.runAsync(() => tracking.stop());
    await settle(tester);
    await tester.tap(find.text('START'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);
    expect(tracking.starts, 2);
    expect(find.byType(SetupScreen), findsNothing);
  });

  testWidgets('first START with everything in order opens nothing', (tester) async {
    mockLocationReady(tester);
    final app = await pumpShell(tester);
    await tester.tap(find.text('START'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);
    expect((app.tracking as LiveTracking).starts, 1);
    expect(find.byType(SetupScreen), findsNothing);
    expect(find.text('STOP'), findsOneWidget);
  });

  testWidgets('idle with earlier recordings today shows today\'s totals', (tester) async {
    final app = await pumpShell(tester);
    setIdle(app, sessions: [dayUntil(SegmentType.lift, 2, fraction: 0)]);
    await settle(tester);
    expect(tester.takeException(), isNull);
    // All in order: no panel to say so, only the day.
    expect(find.text('Ready for more'), findsNothing);
    expect(find.text('READY'), findsNothing);
    expect(find.text('RUNS'), findsOneWidget);
    expect(find.text('TOP SPEED'), findsOneWidget);
  });

  testWidgets('recording: state, current run, today, and the lift after it', (tester) async {
    final app = await pumpShell(tester);
    final run = dayUntil(SegmentType.run, 1, fraction: 0, extraSeconds: 95);
    run.segments.lastWhere((s) => s.type == SegmentType.run).name = 'Jerusalem';
    setRecording(app, run, activity: Activity.skiing, speed: 14.3);
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.widgetWithText(ActivityBadge, 'SKIING'), findsOneWidget);
    expect(find.text('51.5'), findsOneWidget);
    expect(find.text('THIS RUN'), findsOneWidget);
    expect(find.text('Jerusalem'), findsOneWidget);
    expect(find.text('TODAY'), findsOneWidget);
    expect(find.text('RUNS'), findsOneWidget);
    expect(find.text('STOP'), findsOneWidget);
    expect(find.text('START'), findsNothing);

    final lift = dayUntil(SegmentType.lift, 2, fraction: 0.5);
    lift.segments.last.name = 'Bruyères';
    setRecording(app, lift, activity: Activity.lift, speed: 3);
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.widgetWithText(ActivityBadge, 'ON A LIFT'), findsOneWidget);
    expect(find.text('THIS LIFT'), findsOneWidget);
    expect(find.text('Bruyères'), findsOneWidget);
    expect(find.text('THIS RUN'), findsNothing);
    // On the lift the run just skied is there in full, and can be rated.
    final lastRun = lift.runs.last..name = 'Jerusalem';
    setRecording(app, lift, activity: Activity.lift, speed: 3);
    await settle(tester);
    expect(find.text('LAST RUN'), findsOneWidget);
    expect(find.byType(RunChart), findsOneWidget);
    expect(find.byType(RunHeadline), findsNWidgets(1));
    final mid = lift.points[(lastRun.startIndex + lastRun.endIndex) ~/ 2];
    expect(app.app.ratings.starsFor('Jerusalem', mid.lat, mid.lon), isNull);
    await tester.ensureVisible(find.byType(StarRating));
    // Clear of the STOP dock that floats over the end of the list.
    await tester.drag(find.byType(ListView).first, const Offset(0, -160));
    await tester.pump();
    await tester.tap(find.descendant(of: find.byType(StarRating), matching: find.byType(InkResponse)).at(3));
    await tester.pump();
    expect(app.app.ratings.starsFor('Jerusalem', mid.lat, mid.lon), 4);
    expect(tester.takeException(), isNull);
    // Let the transition's second haptic beat fire.
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('standing long after a run: the run is shown once, in full', (tester) async {
    final app = await pumpShell(tester);
    // The fixes are hours old by the wall clock: the run is the last run.
    setRecording(app, dayUntil(SegmentType.run, 1, fraction: 0, extraSeconds: 245), activity: Activity.idle, speed: 0);
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('LAST RUN'), findsOneWidget);
    expect(find.byType(RunHeadline), findsOneWidget);
  });

  testWidgets('on a lift, the run just skied is set against today\'s; today is drawn run by run', (tester) async {
    final app = await pumpShell(tester);
    final lift = dayUntil(SegmentType.lift, 3, fraction: 0.5);
    setRecording(app, lift, activity: Activity.lift, speed: 5);
    await settle(tester);
    expect(tester.takeException(), isNull);
    final runs = lift.runs.toList();
    expect(runs.length, 3);
    expect(find.text('AGAINST TODAY\'S 3 RUNS'), findsOneWidget);
    await tester.ensureVisible(find.text('AGAINST TODAY\'S 3 RUNS'));
    await tester.drag(find.byType(ListView).first, const Offset(0, -120));
    await tester.pump();
    // The last run's place among the three, for each measure.
    final last = runs.last;
    int place(double Function(Segment) of) => 1 + runs.where((r) => of(r) > of(last)).length;
    for (final (label, of) in [
      ('Vertical', (Segment s) => s.verticalDropM),
      ('Top speed', (Segment s) => s.maxSpeed),
      ('Avg speed', (Segment s) => s.avgSpeed),
    ]) {
      final p = place(of);
      expect(find.bySemanticsLabel(RegExp('^$label .*, ${p == 1 ? 'best' : '${ordinal(p)} of 3'} today')), findsOneWidget,
          reason: label);
    }
    await tester.scrollUntilVisible(find.byType(TodayChart), 300, scrollable: find.byType(Scrollable).first);
    expect(find.bySemanticsLabel(RegExp('^Vertical per run: run 1 .*, run 3 .*Average')), findsOneWidget);
    expect(find.text('STOPPED'), findsOneWidget);
    expect(find.text('HIGHEST'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('on a mapped lift', () {
    test('the open lift is the one the card shows', () {
      final m = chairRide();
      final now = NowState.from(m.live, Activity.lift, after(m.live));
      expect(now.kind, NowKind.lift);
      expect(now.segment!.name, 'Mont de la Chambre');
    });

    testWidgets('its name, how far up, when at the top, what is left; the height left from the first ride',
        (tester) async {
      final app = await pumpShell(tester);
      final m = chairRide(fraction: 0.6);
      app.app.pistes.index = PisteIndex(m.ways);
      setRecording(app, m.live, activity: Activity.lift, speed: 5);
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('THIS LIFT'), findsOneWidget);
      expect(find.text('Mont de la Chambre'), findsOneWidget);
      expect(find.byType(LiftBar), findsOneWidget);
      // 1080 m of 1800 done at 5 m/s: 144 s to go.
      expect(find.text('Top in ~2 min'), findsOneWidget);
      expect(find.text('60%'), findsOneWidget);
      expect(find.text('TO GO'), findsOneWidget);
      expect(find.text('TO CLIMB'), findsOneWidget);
      expect(find.textContaining(RegExp(r'^~2[01]\d$')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^60 percent of the way up, Top in about 2 minutes$', multiLine: true)), findsOneWidget);
      expect(find.text('CLIMB'), findsNothing);

      // In miles, the distance left in miles.
      useMiles = true;
      addTearDown(() => useMiles = false);
      setRecording(app, m.live, activity: Activity.lift, speed: 5);
      await settle(tester);
      expect(find.bySemanticsLabel(RegExp(r'^To go: 0\.4 mi$', multiLine: true)), findsOneWidget);
      useMiles = false;

      // The first ride of the day: the height left is not known, so not said.
      final first = chairRide(fraction: 0.3, twice: false);
      app.app.pistes.index = PisteIndex(first.ways);
      setRecording(app, first.live, activity: Activity.lift, speed: 5);
      await settle(tester);
      expect(find.byType(LiftBar), findsOneWidget);
      expect(find.text('TO CLIMB'), findsNothing);
      expect(find.text('TIME'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('sections of one gondola: the section, and the mid-station ahead', (tester) async {
      final app = await pumpShell(tester);
      final m = gondolaSections();
      app.app.pistes.index = PisteIndex(m.ways);
      setRecording(app, m.live, activity: Activity.lift, speed: 5);
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Olympe 2'), findsOneWidget);
      expect(find.text('MID-STATION'), findsOneWidget);
      expect(find.text('TOP'), findsOneWidget);
      expect(find.textContaining(RegExp(r'^~\d+ min$')), findsNWidgets(2));
    });

    testWidgets('standing part-way up a mapped lift with no fixes coming: still on the lift', (tester) async {
      final app = await pumpShell(tester);
      final m = gondolaSections();
      app.app.pistes.index = PisteIndex(m.ways);
      setRecording(app, m.live, activity: Activity.idle, speed: 0);
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('ON A LIFT'), findsOneWidget);
      expect(find.byType(LiftBar), findsOneWidget);
      expect(find.textContaining(RegExp(r'^(At the mid-station|Lift stopped)$')), findsOneWidget);
    });

    testWidgets('an unmapped lift, or no map here: the card as it always was', (tester) async {
      final app = await pumpShell(tester);
      final m = chairRide();
      setRecording(app, m.live, activity: Activity.lift, speed: 5);
      await settle(tester);
      expect(find.text('THIS LIFT'), findsOneWidget);
      expect(find.byType(LiftBar), findsNothing);
      expect(find.text('CLIMB'), findsOneWidget);
      expect(find.textContaining('Top in'), findsNothing);
      // A map of somewhere else.
      app.app.pistes.index = PisteIndex([
        Lift(id: 1, name: 'Elsewhere', type: LiftType.chairLift, coords: [46.5, 11.7, 46.51, 11.71]),
      ]);
      setRecording(app, m.live, activity: Activity.lift, speed: 5);
      await settle(tester);
      expect(find.byType(LiftBar), findsNothing);
      expect(find.text('CLIMB'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('arrival, said aloud', () {
      expect(arrivalPhrase('Top', 200000, 20000), 'Top in ~3 min');
      expect(arrivalPhrase('Top', 60000, 20000), 'Top in under a minute');
      expect(arrivalPhrase('Down', 30000, 20000), 'Nearly there');
      expect(arrivalPhrase('Top', 0, 20000), 'Nearly there');
      expect(arrivalPhrase('Top', 65 * 60000, 0), 'Top in ~1 h 05 min');
    });
  });

  test('ordinals', () {
    expect([1, 2, 3, 4, 11, 12, 13, 21, 22, 101].map(ordinal), ['1st', '2nd', '3rd', '4th', '11th', '12th', '13th', '21st', '22nd', '101st']);
  });

  test('the ribbon: lifts whole, runs only where moving', () {
    final a = dayUntil(SegmentType.lift, 3, fraction: 0.5);
    final spans = movingSpans(a);
    final lifts = spans.where((s) => s.lift).toList();
    expect(lifts.length, a.lifts.length);
    final skiing = spans.where((s) => !s.lift).fold<int>(0, (n, s) => n + s.end - s.start);
    final runTime = a.runs.fold<int>(0, (n, r) => n + r.durationMs);
    // The lunch inside a run is not skiing.
    expect(skiing, lessThan(runTime));
    // Run 2 holds a 45-minute lunch; most of the rest is moving.
    expect(skiing, greaterThan((runTime - 45 * 60000) ~/ 2));
    for (final s in spans) {
      expect(s.end, greaterThanOrEqualTo(s.start));
    }
  });

  testWidgets('recording before the first fix does not claim a speed', (tester) async {
    final app = await pumpShell(tester);
    setRecording(app, TrackAnalysis.empty, activity: Activity.idle, speed: 0, hasFix: false);
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('FINDING GPS'), findsOneWidget);
    expect(find.text('0.0'), findsNothing);
    expect(find.text('Nothing yet'), findsOneWidget);
  });

  testWidgets('STOP needs a hold: a tap does nothing, a full hold stops', (tester) async {
    final app = await pumpShell(tester);
    final tracking = app.tracking as LiveTracking;
    setRecording(app, dayUntil(SegmentType.run, 0), activity: Activity.skiing, speed: 10);
    await settle(tester);

    await tester.tap(find.byType(HoldButton));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tracking.stops, 0);
    expect(tracking.isRecording, isTrue);
    expect(find.byType(AlertDialog), findsNothing);

    // Released half-way: still recording.
    var gesture = await tester.startGesture(tester.getCenter(find.byType(HoldButton)));
    await tester.pump(Motion.hold ~/ 2);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tracking.stops, 0);

    gesture = await tester.startGesture(tester.getCenter(find.byType(HoldButton)));
    await tester.pump();
    await tester.pump(Motion.hold + const Duration(milliseconds: 50));
    await gesture.up();
    await settle(tester);
    expect(tracking.stops, 1);
    expect(find.text('START'), findsOneWidget);
    // A day with a run in it: its picture is offered, quietly.
    expect(find.text('Your day is saved. Share the recap?'), findsOneWidget);
    expect(find.widgetWithText(SnackBarAction, 'Share'), findsOneWidget);
    // Outlast the hint timer of the earlier short presses.
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('STOP through a screen reader asks first', (tester) async {
    final handle = tester.ensureSemantics();
    final app = await pumpShell(tester);
    final tracking = app.tracking as LiveTracking;
    setRecording(app, dayUntil(SegmentType.run, 0), activity: Activity.skiing, speed: 10);
    await settle(tester);

    tester.semantics.tap(find.semantics.byLabel('Stop recording'));
    await settle(tester);
    expect(find.text('Stop recording?'), findsOneWidget);
    expect(tracking.stops, 0);
    await tester.tap(find.text('Stop'));
    await settle(tester);
    expect(tracking.stops, 1);
    handle.dispose();
  });

  testWidgets('shell: live strip on other tabs while recording, tap returns to Track', (tester) async {
    final app = await pumpShell(tester);
    await tester.tap(find.text('Settings'));
    await settle(tester);
    expect(find.byType(LiveStrip), findsNothing);

    setRecording(app, dayUntil(SegmentType.lift, 1, fraction: 0.5), activity: Activity.lift, speed: 5);
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(LiveStrip), findsOneWidget);
    expect(find.descendant(of: find.byType(LiveStrip), matching: find.text('ON A LIFT')), findsOneWidget);
    expect(find.descendant(of: find.byType(LiveStrip), matching: find.text('18.0')), findsOneWidget);

    await tester.tap(find.byType(LiveStrip));
    await settle(tester);
    expect(find.byType(LiveStrip), findsNothing);
    expect(find.text('THIS LIFT').hitTestable(), findsOneWidget);
  });

  testWidgets('shell: tabs stay alive through the tab transition', (tester) async {
    await pumpShell(tester);
    final track = tester.state(find.byType(TrackScreen, skipOffstage: false));
    await tester.tap(find.text('Settings'));
    await tester.pump();
    // Mid-transition, then at rest: the same State objects throughout.
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.state(find.byType(TrackScreen, skipOffstage: false)), same(track));
    await settle(tester);
    expect(tester.state(find.byType(TrackScreen, skipOffstage: false)), same(track));
    await tester.tap(find.text('Track'));
    await settle(tester);
    expect(tester.state(find.byType(TrackScreen)), same(track));
  });

  for (final size in const [Size(320, 568), Size(412, 892)]) {
    testWidgets('every state lays out at ${size.width.toInt()}x${size.height.toInt()} with large text', (tester) async {
      final app = await pumpShell(tester, size: size, textScale: 1.3);
      expect(tester.takeException(), isNull, reason: 'idle');
      setIdle(app, sessions: [dayUntil(SegmentType.lift, 2, fraction: 0)]);
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'idle with earlier recordings');

      final run = dayUntil(SegmentType.run, 1, fraction: 0, extraSeconds: 95);
      run.segments.lastWhere((s) => s.type == SegmentType.run)
        ..name = 'Combe de Caron · Boismint · Plein Sud'
        ..difficulty = Difficulty.advanced;
      setRecording(app, run, activity: Activity.skiing, speed: 31.2);
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'skiing');
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'skiing, scrolled');

      setRecording(app, dayUntil(SegmentType.lift, 1, fraction: 0.66), activity: Activity.lift, speed: 6, accuracy: 85);
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'lift, weak GPS');

      // The last run against the day's, and the day's chart, in full.
      setRecording(app, dayUntil(SegmentType.lift, 3, fraction: 0.5), activity: Activity.lift, speed: 6);
      await settle(tester);
      for (int i = 0; i < 4; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -400));
        await settle(tester);
        expect(tester.takeException(), isNull, reason: 'last lift, scrolled ${i + 1}');
      }

      // How far up a mapped lift, with the height left; and a gondola's
      // second section with mid-stations, in miles.
      await tester.drag(find.byType(ListView), const Offset(0, 2000));
      final chair = chairRide(name: 'Télésiège débrayable du Mont de la Chambre');
      app.app.pistes.index = PisteIndex(chair.ways);
      setRecording(app, chair.live, activity: Activity.lift, speed: 5);
      await settle(tester);
      expect(find.byType(LiftBar), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'lift progress');
      final gondola = gondolaSections();
      app.app.pistes.index = PisteIndex(gondola.ways);
      useMiles = true;
      setRecording(app, gondola.live, activity: Activity.lift, speed: 5);
      await settle(tester);
      useMiles = false;
      expect(find.byType(LiftBar), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'lift progress with a mid-station');
      app.app.pistes.index = null;

      setRecording(app, TrackAnalysis.empty, activity: Activity.idle, speed: 0, hasFix: false);
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'waiting for GPS');

      await tester.tap(find.text('Map'));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'live strip');
    });
  }
}

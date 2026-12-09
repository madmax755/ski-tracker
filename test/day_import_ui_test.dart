import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/services/tracking_service.dart';
import 'package:skitracker/ui/history/history_widgets.dart';
import 'package:skitracker/ui/history/import_sheet.dart';
import 'package:skitracker/ui/history/season_header.dart';
import 'package:skitracker/ui/history_screen.dart';
import 'package:skitracker/ui/theme.dart';

import 'shots/support.dart' show ShotApp;
import 'support/import_fakes.dart';
import 'support/track_scenarios.dart';
import 'support/app_host.dart';

/// Importing GPX files from History: the explanation, the preview and what
/// ends up stored (the database is a list in memory; the real one is tested
/// in day_import_test.dart).
void main() {
  final points = importDayPoints();
  final day = dayKey(DateTime.fromMillisecondsSinceEpoch(points.first.t));
  final analysis = const MotionClassifier().analyze(points);

  Future<ShotApp> makeApp(WidgetTester tester, {Size size = const Size(412, 892), double textScale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await makeImportApp(tester, fonts: false);
    // What the app works out for a day once it is stored.
    app.tracking.day = DayAnalysis(day, [analysis], analysis.stats, points.length);
    return app;
  }

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> pumpHistory(WidgetTester tester, List<PickedImport> Function() files, {bool pickerBroken = false}) async {
    final reload = ValueNotifier(0);
    addTearDown(reload.dispose);
    await tester.pumpWidget(inApp(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: HistoryScreen(
          reload: reload,
          pickImports: () async => pickerBroken ? throw StateError('no picker') : files(),
        ),
      ),
    )));
    await settle(tester);
  }

  testWidgets('from the empty History: explain, preview, import, and the day is there', (tester) async {
    final app = await makeApp(tester);
    final db = app.db as MemoryDb;
    await pumpHistory(
        tester,
        () => [
              ownGpxFile('ski-2026-12-07.gpx', points),
              textFile('holiday.jpg', 'not a track'),
              textFile('route.gpx', '<gpx version="1.1" creator="x"><wpt lat="45" lon="6"/></gpx>'),
            ]);
    expect(find.byType(EmptyHistory), findsOneWidget);
    await tester.tap(find.text('Import GPX files'));
    await settle(tester);
    expect(find.text('Import days'), findsOneWidget);
    expect(find.text('Nothing you have is changed'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Choose files'));
    await settle(tester);
    // The preview: nothing is stored yet.
    expect(find.text('1 day to add'), findsOneWidget);
    expect(find.textContaining('2 files cannot be used'), findsOneWidget);
    expect(find.text('ski-2026-12-07.gpx'), findsOneWidget);
    expect(find.text('NEW'), findsOneWidget);
    final s = analysis.stats;
    expect(find.textContaining(RegExp('^${s.runCount} runs · [0-9,]+ m · [0-9.]+ km/h\$')), findsOneWidget);
    expect(find.text('Not a GPX file'), findsOneWidget);
    expect(find.textContaining('No track in this file'), findsOneWidget);
    expect(db.recordings, isEmpty);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Import 1 day'));
    await settle(tester);
    expect(find.text('1 day added'), findsOneWidget);
    expect(find.text('ADDED'), findsOneWidget);
    expect(db.recordings.single.length, points.length);
    expect(db.log.single, contains('Imported 1 days'));

    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(find.byType(ImportSheet), findsNothing);
    // History has the day, computed, under a season.
    expect(find.byType(EmptyHistory), findsNothing);
    expect(find.byType(SeasonHeader), findsOneWidget);
    expect(find.byType(DayCard), findsOneWidget);
    expect(find.text('Calculating…'), findsNothing);
    expect(find.text('1 day · 1 season'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the same file again: nothing to add, and no button to add it', (tester) async {
    final app = await makeApp(tester);
    final db = app.db as MemoryDb;
    await db.importRecordings([points]);
    await pumpHistory(tester, () => [ownGpxFile('copy.gpx', points), ownGpxFile('next day.gpx', importDayPoints(daysLater: 1))]);
    await tester.tap(find.byTooltip('Import GPX files'));
    await settle(tester);
    await tester.tap(find.text('Choose files'));
    await settle(tester);
    expect(find.text('1 day to add'), findsOneWidget);
    expect(find.textContaining('1 day skipped'), findsOneWidget);
    expect(find.text('SKIPPED'), findsOneWidget);
    expect(find.text('Already in your history'), findsOneWidget);

    await tester.tap(find.text('Import 1 day'));
    await settle(tester);
    expect(db.recordings.length, 2);
    expect(find.text('1 day added'), findsOneWidget);
    // Only the file that had something to add was written.
    expect(find.text('copy.gpx'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('only what cannot be added: the sheet says so and offers other files', (tester) async {
    final app = await makeApp(tester);
    await (app.db as MemoryDb).importRecordings([points]);
    await pumpHistory(tester, () => [ownGpxFile('copy.gpx', points)]);
    await tester.tap(find.byTooltip('Import GPX files'));
    await settle(tester);
    await tester.tap(find.text('Choose files'));
    await settle(tester);
    expect(find.text('Nothing to add'), findsOneWidget);
    expect(find.textContaining('Import '), findsNothing);
    expect(find.text('Choose files'), findsOneWidget);
    expect((app.db as MemoryDb).recordings.length, 1);
  });

  testWidgets('a day that is being recorded is never imported into', (tester) async {
    final app = await makeApp(tester);
    final today = DateTime.now();
    final first = DateTime.fromMillisecondsSinceEpoch(points.first.t);
    final shift =
        (DateTime(today.year, today.month, today.day, first.hour, first.minute).difference(first).inMinutes / 1440).round();
    final todays = importDayPoints(daysLater: shift);
    expect(dayKey(DateTime.fromMillisecondsSinceEpoch(todays.first.t)), dayKey(today));
    (app.tracking as LiveTracking)
      ..rec = true
      ..poke();
    await pumpHistory(tester, () => [ownGpxFile('today.gpx', todays)]);
    await tester.tap(find.text('Import GPX files'));
    await settle(tester);
    await tester.tap(find.text('Choose files'));
    await settle(tester);
    expect(find.text('Nothing to add'), findsOneWidget);
    expect(find.text('This day is being recorded right now'), findsOneWidget);
    expect((app.db as MemoryDb).recordings, isEmpty);
  });

  testWidgets('a file picker that cannot be opened is reported, not thrown', (tester) async {
    await makeApp(tester);
    await pumpHistory(tester, () => const [], pickerBroken: true);
    await tester.tap(find.text('Import GPX files'));
    await settle(tester);
    await tester.tap(find.text('Choose files'));
    await settle(tester);
    expect(find.text('Could not get the file from the file browser'), findsOneWidget);
    expect(find.text('Choose files'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (size, scale) in const [(Size(320, 568), 1.3), (Size(412, 892), 1.3)]) {
    testWidgets('the sheet fits ${size.width.round()} wide at text scale $scale', (tester) async {
      final app = await makeApp(tester, size: size, textScale: scale);
      await (app.db as MemoryDb).importRecordings([points]);
      await pumpHistory(
          tester,
          () => [
                ownGpxFile('ski-tracker-export-of-a-very-long-file-name-2026-12-08.gpx', importDayPoints(daysLater: 1)),
                ownGpxFile('copy.gpx', points),
                textFile('notes.txt', 'hello'),
              ]);
      expect(tester.takeException(), isNull, reason: 'history with its header');
      await tester.tap(find.byTooltip('Import GPX files'));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'intro');
      await tester.tap(find.text('Choose files'));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'preview');
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -400));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'preview, scrolled');
      await tester.tap(find.text('Import 1 day'));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'done');
      expect(find.text('1 day added'), findsOneWidget);
    });
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/weather.dart';
import 'package:skitracker/services/weather_service.dart';
import 'package:skitracker/ui/conditions_card.dart';
import 'package:skitracker/ui/theme.dart';
import 'package:skitracker/ui/widgets.dart';

import '../support/weather_answers.dart';
import '../support/weather_fakes.dart';
import 'support.dart';

/// The conditions card on its own, once per state, and among the blocks it
/// sits between on the Track screen.
void main() {
  // 07:40 in the resort on 5 December 2026.
  final morning = DateTime.utc(2026, 12, 5, 6, 40);

  Future<WeatherService> service(WidgetTester tester, Object? answer,
      {required DateTime now, Duration age = Duration.zero, bool offlineNow = false}) async {
    final dir = Directory.systemTemp.createTempSync('ski-weather-shots-');
    late WeatherService s;
    await tester.runAsync(() async {
      await loadShotFonts();
      s = await weatherServiceWith(answer, dir: dir, now: now, fetched: now.subtract(age), offlineNow: offlineNow);
    });
    addTearDown(() {
      s.dispose();
      dir.deleteSync(recursive: true);
    });
    return s;
  }

  Widget page(Widget card, {double textScale = 1}) {
    return Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(
          body: SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(14, 8, 14, 20), children: [card])),
        ),
      ),
    );
  }

  testWidgets('conditions card: fresh, compact and expanded', (tester) async {
    shotPhone(tester, size: const Size(412, 270));
    final s = await service(tester, powderMorningAnswer(), now: morning, age: const Duration(minutes: 12));
    await pumpShot(tester, page(ConditionsCard(service: s)));
    await shot(tester, 'conditions_fresh');

    tester.view.physicalSize = const Size(412, 820) * 2;
    await tester.tap(find.bySemanticsLabel(RegExp('^Mountain conditions')));
    await shot(tester, 'conditions_expanded');
  }, skip: skipShots != null);

  testWidgets('conditions card: stale and offline, in the evening', (tester) async {
    // Downloaded at 14:40, looked at again at 17:40 without signal.
    final s = await service(tester, warmFrontAnswer(),
        now: DateTime.utc(2026, 12, 5, 16, 40), age: const Duration(hours: 3), offlineNow: true);
    shotPhone(tester, size: const Size(412, 270));
    await pumpShot(tester, page(ConditionsCard(service: s)));
    await shot(tester, 'conditions_stale');

    tester.view.physicalSize = const Size(412, 860) * 2;
    await tester.tap(find.bySemanticsLabel(RegExp('^Mountain conditions')));
    await shot(tester, 'conditions_stale_expanded');
  }, skip: skipShots != null);

  testWidgets('conditions card: loading, nothing cached, off', (tester) async {
    shotPhone(tester, size: const Size(412, 120));
    final loading = await service(tester, null, now: morning);
    loading
      ..problem = null
      ..busy = true;
    await pumpShot(tester, page(ConditionsCard(service: loading)));
    await shot(tester, 'conditions_loading');

    final empty = await service(tester, null, now: morning);
    await pumpShot(tester, page(ConditionsCard(service: empty, place: WeatherPlace.threeValleys)));
    await shot(tester, 'conditions_offline_empty');

    final off = await service(tester, null, now: morning);
    off.enabled = false;
    await pumpShot(tester, page(ConditionsCard(service: off, onOpenSettings: () {})));
    await shot(tester, 'conditions_off');
  }, skip: skipShots != null);

  testWidgets('conditions card: small phone, large text', (tester) async {
    final s = await service(tester, powderMorningAnswer(), now: morning, age: const Duration(minutes: 12));
    shotPhone(tester, size: const Size(320, 400));
    await pumpShot(tester, page(ConditionsCard(service: s), textScale: 1.3));
    await shot(tester, 'conditions_small_large_text');

    tester.view.physicalSize = const Size(320, 1250) * 2;
    await tester.tap(find.bySemanticsLabel(RegExp('^Mountain conditions')));
    await shot(tester, 'conditions_small_large_text_expanded');
  }, skip: skipShots != null);

  testWidgets('conditions card: a sunny day in feet and inches', (tester) async {
    // Noon on the 6th: the storm is gone.
    final s = await service(tester, powderMorningAnswer(), now: DateTime.utc(2026, 12, 6, 11), age: const Duration(minutes: 40));
    shotPhone(tester, size: const Size(360, 820));
    await pumpShot(tester, page(ConditionsCard(service: s, units: const WeatherUnits.imperial(), initiallyExpanded: true)));
    await shot(tester, 'conditions_sunny_imperial_360');
  }, skip: skipShots != null);

  testWidgets('conditions card: the saved real answer, mid-morning', (tester) async {
    final saved = jsonDecode(File('test/fixtures/open_meteo_forecast.json').readAsStringSync()) as Map;
    // 10:30 in the resort on the day it was fetched.
    final fetched = DateTime.parse(saved['fetched'] as String);
    final now = DateTime.utc(fetched.year, fetched.month, fetched.day, 9, 30);
    final s = await service(tester, saved['response'], now: now, age: const Duration(minutes: 25));
    shotPhone(tester, size: const Size(412, 820));
    await pumpShot(tester, page(ConditionsCard(service: s, initiallyExpanded: true)));
    await shot(tester, 'conditions_real_answer');
  }, skip: skipShots != null);

  // Stand-ins for the Track screen's own (private) blocks, built from the same
  // components, to judge the card among its neighbours.
  Widget readyPanel() => GlassPanel(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Pill(label: 'READY', icon: Icons.check_circle_outline, color: AppColors.start, size: PillSize.large),
                  ),
                ),
                Text('SAT 5 DEC', style: AppType.monoLabel),
              ],
            ),
            const SizedBox(height: Space.lg),
            Text('Ready when you are', style: AppType.title),
            const SizedBox(height: Space.xs),
            Text('Press START, then put the phone away. Lifts and runs are worked out for you.',
                style: AppType.body.copyWith(color: AppColors.textDim)),
          ],
        ),
      );

  Widget runCard() => SurfaceCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(width: 3, height: 14, color: AppColors.skiing),
                const SizedBox(width: Space.sm),
                Expanded(
                  child: Text('THIS RUN', style: AppType.overline.copyWith(fontSize: 13, letterSpacing: 1.8, color: AppColors.skiing)),
                ),
                Text('RUN 2', style: AppType.monoLabel.copyWith(letterSpacing: 1.5)),
              ],
            ),
            const SizedBox(height: Space.sm + 2),
            const StatStrip(
              framed: false,
              stats: [
                InlineStat(label: 'Vertical', value: '292', unit: 'm'),
                InlineStat(label: 'Time', value: '1:16'),
                InlineStat(label: 'Max', value: '59.5', unit: 'km/h'),
              ],
            ),
          ],
        ),
      );

  Widget strip() => const StatStrip(
        flex: [5, 7, 7],
        stats: [
          InlineStat(label: 'Runs', value: '4', color: AppColors.skiing),
          InlineStat(label: 'Vertical', value: '2,175', unit: 'm'),
          InlineStat(label: 'Top speed', value: '87.5', unit: 'km/h'),
        ],
      );

  testWidgets('conditions card: among its neighbours on the Track screen', (tester) async {
    final s = await service(tester, powderMorningAnswer(), now: morning, age: const Duration(minutes: 12));
    Widget screen(List<Widget> children) => Scaffold(
          body: SafeArea(
            child: ListView(padding: const EdgeInsets.fromLTRB(Space.gutter, Space.sm, Space.gutter, Space.xl), children: children),
          ),
        );
    shotPhone(tester, size: const Size(412, 700));
    await pumpShot(
      tester,
      screen([
        readyPanel(),
        const SizedBox(height: Space.sm + 2),
        ConditionsCard(service: s),
        const SizedBox(height: Space.lg + 2),
        const SectionHeader('LAST DAY', trailing: 'FRI 4 DEC'),
        strip(),
      ]),
    );
    await shot(tester, 'conditions_in_place_idle');

    await pumpShot(
      tester,
      screen([
        runCard(),
        const SizedBox(height: Space.lg + 2),
        const SectionHeader('TODAY', trailing: '08:00–08:31'),
        strip(),
        const SizedBox(height: Space.sm),
        ConditionsCard(service: s),
      ]),
    );
    await shot(tester, 'conditions_in_place_recording');
  }, skip: skipShots != null);
}

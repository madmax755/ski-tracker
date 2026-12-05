import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/weather.dart';
import 'package:skitracker/services/weather_service.dart';
import 'package:skitracker/ui/conditions_card.dart';

import '../support/weather_answers.dart';
import '../support/weather_fakes.dart';
import 'support.dart';

/// The conditions card on its own, once per state.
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
    shotPhone(tester, size: const Size(412, 250));
    final s = await service(tester, powderMorningAnswer(), now: morning, age: const Duration(minutes: 12));
    await pumpShot(tester, page(ConditionsCard(service: s)));
    await shot(tester, 'conditions_fresh');

    tester.view.physicalSize = const Size(412, 700) * 2;
    await tester.tap(find.bySemanticsLabel('Show the hourly forecast and details'));
    await shot(tester, 'conditions_expanded');
  }, skip: skipShots != null);

  testWidgets('conditions card: stale and offline, in the evening', (tester) async {
    // Downloaded at 14:40, looked at again at 17:40 without signal.
    final s = await service(tester, warmFrontAnswer(),
        now: DateTime.utc(2026, 12, 5, 16, 40), age: const Duration(hours: 3), offlineNow: true);
    shotPhone(tester, size: const Size(412, 250));
    await pumpShot(tester, page(ConditionsCard(service: s)));
    await shot(tester, 'conditions_stale');

    tester.view.physicalSize = const Size(412, 740) * 2;
    await tester.tap(find.bySemanticsLabel('Show the hourly forecast and details'));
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
    shotPhone(tester, size: const Size(320, 330));
    await pumpShot(tester, page(ConditionsCard(service: s), textScale: 1.3));
    await shot(tester, 'conditions_small_large_text');

    tester.view.physicalSize = const Size(320, 1060) * 2;
    await tester.tap(find.bySemanticsLabel('Show the hourly forecast and details'));
    await shot(tester, 'conditions_small_large_text_expanded');
  }, skip: skipShots != null);

  testWidgets('conditions card: a sunny day in feet and inches', (tester) async {
    // Noon on the 6th: the storm is gone.
    final s = await service(tester, powderMorningAnswer(), now: DateTime.utc(2026, 12, 6, 11), age: const Duration(minutes: 40));
    shotPhone(tester, size: const Size(360, 700));
    await pumpShot(tester, page(ConditionsCard(service: s, units: const WeatherUnits.imperial(), initiallyExpanded: true)));
    await shot(tester, 'conditions_sunny_imperial_360');
  }, skip: skipShots != null);
}

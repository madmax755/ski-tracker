import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/weather.dart';
import 'package:skitracker/services/weather_service.dart';
import 'package:skitracker/ui/conditions_card.dart';
import 'package:skitracker/ui/theme.dart';

import 'support/weather_answers.dart';
import 'support/weather_fakes.dart';

/// Counts what the card asks for instead of going anywhere.
class RecordingService extends WeatherService {
  RecordingService() : super(Directory.systemTemp, client: MockClient((_) async => http.Response('', 500)));
  final calls = <({double lat, double lon, double base, double top, bool force})>[];

  @override
  Future<void> refresh(double lat, double lon, double baseElevationM, double topElevationM, {bool force = false}) async {
    calls.add((lat: lat, lon: lon, base: baseElevationM, top: topElevationM, force: force));
  }
}

void main() {
  late Directory dir;
  final morning = DateTime.utc(2026, 12, 5, 6, 40); // 07:40 in the resort

  setUp(() => dir = Directory.systemTemp.createTempSync('ski-card-test-'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// A service holding [answer] (null: offline, nothing cached), looked at
  /// [age] after the download.
  Future<WeatherService> loaded(WidgetTester tester, Object? answer, {Duration age = const Duration(minutes: 12), DateTime? at}) async {
    final now = at ?? morning;
    final s = (await tester.runAsync(() => weatherServiceWith(answer, dir: dir, now: now, fetched: now.subtract(age))))!;
    addTearDown(s.dispose);
    return s;
  }

  Future<void> pump(WidgetTester tester, Widget card, {Size size = const Size(412, 900), double textScale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(body: ListView(padding: const EdgeInsets.all(14), children: [card])),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('compact: temperatures, wind, snow, sky, sunset and the credit', (tester) async {
    final s = await loaded(tester, powderMorningAnswer());
    await pump(tester, ConditionsCard(service: s));
    expect(find.text('CONDITIONS'), findsOneWidget);
    expect(find.text('1450–3200 M'), findsOneWidget);
    expect(find.text('Light snow ·\u00A0flat light'), findsOneWidget);
    // Label above value, in reading order: the top first, then the rest.
    for (final (label, value) in [
      ('TOP', '-13°'),
      ('FEELS LIKE', '-24°'),
      ('WIND NW', '28'),
      ('BASE', '-5°'),
      ('SNOW 24 H', '30'),
      ('NEXT 24 H', '<1'),
    ]) {
      expect(find.text(label), findsOneWidget);
      expect(find.text(value), findsOneWidget);
      expect(tester.getTopLeft(find.text(value)).dy, greaterThan(tester.getTopLeft(find.text(label)).dy));
    }
    expect(find.text('km/h'), findsOneWidget);
    expect(find.text('16:52'), findsOneWidget);
    expect(find.text('Updated 12 min ago'), findsOneWidget);
    expect(find.text('Weather: Open-Meteo'), findsOneWidget);
    // Collapsed: no hourly strip.
    expect(find.text('TODAY HOUR BY HOUR'), findsNothing);
  });

  testWidgets('expands to the hourly strip and details, and back', (tester) async {
    final s = await loaded(tester, powderMorningAnswer());
    await pump(tester, ConditionsCard(service: s));
    await tester.tap(find.text('CONDITIONS'));
    await tester.pumpAndSettle();
    expect(find.text('TODAY HOUR BY HOUR'), findsOneWidget);
    for (final hour in ['08', '12', '17']) {
      expect(find.text(hour), findsOneWidget);
    }
    expect(find.text('Freezing level'), findsOneWidget);
    expect(find.text('1050 m'), findsOneWidget);
    expect(find.text('Flat light · 3 km'), findsOneWidget);
    expect(find.text('08:02 to 16:52'), findsOneWidget);
    expect(find.text('Top wind'), findsOneWidget);
    expect(find.text('28\u00A0km/h\u00A0NW ·\u00A0gusts\u00A033'), findsOneWidget);
    expect(find.text('1450 and 3200 m'), findsOneWidget);
    expect(find.text('Weather: Open-Meteo'), findsOneWidget);

    await tester.tap(find.text('CONDITIONS'));
    await tester.pumpAndSettle();
    expect(find.text('TODAY HOUR BY HOUR'), findsNothing);
    // Anywhere on the summary works, not only the title line.
    await tester.tap(find.text('-13°'));
    await tester.pumpAndSettle();
    expect(find.text('TODAY HOUR BY HOUR'), findsOneWidget);
  });

  testWidgets('reads well to a screen reader', (tester) async {
    final handle = tester.ensureSemantics();
    final s = await loaded(tester, powderMorningAnswer());
    await pump(tester, ConditionsCard(service: s, initiallyExpanded: true));
    expect(
      find.bySemanticsLabel('Mountain conditions. Light snow, flat light. '
          'Top, 3200 metres: minus 13 degrees, feels like minus 24 degrees. '
          'Base, 1450 metres: minus 5 degrees, feels like minus 9 degrees. '
          'Wind at the top 28 kilometres per hour from the north-west, gusts 33. '
          'Fresh snow in the last 24 hours: 30 centimetres. '
          'Expected in the next 24 hours: under 1 centimetre. '
          'Sunset at 16:52.'),
      findsOneWidget,
    );
    // The summary is the button that opens and closes the rest.
    final button = tester.getSemantics(find.bySemanticsLabel(RegExp('^Mountain conditions')));
    expect(button.hint, 'Hides the hourly forecast and details');
    expect(
      button,
      matchesSemantics(
        label: button.label,
        hint: button.hint,
        isButton: true,
        hasExpandedState: true,
        isExpanded: true,
        hasTapAction: true,
      ),
    );
    expect(find.bySemanticsLabel(RegExp(r"^8 o'clock, Light snow, top minus 13 degrees, base minus 5 degrees, wind 28 kilometres per hour")),
        findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r"^16 o'clock, Mostly sunny, ")), findsOneWidget);
    expect(find.bySemanticsLabel('Freezing level: 1050 metres'), findsOneWidget);
    expect(find.bySemanticsLabel('Top wind: 28 kilometres per hour from the north-west, gusts 33'), findsOneWidget);
    expect(find.bySemanticsLabel('Snow, next 24 h: top under 1 centimetre, base under 1 centimetre'), findsOneWidget);
    expect(find.bySemanticsLabel('Updated 12 min ago\nWeather: Open-Meteo'), findsOneWidget);
    // Nothing a reader would stumble over: symbols are spelled out.
    final summary = tester.getSemantics(find.bySemanticsLabel(RegExp('^Mountain conditions'))).label;
    expect(summary, isNot(contains('°')));
    expect(summary, isNot(contains('km/h')));
    handle.dispose();
  });

  testWidgets('a stale forecast says how old it is and that there is no connection', (tester) async {
    final s = await loaded(tester, warmFrontAnswer(), age: const Duration(hours: 3), at: DateTime.utc(2026, 12, 5, 16, 40));
    expect(s.isStale, isTrue);
    await pump(tester, ConditionsCard(service: s, initiallyExpanded: true));
    expect(find.text('Updated 3 h ago'), findsOneWidget);
    // Flagged next to the title too, where the eye lands first.
    expect(find.text('3 H AGO'), findsOneWidget);
    expect(find.byIcon(Icons.history), findsOneWidget);
    expect(find.text('1450–3200 M'), findsNothing);
    expect(find.text('Snow ·\u00A0poor visibility'), findsOneWidget);
    // 17:40: the day ahead is tomorrow.
    expect(find.text('TOMORROW HOUR BY HOUR'), findsOneWidget);
    expect(find.text('Sun tomorrow'), findsOneWidget);
    expect(find.text('At the base'), findsOneWidget);
    expect(find.text('Rain'), findsOneWidget);

    s.problem = WeatherProblem.offline;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    s.notifyListeners();
    await tester.pump();
    expect(find.text('Offline · updated 3 h ago'), findsOneWidget);
    expect(find.byIcon(Icons.cloud_off), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'Offline, updated 3 h ago\.$')), findsOneWidget);
  });

  testWidgets('loading, nothing cached, switched off', (tester) async {
    final s = await loaded(tester, null);
    await pump(tester, ConditionsCard(service: s));
    expect(find.text('No mountain forecast yet'), findsOneWidget);
    expect(find.textContaining('No connection'), findsOneWidget);
    // This card has no place to ask for, so it offers no retry.
    expect(find.text('RETRY'), findsNothing);
    expect(find.text('Weather: Open-Meteo'), findsNothing);

    s.busy = true;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    s.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Getting the mountain forecast…'), findsOneWidget);
    expect(find.text('No mountain forecast yet'), findsNothing);
    expect(find.text('RETRY'), findsNothing);

    var opened = 0;
    await pump(tester, ConditionsCard(service: s, onOpenSettings: () => opened++));
    s.enabled = false;
    await tester.pumpAndSettle();
    expect(find.text('Mountain weather is off'), findsOneWidget);
    expect(find.text('Getting the mountain forecast…'), findsNothing);
    await tester.tap(find.text('Mountain weather is off'));
    expect(opened, 1);
  });

  testWidgets('before the first answer a card with a place shows loading, not an error', (tester) async {
    final s = RecordingService();
    addTearDown(s.dispose);
    await pump(tester, ConditionsCard(service: s, place: WeatherPlace.threeValleys));
    expect(find.text('Getting the mountain forecast…'), findsOneWidget);
  });

  testWidgets('fits a 320 dp phone at text scale 1.3 in every state', (tester) async {
    Future<void> check(WeatherService s, {bool expanded = false}) async {
      await pump(tester, ConditionsCard(key: UniqueKey(), service: s, initiallyExpanded: expanded, onOpenSettings: () {}),
          size: const Size(320, 1400), textScale: 1.3);
      expect(tester.takeException(), isNull);
    }

    final fresh = await loaded(tester, powderMorningAnswer());
    await check(fresh);
    // Too narrow for three read-outs across: they pair up.
    expect(tester.getTopLeft(find.text('WIND NW')).dy, greaterThan(tester.getTopLeft(find.text('FEELS LIKE')).dy));
    expect(find.text('1450–3200 M'), findsNothing);
    await check(fresh, expanded: true);
    await check(await loaded(tester, warmFrontAnswer(), age: const Duration(hours: 30), at: DateTime.utc(2026, 12, 6, 12)), expanded: true);
    final none = await loaded(tester, null);
    await check(none);
    none.busy = true;
    await check(none);
    none.enabled = false;
    await check(none);
    // Far beyond what the read-outs follow: body text still has to fit.
    await pump(tester, ConditionsCard(key: UniqueKey(), service: fresh, initiallyExpanded: true), size: const Size(360, 3000), textScale: 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('imperial units come from the same card', (tester) async {
    final s = await loaded(tester, powderMorningAnswer());
    await pump(tester, ConditionsCard(service: s, units: const WeatherUnits.imperial(), initiallyExpanded: true));
    expect(find.text('4757–10499 FT'), findsOneWidget);
    expect(find.text('9°'), findsWidgets);
    expect(find.text('17'), findsWidgets);
    expect(find.text('mph'), findsOneWidget);
    expect(find.text('17\u00A0mph\u00A0NW ·\u00A0gusts\u00A021'), findsOneWidget);
    expect(find.text('12'), findsWidgets); // inches of fresh snow
    expect(tester.takeException(), isNull);
  });

  group('keeping the forecast fresh', () {
    const place = WeatherPlace(lat: 45.3312, lon: 6.5791, baseElevationM: 1450, topElevationM: 3200);

    testWidgets('asks when it appears and every minute while on screen', (tester) async {
      final s = RecordingService();
      addTearDown(s.dispose);
      await pump(tester, ConditionsCard(service: s, place: place));
      expect(s.calls.single, (lat: 45.3312, lon: 6.5791, base: 1450.0, top: 3200.0, force: false));
      await tester.pump(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      expect(s.calls.length, 3);
    });

    testWidgets('never from the background', (tester) async {
      final s = RecordingService();
      addTearDown(s.dispose);
      addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      await pump(tester, ConditionsCard(service: s, place: place));
      expect(s.calls.length, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(minutes: 10));
      expect(s.calls.length, 1);
      // A new place arriving while hidden waits too.
      await pump(tester, ConditionsCard(service: s, place: place.at(46, 7)));
      await tester.pump(const Duration(minutes: 10));
      expect(s.calls.length, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(s.calls.length, 2);
      expect(s.calls.last.lat, 46);
      await tester.pump(const Duration(minutes: 1));
      expect(s.calls.length, 3);
    });

    testWidgets('a card built while the app is hidden stays quiet', (tester) async {
      final s = RecordingService();
      addTearDown(s.dispose);
      addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await pump(tester, ConditionsCard(service: s, place: place));
      await tester.pump(const Duration(minutes: 5));
      expect(s.calls, isEmpty);
    });

    testWidgets('without a place it only shows what the service has', (tester) async {
      final s = RecordingService();
      addTearDown(s.dispose);
      await pump(tester, ConditionsCard(service: s));
      await tester.pump(const Duration(minutes: 5));
      expect(s.calls, isEmpty);
    });

    testWidgets('a new place is asked for at once', (tester) async {
      final s = RecordingService();
      addTearDown(s.dispose);
      await pump(tester, ConditionsCard(service: s, place: place));
      await pump(tester, ConditionsCard(service: s, place: place.at(45.92, 6.87)));
      expect(s.calls.length, 2);
      expect(s.calls.last.lat, 45.92);
      // Rebuilding with an equal place asks nothing.
      await pump(tester, ConditionsCard(service: s, place: place.at(45.92, 6.87)));
      expect(s.calls.length, 2);
    });

    testWidgets('switching the weather on asks at once', (tester) async {
      final s = RecordingService()..enabled = false;
      addTearDown(s.dispose);
      await pump(tester, ConditionsCard(service: s, place: place));
      expect(find.text('Mountain weather is off'), findsOneWidget);
      // The card still calls; the service itself ignores calls while off.
      final before = s.calls.length;
      s.enabled = true;
      await tester.pump();
      expect(s.calls.length, before + 1);
      expect(find.text('Getting the mountain forecast…'), findsOneWidget);
    });

    testWidgets('RETRY forces an attempt', (tester) async {
      final s = RecordingService()..problem = WeatherProblem.offline;
      addTearDown(s.dispose);
      await pump(tester, ConditionsCard(service: s, place: place));
      await tester.tap(find.text('RETRY'));
      expect(s.calls.last.force, isTrue);
    });

    testWidgets('the minute tick moves the age along', (tester) async {
      var clock = morning;
      final s = WeatherService(dir, now: () => clock, client: MockClient((_) async => http.Response.bytes(utf8.encode(jsonEncode(powderMorningAnswer())), 200)));
      addTearDown(s.dispose);
      await tester.runAsync(() => s.refresh(45.33, 6.58, 1450, 3200));
      await pump(tester, ConditionsCard(service: s));
      expect(find.text('Updated just now'), findsOneWidget);
      clock = clock.add(const Duration(minutes: 7));
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('Updated 7 min ago'), findsOneWidget);
    });
  });
}

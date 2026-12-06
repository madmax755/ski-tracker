import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:skitracker/core/weather.dart';
import 'package:skitracker/services/weather_service.dart';

import 'support/weather_answers.dart';

void main() {
  late Directory dir;
  late DateTime clock;
  late List<http.Request> requests;

  /// What the fake Open-Meteo does with the next request.
  late FutureOr<http.Response> Function(http.Request) respond;

  http.Response ok([Object? answer]) => http.Response.bytes(utf8.encode(jsonEncode(answer ?? openMeteoAnswer())), 200);
  Never offline(http.Request _) => throw const SocketException('Failed host lookup');

  WeatherService make({bool enabled = true}) {
    final s = WeatherService(
      dir,
      enabled: enabled,
      now: () => clock,
      client: MockClient((r) async {
        requests.add(r);
        return respond(r);
      }),
    );
    addTearDown(s.dispose);
    return s;
  }

  Future<void> refresh(WeatherService s, {double lat = 45.3312, double lon = 6.5791, double base = 1450, double top = 3200, bool force = false}) =>
      s.refresh(lat, lon, base, top, force: force);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ski-weather-test-');
    clock = DateTime.utc(2026, 12, 5, 6, 40); // 07:40 in the resort
    requests = [];
    respond = (_) => ok();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('downloads a forecast and shows the conditions', () async {
    final s = make();
    expect(s.conditions, isNull);
    await refresh(s);
    expect(requests.length, 1);
    expect(s.problem, isNull);
    expect(s.busy, isFalse);
    expect(s.fetchedAt, clock);
    expect(s.age, Duration.zero);
    expect(s.conditions!.top.tempC, -11);
    expect(s.conditions!.base.tempC, -3);
    expect(s.conditions!.place, const WeatherPlace(lat: 45.33, lon: 6.58, baseElevationM: 1450, topElevationM: 3200));
  });

  test('sends a rounded position and nothing that identifies the app or the phone', () async {
    final s = make();
    await refresh(s);
    final r = requests.single;
    expect(r.method, 'GET');
    expect(r.url.host, 'api.open-meteo.com');
    expect(r.url.queryParameters['latitude'], '45.33,45.33');
    expect(r.url.queryParameters['longitude'], '6.58,6.58');
    expect(r.url.queryParameters['elevation'], '1450,3200');
    expect(r.url.toString(), isNot(contains('45.3312')));
    expect(r.headers.keys.map((k) => k.toLowerCase()), ['user-agent']);
    expect(r.headers.values.single, 'WeatherClient/1.0');
    expect(r.body, isEmpty);
    final sent = '${r.url} ${r.headers}'.toLowerCase();
    for (final word in ['ski', 'tracker', 'kendall', 'piste']) {
      expect(sent, isNot(contains(word)));
    }
  });

  test('tells its listeners when it starts and when it is done', () async {
    final s = make();
    final busy = <bool>[];
    s.addListener(() => busy.add(s.busy));
    await refresh(s);
    expect(busy, [true, false]);
  });

  group('cache', () {
    test('the last forecast shows at once after a restart, with its age, and offline', () async {
      await refresh(make());
      clock = clock.add(const Duration(minutes: 20));
      respond = offline;

      final s = make();
      var notified = 0;
      s.addListener(() => notified++);
      await s.load();
      expect(notified, 1);
      expect(s.conditions!.top.tempC, -11);
      expect(s.age, const Duration(minutes: 20));
      expect(s.isStale, isFalse);
      expect(requests.length, 1); // loading reads the disk only
    });

    test('refresh reads the cache first and leaves a fresh one alone', () async {
      await refresh(make());
      clock = clock.add(const Duration(minutes: 20));
      final s = make();
      await refresh(s);
      expect(requests.length, 1);
      expect(s.conditions, isNotNull);
    });

    test('a forecast gets stale but keeps answering from its later hours', () async {
      await refresh(make(), top: 3200);
      respond = offline;
      clock = clock.add(const Duration(hours: 3));
      final s = make();
      await refresh(s);
      expect(s.problem, WeatherProblem.offline);
      expect(s.isStale, isTrue);
      expect(s.age, const Duration(hours: 3));
      expect(s.conditions, isNotNull);
      // 10:40 local now: the strip's current hour moved with the clock.
      expect(s.forecast!.localTime(s.conditions!.top.time).hour, 11);
    });

    test('a forecast that no longer reaches today is not shown', () async {
      await refresh(make());
      respond = offline;
      clock = clock.add(const Duration(days: 5));
      final s = make();
      await refresh(s);
      expect(s.forecast, isNotNull);
      expect(s.conditions, isNull);
      expect(s.problem, WeatherProblem.offline);
    });

    test('a broken or foreign cache file is ignored', () async {
      final file = File('${dir.path}/weather_cache.json');
      for (final content in ['{not json', '[]', '{"v":99}', '{"v":1,"fetchedAt":1,"place":{"lat":1,"lon":2,"base":3,"top":4},"response":{"error":true}}']) {
        file.writeAsStringSync(content);
        final s = make();
        await s.load();
        expect(s.forecast, isNull, reason: content);
      }
      // And the next good download replaces it.
      final s = make();
      await refresh(s);
      expect(s.conditions, isNotNull);
      final saved = jsonDecode(file.readAsStringSync()) as Map;
      expect(saved['place'], {'lat': 45.33, 'lon': 6.58, 'base': 1450.0, 'top': 3200.0});
      expect(saved['fetchedAt'], clock.millisecondsSinceEpoch);
    });
  });

  group('throttle', () {
    test('at most one download per half hour', () async {
      final s = make();
      await refresh(s);
      for (final minutes in [1, 10, 29]) {
        clock = DateTime.utc(2026, 12, 5, 6, 40 + minutes);
        await refresh(s);
        await refresh(s, force: true);
      }
      expect(requests.length, 1);
      clock = DateTime.utc(2026, 12, 5, 7, 10);
      await refresh(s);
      expect(requests.length, 2);
      expect(s.age, Duration.zero);
    });

    test('calls while a request is in flight do not start another', () async {
      final gate = Completer<http.Response>();
      respond = (_) => gate.future;
      final s = make();
      final first = refresh(s);
      while (!s.busy) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await refresh(s);
      await refresh(s, force: true);
      expect(requests.length, 1);
      gate.complete(ok());
      await first;
      expect(s.busy, isFalse);
      expect(s.conditions, isNotNull);
    });

    test('after a failure it waits longer each time', () async {
      respond = offline;
      final s = make();
      final start = clock;
      final sentAt = <int>[];
      for (int minute = 0; minute <= 120; minute++) {
        clock = start.add(Duration(minutes: minute));
        final before = requests.length;
        await refresh(s);
        if (requests.length > before) sentAt.add(minute);
      }
      expect(sentAt, [0, 2, 6, 14, 30, 60, 90, 120]);
      expect(s.problem, WeatherProblem.offline);
    });

    test('retry skips the wait after a failure, but never fires twice within a minute', () async {
      respond = offline;
      final s = make();
      await refresh(s);
      clock = clock.add(const Duration(seconds: 20));
      await refresh(s, force: true);
      expect(requests.length, 1);
      clock = clock.add(const Duration(seconds: 50));
      await refresh(s);
      expect(requests.length, 1);
      respond = (_) => ok();
      await refresh(s, force: true);
      expect(requests.length, 2);
      expect(s.problem, isNull);
      expect(s.conditions, isNotNull);
    });

    test('a rate limit is obeyed, even on retry', () async {
      respond = (_) => http.Response('{"error":true,"reason":"Daily API request limit exceeded."}', 429, headers: {'retry-after': '3382'});
      final s = make();
      await refresh(s);
      expect(s.problem, WeatherProblem.rateLimited);
      respond = (_) => ok();
      clock = clock.add(const Duration(minutes: 55));
      await refresh(s, force: true);
      expect(requests.length, 1);
      clock = clock.add(const Duration(minutes: 2));
      await refresh(s);
      expect(requests.length, 2);
      expect(s.problem, isNull);
    });
  });

  group('failures never reach the caller', () {
    test('offline with nothing cached', () async {
      respond = offline;
      final s = make();
      await refresh(s);
      expect(s.conditions, isNull);
      expect(s.problem, WeatherProblem.offline);
      expect(s.busy, isFalse);
    });

    test('a timeout counts as offline', () async {
      respond = (_) => throw TimeoutException('too slow');
      final s = make();
      await refresh(s);
      expect(s.problem, WeatherProblem.offline);
    });

    test('server errors and nonsense keep the forecast in hand', () async {
      final s = make();
      await refresh(s);
      final good = s.forecast;
      final answers = <http.Response>[
        http.Response('Bad gateway', 502),
        http.Response('<html>captive portal</html>', 200),
        http.Response('{"error":true,"reason":"Cannot initialize WeatherVariable from invalid String value"}', 200),
        ok(openMeteoAnswer(firstDay: '2020-01-01')), // a forecast for another week
      ];
      for (final a in answers) {
        clock = clock.add(const Duration(hours: 1));
        respond = (_) => a;
        await refresh(s);
        expect(s.problem, WeatherProblem.unavailable);
        expect(s.forecast, same(good));
      }
      expect(requests.length, 5);
      // The cache still holds the good one.
      final again = make();
      await again.load();
      expect(again.conditions, isNotNull);
    });

    test('a disk that cannot be written still shows the forecast', () async {
      final s = WeatherService(Directory('${dir.path}/file-in-the-way/sub'), now: () => clock, client: MockClient((_) async => ok()));
      addTearDown(s.dispose);
      File('${dir.path}/file-in-the-way').writeAsStringSync('x');
      await s.refresh(45.33, 6.58, 1450, 3200);
      expect(s.conditions, isNotNull);
      expect(s.problem, isNull);
    });
  });

  group('switch', () {
    test('off: nothing is requested', () async {
      final s = make(enabled: false);
      await refresh(s);
      await refresh(s, force: true);
      expect(requests, isEmpty);
      expect(s.enabled, isFalse);
    });

    test('turning it on or off tells the listeners once', () async {
      final s = make(enabled: false);
      var notified = 0;
      s.addListener(() => notified++);
      s.enabled = true;
      s.enabled = true;
      expect(notified, 1);
      await refresh(s);
      expect(requests.length, 1);
      s.enabled = false;
      clock = clock.add(const Duration(hours: 1));
      await refresh(s);
      expect(requests.length, 1);
    });
  });

  group('place', () {
    test('moving around the same ski area sends no new position', () async {
      final s = make();
      await refresh(s);
      // Val Thorens, a few kilometres up the valley, and slightly other heights.
      clock = clock.add(const Duration(minutes: 5));
      await refresh(s, lat: 45.2981, lon: 6.5802, base: 1500, top: 3150);
      expect(requests.length, 1);
      clock = clock.add(const Duration(minutes: 40));
      await refresh(s, lat: 45.2981, lon: 6.5802, base: 1500, top: 3150);
      expect(requests.length, 2);
      // Still the first position and heights: no trail of where the phone went.
      expect(requests.last.url.queryParameters['latitude'], '45.33,45.33');
      expect(requests.last.url.queryParameters['elevation'], '1450,3200');
    });

    test('really different elevations in the same area get a new forecast from the same point', () async {
      final s = make();
      await refresh(s);
      clock = clock.add(const Duration(minutes: 5));
      await refresh(s, lat: 45.2981, lon: 6.5802, base: 1850, top: 2700);
      expect(requests.length, 2);
      expect(requests.last.url.queryParameters['latitude'], '45.33,45.33');
      expect(requests.last.url.queryParameters['elevation'], '1850,2700');
      expect(s.conditions, isNotNull);
    });

    test('another mountain gets its own forecast at once and the old one is dropped', () async {
      final s = make();
      await refresh(s);
      clock = clock.add(const Duration(minutes: 5));
      respond = offline;
      // Chamonix, 75 km away.
      await refresh(s, lat: 45.9237, lon: 6.8694, base: 1050, top: 3300);
      expect(requests.length, 2);
      expect(requests.last.url.queryParameters['latitude'], '45.92,45.92');
      expect(s.conditions, isNull);
      expect(s.problem, WeatherProblem.offline);
    });
  });
}

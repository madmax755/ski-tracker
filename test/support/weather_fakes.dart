import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:skitracker/services/weather_service.dart';

/// A [WeatherService] with no network behind it that downloaded [answer] (a
/// decoded Open-Meteo answer, see weather_answers.dart) at [fetched] and whose
/// clock now shows [now].
///
/// A null [answer] is a phone that never had signal: nothing cached, problem
/// offline. With [offlineNow] a second attempt at [now] fails, as when a
/// cached forecast is looked at without signal.
///
/// Does real file I/O: call it inside `tester.runAsync` in widget tests.
Future<WeatherService> weatherServiceWith(
  Object? answer, {
  required Directory dir,
  required DateTime now,
  DateTime? fetched,
  bool offlineNow = false,
}) async {
  var clock = fetched ?? now;
  var offline = false;
  final service = WeatherService(
    dir,
    now: () => clock,
    client: MockClient((_) async {
      if (offline || answer == null) throw const SocketException('offline in test');
      return http.Response.bytes(utf8.encode(jsonEncode(answer)), 200);
    }),
  );
  await service.refresh(45.3312, 6.5791, 1450, 3200);
  clock = now;
  offline = offlineNow;
  if (offlineNow) await service.refresh(45.3312, 6.5791, 1450, 3200);
  return service;
}

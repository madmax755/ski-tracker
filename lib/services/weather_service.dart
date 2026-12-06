import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/weather.dart';

/// Why the last attempt to get a forecast failed.
enum WeatherProblem { offline, rateLimited, unavailable }

/// Mountain forecast from Open-Meteo, cached on disk so the last one shows at
/// once and without signal.
///
/// Privacy: a request carries a position rounded to two decimals, the two
/// elevations and nothing else (no key, no account, a generic User-Agent).
/// It must only be made for a person looking at the app: [refresh] is called
/// by the conditions card while the app is in the foreground, never by the
/// background recorder.
class WeatherService extends ChangeNotifier {
  /// Open-Meteo data is CC BY 4.0: this credit has to be shown with it.
  static const attribution = 'Weather: Open-Meteo';

  /// A forecast younger than this is not fetched again.
  static const minRefreshInterval = Duration(minutes: 30);

  /// Older than this, the card says how old the forecast is in a warning tone.
  static const staleAfter = Duration(hours: 2);

  /// Inside this distance of the cached forecast's point a new position is the
  /// same ski area: moving around the mountain does not send a trail of
  /// positions or trigger new downloads.
  static const sameAreaKm = 15.0;

  /// Elevations this close to the cached ones are not worth a new forecast.
  static const sameElevationM = 150.0;

  /// Never two requests closer together than this, whatever the reason.
  static const minRequestGap = Duration(minutes: 1);

  static const requestTimeout = Duration(seconds: 8);

  /// Says nothing about the app, its owner or the phone.
  static const userAgent = 'WeatherClient/1.0';

  static const _firstRetry = Duration(minutes: 2);
  static const _rateLimitPause = Duration(hours: 1);
  static const _cacheVersion = 1;

  final Directory dir;
  final http.Client _client;
  final bool _ownsClient;
  final DateTime Function() _now;

  WeatherService(this.dir, {http.Client? client, DateTime Function()? now, this._enabled = true})
      : _client = client ?? http.Client(),
        _ownsClient = client == null,
        _now = now ?? DateTime.now;

  MountainForecast? forecast;

  /// When [forecast] was downloaded.
  DateTime? fetchedAt;

  /// A request is in flight.
  bool busy = false;

  /// Set by a failed attempt, cleared by the next good one.
  WeatherProblem? problem;

  bool _enabled;
  Future<void>? _loading;
  int _failures = 0;
  DateTime? _lastAttempt;
  DateTime? _retryAfter;
  DateTime? _blockedUntil;

  /// The clock the service uses; the card reads it too so both agree.
  DateTime now() => _now();

  /// Off: nothing is requested and the card shows no weather.
  bool get enabled => _enabled;
  set enabled(bool value) {
    if (value == _enabled) return;
    _enabled = value;
    notifyListeners();
  }

  File get _file => File(p.join(dir.path, 'weather_cache.json'));

  /// Age of the forecast on show.
  Duration? get age {
    final at = fetchedAt;
    if (at == null) return null;
    final d = _now().difference(at);
    return d.isNegative ? Duration.zero : d;
  }

  bool get isStale => (age ?? Duration.zero) > staleAfter;

  /// Conditions right now from the forecast in hand (null: none, or it is so
  /// old that it no longer reaches the present).
  MountainConditions? get conditions => forecast?.at(_now());

  /// Read the cached forecast, once.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      if (!await _file.exists()) return;
      final j = jsonDecode(await _file.readAsString());
      if (j is! Map || j['v'] != _cacheVersion) return;
      final place = WeatherPlace.fromJson(j['place']);
      final at = j['fetchedAt'];
      if (place == null || at is! int) return;
      forecast = MountainForecast.fromOpenMeteo(j['response'], place);
      fetchedAt = DateTime.fromMillisecondsSinceEpoch(at);
      notifyListeners();
    } catch (_) {
      // A broken cache just means no weather until the next download.
    }
  }

  /// Bring the forecast for this ski area up to date if it is due.
  ///
  /// Cheap to call often (every time the app comes to the front, every
  /// minute): it only goes to the network when there is no forecast younger
  /// than [minRefreshInterval], and after a failure it waits longer each time.
  /// [force] is for a person pressing "retry": it skips the wait after a
  /// failure, not the other limits. Never throws.
  Future<void> refresh(double lat, double lon, double baseElevationM, double topElevationM, {bool force = false}) async {
    try {
      if (!_enabled) return;
      await load();
      if (!_enabled || busy) return;
      var place =
          WeatherPlace(lat: lat, lon: lon, baseElevationM: baseElevationM, topElevationM: topElevationM).rounded();
      final have = forecast?.place;
      final sameArea = have != null && have.distanceKmTo(place) <= sameAreaKm;
      if (sameArea) {
        final sameHeights = (have.baseElevationM - place.baseElevationM).abs() <= sameElevationM &&
            (have.topElevationM - place.topElevationM).abs() <= sameElevationM;
        place = sameHeights ? have : place.at(have.lat, have.lon);
      }

      final t = _now();
      final since = fetchedAt == null ? null : t.difference(fetchedAt!);
      if (place == have && since != null && !since.isNegative && since < minRefreshInterval) return;
      if (_blockedUntil != null && t.isBefore(_blockedUntil!)) return;
      if (_lastAttempt != null && t.difference(_lastAttempt!).abs() < minRequestGap) return;
      if (!force && _retryAfter != null && t.isBefore(_retryAfter!)) return;

      if (have != null && !sameArea) {
        // Another mountain: its weather would be wrong here, even as a stopgap.
        forecast = null;
        fetchedAt = null;
      }
      _lastAttempt = t;
      busy = true;
      notifyListeners();
      try {
        final res = await _client.get(openMeteoUri(place), headers: {'User-Agent': userAgent}).timeout(requestTimeout);
        if (res.statusCode == 429) {
          final wait = int.tryParse(res.headers['retry-after'] ?? '');
          _blockedUntil = t.add(wait != null && wait > 0 ? Duration(seconds: wait.clamp(60, 86400).toInt()) : _rateLimitPause);
          throw const _Failed(WeatherProblem.rateLimited);
        }
        if (res.statusCode != 200) throw const _Failed(WeatherProblem.unavailable);
        final Object? json;
        final MountainForecast parsed;
        try {
          json = jsonDecode(utf8.decode(res.bodyBytes));
          parsed = MountainForecast.fromOpenMeteo(json, place);
        } catch (_) {
          throw const _Failed(WeatherProblem.unavailable);
        }
        if (!parsed.covers(t)) throw const _Failed(WeatherProblem.unavailable);
        forecast = parsed;
        fetchedAt = t;
        problem = null;
        _failures = 0;
        _retryAfter = null;
        await _save(place, t, json);
      } on _Failed catch (e) {
        _failed(e.problem, t);
      } catch (_) {
        // No route, DNS, TLS, timeout: all "no connection" to the skier.
        _failed(WeatherProblem.offline, t);
      } finally {
        busy = false;
        notifyListeners();
      }
    } catch (_) {
      // Weather is a nicety; nothing here may reach the UI as an exception.
    }
  }

  void _failed(WeatherProblem why, DateTime t) {
    problem = why;
    _failures++;
    // 2, 4, 8, 16 min, then every half hour.
    final wait = _firstRetry * (1 << (_failures - 1).clamp(0, 4));
    _retryAfter = t.add(wait > minRefreshInterval ? minRefreshInterval : wait);
  }

  Future<void> _save(WeatherPlace place, DateTime at, Object? response) async {
    try {
      await dir.create(recursive: true);
      final tmp = File('${_file.path}.part');
      await tmp.writeAsString(
        jsonEncode({'v': _cacheVersion, 'fetchedAt': at.millisecondsSinceEpoch, 'place': place.toJson(), 'response': response}),
        flush: true,
      );
      await tmp.rename(_file.path);
    } catch (_) {
      // Full or read-only disk: the forecast still shows for this session.
    }
  }

  @override
  void dispose() {
    if (_ownsClient) _client.close();
    super.dispose();
  }
}

class _Failed implements Exception {
  final WeatherProblem problem;
  const _Failed(this.problem);
}

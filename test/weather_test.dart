import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/weather.dart';

import 'support/weather_answers.dart';

const place = WeatherPlace(lat: 45.33, lon: 6.58, baseElevationM: 1450, topElevationM: 3200);

/// The answers start on 2026-12-04 00:00 at UTC+1; hour index -> instant.
DateTime hourAt(int h) => DateTime.utc(2026, 12, 3, 23).add(Duration(hours: h));

MountainForecast parse(Object? answer, [WeatherPlace p = place]) =>
    MountainForecast.fromOpenMeteo(jsonDecode(jsonEncode(answer)), p);

void main() {
  group('request', () {
    test('rounds the position to two decimals and heights to 50 m', () {
      final r = const WeatherPlace(lat: 45.331249, lon: 6.57861, baseElevationM: 1437, topElevationM: 3195).rounded();
      expect(r, const WeatherPlace(lat: 45.33, lon: 6.58, baseElevationM: 1450, topElevationM: 3200));
      // Swapped elevations are put the right way round.
      expect(const WeatherPlace(lat: 1, lon: 2, baseElevationM: 3000, topElevationM: 1200).rounded().topElevationM, 3000);
    });

    test('asks Open-Meteo for both elevations and nothing identifying', () {
      final uri = openMeteoUri(place);
      expect(uri.scheme, 'https');
      expect(uri.host, 'api.open-meteo.com');
      expect(uri.path, '/v1/forecast');
      final q = uri.queryParameters;
      expect(q.keys.toSet(),
          {'latitude', 'longitude', 'elevation', 'hourly', 'daily', 'past_days', 'forecast_days', 'timezone', 'wind_speed_unit'});
      expect(q['latitude'], '45.33,45.33');
      expect(q['longitude'], '6.58,6.58');
      expect(q['elevation'], '1450,3200');
      expect(q['timezone'], 'auto');
      expect(q['past_days'], '1');
      final hourly = q['hourly']!.split(',');
      expect(hourly, containsAll(['temperature_2m', 'snowfall', 'precipitation', 'weather_code', 'freezing_level_height']));
      // The top at 3200 m sits between the 700 hPa and 600 hPa levels.
      expect(hourly, containsAll(['wind_speed_700hPa', 'wind_direction_700hPa', 'wind_speed_600hPa', 'wind_direction_600hPa']));
      expect(q['daily'], 'sunrise,sunset,uv_index_max');
    });

    test('picks the pressure levels around the top', () {
      expect(pressureLevelsFor(3200), [700, 600]);
      expect(pressureLevelsFor(2300), [800, 700]);
      expect(pressureLevelsFor(1900), [850, 800]);
      expect(pressureLevelsFor(400), [925]);
      expect(pressureLevelsFor(6000), [500]);
    });
  });

  group('weather codes', () {
    test('map to a plain word and an icon name', () {
      expect(describeWeatherCode(0).word, 'Sunny');
      expect(describeWeatherCode(0).icon.name, 'clearDay');
      expect(describeWeatherCode(0, night: true).word, 'Clear');
      expect(describeWeatherCode(0, night: true).icon, WeatherIcon.clearNight);
      expect(describeWeatherCode(2).icon, WeatherIcon.partlyCloudyDay);
      expect(describeWeatherCode(3).word, 'Overcast');
      expect(describeWeatherCode(45).icon, WeatherIcon.fog);
      expect(describeWeatherCode(63).word, 'Rain');
      expect(describeWeatherCode(71).word, 'Light snow');
      expect(describeWeatherCode(75).icon, WeatherIcon.heavySnow);
      expect(describeWeatherCode(86).word, 'Heavy snow showers');
      expect(describeWeatherCode(95).icon, WeatherIcon.thunder);
      expect(describeWeatherCode(null).icon, WeatherIcon.unknown);
      expect(describeWeatherCode(1234).icon, WeatherIcon.unknown);
    });

    test('every documented code has a word', () {
      for (final c in [0, 1, 2, 3, 45, 48, 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 71, 73, 75, 77, 80, 81, 82, 85, 86, 95, 96, 99]) {
        expect(describeWeatherCode(c).icon, isNot(WeatherIcon.unknown), reason: 'code $c');
      }
    });

    test('rain becomes snow where it is freezing, snow becomes rain where it is warm', () {
      expect(weatherCodeAt(63, -5), 73);
      expect(weatherCodeAt(81, -0.5), 85);
      expect(weatherCodeAt(73, 4), 63);
      expect(weatherCodeAt(73, 1), 73); // near zero: the forecast's own answer
      expect(weatherCodeAt(3, -5), 3);
      expect(weatherCodeAt(null, -5), isNull);
      expect(weatherCodeAt(63, null), 63);
    });

    test('snowfall follows the temperature at the elevation', () {
      expect(snowfallAt(snowCm: 1.4, precipMm: 2, tempC: -6), 1.4);
      expect(snowfallAt(snowCm: 1.4, precipMm: 2, tempC: 4), 0);
      expect(snowfallAt(snowCm: 0, precipMm: 2, tempC: -6), closeTo(1.4, 1e-9));
      expect(snowfallAt(snowCm: 0, precipMm: 2, tempC: 1), 0);
      expect(snowfallAt(snowCm: 0, precipMm: 0, tempC: -6), 0);
      expect(snowfallAt(snowCm: null, precipMm: null, tempC: 4), isNull);
      expect(snowfallAt(snowCm: 0.7, precipMm: 1, tempC: null), 0.7);
    });
  });

  test('wind chill', () {
    expect(windChillC(-10, 30), closeTo(-19.5, 0.1));
    expect(windChillC(-20, 60), closeTo(-36.5, 0.2));
    expect(windChillC(0, 20), closeTo(-5.2, 0.1));
    expect(windChillC(-10, 2), -10); // calm
    expect(windChillC(15, 40), 15); // warm
  });

  group('parsing', () {
    test('reads both elevations and places times on the clock', () {
      final f = parse(openMeteoAnswer());
      expect(f.utcOffset, const Duration(hours: 1));
      expect(f.base.length, 96);
      expect(f.top.length, 96);
      // "2026-12-04T00:00" at UTC+1.
      expect(f.base.first.time, DateTime.utc(2026, 12, 3, 23));
      expect(f.base.first.time.isUtc, isTrue);
      expect(f.base[30].tempC, -3);
      expect(f.top[30].tempC, -11);
      expect(f.localTime(f.base[30].time).hour, 6);
      expect(f.days.length, 4);
      expect(f.days[1].day, 20261205);
      expect(f.days[1].sunrise, DateTime.utc(2026, 12, 5, 7, 2));
      expect(f.days[1].sunset, DateTime.utc(2026, 12, 5, 15, 52));
      expect(f.days[1].uvIndexMax, closeTo(1.9, 1e-9));
    });

    test('now is the nearest forecast hour', () {
      final f = parse(openMeteoAnswer(top: {'temperature_2m': (h) => -h.toDouble()}));
      expect(f.at(hourAt(30))!.top.tempC, -30);
      expect(f.at(hourAt(30).add(const Duration(minutes: 29)))!.top.tempC, -30);
      expect(f.at(hourAt(30).add(const Duration(minutes: 31)))!.top.tempC, -31);
      // A local DateTime for the same instant gives the same answer.
      expect(f.at(hourAt(30).toLocal())!.top.tempC, -30);
    });

    test('does not answer for a time it does not cover', () {
      final f = parse(openMeteoAnswer());
      expect(f.covers(hourAt(0)), isTrue);
      expect(f.covers(hourAt(95)), isTrue);
      expect(f.at(hourAt(-2)), isNull);
      expect(f.at(hourAt(97)), isNull);
      expect(f.covers(hourAt(97)), isFalse);
    });

    test('the wind at the top comes from the free air at summit height', () {
      final f = parse(openMeteoAnswer());
      final now = f.at(hourAt(32))!;
      // 3200 m is 1/6 of the way from 700 hPa (3000 m, 30 km/h from 290)
      // to 600 hPa (4200 m, 50 km/h from 310).
      expect(now.top.windKmh, closeTo(30 + 20 / 6, 1e-6));
      expect(now.top.windDirDeg, inInclusiveRange(291, 296));
      // The base keeps the model's surface wind.
      expect(now.base.windKmh, 8);
      expect(now.base.windDirDeg, 300);
      expect(now.base.gustKmh, 20);
      // Surface gusts below the mean wind aloft are not shown for the top.
      expect(now.top.gustKmh, isNull);
    });

    test('gusts stronger than the wind at the top are kept', () {
      final f = parse(openMeteoAnswer(both: {'wind_gusts_10m': (_) => 72.0}));
      expect(f.at(hourAt(32))!.top.gustKmh, 72);
    });

    test('wind direction interpolates across north', () {
      final f = parse(openMeteoAnswer(both: {
        'wind_speed_700hPa': (_) => 40.0,
        'wind_direction_700hPa': (_) => 350,
        'wind_speed_600hPa': (_) => 40.0,
        'wind_direction_600hPa': (_) => 20,
      }, top: const {}), const WeatherPlace(lat: 45.33, lon: 6.58, baseElevationM: 1450, topElevationM: 3600));
      final d = f.at(hourAt(32))!.top.windDirDeg!;
      expect(d > 350 || d < 20, isTrue, reason: '$d');
    });

    test('falls back to the surface wind when there is no pressure-level wind', () {
      final f = parse(openMeteoAnswer(both: {
        'wind_speed_700hPa': (_) => null,
        'wind_speed_600hPa': (_) => null,
      }));
      final now = f.at(hourAt(32))!;
      expect(now.top.windKmh, 8);
      expect(now.top.windDirDeg, 300);
      expect(now.top.gustKmh, 20);
    });

    test('fresh and expected snow are 24-hour sums around now', () {
      // 1 cm every hour up to and including hour 30, 0.5 cm after it.
      final f = parse(openMeteoAnswer(both: {
        'snowfall': (h) => h <= 30 ? 1.0 : 0.5,
        'precipitation': (h) => h <= 30 ? 1.4 : 0.7,
        'weather_code': (_) => 73,
      }));
      final now = f.at(hourAt(30))!;
      expect(now.freshSnowTopCm, closeTo(24, 1e-9));
      expect(now.freshSnowBaseCm, closeTo(24, 1e-9));
      expect(now.expectedSnowTopCm, closeTo(12, 1e-9));
      final later = f.at(hourAt(36))!;
      expect(later.freshSnowTopCm, closeTo(18 + 6 * 0.5, 1e-9));
    });

    test('snow sums are unknown when the forecast does not span the 24 hours', () {
      final f = parse(openMeteoAnswer());
      expect(f.at(hourAt(10))!.freshSnowTopCm, isNull);
      expect(f.at(hourAt(10))!.expectedSnowTopCm, 0);
      expect(f.at(hourAt(80))!.expectedSnowTopCm, isNull);
      expect(f.at(hourAt(80))!.freshSnowTopCm, 0);
    });

    test('rain in the village is snow at the top', () {
      final f = parse(warmFrontAnswer());
      final now = f.at(hourAt(36))!;
      expect(now.base.tempC, 4.6);
      expect(now.base.sky.word, 'Rain');
      expect(now.base.snowfallCm, 0);
      expect(now.top.tempC, -5.2);
      expect(now.top.sky.word, 'Snow');
      expect(now.top.sky.isSnow, isTrue);
      expect(now.top.snowfallCm, closeTo(2.1 * 0.7, 1e-9));
      expect(now.freshSnowBaseCm, 0);
      expect(now.freshSnowTopCm, closeTo(9 * 2.1 * 0.7, 1e-9)); // hours 28..36
      expect(now.freezingLevelM, 2250);
      expect(now.top.seeing, Seeing.poor);
    });

    test('feels-like is the wind chill of the wind at that elevation', () {
      final now = parse(openMeteoAnswer()).at(hourAt(32))!;
      expect(now.top.feelsLikeC, closeTo(windChillC(-11, 30 + 20 / 6), 1e-9));
      expect(now.base.feelsLikeC, closeTo(windChillC(-3, 8), 1e-9));
      expect(now.top.feelsLikeC! < now.top.tempC!, isTrue);
    });

    test('seeing: good, flat light, poor', () {
      Seeing? seeing(Map<String, Series> both) => parse(openMeteoAnswer(both: both)).at(hourAt(36))!.top.seeing;
      expect(seeing({}), Seeing.good);
      expect(seeing({'cloud_cover': (_) => 95}), Seeing.flatLight);
      expect(seeing({'weather_code': (_) => 71}), Seeing.flatLight);
      expect(seeing({'weather_code': (_) => 45}), Seeing.poor);
      expect(seeing({'visibility': (_) => 400.0}), Seeing.poor);
    });

    test('the strip is 08:00 to 17:00 of today, or of tomorrow once the lifts have closed', () {
      final f = parse(openMeteoAnswer(top: {'temperature_2m': (h) => -h.toDouble()}));
      // 07:40 local on the 5th.
      final morning = f.at(DateTime.utc(2026, 12, 5, 6, 40))!;
      expect(morning.dayIsTomorrow, isFalse);
      expect(morning.day.day, 20261205);
      expect(morning.stripTop.map((h) => f.localTime(h.time).hour), [8, 9, 10, 11, 12, 13, 14, 15, 16, 17]);
      expect(morning.stripTop.first.tempC, -32);
      expect(morning.stripBase.length, 10);
      // 16:59 is still today, 17:00 is tomorrow.
      expect(f.at(DateTime.utc(2026, 12, 5, 15, 59))!.dayIsTomorrow, isFalse);
      final evening = f.at(DateTime.utc(2026, 12, 5, 16, 0))!;
      expect(evening.dayIsTomorrow, isTrue);
      expect(evening.day.day, 20261206);
      expect(evening.day.sunset, DateTime.utc(2026, 12, 6, 15, 52));
      expect(evening.stripTop.first.tempC, -56);
      expect(evening.stripTop.length, 10);
    });

    test('night and day pick the icon', () {
      final f = parse(openMeteoAnswer(both: {'weather_code': (_) => 0}));
      // Sunrise 08:02, sunset 16:52; half an hour of twilight counts as day.
      WeatherIcon iconAt(int localHour) => f.at(DateTime.utc(2026, 12, 5, localHour - 1))!.top.sky.icon;
      expect(iconAt(6), WeatherIcon.clearNight);
      expect(iconAt(7), WeatherIcon.clearNight);
      expect(iconAt(8), WeatherIcon.clearDay);
      expect(iconAt(12), WeatherIcon.clearDay);
      expect(iconAt(17), WeatherIcon.clearDay);
      expect(iconAt(18), WeatherIcon.clearNight);
    });

    test('follows the time zone of the place, not of the phone', () {
      // Hokkaido: UTC+9.
      final f = parse(openMeteoAnswer(utcOffsetSeconds: 9 * 3600));
      expect(f.base.first.time, DateTime.utc(2026, 12, 3, 15));
      final now = f.at(DateTime.utc(2026, 12, 4, 23, 30))!; // 08:30 on the 5th there
      expect(now.day.day, 20261205);
      expect(now.stripTop.first.time, DateTime.utc(2026, 12, 4, 23));
    });

    test('missing values stay unknown instead of failing', () {
      final answer = openMeteoAnswer(
        both: {
          'temperature_2m': (h) => h == 32 ? null : -4.0,
          'snow_depth': (_) => null,
          'visibility': (_) => null,
          'freezing_level_height': (_) => null,
        },
        sun: false,
      );
      for (final loc in answer) {
        (loc['hourly'] as Map).remove('cloud_cover_low');
      }
      final now = parse(answer).at(hourAt(32))!;
      expect(now.top.tempC, isNull);
      expect(now.top.feelsLikeC, isNull);
      expect(now.snowDepthM, isNull);
      expect(now.freezingLevelM, isNull);
      expect(now.top.lowCloudPct, isNull);
      expect(now.day.sunset, isNull);
      expect(now.top.night, isFalse);
    });

    test('accepts a single location for both elevations', () {
      final f = parse(openMeteoAnswer().first);
      expect(f.at(hourAt(32))!.top.tempC, -3);
    });

    test('rejects what is not a forecast', () {
      expect(() => parse({'error': true, 'reason': 'Daily API request limit exceeded. Please try again tomorrow.'}),
          throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('Daily API request limit'))));
      expect(() => parse(<Object>[]), throwsFormatException);
      expect(() => parse('nope'), throwsFormatException);
      expect(() => parse([<String, Object>{}]), throwsFormatException);
      expect(() => parse([{'hourly': {'time': <String>[]}}]), throwsFormatException);
      expect(() => parse([{'hourly': {'time': ['yesterday']}}]), throwsFormatException);
    });
  });

  group('saved Open-Meteo answer', () {
    final file = File('test/fixtures/open_meteo_forecast.json');

    test('parses', () {
      final saved = jsonDecode(file.readAsStringSync()) as Map;
      final request = Uri.parse(saved['request'] as String);
      final fetched = DateTime.parse(saved['fetched'] as String);
      final p = WeatherPlace(
        lat: double.parse(request.queryParameters['latitude']!.split(',').first),
        lon: double.parse(request.queryParameters['longitude']!.split(',').first),
        baseElevationM: double.parse(request.queryParameters['elevation']!.split(',').first),
        topElevationM: double.parse(request.queryParameters['elevation']!.split(',').last),
      );
      // The fixture was fetched with exactly the request the app builds.
      expect(openMeteoUri(p).toString(), request.toString());

      final f = MountainForecast.fromOpenMeteo(saved['response'], p);
      expect(f.base.length, 96);
      expect(f.top.length, 96);
      expect(f.days.length, 4);
      final now = f.at(fetched)!;
      for (final h in [now.base, now.top]) {
        expect(h.tempC, isNotNull);
        expect(h.windKmh, isNotNull);
        expect(h.windDirDeg, inInclusiveRange(0, 360));
        expect(h.code, isNotNull);
        expect(h.sky.icon, isNot(WeatherIcon.unknown));
        expect(h.cloudPct, inInclusiveRange(0, 100));
        expect(h.seeing, isNotNull);
      }
      // Downscaling: the top is colder than the base.
      expect(now.top.tempC! < now.base.tempC!, isTrue);
      expect(now.freshSnowTopCm, isNotNull);
      expect(now.expectedSnowTopCm, isNotNull);
      expect(now.freezingLevelM, isNotNull);
      expect(now.day.sunrise, isNotNull);
      expect(now.day.sunset!.isAfter(now.day.sunrise!), isTrue);
      expect(now.day.uvIndexMax, isNotNull);
      expect(now.stripTop.length, 10);
      expect(f.localTime(now.stripTop.first.time).hour, 8);
      expect(f.localTime(now.stripTop.last.time).hour, 17);
    });
  }, skip: File('test/fixtures/open_meteo_forecast.json').existsSync() ? null : 'no saved answer');

  group('units', () {
    const m = WeatherUnits.metric();
    const i = WeatherUnits.imperial();

    test('metric', () {
      expect(m.temp(-12.4), '-12°');
      expect(m.temp(-0.3), '0°');
      expect(m.temp(3.5), '4°');
      expect(m.temp(null), '--');
      expect(m.wind(44.6), '45');
      expect(m.windUnit, 'km/h');
      expect(m.snow(0), '0');
      expect(m.snow(0.3), '<1');
      expect(m.snow(11.6), '12');
      expect(m.snowUnit, 'cm');
      expect(m.height(1837), '1,850');
      expect(m.elevation(3195), '3,195');
      expect(m.snowDepth(1.234), '123 cm');
      expect(m.visibility(640), '650 m');
      expect(m.visibility(4200), '4 km');
      expect(m.visibility(24140), '20+ km');
      expect(m.percent(84.6), '85%');
      expect(m.uv(1.6), '2');
      expect(m.clock(DateTime.utc(2026, 12, 5, 8, 2)), '08:02');
      expect(m.seeing(Seeing.flatLight), 'Flat light');
    });

    test('compass', () {
      expect(m.compass(0), 'N');
      expect(m.compass(350), 'N');
      expect(m.compass(44), 'NE');
      expect(m.compass(225), 'SW');
      expect(m.compass(310), 'NW');
      expect(m.compass(360), 'N');
      expect(m.compass(null), '');
    });

    test('spoken forms have no symbols', () {
      expect(m.spokenTemp(-12.4), 'minus 12 degrees');
      expect(m.spokenTemp(1), '1 degree');
      expect(m.spokenWind(44.6, 310), '45 kilometres per hour from the north-west');
      expect(m.spokenSnow(0.3), 'under 1 centimetre');
      expect(m.spokenSnow(1), '1 centimetre');
      expect(m.spokenSnow(12), '12 centimetres');
      expect(m.spokenHeight(3200), '3,200 metres');
    });

    test('imperial is the same code path with other numbers', () {
      expect(i.temp(-10), '14°');
      expect(i.tempUnit, '°F');
      expect(i.wind(80), '50');
      expect(i.windUnit, 'mph');
      expect(i.snow(25.4), '10');
      expect(i.snowUnit, 'in');
      expect(i.height(3048), '10,000');
      expect(i.heightUnit, 'ft');
      expect(i.snowDepth(1.27), '50 in');
      expect(i.visibility(8046), '5 mi');
      expect(i.spokenTemp(-40), 'minus 40 degrees');
    });
  });
}

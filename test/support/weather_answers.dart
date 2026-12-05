import 'dart:math' as math;

/// One hourly variable as a function of the hour index (0 = 00:00 local on
/// the first day of the answer).
typedef Series = num? Function(int h);

/// An answer in the shape Open-Meteo's `/v1/forecast` gives for two locations
/// (base first, then top), with every value under the test's control.
///
/// Calm, cold and clear unless a series says otherwise. [both] sets a variable
/// for the two locations, [base] and [top] for one.
List<Map<String, Object?>> openMeteoAnswer({
  String firstDay = '2026-12-04',
  int days = 4,
  int utcOffsetSeconds = 3600,
  Map<String, Series> both = const {},
  Map<String, Series> base = const {},
  Map<String, Series> top = const {},
  bool sun = true,
}) {
  final start = DateTime.parse('${firstDay}T00:00:00Z');
  String two(int v) => v.toString().padLeft(2, '0');
  String date(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';
  final hours = [for (int h = 0; h < days * 24; h++) start.add(Duration(hours: h))];
  final dayList = [for (int d = 0; d < days; d++) date(start.add(Duration(days: d)))];

  Map<String, Object?> location(double elevation, double temp, Map<String, Series> own) {
    final series = <String, Series>{
      'temperature_2m': (_) => temp,
      'precipitation': (_) => 0.0,
      'snowfall': (_) => 0.0,
      'snow_depth': (_) => 1.2,
      'weather_code': (_) => 1,
      'cloud_cover': (_) => 20,
      'cloud_cover_low': (_) => 5,
      'visibility': (_) => 24140.0,
      'wind_speed_10m': (_) => 8.0,
      'wind_direction_10m': (_) => 300,
      'wind_gusts_10m': (_) => 20.0,
      'freezing_level_height': (_) => 1100.0,
      'wind_speed_700hPa': (_) => 30.0,
      'wind_direction_700hPa': (_) => 290,
      'wind_speed_600hPa': (_) => 50.0,
      'wind_direction_600hPa': (_) => 310,
      ...both,
      ...own,
    };
    return {
      'latitude': 45.34,
      'longitude': 6.58,
      'generationtime_ms': 0.4,
      'utc_offset_seconds': utcOffsetSeconds,
      'timezone': 'Europe/Paris',
      'timezone_abbreviation': 'GMT+1',
      'elevation': elevation,
      'hourly_units': {'time': 'iso8601', 'temperature_2m': '°C', 'snowfall': 'cm', 'wind_speed_10m': 'km/h'},
      'hourly': {
        'time': [for (final t in hours) '${date(t)}T${two(t.hour)}:00'],
        for (final e in series.entries) e.key: [for (int h = 0; h < hours.length; h++) e.value(h)],
      },
      'daily_units': {'time': 'iso8601', 'sunrise': 'iso8601', 'sunset': 'iso8601', 'uv_index_max': ''},
      'daily': {
        'time': dayList,
        if (sun) 'sunrise': [for (final d in dayList) '${d}T08:02'],
        if (sun) 'sunset': [for (final d in dayList) '${d}T16:52'],
        if (sun) 'uv_index_max': [for (int d = 0; d < days; d++) 1.6 + d * 0.3],
      },
    };
  }

  return [
    location(1450, -3, base),
    {...location(3200, -11, top), 'location_id': 1},
  ];
}

double _round1(double v) => (v * 10).roundToDouble() / 10;

/// A storm that ends on the morning of the second day (2026-12-05): snow from
/// the afternoon before until about 10:00, then it clears; day three is blue.
List<Map<String, Object?>> powderMorningAnswer() {
  double snow(int h) => h < 14 || h > 34 ? 0 : _round1(2.4 * math.sin(math.pi * (h - 14) / 20));
  double diurnal(int h) => 2.5 * math.sin((h % 24 - 9) / 24 * 2 * math.pi);
  int code(int h) {
    if (snow(h) > 1.5) return 73;
    if (snow(h) > 0) return 71;
    if (h < 37) return 3;
    if (h < 40) return 2;
    return h < 48 ? 1 : 0;
  }

  return openMeteoAnswer(
    both: {
      'snowfall': snow,
      'precipitation': (h) => _round1(snow(h) / 0.7),
      'weather_code': code,
      'cloud_cover': (h) => h <= 36 ? 100 : (h < 40 ? 60 : (h < 48 ? 25 : 5)),
      'cloud_cover_low': (h) => h <= 35 ? 90 : (h < 40 ? 30 : 0),
      'visibility': (h) => snow(h) > 1.5 ? 900.0 : (snow(h) > 0 ? 3200.0 : 24140.0),
      'wind_speed_10m': (h) => _round1(14 - h * 0.15),
      'wind_direction_10m': (_) => 305,
      'wind_gusts_10m': (h) => _round1(math.max(18, 62 - h * 0.9)),
      'freezing_level_height': (h) => 900.0 + 5 * h,
      'snow_depth': (h) => _round1(1.1 + 0.012 * math.min(h, 34)),
      'wind_speed_700hPa': (h) => _round1(math.max(14, 44 - h * 0.55)),
      'wind_direction_700hPa': (_) => 310,
      'wind_speed_600hPa': (h) => _round1(math.max(18, 58 - h * 0.7)),
      'wind_direction_600hPa': (_) => 320,
    },
    base: {'temperature_2m': (h) => _round1(-4.5 + diurnal(h))},
    top: {'temperature_2m': (h) => _round1(-13 + 0.6 * diurnal(h))},
  );
}

/// A warm front on 2026-12-05: rain in the village, snow and a gale at the top.
List<Map<String, Object?>> warmFrontAnswer() {
  bool wet(int h) => h >= 28 && h <= 44;
  return openMeteoAnswer(
    both: {
      'precipitation': (h) => wet(h) ? 2.1 : 0.0,
      'weather_code': (h) => wet(h) ? 63 : 3,
      'cloud_cover': (_) => 100,
      'cloud_cover_low': (_) => 95,
      'visibility': (h) => wet(h) ? 600.0 : 9000.0,
      'wind_speed_10m': (_) => 24.0,
      'wind_direction_10m': (_) => 215,
      'wind_gusts_10m': (h) => _round1(70 + 10 * math.sin(h / 4)),
      'freezing_level_height': (_) => 2250.0,
      'snow_depth': (_) => 0.85,
      'wind_speed_700hPa': (h) => _round1(66 + 6 * math.sin(h / 5)),
      'wind_direction_700hPa': (_) => 225,
      'wind_speed_600hPa': (h) => _round1(88 + 6 * math.sin(h / 5)),
      'wind_direction_600hPa': (_) => 230,
    },
    base: {'temperature_2m': (_) => 4.6},
    top: {'temperature_2m': (_) => -5.2},
  );
}

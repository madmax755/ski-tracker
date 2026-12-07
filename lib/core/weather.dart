/// Mountain weather: the model the conditions card shows, the Open-Meteo
/// request that feeds it and the parsing of its answer (pure Dart).
library;

import 'dart:math' as math;

import 'format.dart';
import 'geo.dart';

/// Where a forecast is for: one point and the two elevations skiers care about.
class WeatherPlace {
  final double lat;
  final double lon;
  final double baseElevationM;
  final double topElevationM;

  const WeatherPlace({required this.lat, required this.lon, required this.baseElevationM, required this.topElevationM});

  /// Middle of the Three Valleys: Meribel village up to the Cime Caron.
  static const threeValleys = WeatherPlace(lat: 45.33, lon: 6.58, baseElevationM: 1450, topElevationM: 3200);

  /// What is actually sent to the weather provider: about 1 km of position
  /// (two decimals) and 50 m of height. Finer would tell a third party more
  /// about where the phone is than a forecast model can use.
  WeatherPlace rounded() {
    double r2(double v) => (v * 100).roundToDouble() / 100;
    double r50(double v) => (v / 50).roundToDouble() * 50;
    final a = r50(baseElevationM), b = r50(topElevationM);
    return WeatherPlace(lat: r2(lat), lon: r2(lon), baseElevationM: math.min(a, b), topElevationM: math.max(a, b));
  }

  double distanceKmTo(WeatherPlace other) => haversine(lat, lon, other.lat, other.lon) / 1000;

  WeatherPlace at(double lat, double lon) =>
      WeatherPlace(lat: lat, lon: lon, baseElevationM: baseElevationM, topElevationM: topElevationM);

  Map<String, Object?> toJson() => {'lat': lat, 'lon': lon, 'base': baseElevationM, 'top': topElevationM};

  static WeatherPlace? fromJson(Object? j) {
    if (j is! Map) return null;
    final lat = j['lat'], lon = j['lon'], base = j['base'], top = j['top'];
    if (lat is! num || lon is! num || base is! num || top is! num) return null;
    return WeatherPlace(
        lat: lat.toDouble(), lon: lon.toDouble(), baseElevationM: base.toDouble(), topElevationM: top.toDouble());
  }

  @override
  bool operator ==(Object other) =>
      other is WeatherPlace &&
      other.lat == lat &&
      other.lon == lon &&
      other.baseElevationM == baseElevationM &&
      other.topElevationM == topElevationM;

  @override
  int get hashCode => Object.hash(lat, lon, baseElevationM, topElevationM);

  @override
  String toString() => 'WeatherPlace($lat, $lon, $baseElevationM-$topElevationM m)';
}

/// Names of the pictures a sky can be shown with; the UI maps them to icons.
enum WeatherIcon { clearDay, clearNight, partlyCloudyDay, partlyCloudyNight, cloudy, fog, drizzle, rain, sleet, snow, heavySnow, thunder, unknown }

/// A WMO weather code as a plain word and a picture.
class Sky {
  final String word;
  final WeatherIcon icon;
  const Sky(this.word, this.icon);

  /// Rain, snow or anything else falling.
  bool get isPrecipitation => const {
        WeatherIcon.drizzle,
        WeatherIcon.rain,
        WeatherIcon.sleet,
        WeatherIcon.snow,
        WeatherIcon.heavySnow,
        WeatherIcon.thunder
      }.contains(icon);

  bool get isSnow => icon == WeatherIcon.snow || icon == WeatherIcon.heavySnow;
}

/// Plain word and icon for a WMO weather interpretation code (the `weather_code`
/// of Open-Meteo: 0 clear, 1-3 cloud, 45/48 fog, 5x drizzle, 6x rain, 7x snow,
/// 8x showers, 9x thunder).
Sky describeWeatherCode(int? code, {bool night = false}) {
  switch (code) {
    case 0:
      return night ? const Sky('Clear', WeatherIcon.clearNight) : const Sky('Sunny', WeatherIcon.clearDay);
    case 1:
      return night ? const Sky('Mostly clear', WeatherIcon.clearNight) : const Sky('Mostly sunny', WeatherIcon.clearDay);
    case 2:
      return Sky('Partly cloudy', night ? WeatherIcon.partlyCloudyNight : WeatherIcon.partlyCloudyDay);
    case 3:
      return const Sky('Overcast', WeatherIcon.cloudy);
    case 45 || 48:
      return const Sky('Fog', WeatherIcon.fog);
    case 51 || 53 || 55:
      return const Sky('Drizzle', WeatherIcon.drizzle);
    case 56 || 57:
      return const Sky('Freezing drizzle', WeatherIcon.sleet);
    case 61:
      return const Sky('Light rain', WeatherIcon.rain);
    case 63:
      return const Sky('Rain', WeatherIcon.rain);
    case 65:
      return const Sky('Heavy rain', WeatherIcon.rain);
    case 66 || 67:
      return const Sky('Freezing rain', WeatherIcon.sleet);
    case 71:
      return const Sky('Light snow', WeatherIcon.snow);
    case 73:
      return const Sky('Snow', WeatherIcon.snow);
    case 75:
      return const Sky('Heavy snow', WeatherIcon.heavySnow);
    case 77:
      return const Sky('Snow grains', WeatherIcon.snow);
    case 80 || 81:
      return const Sky('Rain showers', WeatherIcon.rain);
    case 82:
      return const Sky('Heavy showers', WeatherIcon.rain);
    case 85:
      return const Sky('Snow showers', WeatherIcon.snow);
    case 86:
      return const Sky('Heavy snow showers', WeatherIcon.heavySnow);
    case 95:
      return const Sky('Thunderstorm', WeatherIcon.thunder);
    case 96 || 99:
      return const Sky('Thunderstorm, hail', WeatherIcon.thunder);
    default:
      return const Sky('No data', WeatherIcon.unknown);
  }
}

/// Above this it falls as rain, at or below [_snowBelowC] as snow; in between
/// the forecast's own answer is kept.
const double _rainAboveC = 2.0;
const double _snowBelowC = 0.0;

const Duration _twilight = Duration(minutes: 30);

/// Centimetres of fresh snow per millimetre of water: the ratio Open-Meteo
/// itself uses for its `snowfall`.
const double _snowCmPerMm = 0.7;

/// The weather code as it applies at an elevation where it is [tempC].
///
/// A forecast grid cell has one code for its own (averaged) height. In the
/// mountains the same precipitation is rain in the village and snow at the top
/// lift, so the phase is re-decided from the temperature at each elevation.
int? weatherCodeAt(int? code, double? tempC) {
  if (code == null || tempC == null) return code;
  if (tempC <= _snowBelowC) {
    return const {51: 71, 53: 71, 55: 73, 61: 71, 63: 73, 65: 75, 80: 85, 81: 85, 82: 86}[code] ?? code;
  }
  if (tempC >= _rainAboveC) {
    return const {71: 61, 73: 63, 75: 65, 77: 61, 85: 80, 86: 81}[code] ?? code;
  }
  return code;
}

/// Snow (cm) falling in one hour at an elevation where it is [tempC], from the
/// grid cell's [snowCm] and total [precipMm]. Same reasoning as [weatherCodeAt].
double? snowfallAt({double? snowCm, double? precipMm, double? tempC}) {
  if (tempC == null) return snowCm;
  if (tempC >= _rainAboveC) return snowCm == null && precipMm == null ? null : 0;
  if (tempC <= _snowBelowC && (snowCm ?? 0) <= 0 && (precipMm ?? 0) > 0) return precipMm! * _snowCmPerMm;
  return snowCm;
}

/// Wind chill in °C (the Environment Canada / US NWS formula). Outside its
/// range (warmer than 10 °C or nearly calm) the air temperature is returned.
double windChillC(double tempC, double windKmh) {
  if (tempC > 10 || windKmh < 4.8) return tempC;
  final v = math.pow(windKmh, 0.16).toDouble();
  return math.min(tempC, 13.12 + 0.6215 * tempC - 11.37 * v + 0.3965 * tempC * v);
}

/// Pressure levels Open-Meteo offers that sit at ski-area heights, with their
/// height in the standard atmosphere (m).
const Map<int, int> _pressureLevelHeights = {925: 800, 900: 1000, 850: 1500, 800: 1900, 700: 3000, 600: 4200, 500: 5600};

/// The one or two pressure levels (hPa) that bracket [elevationM].
///
/// The forecast's "10 m wind" belongs to smoothed model terrain and is far too
/// gentle for a ridge, so the wind at the top is read from the free air at
/// summit height instead, the way mountain forecasts do.
List<int> pressureLevelsFor(double elevationM) {
  final levels = _pressureLevelHeights.entries.toList(); // low to high
  if (elevationM <= levels.first.value) return [levels.first.key];
  if (elevationM >= levels.last.value) return [levels.last.key];
  for (int i = 0; i < levels.length - 1; i++) {
    if (elevationM <= levels[i + 1].value) return [levels[i].key, levels[i + 1].key];
  }
  return [levels.last.key];
}

/// The Open-Meteo forecast request for [place] (already rounded). Two
/// locations with the same coordinates and different `elevation` make the
/// service downscale temperature to the base and to the top. It also answers
/// each from the nearby grid cell closest to that height, so the two answers
/// can differ in more than temperature (snow depth, cloud, sunrise by a minute).
Uri openMeteoUri(WeatherPlace place) {
  final hourly = [
    'temperature_2m',
    'precipitation',
    'snowfall',
    'snow_depth',
    'weather_code',
    'cloud_cover',
    'cloud_cover_low',
    'visibility',
    'wind_speed_10m',
    'wind_direction_10m',
    'wind_gusts_10m',
    'freezing_level_height',
    for (final l in pressureLevelsFor(place.topElevationM)) ...['wind_speed_${l}hPa', 'wind_direction_${l}hPa'],
  ];
  String n(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();
  return Uri.https('api.open-meteo.com', '/v1/forecast', {
    'latitude': '${place.lat},${place.lat}',
    'longitude': '${place.lon},${place.lon}',
    'elevation': '${n(place.baseElevationM)},${n(place.topElevationM)}',
    'hourly': hourly.join(','),
    'daily': 'sunrise,sunset,uv_index_max',
    // Yesterday for "fresh snow in the last 24 h"; three days ahead so a
    // forecast cached in the evening still covers the whole next ski day.
    'past_days': '1',
    'forecast_days': '3',
    'timezone': 'auto',
    'wind_speed_unit': 'kmh',
  });
}

/// How well you can see on the hill.
enum Seeing { good, flatLight, poor }

/// Conditions at one elevation for one hour.
class HourConditions {
  /// The hour as an instant (UTC).
  final DateTime time;
  final double? tempC;
  final double? windKmh;
  final double? gustKmh;

  /// Direction the wind comes from, degrees clockwise from north.
  final double? windDirDeg;

  /// Snow that fell in the hour ending at [time], cm.
  final double? snowfallCm;
  final double? cloudPct;
  final double? lowCloudPct;
  final double? visibilityM;

  /// WMO code as it applies at this elevation.
  final int? code;
  final bool night;

  const HourConditions({
    required this.time,
    this.tempC,
    this.windKmh,
    this.gustKmh,
    this.windDirDeg,
    this.snowfallCm,
    this.cloudPct,
    this.lowCloudPct,
    this.visibilityM,
    this.code,
    this.night = false,
  });

  double? get feelsLikeC => tempC == null ? null : windChillC(tempC!, windKmh ?? 0);

  Sky get sky => describeWeatherCode(code, night: night);

  Seeing? get seeing {
    if (code == null && cloudPct == null && visibilityM == null) return null;
    final vis = visibilityM;
    if (code == 45 || code == 48 || code == 75 || code == 86 || (vis != null && vis < 1000)) return Seeing.poor;
    if (sky.isPrecipitation || (cloudPct ?? 0) >= 80 || (lowCloudPct ?? 0) >= 60 || (vis != null && vis < 5000)) {
      return Seeing.flatLight;
    }
    return Seeing.good;
  }
}

/// Sun times of one local calendar day.
class DaySun {
  /// Local calendar day as yyyymmdd.
  final int day;
  final DateTime? sunrise;
  final DateTime? sunset;
  final double? uvIndexMax;
  const DaySun({required this.day, this.sunrise, this.sunset, this.uvIndexMax});
}

/// Everything the conditions card shows for one moment.
class MountainConditions {
  final WeatherPlace place;
  final HourConditions base;
  final HourConditions top;

  /// Snow in the 24 hours before and after now, cm; null when the forecast
  /// does not span that window.
  final double? freshSnowTopCm;
  final double? freshSnowBaseCm;
  final double? expectedSnowTopCm;
  final double? expectedSnowBaseCm;

  /// Snow on the ground in the forecast model's grid cell, m. Coarse.
  final double? snowDepthM;

  /// Height of the 0 °C level above sea level, m.
  final double? freezingLevelM;

  /// The ski day the strip and the sun times are for: today until the lifts
  /// close, tomorrow after that.
  final DaySun day;
  final bool dayIsTomorrow;

  /// 08:00 to 17:00 of [day] at each elevation, hour by hour.
  final List<HourConditions> stripTop;
  final List<HourConditions> stripBase;

  const MountainConditions({
    required this.place,
    required this.base,
    required this.top,
    required this.freshSnowTopCm,
    required this.freshSnowBaseCm,
    required this.expectedSnowTopCm,
    required this.expectedSnowBaseCm,
    required this.snowDepthM,
    required this.freezingLevelM,
    required this.day,
    required this.dayIsTomorrow,
    required this.stripTop,
    required this.stripBase,
  });
}

/// A parsed forecast for the base and the top of a ski area.
class MountainForecast {
  static const firstStripHour = 8;
  static const lastStripHour = 17;

  final WeatherPlace place;

  /// Offset of the ski area's local time from UTC.
  final Duration utcOffset;

  /// Hour by hour, same length and times for both elevations.
  final List<HourConditions> base;
  final List<HourConditions> top;
  final List<double?> _snowDepthM;
  final List<double?> _freezingLevelM;
  final List<DaySun> days;

  MountainForecast._(this.place, this.utcOffset, this.base, this.top, this._snowDepthM, this._freezingLevelM, this.days);

  /// The ski area's wall-clock time for an instant, as a UTC-flagged
  /// [DateTime] (read its fields, do not convert it).
  DateTime localTime(DateTime instant) => instant.toUtc().add(utcOffset);

  int? _indexAt(DateTime now) {
    if (base.isEmpty) return null;
    final minutes = now.toUtc().difference(base.first.time).inMinutes;
    final i = ((minutes + 30) / 60).floor();
    if (minutes < -30 || i >= base.length) return null;
    return i;
  }

  /// Whether the forecast has an hour for [now].
  bool covers(DateTime now) => _indexAt(now) != null;

  /// Conditions at [now], or null when the forecast does not reach that far.
  MountainConditions? at(DateTime now) {
    final i = _indexAt(now);
    if (i == null) return null;
    final local = localTime(now);
    final tomorrow = local.hour >= lastStripHour;
    final dayStart = DateTime.utc(local.year, local.month, local.day + (tomorrow ? 1 : 0));
    final key = dayStart.year * 10000 + dayStart.month * 100 + dayStart.day;
    final sun = days.where((d) => d.day == key).firstOrNull ?? DaySun(day: key);

    final from = dayStart.add(const Duration(hours: firstStripHour)).subtract(utcOffset);
    final to = dayStart.add(const Duration(hours: lastStripHour)).subtract(utcOffset);
    bool inStrip(HourConditions h) => !h.time.isBefore(from) && !h.time.isAfter(to);

    double? snowSum(List<HourConditions> hours, int first, int last) {
      if (first < 0 || last >= hours.length) return null;
      double sum = 0;
      for (int k = first; k <= last; k++) {
        final s = hours[k].snowfallCm;
        if (s == null) return null;
        sum += s;
      }
      return sum;
    }

    return MountainConditions(
      place: place,
      base: base[i],
      top: top[i],
      // An hour's value is the snow of the hour ending then.
      freshSnowTopCm: snowSum(top, i - 23, i),
      freshSnowBaseCm: snowSum(base, i - 23, i),
      expectedSnowTopCm: snowSum(top, i + 1, i + 24),
      expectedSnowBaseCm: snowSum(base, i + 1, i + 24),
      snowDepthM: _snowDepthM[i],
      freezingLevelM: _freezingLevelM[i],
      day: sun,
      dayIsTomorrow: tomorrow,
      stripTop: top.where(inStrip).toList(),
      stripBase: base.where(inStrip).toList(),
    );
  }

  /// Parse a decoded Open-Meteo `/v1/forecast` answer to [openMeteoUri].
  ///
  /// Throws [FormatException] when it is not a usable forecast. Single missing
  /// values (the API sends null) just stay unknown.
  factory MountainForecast.fromOpenMeteo(Object? json, WeatherPlace place) {
    if (json is Map && json['error'] == true) {
      throw FormatException('Open-Meteo: ${json['reason']}');
    }
    // Two locations come back as a list; one (or two it considers equal) as a
    // single object.
    final List<Object?> locations = json is List ? json : [json];
    if (locations.isEmpty || locations.first is! Map) throw const FormatException('Not an Open-Meteo forecast');
    final baseLoc = locations.first as Map;
    final topLoc = (locations.length > 1 && locations[1] is Map ? locations[1] : locations.first) as Map;
    final baseHourly = baseLoc['hourly'], topHourly = topLoc['hourly'];
    if (baseHourly is! Map || topHourly is! Map) throw const FormatException('Forecast without hourly data');
    final times = baseHourly['time'];
    if (times is! List || times.isEmpty) throw const FormatException('Forecast without times');
    final offsetS = baseLoc['utc_offset_seconds'];
    final offset = Duration(seconds: offsetS is num ? offsetS.round() : 0);

    // Times are the place's wall clock without a zone ("2026-12-05T08:00").
    DateTime? instant(Object? t) {
      if (t is! String) return null;
      final wall = DateTime.tryParse('${t}Z');
      return wall?.subtract(offset);
    }

    final days = <DaySun>[];
    final daily = baseLoc['daily'];
    if (daily is Map && daily['time'] is List) {
      final dayTimes = daily['time'] as List;
      for (int d = 0; d < dayTimes.length; d++) {
        final date = DateTime.tryParse('${dayTimes[d]}');
        if (date == null) continue;
        days.add(DaySun(
          day: date.year * 10000 + date.month * 100 + date.day,
          sunrise: instant(_at(daily['sunrise'], d)),
          sunset: instant(_at(daily['sunset'], d)),
          uvIndexMax: _num(daily['uv_index_max'], d),
        ));
      }
    }
    bool isNight(DateTime t) {
      final wall = t.add(offset);
      final key = wall.year * 10000 + wall.month * 100 + wall.day;
      final d = days.where((d) => d.day == key).firstOrNull;
      final rise = d?.sunrise, set = d?.sunset;
      if (rise == null || set == null) return false;
      // Twilight still counts as day: at 17:00 with the sun just down the sky
      // is light and a moon icon would look wrong.
      return t.isBefore(rise.subtract(_twilight)) || t.isAfter(set.add(_twilight));
    }

    final levels = pressureLevelsFor(place.topElevationM);
    final base = <HourConditions>[], top = <HourConditions>[];
    final depth = <double?>[], freezing = <double?>[];
    for (int i = 0; i < times.length; i++) {
      final t = instant(times[i]);
      if (t == null) throw FormatException('Bad forecast time ${times[i]}');
      final night = isNight(t);
      final surfaceWind = _num(topHourly['wind_speed_10m'], i);
      final surfaceDir = _num(topHourly['wind_direction_10m'], i);
      final gust = _num(topHourly['wind_gusts_10m'], i);
      final free = _freeAirWind(topHourly, i, levels, place.topElevationM);
      final topWind = free?.speed ?? surfaceWind;
      HourConditions hour(Map h, {required double? wind, required double? dir, required double? gust}) {
        final temp = _num(h['temperature_2m'], i);
        return HourConditions(
          time: t,
          tempC: temp,
          windKmh: wind,
          windDirDeg: dir,
          gustKmh: gust,
          snowfallCm: snowfallAt(snowCm: _num(h['snowfall'], i), precipMm: _num(h['precipitation'], i), tempC: temp),
          cloudPct: _num(h['cloud_cover'], i),
          lowCloudPct: _num(h['cloud_cover_low'], i),
          visibilityM: _num(h['visibility'], i),
          code: weatherCodeAt(_num(h['weather_code'], i)?.round(), temp),
          night: night,
        );
      }

      base.add(hour(baseHourly,
          wind: _num(baseHourly['wind_speed_10m'], i),
          dir: _num(baseHourly['wind_direction_10m'], i),
          gust: _num(baseHourly['wind_gusts_10m'], i)));
      top.add(hour(topHourly,
          wind: topWind,
          dir: free?.direction ?? surfaceDir,
          // Surface gusts weaker than the mean wind aloft say nothing about the top.
          gust: gust != null && topWind != null && gust > topWind ? gust : null));
      depth.add(_num(topHourly['snow_depth'], i) ?? _num(baseHourly['snow_depth'], i));
      freezing.add(_num(topHourly['freezing_level_height'], i) ?? _num(baseHourly['freezing_level_height'], i));
    }
    return MountainForecast._(place, offset, base, top, depth, freezing, days);
  }
}

Object? _at(Object? list, int i) => list is List && i < list.length ? list[i] : null;

double? _num(Object? list, int i) {
  final v = _at(list, i);
  return v is num && v.isFinite ? v.toDouble() : null;
}

/// Wind at [elevationM] from the pressure levels around it: speed interpolated
/// by height, direction from the interpolated wind vector.
({double speed, double direction})? _freeAirWind(Map hourly, int i, List<int> levels, double elevationM) {
  final found = <({double height, double speed, double direction})>[];
  for (final l in levels) {
    final s = _num(hourly['wind_speed_${l}hPa'], i), d = _num(hourly['wind_direction_${l}hPa'], i);
    if (s != null && d != null) found.add((height: _pressureLevelHeights[l]!.toDouble(), speed: s, direction: d));
  }
  if (found.isEmpty) return null;
  if (found.length == 1) return (speed: found.first.speed, direction: found.first.direction);
  final lo = found.first, hi = found.last;
  final f = ((elevationM - lo.height) / (hi.height - lo.height)).clamp(0.0, 1.0);
  const rad = math.pi / 180;
  final u = (1 - f) * lo.speed * math.sin(lo.direction * rad) + f * hi.speed * math.sin(hi.direction * rad);
  final v = (1 - f) * lo.speed * math.cos(lo.direction * rad) + f * hi.speed * math.cos(hi.direction * rad);
  final direction = u.abs() < 1e-9 && v.abs() < 1e-9 ? (f < 0.5 ? lo.direction : hi.direction) : (math.atan2(u, v) / rad + 360) % 360;
  return (speed: (1 - f) * lo.speed + f * hi.speed, direction: direction);
}

/// All number and unit formatting of the conditions card, so another unit
/// system is a change in one place.
class WeatherUnits {
  final bool imperial;
  const WeatherUnits.metric() : imperial = false;
  const WeatherUnits.imperial() : imperial = true;

  static const _missing = '--';

  String get tempUnit => imperial ? '°F' : '°C';
  String get windUnit => imperial ? 'mph' : 'km/h';
  String get snowUnit => imperial ? 'in' : 'cm';
  String get heightUnit => imperial ? 'ft' : 'm';

  /// "-12°". A plain hyphen: the typographic minus is missing in some fonts.
  String temp(double? c) {
    if (c == null) return _missing;
    final v = (imperial ? c * 9 / 5 + 32 : c).round();
    return '${v == 0 ? 0 : v}°';
  }

  String wind(double? kmh) => kmh == null ? _missing : '${(imperial ? kmh / 1.609344 : kmh).round()}';

  /// Whole units; "<1" for a dusting that would round to nothing.
  String snow(double? cm) {
    if (cm == null) return _missing;
    final v = imperial ? cm / 2.54 : cm;
    if (v < 0.05) return '0';
    if (v < 1) return '<1';
    return '${v.round()}';
  }

  /// Rounded to 50 (m) or 100 (ft): a freezing level is not known better.
  /// "1,850", as every height in the app.
  String height(double? m) {
    if (m == null) return _missing;
    final v = imperial ? (m * 3.28084 / 100).round() * 100 : (m / 50).round() * 50;
    return groupThousands(v);
  }

  /// An exact elevation, e.g. of the top station.
  String elevation(double m) => groupThousands((imperial ? m * 3.28084 : m).round());

  String snowDepth(double? m) {
    if (m == null) return _missing;
    return imperial ? '${(m * 39.3701).round()} in' : '${(m * 100).round()} cm';
  }

  String visibility(double? m) {
    if (m == null) return _missing;
    if (imperial) {
      final mi = m / 1609.344;
      return mi >= 10 ? '10+ mi' : (mi < 1 ? '${mi.toStringAsFixed(1)} mi' : '${mi.round()} mi');
    }
    if (m < 1000) return '${(m / 50).round() * 50} m';
    return m >= 20000 ? '20+ km' : '${(m / 1000).round()} km';
  }

  String percent(double? p) => p == null ? _missing : '${p.round()}%';

  String uv(double? index) => index == null ? _missing : '${index.round()}';

  /// "16:52" from a wall-clock time (see [MountainForecast.localTime]).
  String clock(DateTime? wall) =>
      wall == null ? _missing : '${wall.hour.toString().padLeft(2, '0')}:${wall.minute.toString().padLeft(2, '0')}';

  static const _points = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
  static const _pointWords = ['north', 'north-east', 'east', 'south-east', 'south', 'south-west', 'west', 'north-west'];

  /// "NW" for the direction a wind comes from.
  String compass(double? deg) => deg == null ? '' : _points[_octant(deg)];

  static int _octant(double deg) => (((deg % 360) + 360) % 360 / 45).round() % 8;

  String seeing(Seeing? s) => switch (s) {
        Seeing.good => 'Good',
        Seeing.flatLight => 'Flat light',
        Seeing.poor => 'Poor',
        null => _missing,
      };

  // Spoken forms for screen readers: no symbols, units in words.

  String spokenTemp(double? c) {
    if (c == null) return 'unknown';
    final v = (imperial ? c * 9 / 5 + 32 : c).round();
    return '${v < 0 ? 'minus ${-v}' : '$v'} ${v.abs() == 1 ? 'degree' : 'degrees'}';
  }

  String spokenWind(double? kmh, double? dirDeg) {
    if (kmh == null) return 'unknown';
    final from = dirDeg == null ? '' : ' from the ${_pointWords[_octant(dirDeg)]}';
    return '${wind(kmh)} ${imperial ? 'miles per hour' : 'kilometres per hour'}$from';
  }

  String spokenSnow(double? cm) {
    if (cm == null) return 'unknown';
    final v = snow(cm);
    final one = v == '1' || v == '<1';
    final unit = imperial ? (one ? 'inch' : 'inches') : (one ? 'centimetre' : 'centimetres');
    return '${v == '<1' ? 'under 1' : v} $unit';
  }

  String spokenHeight(double? m) => m == null ? 'unknown' : '${height(m)} ${imperial ? 'feet' : 'metres'}';
}

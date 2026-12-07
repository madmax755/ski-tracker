import '../core/weather.dart';

/// How much a phrase of the outlook matters.
enum OutlookTone { normal, warn, alert }

class OutlookPhrase {
  final String text;
  final OutlookTone tone;

  /// [text] for a screen reader, where it has a unit to spell out.
  final String? _spoken;
  const OutlookPhrase(this.text, [this.tone = OutlookTone.normal, this._spoken]);

  String get spoken => _spoken ?? text;

  @override
  String toString() => text;
}

/// What changes at the top over the rest of the ski day, in a few words:
/// "Snow easing by 10:00", "Sun from 13:00", "Gusts to 85 km/h from 14:00".
/// Read from the hourly strip (08:00 to 17:00), from the current hour on, or
/// all of tomorrow's after the lifts have closed. Empty when fewer than two
/// hours are left to compare.
List<OutlookPhrase> weatherOutlook(MountainConditions now, MountainForecast forecast, WeatherUnits u) {
  final nowHour = forecast.localTime(now.top.time).hour;
  final hours = [
    for (final h in now.stripTop)
      if (now.dayIsTomorrow || forecast.localTime(h.time).hour >= nowHour) h,
  ];
  if (hours.length < 2) return const [];
  final cur = hours.first;
  final rest = hours.sublist(1);
  String at(HourConditions h) => u.clock(forecast.localTime(h.time));

  final out = <OutlookPhrase>[];

  // Wind that starts to close lifts comes first.
  int level(HourConditions h) {
    final mean = h.windKmh ?? 0, gust = h.gustKmh ?? 0;
    if (mean >= 70 || gust >= 100) return 2;
    if (mean >= 45 || gust >= 70) return 1;
    return 0;
  }

  final curLevel = level(cur);
  final peak = rest.fold<int>(0, (m, h) => level(h) > m ? level(h) : m);
  OutlookPhrase? easing;
  if (peak > curLevel) {
    final h = rest.firstWhere((h) => level(h) == peak);
    final gust = h.gustKmh;
    final what = gust != null ? 'Gusts to' : 'Wind';
    final kmh = gust ?? h.windKmh;
    out.add(OutlookPhrase(
      '$what ${u.wind(kmh)} ${u.windUnit} from ${at(h)}',
      peak == 2 ? OutlookTone.alert : OutlookTone.warn,
      '$what ${u.spokenWind(kmh, null)} from ${at(h)}',
    ));
  } else if (curLevel > 0) {
    final calm = rest.where((h) => level(h) == 0);
    if (calm.isNotEmpty) easing = OutlookPhrase('Wind easing from ${at(calm.first)}');
  }

  // Rain or snow: when it starts or stops.
  String word(Sky s) => switch (s.icon) {
        WeatherIcon.snow || WeatherIcon.heavySnow => 'Snow',
        WeatherIcon.sleet => 'Sleet',
        WeatherIcon.thunder => 'Storms',
        _ => 'Rain',
      };
  OutlookTone wet(Sky s) => switch (s.icon) {
        WeatherIcon.thunder => OutlookTone.alert,
        WeatherIcon.rain || WeatherIcon.sleet || WeatherIcon.drizzle => OutlookTone.warn,
        _ => OutlookTone.normal,
      };
  // From where the sky is worth reading: after the snow, if it stops.
  var from = 0;
  var wetAhead = false;
  if (cur.sky.isPrecipitation) {
    final stop = rest.indexWhere((h) => !h.sky.isPrecipitation);
    if (stop < 0) {
      out.add(OutlookPhrase('${word(cur.sky)} until after ${at(rest.last)}', wet(cur.sky)));
      from = rest.length;
    } else {
      out.add(OutlookPhrase('${word(cur.sky)} easing by ${at(rest[stop])}'));
      from = stop;
    }
  } else {
    final start = rest.indexWhere((h) => h.sky.isPrecipitation);
    wetAhead = start >= 0;
    if (wetAhead) {
      out.add(OutlookPhrase('${word(rest[start].sky)} from ${at(rest[start])}', wet(rest[start].sky)));
    }
  }

  // Sun coming out, or going in.
  bool sunny(HourConditions h) => h.sky.icon == WeatherIcon.clearDay || h.sky.icon == WeatherIcon.partlyCloudyDay;
  final later = rest.sublist(from);
  if (!sunny(cur)) {
    final sun = later.where(sunny);
    if (sun.isNotEmpty) out.add(OutlookPhrase('sun from ${at(sun.first)}'));
  } else if (!wetAhead) {
    final fog = later.where((h) => h.sky.icon == WeatherIcon.fog);
    final cloud = later.where((h) => h.sky.icon == WeatherIcon.cloudy);
    if (fog.isNotEmpty) {
      out.add(OutlookPhrase('fog from ${at(fog.first)}', OutlookTone.warn));
    } else if (cloud.isNotEmpty) {
      out.add(OutlookPhrase('clouding over from ${at(cloud.first)}'));
    }
  }
  if (easing != null) out.add(easing);

  if (out.isEmpty) out.add(OutlookPhrase('Little change until ${at(rest.last)}'));
  final shown = out.take(3).toList();
  // A sentence: capital first, lower case after.
  String cased(String s, bool first) =>
      first ? s[0].toUpperCase() + s.substring(1) : s[0].toLowerCase() + s.substring(1);
  String sentence(String s, int i) => i == 0 && now.dayIsTomorrow ? 'Tomorrow: ${cased(s, false)}' : cased(s, i == 0);
  return [
    for (int i = 0; i < shown.length; i++)
      OutlookPhrase(sentence(shown[i].text, i), shown[i].tone, sentence(shown[i].spoken, i)),
  ];
}

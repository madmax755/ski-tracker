/// Display formatting helpers (pure Dart).
///
/// The words every screen uses for the same thing:
///  * Vertical   height a run lost (and a piste's, on the map card); a day's
///               or a season's total of it.
///  * Climb      height a lift gained; Descent for a lift that goes down.
///               A lift being ridden counts Climbed / To climb.
///  * Distance   how far something ridden or skied went; Length is a mapped
///               piste's or lift's own, nobody's ride.
///  * Top speed  the fastest moment (never Max); Avg speed; Avg slope.
///  * Time       how long a run or lift took: [formatRunTime], "4:18".
///               Longer spans (recording, breaks, time on lifts):
///               [formatDuration], "12 min", "1h 45m".
///  * Stopped    not moving, wherever a state is shown (not Idle, Paused or
///               Standing).
/// Heights carry thousands separators ([formatMetres]); differences carry a
/// sign with a true minus ([formatSigned]); "41%" has no space; units are
/// written as they are ("m", "km/h"), never in capitals.
String formatDuration(int ms) {
  if (ms < 0) ms = 0;
  final totalMin = ms ~/ 60000;
  final h = totalMin ~/ 60;
  final m = totalMin % 60;
  if (h > 0) return '${h}h ${m.toString().padLeft(2, '0')}m';
  // "12 min", not "12m": beside "350 m" that read as metres.
  if (totalMin > 0) return '$m min';
  return '${ms ~/ 1000}s';
}

/// "4:12" or "1:02:10": a stopwatch read-out for a run or lift.
String formatClock(int ms) {
  if (ms < 0) ms = 0;
  final s = ms ~/ 1000;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = (s % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$sec' : '$m:$sec';
}

/// How long a run or lift took: "4:18" (a stopwatch: never read as metres
/// beside "350 m"), "1h 02m" from an hour on.
String formatRunTime(int ms) => ms >= 3600000 ? formatDuration(ms) : formatClock(ms);

/// [formatRunTime] for a screen reader: "4 minutes 18 seconds".
String formatRunTimeSpoken(int ms) {
  if (ms < 0) ms = 0;
  final s = ms ~/ 1000;
  String unit(int n, String w) => '$n $w${n == 1 ? '' : 's'}';
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  if (h > 0) return m == 0 ? unit(h, 'hour') : '${unit(h, 'hour')} ${unit(m, 'minute')}';
  if (m == 0) return unit(sec, 'second');
  return sec == 0 ? unit(m, 'minute') : '${unit(m, 'minute')} ${unit(sec, 'second')}';
}

/// A difference with its sign: "+120", "−120" (a true minus), "0".
/// [format] is given the size of the difference.
String formatSigned(num v, String Function(double) format) {
  final text = format(v.abs().toDouble());
  return v > 0 ? '+$text' : v < 0 ? '−$text' : text;
}

/// "12,345": thousands set apart with commas, a true minus.
String groupThousands(int v) {
  final s = v.abs().toString();
  final b = StringBuffer(v < 0 ? '−' : '');
  for (int i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

double msToKmh(double ms) => ms * 3.6;

String formatKmh(double metresPerSecond) => msToKmh(metresPerSecond).toStringAsFixed(1);

String formatKm(double metres) => (metres / 1000).toStringAsFixed(metres >= 100000 ? 0 : 1);

/// Speed and distance as the skier wants to read them: km/h and km, or mph
/// and miles. Heights stay in metres either way, as the mountain signs them.
/// Set from the settings at start and whenever the choice changes.
bool useMiles = false;

const double _metresPerMile = 1609.344;

/// Metres in one unit of distance (a kilometre or a mile).
double get metresPerDistanceUnit => useMiles ? _metresPerMile : 1000;

String get speedUnit => useMiles ? 'mph' : 'km/h';
String get distanceUnit => useMiles ? 'mi' : 'km';
String get speedUnitSpoken => useMiles ? 'miles per hour' : 'kilometres per hour';
String get distanceUnitSpoken => useMiles ? 'miles' : 'kilometres';

/// Metres per second in the chosen speed unit.
double toSpeedUnit(double metresPerSecond) => useMiles ? metresPerSecond * 3600 / _metresPerMile : msToKmh(metresPerSecond);

String formatSpeed(double metresPerSecond) => toSpeedUnit(metresPerSecond).toStringAsFixed(1);

String formatDistance(double metres) {
  if (!useMiles) return formatKm(metres);
  final miles = metres / _metresPerMile;
  return miles.toStringAsFixed(miles >= 100 ? 0 : 1);
}

/// The speed colour scale runs to 80 km/h: its middle and top as labels.
({String mid, String top}) get speedScaleLabels => useMiles ? (mid: '25', top: '50+') : (mid: '40', top: '80+');

/// Whole metres: "2,456".
String formatMetres(double metres) => groupThousands(metres.round());

/// "just now", "45 s ago", "2 min ago", "3 h ago", "2 d ago".
String formatAgo(int ageMs) {
  if (ageMs < 0) ageMs = 0;
  final s = ageMs ~/ 1000;
  if (s < 10) return 'just now';
  if (s < 60) return '$s s ago';
  final m = s ~/ 60;
  if (m < 60) return '$m min ago';
  final h = m ~/ 60;
  if (h < 48) return '$h h ago';
  return '${h ~/ 24} d ago';
}

/// Local calendar day as yyyymmdd.
int dayKey(DateTime local) => local.year * 10000 + local.month * 100 + local.day;

DateTime dayFromKey(int key) => DateTime(key ~/ 10000, (key ~/ 100) % 100, key % 100);

/// Text of the ongoing notification while recording.
String recordingNotificationText({required int runs, required double verticalM}) {
  final r = runs == 1 ? '1 run' : '$runs runs';
  return 'Recording · $r · ${verticalM.round()} m vertical';
}

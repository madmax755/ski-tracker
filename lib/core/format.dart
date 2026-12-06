/// Display formatting helpers (pure Dart).
String formatDuration(int ms) {
  if (ms < 0) ms = 0;
  final totalMin = ms ~/ 60000;
  final h = totalMin ~/ 60;
  final m = totalMin % 60;
  if (h > 0) return '${h}h ${m.toString().padLeft(2, '0')}m';
  if (totalMin > 0) return '${m}m';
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

String formatMetres(double metres) {
  final v = metres.round();
  final s = v.abs().toString();
  final b = StringBuffer(v < 0 ? '-' : '');
  for (int i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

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

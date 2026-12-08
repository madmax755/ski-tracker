/// A ski day as Strava wants it: one activity, its name and description, and
/// the file it is made from (pure Dart).
///
/// GPX rather than TCX or FIT:
///  * TCX has no skiing sport, and Strava keeps the file's heights only when
///    it knows the device has a barometer. For GPX and TCX it can be told
///    so: a `creator` ending in "with barometer". A FIT file from an app
///    Strava has never heard of gets its heights replaced from Strava's own
///    elevation map, which would undo the barometer.
///  * Heart rate goes in Garmin's TrackPointExtension v1 `hr`, which Strava
///    documents reading.
///  * The sport is not read from a GPX file: an API upload names it
///    (`sport_type`), and on strava.com it is chosen in the upload form.
///
/// Lifts stay in. Strava leaves lift time and distance out of a ski
/// activity's totals by itself; a track with the lifts cut out would jump
/// from the bottom of each run to the top of the next, and the day's
/// elapsed time would no longer be the day. Each recording is a `<trkseg>`
/// of its own, so the time between recordings is a pause, not a straight
/// line across the mountain.
library;

import 'format.dart';
import 'gpx.dart';
import 'heart_rate.dart';
import 'motion_classifier.dart';
import 'track_point.dart';

/// The sport a ski day goes to Strava as: the `sport_type` of the upload.
enum StravaSport {
  alpineSki('AlpineSki', 'Alpine Ski', 'Ski day'),
  snowboard('Snowboard', 'Snowboard', 'Snowboard day');

  /// As the API spells it (case-sensitive).
  final String apiName;

  /// As Strava's own screens show it.
  final String label;

  /// First words of the activity's name when no place is known.
  final String dayWord;
  const StravaSport(this.apiName, this.label, this.dayWord);

  static StravaSport parse(String? name) => values.where((v) => v.name == name).firstOrNull ?? alpineSki;
}

/// One recording of the day: the fixes that survived cleaning and the
/// altitude the app shows for each (barometer fused, smoothed).
class StravaTrack {
  final List<TrackPoint> points;
  final List<double> altitude;
  StravaTrack(this.points, this.altitude) {
    if (altitude.length != points.length) throw ArgumentError.value(altitude.length, 'altitude', 'one per point');
  }

  factory StravaTrack.of(TrackAnalysis a) => StravaTrack(a.points, a.altitude);
}

/// Device name in the file. Strava matches it against devices it knows.
const String stravaCreator = 'Fall Line';

/// "Les Menuires · 12 runs · 6,480 m"; "Ski day · …" where the place is not
/// known. Vertical in metres, as everywhere in the app.
String stravaActivityName(DayStats stats, {String? place, StravaSport sport = StravaSport.alpineSki}) {
  final where = place == null || place.trim().isEmpty ? sport.dayWord : place.trim();
  final runs = stats.runCount == 1 ? '1 run' : '${stats.runCount} runs';
  return '$where · $runs · ${formatMetres(stats.verticalDescentM)} m';
}

/// The day's numbers, as the app counts them, for the activity's
/// description: Strava's own sums of a file from elsewhere can differ.
String stravaDescription(DayStats stats) {
  final runs = stats.runCount == 1 ? '1 run' : '${stats.runCount} runs';
  final lifts = stats.liftCount == 1 ? '1 lift' : '${stats.liftCount} lifts';
  return [
    '$runs · ${formatMetres(stats.verticalDescentM)} m vertical · ${formatDistance(stats.skiDistanceM)} $distanceUnit skied',
    'Top speed ${formatSpeed(stats.topSpeed)} $speedUnit · Highest ${formatMetres(stats.maxAltitudeM)} m',
    if (stats.liftCount > 0) '$lifts · ${formatDuration(stats.liftMs)} on lifts',
    'Recorded with Fall Line',
  ].join('\n');
}

/// The id Strava keeps with the upload: the same day sent twice is known
/// for what it is.
String stravaExternalId(int day, int firstFixMs) => 'fall-line-$day-$firstFixMs';

/// Whether the heights come from the barometer (any fix with a pressure).
bool stravaHasBarometer(Iterable<StravaTrack> tracks) =>
    tracks.any((t) => t.points.any((p) => p.pressure >= 300 && p.pressure <= 1100));

/// What the file of a day carries, for the sheet to say.
class StravaFileFacts {
  final int points;
  final int heartPoints;
  final bool barometer;
  const StravaFileFacts({required this.points, required this.heartPoints, required this.barometer});
}

/// How far from a watch's sample a fix still takes its heart rate.
const int stravaHeartReachMs = 2 * 60 * 1000;

/// The day as one GPX activity: one `<trk>`, a `<trkseg>` per recording.
/// Times are UTC; Strava shows them in the time zone where the day began.
({String gpx, StravaFileFacts facts}) buildStravaGpx(
  List<StravaTrack> tracks, {
  required String name,
  String? description,
  HeartSeries heart = HeartSeries.empty,
}) {
  final barometer = stravaHasBarometer(tracks);
  // Strava keeps the file's heights only for a device with a barometer. A
  // phone without one: its GPS heights are worse than Strava's map.
  final creator = barometer ? '$stravaCreator with barometer' : stravaCreator;
  final b = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<gpx version="1.1" creator="${xmlEscape(creator)}"'
        ' xmlns="http://www.topografix.com/GPX/1/1"'
        ' xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v1"'
        ' xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"'
        ' xsi:schemaLocation="http://www.topografix.com/GPX/1/1 http://www.topografix.com/GPX/1/1/gpx.xsd'
        ' http://www.garmin.com/xmlschemas/TrackPointExtension/v1 http://www.garmin.com/xmlschemas/TrackPointExtensionv1.xsd">');
  final first = tracks.where((t) => t.points.isNotEmpty).firstOrNull?.points.first;
  b
    ..writeln('  <metadata>')
    ..writeln('    <name>${xmlEscape(name)}</name>');
  if (description != null) b.writeln('    <desc>${xmlEscape(description)}</desc>');
  if (first != null) b.writeln('    <time>${first.time.toIso8601String()}</time>');
  b
    ..writeln('  </metadata>')
    ..writeln('  <trk>')
    ..writeln('    <name>${xmlEscape(name)}</name>');
  if (description != null) b.writeln('    <desc>${xmlEscape(description)}</desc>');
  int points = 0, heartPoints = 0;
  for (final t in tracks) {
    if (t.points.isEmpty) continue;
    b.writeln('    <trkseg>');
    for (int i = 0; i < t.points.length; i++) {
      final p = t.points[i];
      final alt = t.altitude[i];
      b.write('      <trkpt lat="${p.lat.toStringAsFixed(7)}" lon="${p.lon.toStringAsFixed(7)}">');
      if (alt.isFinite) b.write('<ele>${alt.toStringAsFixed(1)}</ele>');
      b.write('<time>${p.time.toIso8601String()}</time>');
      final hr = heart.at(p.t, reachMs: stravaHeartReachMs);
      if (hr != null) {
        b.write('<extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>$hr</gpxtpx:hr></gpxtpx:TrackPointExtension></extensions>');
        heartPoints++;
      }
      b.writeln('</trkpt>');
      points++;
    }
    b.writeln('    </trkseg>');
  }
  b
    ..writeln('  </trk>')
    ..writeln('</gpx>');
  return (gpx: b.toString(), facts: StravaFileFacts(points: points, heartPoints: heartPoints, barometer: barometer));
}

/// File name of a day's Strava file.
String stravaFileName(int day) {
  final d = dayFromKey(day);
  String two(int v) => v.toString().padLeft(2, '0');
  return 'ski-${d.year}-${two(d.month)}-${two(d.day)}-strava.gpx';
}

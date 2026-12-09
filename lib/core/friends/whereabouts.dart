import '../geo.dart';
import '../motion_classifier.dart';
import '../pistes.dart';
import 'models.dart';

/// Where a friend is, in words: the lift they are riding or the piste they
/// are on, and how far and which way they are from me. Pure Dart.

enum WhereKind {
  /// Riding this lift.
  lift,

  /// On (or right next to) this piste.
  piste,

  /// Standing by this lift, not on any named piste (a queue, a top station).
  nearLift,
}

class Whereabouts {
  final WhereKind kind;

  /// Name of the lift or piste ("Masse 1", "Jerusalem").
  final String name;

  /// For a piste its OSM difficulty (novice, easy, intermediate, advanced,
  /// expert, freeride), for a lift its type (chair_lift, gondola, ...). May be
  /// empty.
  final String detail;

  /// Distance from the position to the lift or piste line, metres.
  final double distanceM;

  const Whereabouts({required this.kind, required this.name, this.detail = '', this.distanceM = 0});

  bool get isPiste => kind == WhereKind.piste;

  /// The piste's difficulty, or null for a lift or when the map does not say.
  String? get difficulty => isPiste && detail.isNotEmpty ? detail : null;

  /// The piste's colour as people say it ("blue"), or null.
  String? get colour => isPiste ? pisteColourWord(detail) : null;

  /// The place by itself: "Masse 1", "Jerusalem (blue)".
  String get text {
    final c = colour;
    return c == null ? name : '$name ($c)';
  }

  /// A short sentence for a member doing [activity] (null: not known):
  /// "On Masse 1", "Skiing Jerusalem (blue)", "On Jerusalem (blue)",
  /// "At Masse 1".
  String phrase(Activity? activity) => switch (kind) {
        WhereKind.lift => 'On $text',
        WhereKind.nearLift => 'At $text',
        WhereKind.piste => activity == Activity.skiing ? 'Skiing $text' : 'On $text',
      };

  @override
  String toString() => text;
}

/// Colour word for an OSM `piste:difficulty` as used in the Alps, or null when
/// unknown.
String? pisteColourWord(String difficulty) => switch (difficulty) {
      'novice' => 'green',
      'easy' => 'blue',
      'intermediate' => 'red',
      'advanced' => 'black',
      'expert' || 'extreme' => 'expert',
      'freeride' => 'freeride',
      _ => null,
    };

/// Describe the position ([lat], [lon]) of somebody doing [activity] (null:
/// not known):
///
///  * on a lift: the nearest named lift within [liftRangeM];
///  * otherwise: the nearest named piste within [pisteRangeM], with its
///    difficulty;
///  * standing still away from any piste but by a lift (queue, top station):
///    that lift, as [WhereKind.nearLift].
///
/// Returns null when nothing named is near, or the piste data is not loaded.
Whereabouts? describeWhereabouts(
  PisteIndex index, {
  required double lat,
  required double lon,
  required Activity? activity,
  double liftRangeM = 80,
  double pisteRangeM = 60,
}) {
  if (index.isEmpty || !lat.isFinite || !lon.isFinite) return null;
  Whereabouts? find(MapWayKind kind, double range, WhereKind as) {
    final way = index.nearest(lat, lon, kind, maxDistanceM: range);
    if (way == null) return null;
    return Whereabouts(kind: as, name: way.name, detail: way.detail, distanceM: distanceToWay(lat, lon, way));
  }

  if (activity == Activity.lift) return find(MapWayKind.lift, liftRangeM, WhereKind.lift);
  final piste = find(MapWayKind.piste, pisteRangeM, WhereKind.piste);
  if (piste != null || activity != Activity.idle) return piste;
  return find(MapWayKind.lift, pisteRangeM, WhereKind.nearLift);
}

/// [describeWhereabouts] for a group member; null when they share no position.
Whereabouts? whereIs(PisteIndex index, GroupMember member) {
  final p = member.position;
  if (p == null) return null;
  return describeWhereabouts(index, lat: p.lat, lon: p.lon, activity: member.activity);
}

/// Distance in metres from a point to the nearest part of [way].
double distanceToWay(double lat, double lon, MapWay way) {
  var best = double.infinity;
  for (var i = 0; i + 1 < way.pointCount; i++) {
    final d = distanceToSegment(
        lat, lon, way.coords[2 * i], way.coords[2 * i + 1], way.coords[2 * i + 2], way.coords[2 * i + 3]);
    if (d < best) best = d;
  }
  return best;
}

/// Where something is, seen from where I am.
class RelativePosition {
  /// Straight-line distance over the ground, metres.
  final double distanceM;

  /// Direction from me to it, degrees clockwise from north, in [0, 360).
  final double bearingDeg;

  /// Its altitude minus mine, metres: positive means it is above me. Null
  /// when either altitude is unknown.
  final double? altitudeDiffM;

  const RelativePosition({required this.distanceM, required this.bearingDeg, this.altitudeDiffM});

  /// "N", "NE", ... "NW".
  String get compass => compassPoint(bearingDeg);

  /// "north", "north-east", ...
  String get compassWord => compassPointWord(bearingDeg);

  /// "350 m", "1.2 km".
  String get distanceText => formatDistance(distanceM);

  /// "120 m above you", "80 m below you", "at your height"; null when unknown.
  String? get altitudeText => altitudeDiffM == null ? null : formatAltitudeDiff(altitudeDiffM!);

  /// "350 m north-east, 120 m above you". Just "Right here" within 15 m.
  String get summary {
    final alt = altitudeText;
    if (distanceM < 15) return alt == null || altitudeDiffM!.abs() < 10 ? 'Right here' : 'Right here, $alt';
    return alt == null ? '$distanceText $compassWord' : '$distanceText $compassWord, $alt';
  }
}

/// Where the point `to` is, seen from the point `from`.
RelativePosition relativePosition({
  required double fromLat,
  required double fromLon,
  double? fromAlt,
  required double toLat,
  required double toLon,
  double? toAlt,
}) =>
    RelativePosition(
      distanceM: haversine(fromLat, fromLon, toLat, toLon),
      bearingDeg: bearing(fromLat, fromLon, toLat, toLon),
      altitudeDiffM: fromAlt == null || toAlt == null ? null : toAlt - fromAlt,
    );

/// Where [friend] is, seen from my position. Null when they share none.
RelativePosition? relativeToFriend({
  required double myLat,
  required double myLon,
  double? myAlt,
  required GroupMember friend,
}) {
  final p = friend.position;
  if (p == null) return null;
  return relativePosition(fromLat: myLat, fromLon: myLon, fromAlt: myAlt, toLat: p.lat, toLon: p.lon, toAlt: p.alt);
}

/// Where the group's meeting point is, seen from my position (it has no altitude).
RelativePosition relativeToMeetup({required double myLat, required double myLon, required MeetPoint meetup}) =>
    relativePosition(fromLat: myLat, fromLon: myLon, toLat: meetup.lat, toLon: meetup.lon);

const _points = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
const _pointWords = ['north', 'north-east', 'east', 'south-east', 'south', 'south-west', 'west', 'north-west'];

int _octant(double bearingDeg) {
  if (!bearingDeg.isFinite) return 0;
  final b = ((bearingDeg % 360) + 360) % 360;
  return ((b + 22.5) ~/ 45) % 8;
}

/// The nearest of the eight compass points: "N", "NE", "E", ...
String compassPoint(double bearingDeg) => _points[_octant(bearingDeg)];

/// The nearest of the eight compass points as a word: "north", "north-east", ...
String compassPointWord(double bearingDeg) => _pointWords[_octant(bearingDeg)];

/// "40 m", "350 m" (nearest 10 m from 100 m up), "1.2 km", "12 km".
String formatDistance(double metres) {
  if (!metres.isFinite || metres < 0) return '?';
  if (metres < 100) return '${metres.round()} m';
  if (metres < 995) return '${(metres / 10).round() * 10} m';
  if (metres < 9950) return '${(metres / 1000).toStringAsFixed(1)} km';
  return '${(metres / 1000).round()} km';
}

/// "120 m above you", "80 m below you"; "at your height" within 10 m (GPS
/// altitude is no better than that).
String formatAltitudeDiff(double metres) {
  if (!metres.isFinite) return '?';
  if (metres.abs() < 10) return 'at your height';
  final rounded = (metres.abs() / 10).round() * 10;
  return metres > 0 ? '$rounded m above you' : '$rounded m below you';
}

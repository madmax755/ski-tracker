/// Where directions go and what they found: the destination, the phases of
/// asking, and the times that matter on the way.
library;

import 'package:latlong2/latlong.dart';

import '../../core/piste_chain.dart';
import '../../core/pistes.dart';
import '../../core/route_places.dart';

enum DirectionsPhase {
  /// Nothing asked for.
  none,

  /// A place picked by a long press, not yet asked for a way to.
  pinned,

  /// The ways there, before setting off.
  overview,

  /// Following one, step by step.
  guiding,

  /// There.
  arrived,
}

/// Why there is no route to show.
enum RouteProblem {
  /// Where I am is not known (or not lately).
  noPosition,

  /// No piste map saved for here.
  noMap,

  /// The piste map is still being turned into a graph.
  building,

  /// The piste map could not be turned into a graph.
  unreadable,

  /// The router found no way.
  noRoute,

  /// Already there.
  here,
}

enum RouteChoice { fastest, easiest }

/// What a destination is, for its icon and for how it is followed.
enum DestinationKind { pin, lift, liftTop, piste, village, food, hut, friend, meetup, home }

/// Where to: a point and what to call it.
class Destination {
  final double lat, lon;
  final String name;
  final DestinationKind kind;

  /// A friend gone to: their member id. The point follows them.
  final String? memberId;
  const Destination(this.lat, this.lon, this.name, {this.kind = DestinationKind.pin, this.memberId});
  LatLng get point => LatLng(lat, lon);

  /// As said in a sentence: "the pin", "Roc 1 gondola".
  String get phrase => name == 'Dropped pin' ? 'the pin' : name;

  /// It moves: a friend, or the meet-up point (which can be changed).
  bool get follows => kind == DestinationKind.friend || kind == DestinationKind.meetup;

  Destination movedTo(double lat, double lon, {String? name}) =>
      Destination(lat, lon, name ?? this.name, kind: kind, memberId: memberId);

  SavedPlace get saved => SavedPlace(lat, lon, name, kind: kind.name);

  static Destination fromSaved(SavedPlace p, {DestinationKind? kind}) => Destination(p.lat, p.lon, p.name,
      kind: kind ?? DestinationKind.values.where((k) => k.name == p.kind).firstOrNull ?? DestinationKind.pin);

  Map<String, dynamic> toJson() => {'lat': lat, 'lon': lon, 'name': name, 'kind': kind.name, 'member': ?memberId};

  static Destination? fromJson(Object? j) {
    if (j is! Map) return null;
    final lat = j['lat'], lon = j['lon'], name = j['name'];
    if (lat is! num || lon is! num || name is! String) return null;
    final kind = DestinationKind.values.where((k) => k.name == j['kind']).firstOrNull ?? DestinationKind.pin;
    return Destination(lat.toDouble(), lon.toDouble(), name, kind: kind, memberId: j['member'] as String?);
  }
}

/// A fix older than this is not "where I am" any more.
const Duration fixMaxAge = Duration(minutes: 5);

/// Guidance needs a fix at least this fresh to set off with.
const Duration startFixMaxAge = Duration(minutes: 2);

/// At most one re-plan in this long.
const Duration replanEvery = Duration(seconds: 20);

/// A friend's way is planned again at most this often as they move.
const Duration followEvery = Duration(seconds: 30);

/// Guidance left when the app stopped is offered again for this long.
const Duration resumeFor = Duration(hours: 4);

/// The time to set off by to make every lift on the way before it closes.
class LeaveBy {
  /// On the phone's clock.
  final DateTime at;

  /// The lift that decides it, and its closing time (resort time).
  final Lift lift;
  final String closes;
  const LeaveBy(this.at, this.lift, this.closes);

  String get liftName => lift.name.isEmpty ? 'the ${lift.type.label.toLowerCase()}' : lift.name;
}

/// Up and down along a route, from the heights stored for the relief.
class RouteHeights {
  /// Metres climbed on lifts and descended on pistes; null when not known.
  final double? climbM, descentM;
  const RouteHeights(this.climbM, this.descentM);
}

/// Where a way is gone to: a lift's bottom station (or its top, with
/// [top]), a piste's top. Null for a piste drawn as an area (the router does
/// not use those).
Destination? destinationOf(MapWay way, {required PisteIndex? index, bool top = false}) {
  if (way.pointCount < 2 || way.isArea) return null;
  if (way is Lift) {
    final type = way.type.label.toLowerCase();
    final name = way.name.isEmpty ? 'the $type' : '${way.name} $type';
    if (top) {
      return Destination(way.coords[way.coords.length - 2], way.coords.last, 'the top of $name', kind: DestinationKind.liftTop);
    }
    return Destination(way.coords[0], way.coords[1], name, kind: DestinationKind.lift);
  }
  final chain = index == null ? null : PisteChains.of(index).chainFor(way);
  final lat = chain?.startLat ?? way.coords[0], lon = chain?.startLon ?? way.coords[1];
  return Destination(lat, lon, way.name.isEmpty ? 'the top of this piste' : 'the top of ${way.name}',
      kind: DestinationKind.piste);
}

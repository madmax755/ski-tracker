import 'dart:math' as math;

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/motion_classifier.dart';
import '../../core/piste_chain.dart';
import '../../core/pistes.dart';
import '../../core/route_guide.dart';
import '../../core/ski_route.dart';
import '../../services/app.dart';
import '../design/haptics.dart';
import '../friends/meetup_eta.dart';
import 'slope_view.dart';

/// Directions on the map: where to, the ways there, and following one.
///
/// The Map tab owns one [DirectionsController] and puts it in a
/// [DirectionsScope]; anything under the map (a piste's card) or holding it
/// (another screen, later) asks for a way with [DirectionsController.directionsTo].
/// Everything is worked out on the phone from the piste map.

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

  /// The router found no way.
  noRoute,

  /// Already there.
  here,
}

enum RouteChoice { fastest, easiest }

/// Where to: a point and what to call it.
class Destination {
  final double lat, lon;
  final String name;
  const Destination(this.lat, this.lon, this.name);
  LatLng get point => LatLng(lat, lon);

  /// As said in a sentence: "the pin", "Roc 1 gondola".
  String get phrase => name == 'Dropped pin' ? 'the pin' : name;
}

/// A fix older than this is not "where I am" any more.
const Duration fixMaxAge = Duration(minutes: 5);

/// Guidance needs a fix at least this fresh to set off with.
const Duration startFixMaxAge = Duration(minutes: 2);

/// At most one re-plan in this long.
const Duration replanEvery = Duration(seconds: 20);

class DirectionsController extends ChangeNotifier {
  DirectionsController() {
    SkiRoutes.instance.addListener(_onGraph);
    _loadPrefs();
  }

  /// The time the phone shows (tests set it).
  DateTime Function() clock = DateTime.now;

  DirectionsPhase phase = DirectionsPhase.none;
  Destination? destination;
  RouteProblem? problem;

  /// The quickest way, and an easier one when it is worth offering.
  PlannedRoute? fastest, easiest;

  RouteChoice choice = RouteChoice.fastest;
  bool avoidBlack = false;

  /// "Avoid blacks" is on, but every way there has one.
  bool blackUnavoidable = false;

  /// A step tapped in the list: shown on the map.
  int? focusStep;

  /// While guiding, after the latest fix.
  RouteProgress? progress;

  /// Set by a re-plan, cleared by the next step or a quiet while later.
  DateTime? reroutedAt;

  /// Counts plans made, so the map can tell a new route from the same one.
  int revision = 0;

  RouteFollower? _follower;
  DateTime? _lastFixSeen, _lastPlan;
  ({double lat, double lon})? _plannedFrom;
  SharedPreferences? _prefs;

  PlannedRoute? get route => choice == RouteChoice.easiest && easiest != null ? easiest : fastest;

  bool get active => phase != DirectionsPhase.none;

  /// The route is on the map (overview or guidance).
  bool get showsRoute => route != null && (phase == DirectionsPhase.overview || phase == DirectionsPhase.guiding);

  Future<void> _loadPrefs() async {
    try {
      final p = await SharedPreferences.getInstance();
      _prefs = p;
      choice = p.getBool('route.easy') ?? false ? RouteChoice.easiest : RouteChoice.fastest;
      avoidBlack = p.getBool('route.avoidBlack') ?? false;
      if (phase == DirectionsPhase.overview) _plan();
    } catch (_) {
      // No storage (tests without the plugin): defaults, kept in memory.
    }
  }

  /// My position, if recent enough to plan from.
  ({double lat, double lon})? myFix({Duration maxAge = fixMaxAge}) {
    final t = App.instance.tracking;
    final fix = t.lastFix, at = t.lastFixAt;
    if (fix == null || at == null || clock().difference(at) > maxAge) return null;
    return (lat: fix.lat, lon: fix.lon);
  }

  bool get _onLift {
    final t = App.instance.tracking;
    return t.isRecording && t.activity == Activity.lift;
  }

  /// Ask for the ways to [to]: the route overview. [name] says where it is.
  void directionsTo(LatLng to, {String? name}) {
    destination = Destination(to.latitude, to.longitude, name ?? 'Dropped pin');
    phase = DirectionsPhase.overview;
    focusStep = null;
    _plan();
  }

  /// Ways to the start of [way]: a lift is boarded at its bottom, a piste
  /// skied from its top.
  void directionsToWay(MapWay way) {
    final d = destinationOf(way);
    if (d != null) directionsTo(d.point, name: d.name);
  }

  /// A place picked by a long press: a pin, and the offer of a way there.
  void pin(LatLng at, {String? name}) {
    destination = Destination(at.latitude, at.longitude, name ?? 'Dropped pin');
    phase = DirectionsPhase.pinned;
    fastest = easiest = null;
    problem = null;
    _stopGuiding();
    revision++;
    notifyListeners();
  }

  /// From a pin to its ways.
  void routeToPin() {
    final d = destination;
    if (d != null) directionsTo(d.point, name: d.name);
  }

  void choose(RouteChoice c) {
    if (c == choice) return;
    choice = c;
    _prefs?.setBool('route.easy', c == RouteChoice.easiest);
    focusStep = null;
    revision++;
    notifyListeners();
  }

  void setAvoidBlack(bool v) {
    if (v == avoidBlack) return;
    avoidBlack = v;
    _prefs?.setBool('route.avoidBlack', v);
    focusStep = null;
    _plan();
  }

  void focus(int? step) {
    if (step == focusStep) return;
    focusStep = step;
    notifyListeners();
  }

  /// Why guidance cannot start now; null when it can.
  String? get cannotStart {
    if (route == null) return 'There is no route to follow.';
    if (myFix(maxAge: startFixMaxAge) == null) {
      return 'Your position is not known right now. Start recording on the Track tab, '
          'and the map can follow you along the way.';
    }
    return null;
  }

  /// Set off: guidance follows my position from here. Returns why not, if not.
  String? start() {
    final why = cannotStart;
    if (why != null) return why;
    // From where I am now, not from where the overview was planned.
    _plan(notify: false);
    final r = route;
    if (r == null) {
      notifyListeners();
      return 'No way found by piste and lift from here.';
    }
    phase = DirectionsPhase.guiding;
    focusStep = null;
    _follower = RouteFollower(r);
    _lastFixSeen = App.instance.tracking.lastFixAt;
    final f = myFix()!;
    progress = _follower!.update(f.lat, f.lon);
    App.instance.tracking.addListener(_onFix);
    Haptics.confirm();
    notifyListeners();
    return null;
  }

  /// Done with directions: nothing on the map.
  void clear() {
    _stopGuiding();
    phase = DirectionsPhase.none;
    destination = null;
    fastest = easiest = null;
    problem = null;
    focusStep = null;
    revision++;
    notifyListeners();
  }

  /// Guidance off, back to the overview of the way from here.
  void endGuidance() {
    _stopGuiding();
    phase = DirectionsPhase.overview;
    _plan();
  }

  void _stopGuiding() {
    _replanDue = false;
    App.instance.tracking.removeListener(_onFix);
    _follower = null;
    progress = null;
    reroutedAt = null;
  }

  void _onGraph() {
    if (problem == RouteProblem.building && phase == DirectionsPhase.overview) _plan();
    if (_replanDue && phase == DirectionsPhase.guiding) {
      _replan();
      notifyListeners();
    }
  }

  /// Off the route while the graph of a new piste map was being built.
  bool _replanDue = false;

  /// Seconds to go and when that is, while guiding or from the overview.
  double? get remainingS => phase == DirectionsPhase.guiding ? progress?.remainingS : route?.seconds;

  DateTime? get arriveAt {
    final s = remainingS;
    return s == null ? null : clock().add(Duration(seconds: s.round()));
  }

  /// The overview from where I am, again: after a re-plan the old one is gone.
  void _plan({bool notify = true}) {
    final d = destination;
    _apply(d == null ? null : planRoutes(d, from: myFix(), avoidBlack: avoidBlack, onLift: _onLift));
    if (notify) notifyListeners();
  }

  void _apply(({PlannedRoute? fastest, PlannedRoute? easiest, RouteProblem? problem, bool blackUnavoidable})? result) {
    revision++;
    if (result == null) {
      fastest = easiest = null;
      blackUnavoidable = false;
      problem = null;
      return;
    }
    problem = result.problem;
    fastest = result.fastest;
    easiest = result.easiest;
    blackUnavoidable = result.blackUnavoidable;
    _plannedFrom = myFix();
    _lastPlan = clock();
  }

  /// A new position while guiding: progress, a new step, off the route, there.
  void _onFix() {
    final t = App.instance.tracking;
    final at = t.lastFixAt;
    final fix = t.lastFix;
    if (phase != DirectionsPhase.guiding || fix == null || at == null || at == _lastFixSeen) return;
    _lastFixSeen = at;
    final follower = _follower;
    if (follower == null) return;
    int? liftId;
    final index = App.instance.pistes.index;
    if (_onLift && index != null) {
      liftId = index.nearest(fix.lat, fix.lon, MapWayKind.lift, maxDistanceM: 40, namedOnly: false)?.id;
    }
    final p = follower.update(fix.lat, fix.lon, liftWayId: liftId);
    progress = p;
    final now = clock();
    final quiet = reroutedAt != null && now.difference(reroutedAt!) > const Duration(seconds: 30);
    if (p.newStep || quiet) reroutedAt = null;
    if (p.arrived) {
      _stopGuiding();
      phase = DirectionsPhase.arrived;
      Haptics.tick();
    } else if (p.offRoute && (_lastPlan == null || now.difference(_lastPlan!) >= replanEvery)) {
      _replan();
    } else if (p.newStep) {
      Haptics.tick();
    }
    notifyListeners();
  }

  void _replan() {
    final d = destination;
    if (d == null) return;
    // Planned aside first: while a new piste map is being read, guidance
    // carries on along the old way until it can be planned again.
    final result = planRoutes(d, from: myFix(), avoidBlack: avoidBlack, onLift: _onLift);
    _replanDue = result.problem == RouteProblem.building;
    if (_replanDue) return;
    _apply(result);
    final r = route;
    if (r == null) {
      // Nothing from here: say so, and stop pretending to guide.
      _stopGuiding();
      phase = DirectionsPhase.overview;
      return;
    }
    _follower = RouteFollower(r);
    final f = myFix();
    if (f != null) progress = _follower!.update(f.lat, f.lon);
    reroutedAt = clock();
    Haptics.tick();
  }

  /// The overview, planned again when I have moved a fair way from where it
  /// was planned (cheap: only on a fix the map has anyway).
  void refreshOverview() {
    if (phase != DirectionsPhase.overview) return;
    final f = myFix();
    final from = _plannedFrom;
    if (f == null && from == null) return;
    final moved = f == null || from == null ? double.infinity : _metres(f.lat, f.lon, from.lat, from.lon);
    if (moved < 150) return;
    if (_lastPlan != null && clock().difference(_lastPlan!) < replanEvery) return;
    _plan();
  }

  /// About how long from here to [way] the quickest way; null when not
  /// known (no recent position, no graph yet, no way).
  SkiRoute? estimateTo(MapWay way) {
    final d = destinationOf(way);
    return d == null ? null : estimateToPoint(d.lat, d.lon);
  }

  /// [estimateTo] for a point.
  SkiRoute? estimateToPoint(double lat, double lon) {
    final f = myFix();
    if (f == null || _metres(f.lat, f.lon, lat, lon) <= arrivedM) return null;
    final d = (lat: lat, lon: lon);
    final app = App.instance;
    final graph = SkiRoutes.instance.graphFor(app.pistes.index);
    if (graph == null) return null;
    return SkiRoutes.instance.route(
      graph,
      fromLat: f.lat,
      fromLon: f.lon,
      toLat: d.lat,
      toLon: d.lon,
      onLift: _onLift,
      scale: mySpeedScale(),
      board: app.slopeStatus.board,
      nowMinutes: SlopeClock.minutes(),
    );
  }

  @override
  void dispose() {
    SkiRoutes.instance.removeListener(_onGraph);
    App.instance.tracking.removeListener(_onFix);
    super.dispose();
  }
}

/// The routes there are to [to] [from] where I am (null: not known).
({PlannedRoute? fastest, PlannedRoute? easiest, RouteProblem? problem, bool blackUnavoidable}) planRoutes(
  Destination to, {
  required ({double lat, double lon})? from,
  required bool avoidBlack,
  bool onLift = false,
}) {
  final app = App.instance;
  ({PlannedRoute? fastest, PlannedRoute? easiest, RouteProblem? problem, bool blackUnavoidable}) fail(RouteProblem p) =>
      (fastest: null, easiest: null, problem: p, blackUnavoidable: false);
  if (from == null) return fail(RouteProblem.noPosition);
  final index = app.pistes.index;
  if (index == null || index.isEmpty) return fail(RouteProblem.noMap);
  if (_metres(from.lat, from.lon, to.lat, to.lon) <= arrivedM) return fail(RouteProblem.here);
  final graph = SkiRoutes.instance.graphFor(index);
  if (graph == null) return fail(RouteProblem.building);
  final board = app.slopeStatus.board;
  final useBoard = !board.isEmpty;
  final scale = mySpeedScale();
  final now = SlopeClock.minutes();
  SkiRoute? go(RouteProfile p) => graph.route(
    fromLat: from.lat,
    fromLon: from.lon,
    toLat: to.lat,
    toLon: to.lon,
    onLift: onLift,
    scale: scale,
    statusOf: useBoard ? board.forWay : null,
    nowMinutes: useBoard ? now : null,
    profile: p,
  );
  var unavoidable = false;
  var fast = go(RouteProfile(avoidBlack: avoidBlack));
  if (fast == null && avoidBlack) {
    fast = go(RouteProfile.fastest);
    unavoidable = fast != null;
  }
  if (fast == null) return fail(RouteProblem.noRoute);
  final fastest = PlannedRoute(fast, toLat: to.lat, toLon: to.lon);
  final easy = go(RouteProfile(easy: true, avoidBlack: avoidBlack && !unavoidable));
  final easier = easy == null ? null : PlannedRoute(easy, toLat: to.lat, toLon: to.lon);
  return (
    fastest: fastest,
    easiest: easier != null && fastest.easierBy(easier) ? easier : null,
    problem: null,
    blackUnavoidable: unavoidable,
  );
}

/// Where a way is gone to: a lift's bottom station, a piste's top. Null for
/// a piste drawn as an area (the router does not use those).
Destination? destinationOf(MapWay way) {
  if (way.pointCount < 2 || way.isArea) return null;
  if (way.kind == MapWayKind.lift) {
    final type = liftTypeName(way.detail).toLowerCase();
    return Destination(way.coords[0], way.coords[1], way.name.isEmpty ? 'the $type' : '${way.name} $type');
  }
  final index = App.instance.pistes.index;
  final chain = index == null ? null : PisteChains.of(index).chainFor(way);
  final lat = chain?.startLat ?? way.coords[0], lon = chain?.startLon ?? way.coords[1];
  return Destination(lat, lon, way.name.isEmpty ? 'the top of this piste' : 'the top of ${way.name}');
}

double _metres(double lat1, double lon1, double lat2, double lon2) {
  final dy = (lat2 - lat1) * 111320;
  final dx = (lon2 - lon1) * 111320 * math.cos(lat1 * math.pi / 180);
  return math.sqrt(dx * dx + dy * dy);
}

/// Hands the Map tab's [DirectionsController] to what is under it.
class DirectionsScope extends InheritedNotifier<DirectionsController> {
  const DirectionsScope({super.key, required DirectionsController controller, required super.child})
    : super(notifier: controller);

  static DirectionsController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DirectionsScope>()?.notifier;
}

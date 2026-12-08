import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/friends/models.dart';
import '../../core/motion_classifier.dart';
import '../../core/piste_chain.dart';
import '../../core/pistes.dart';
import '../../core/route_guide.dart';
import '../../core/route_places.dart';
import '../../core/ski_route.dart';
import '../../core/slope_status.dart';
import '../../services/app.dart';
import '../../services/guide_position.dart';
import '../../services/recorder.dart' show RawFix;
import '../../services/ski_router.dart';
import '../../services/terrain_heights.dart';
import '../design/haptics.dart';
import '../friends/friend_view.dart' show staleAfterMs;
import 'slope_view.dart';

/// Directions: where to, the ways there, and following one.
///
/// The app's shell owns one [DirectionsController] above its tabs, so a way
/// asked for on the Friends tab shows on the Map tab and guidance carries on
/// while the Track tab is in front. The map puts it in a [DirectionsScope]
/// for what is under it (a piste's card). Everything is worked out on the
/// phone from the piste map, by the app's one router ([SkiRoutes]).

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
  final MapWay lift;
  final String closes;
  const LeaveBy(this.at, this.lift, this.closes);

  String get liftName => lift.name.isEmpty ? 'the ${liftTypeName(lift.detail).toLowerCase()}' : lift.name;
}

/// Up and down along a route, from the heights stored for the relief.
class RouteHeights {
  /// Metres climbed on lifts and descended on pistes; null when not known.
  final double? climbM, descentM;
  const RouteHeights(this.climbM, this.descentM);
}

class DirectionsController extends ChangeNotifier with WidgetsBindingObserver {
  /// [positions]: a foreground position stream for when nothing records
  /// (see [GuidePosition]); none by default.
  DirectionsController({Stream<RawFix> Function()? positions, DateTime Function()? clock})
      : clock = clock ?? DateTime.now {
    _guide = GuidePosition(source: positions, clock: () => this.clock());
    SkiRoutes.instance.addListener(_onGraph);
    final app = App.instance;
    choice = app.settings.routeEasy ? RouteChoice.easiest : RouteChoice.fastest;
    avoidBlack = app.settings.routeAvoidBlack;
    app.settings.addListener(_onSettings);
    app.slopeStatus.addListener(_onStatus);
    app.friends.addListener(_onFriends);
    app.tracking.addListener(_onTracking);
    app.tracking.beforeStart.add(_guide.pause);
    _guide.addListener(_onGuideFix);
    _guide.recording = app.tracking.isRecording;
    WidgetsBinding.instance.addObserver(this);
    _readResume();
  }

  late final GuidePosition _guide;

  /// The time the phone shows (tests set it).
  DateTime Function() clock;

  DirectionsPhase phase = DirectionsPhase.none;
  Destination? destination;
  RouteProblem? problem;

  /// The quickest way, and an easier one when it is worth offering.
  PlannedRoute? fastest, easiest;

  late RouteChoice choice;
  late bool avoidBlack;

  /// "Avoid blacks" is on, but every way there has one.
  bool blackUnavoidable = false;

  /// A step tapped in the list: shown on the map.
  int? focusStep;

  /// While guiding, after the latest fix.
  RouteProgress? progress;

  /// Set by a re-plan, cleared by the next step or a quiet while later.
  DateTime? reroutedAt;

  /// Why the last re-plan happened, when it was not being off the way.
  String? rerouteReason;

  /// Counts plans made, so the map can tell a new route from the same one.
  int revision = 0;

  /// Guidance that was going on when the app last stopped, offered again.
  Destination? resumeOffer;

  RouteFollower? _follower;
  DateTime? _lastFixSeen, _lastPlan, _lastFollow;
  ({double lat, double lon})? _plannedFrom;

  PlannedRoute? get route => choice == RouteChoice.easiest && easiest != null ? easiest : fastest;

  bool get active => phase != DirectionsPhase.none;

  /// The route is on the map (overview or guidance).
  bool get showsRoute => route != null && (phase == DirectionsPhase.overview || phase == DirectionsPhase.guiding);

  bool get guiding => phase == DirectionsPhase.guiding;

  /// The pace times are worked out at.
  Pace get pace => myPace();

  // ---- where I am ----

  /// The newest position there is: the recorder's, or the one directions
  /// listen to by themselves when nothing records.
  ({double lat, double lon, DateTime at})? get _newest {
    final t = App.instance.tracking;
    final a = t.lastFix, aAt = t.lastFixAt;
    final b = _guide.fix, bAt = _guide.at;
    final useB = b != null && bAt != null && (a == null || aAt == null || bAt.isAfter(aAt));
    if (useB) return (lat: b.lat, lon: b.lon, at: bAt);
    if (a == null || aAt == null) return null;
    return (lat: a.lat, lon: a.lon, at: aAt);
  }

  /// My position, if recent enough to plan from.
  ({double lat, double lon})? myFix({Duration maxAge = fixMaxAge}) {
    final f = _newest;
    if (f == null || clock().difference(f.at) > maxAge) return null;
    return (lat: f.lat, lon: f.lon);
  }

  /// When the position used came in; null with none.
  DateTime? get fixAt => _newest?.at;

  /// The position directions found by themselves (for the map's "me" dot
  /// when nothing records); null when none is recent.
  LatLng? get ownFix {
    final f = _guide.fix, at = _guide.at;
    if (f == null || at == null || clock().difference(at) > fixMaxAge) return null;
    return LatLng(f.lat, f.lon);
  }

  /// Directions are following my position by themselves right now.
  bool get watchingPosition => _guide.running;

  /// Looking for my position, and not for long yet: worth saying "finding".
  bool get findingPosition => _guide.running && !_guide.slow;

  bool get _onLift {
    final t = App.instance.tracking;
    return t.isRecording && t.activity == Activity.lift;
  }

  void _syncGuide() =>
      _guide.wanted = _mapShown || phase == DirectionsPhase.overview || phase == DirectionsPhase.guiding;

  /// The map is on screen: it shows where I am whether or not anything
  /// records, so the position is listened for as long as it is looked at.
  bool _mapShown = false;
  set mapShown(bool v) {
    if (v == _mapShown) return;
    _mapShown = v;
    _syncGuide();
  }

  /// How good [ownFix] is, in metres; null with none.
  double? get ownAccuracyM => ownFix == null ? null : _guide.fix?.accuracy;

  /// Whether positions can be listened for here at all.
  bool get canWatchPosition => _guide.source != null;

  /// Listen again after the stream ended (location was just allowed).
  void lookForPosition() => _guide.lookAgain();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Inactive is still on screen (a system dialog on top, split screen).
    _guide.foreground = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
  }

  // ---- asking ----

  /// Ask for the ways to [to]: the route overview. [name] says where it is.
  void directionsTo(LatLng to, {String? name, DestinationKind kind = DestinationKind.pin, String? memberId}) =>
      goTo(Destination(to.latitude, to.longitude, name ?? 'Dropped pin', kind: kind, memberId: memberId));

  /// The ways to [d].
  void goTo(Destination d) {
    _stopGuiding();
    destination = d;
    phase = DirectionsPhase.overview;
    focusStep = null;
    resumeOffer = null;
    _lastFollow = clock();
    if (!d.follows && d.kind != DestinationKind.pin) unawaited(App.instance.settings.addRouteRecent(d.saved));
    _plan();
  }

  /// Ways to the start of [way]: a lift is boarded at its bottom, a piste
  /// skied from its top.
  void directionsToWay(MapWay way) {
    final d = destinationOf(way);
    if (d != null) goTo(d);
  }

  /// To a friend, wherever they are: the way follows them as they move.
  bool directionsToFriend(GroupMember m) {
    final p = m.position;
    if (p == null) return false;
    goTo(Destination(p.lat, p.lon, m.name, kind: DestinationKind.friend, memberId: m.id));
    return true;
  }

  /// To the group's meet-up point.
  bool directionsToMeetup() {
    final m = App.instance.friends.engine.meetup;
    if (m == null) return false;
    goTo(Destination(m.lat, m.lon, m.label ?? 'the meet-up point', kind: DestinationKind.meetup));
    return true;
  }

  /// To the saved home, if there is one.
  bool directionsHome() {
    final h = App.instance.settings.home;
    if (h == null) return false;
    goTo(Destination.fromSaved(h, kind: DestinationKind.home));
    return true;
  }

  /// A place picked by a long press: a pin, and the offer of a way there.
  void pin(LatLng at, {String? name}) {
    destination = Destination(at.latitude, at.longitude, name ?? 'Dropped pin');
    phase = DirectionsPhase.pinned;
    fastest = easiest = null;
    problem = null;
    _stopGuiding();
    revision++;
    _syncGuide();
    notifyListeners();
  }

  /// From a pin to its ways.
  void routeToPin() {
    final d = destination;
    if (d != null) goTo(d);
  }

  /// The pin as home: one tap to get back to it later.
  Future<void> saveAsHome({String name = 'Home'}) async {
    final d = destination;
    if (d == null) return;
    await App.instance.settings.setHome(SavedPlace(d.lat, d.lon, name, kind: DestinationKind.home.name));
    Haptics.confirm();
    notifyListeners();
  }

  void choose(RouteChoice c) {
    if (c == choice) return;
    choice = c;
    unawaited(App.instance.settings.setRouteEasy(c == RouteChoice.easiest));
    focusStep = null;
    revision++;
    notifyListeners();
  }

  void setAvoidBlack(bool v) {
    if (v == avoidBlack) return;
    avoidBlack = v;
    unawaited(App.instance.settings.setRouteAvoidBlack(v));
    focusStep = null;
    _plan();
  }

  void _onSettings() {
    final s = App.instance.settings;
    // Changed in Settings: the overview follows.
    if (s.routeAvoidBlack != avoidBlack) setAvoidBlack(s.routeAvoidBlack);
    final c = s.routeEasy ? RouteChoice.easiest : RouteChoice.fastest;
    if (c != choice) choose(c);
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
      return 'Your position is not known right now. Check that location is on for the app, or start '
          'recording on the Track tab.';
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
      return 'No way there by piste and lift from here.';
    }
    phase = DirectionsPhase.guiding;
    focusStep = null;
    _follower = RouteFollower(r);
    _lastFixSeen = fixAt;
    final f = myFix()!;
    progress = _follower!.update(f.lat, f.lon);
    _saveResume();
    _syncGuide();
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
    _syncGuide();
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
    _follower = null;
    progress = null;
    reroutedAt = null;
    rerouteReason = null;
    unawaited(App.instance.settings.setRouteResume(null));
  }

  // ---- resuming after a restart ----

  void _saveResume() {
    final d = destination;
    if (d == null) return;
    unawaited(App.instance.settings.setRouteResume(jsonEncode({
      ...d.toJson(),
      'at': clock().millisecondsSinceEpoch,
    })));
  }

  void _readResume() {
    final s = App.instance.settings.routeResume;
    if (s == null) return;
    try {
      final j = jsonDecode(s);
      final d = Destination.fromJson(j);
      final at = j is Map && j['at'] is num ? DateTime.fromMillisecondsSinceEpoch((j['at'] as num).toInt()) : null;
      if (d != null && at != null && clock().difference(at) < resumeFor && !clock().isBefore(at)) {
        resumeOffer = d;
        return;
      }
    } catch (_) {}
    unawaited(App.instance.settings.setRouteResume(null));
  }

  /// The way to where guidance was going before the app stopped.
  void resume() {
    final d = resumeOffer;
    if (d == null) return;
    resumeOffer = null;
    // A friend's last known position, if they have moved since.
    final m = d.memberId == null ? null : _member(d.memberId!);
    final p = m?.position;
    goTo(p == null ? d : d.movedTo(p.lat, p.lon));
  }

  void dismissResume() {
    if (resumeOffer == null) return;
    resumeOffer = null;
    unawaited(App.instance.settings.setRouteResume(null));
    notifyListeners();
  }

  // ---- things changing ----

  void _onGraph() {
    if ((problem == RouteProblem.building || problem == RouteProblem.unreadable) && phase == DirectionsPhase.overview) {
      _plan();
    }
    if (_replanDue && phase == DirectionsPhase.guiding) {
      _replan();
      notifyListeners();
    }
  }

  /// Off the route while the graph of a new piste map was being built.
  bool _replanDue = false;

  bool _wasRecording = false;

  void _onTracking() {
    final rec = App.instance.tracking.isRecording;
    if (rec != _wasRecording) {
      _wasRecording = rec;
      _guide.recording = rec;
    }
    refreshOverview();
    _onFix();
  }

  bool _guideSlow = false, _guideRunning = false;
  void _onGuideFix() {
    // Gave up looking, or stopped: what the panel says changes with it.
    if (_guide.slow != _guideSlow || _guide.running != _guideRunning) {
      _guideSlow = _guide.slow;
      _guideRunning = _guide.running;
      notifyListeners();
    } else if (_mapShown && phase == DirectionsPhase.none) {
      // The map's own dot moves with it.
      notifyListeners();
    }
    refreshOverview();
    _onFix();
  }

  /// What the board says changed: the overview is planned again, and the
  /// way being followed when something on it has closed or a better one
  /// opened.
  SlopeBoard? _board;
  void _onStatus() {
    final board = App.instance.slopeStatus.board;
    if (identical(board, _board)) return;
    _board = board;
    if (phase == DirectionsPhase.overview && destination != null) {
      _plan();
    } else if (phase == DirectionsPhase.guiding && destination != null) {
      final old = route;
      final closed = old == null ? const <MapWay>[] : closedOn(old.route, board.forWay);
      final result = _ways(destination!, myFix());
      final next = result.chosen(easy: choice == RouteChoice.easiest);
      if (next == null || old == null || _sameWay(next, old)) return;
      _apply(result, null);
      _follower = RouteFollower(next);
      final f = myFix();
      if (f != null) progress = _follower!.update(f.lat, f.lon);
      reroutedAt = clock();
      rerouteReason = closed.isEmpty ? 'Lift status changed' : '${_wayName(closed.first)} has closed';
      Haptics.tick();
      notifyListeners();
    }
  }

  static bool _sameWay(PlannedRoute a, PlannedRoute b) {
    String sig(PlannedRoute r) => [for (final s in r.steps) '${s.kind.index}:${s.wayIds.join(',')}'].join('|');
    return sig(a) == sig(b);
  }

  GroupMember? _member(String id) {
    for (final m in App.instance.friends.engine.members) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// A friend gone to has moved, or the meet-up point has: the way follows,
  /// at most every [followEvery].
  void _onFriends() {
    final d = destination;
    if (d == null || !d.follows || phase == DirectionsPhase.none || phase == DirectionsPhase.arrived) return;
    double lat, lon;
    String? name;
    if (d.kind == DestinationKind.friend) {
      final p = _member(d.memberId ?? '')?.position;
      if (p == null) return;
      lat = p.lat;
      lon = p.lon;
    } else {
      final m = App.instance.friends.engine.meetup;
      if (m == null) return;
      lat = m.lat;
      lon = m.lon;
      name = m.label ?? 'the meet-up point';
    }
    final moved = _metres(lat, lon, d.lat, d.lon);
    if (moved < 1) {
      notifyListeners(); // how old their position is
      return;
    }
    final now = clock();
    // The meet-up point moved by someone: at once. A friend: every so often.
    final due = d.kind == DestinationKind.meetup || _lastFollow == null || now.difference(_lastFollow!) >= followEvery;
    if (moved < 40 || !due) {
      notifyListeners();
      return;
    }
    _lastFollow = now;
    destination = d.movedTo(lat, lon, name: name);
    if (phase == DirectionsPhase.overview) {
      _plan();
    } else if (phase == DirectionsPhase.pinned) {
      notifyListeners();
    } else if (phase == DirectionsPhase.guiding) {
      final result = _ways(destination!, myFix());
      final next = result.chosen(easy: choice == RouteChoice.easiest);
      if (next != null) {
        _apply(result, null);
        _follower = RouteFollower(next);
        final f = myFix();
        if (f != null) progress = _follower!.update(f.lat, f.lon);
        _saveResume();
      }
      notifyListeners();
    }
  }

  /// How long ago the friend gone to was where the way leads, in ms; null
  /// when not going to a friend or not known.
  int? get destinationAgeMs {
    final d = destination;
    if (d?.kind != DestinationKind.friend) return null;
    final m = _member(d!.memberId ?? '');
    if (m == null) return null;
    return App.instance.friends.engine.lastSeenAgeMs(m);
  }

  /// The friend gone to has not been heard from lately: the way leads to
  /// where they were.
  bool get destinationStale => (destinationAgeMs ?? 0) > staleAfterMs;

  // ---- planning ----

  /// Seconds to go and when that is, while guiding or from the overview.
  double? get remainingS => phase == DirectionsPhase.guiding ? progress?.remainingS : route?.seconds;

  DateTime? get arriveAt {
    final s = remainingS;
    return s == null ? null : clock().add(Duration(seconds: s.round()));
  }

  RouteWays _ways(Destination d, ({double lat, double lon})? from) {
    final graph = SkiRoutes.instance.graphFor(App.instance.pistes.index);
    if (from == null || graph == null) return const RouteWays(null, null, false);
    return SkiRoutes.instance.ways(graph,
        fromLat: from.lat,
        fromLon: from.lon,
        toLat: d.lat,
        toLon: d.lon,
        avoidBlack: avoidBlack,
        onLift: _onLift,
        pace: pace,
        board: App.instance.slopeStatus.board,
        nowMinutes: SlopeClock.minutes());
  }

  /// The overview from where I am, again: after a re-plan the old one is gone.
  void _plan({bool notify = true}) {
    final d = destination;
    _syncGuide();
    if (d == null) {
      _apply(null, null);
    } else {
      final from = myFix();
      final why = _problem(d, from);
      _apply(why == null ? _ways(d, from) : null, why);
      if (why == null && fastest == null) problem = RouteProblem.noRoute;
    }
    _board = App.instance.slopeStatus.board;
    if (notify) notifyListeners();
  }

  RouteProblem? _problem(Destination to, ({double lat, double lon})? from) {
    if (from == null) return RouteProblem.noPosition;
    final index = App.instance.pistes.index;
    if (index == null || index.isEmpty) return RouteProblem.noMap;
    if (_metres(from.lat, from.lon, to.lat, to.lon) <= arrivedM) return RouteProblem.here;
    if (SkiRoutes.instance.unreadable(index)) return RouteProblem.unreadable;
    if (SkiRoutes.instance.graphFor(index) == null) {
      return SkiRoutes.instance.unreadable(index) ? RouteProblem.unreadable : RouteProblem.building;
    }
    return null;
  }

  void _apply(RouteWays? result, RouteProblem? why) {
    revision++;
    problem = why;
    fastest = result?.fastest;
    easiest = result?.easiest;
    blackUnavoidable = result?.blackUnavoidable ?? false;
    if (result != null) {
      _plannedFrom = myFix();
      _lastPlan = clock();
      for (final r in [fastest, easiest]) {
        if (r != null) _measure(r);
      }
    }
  }

  /// A new position while guiding: progress, a new step, off the route, there.
  void _onFix() {
    final f = _newest;
    if (phase != DirectionsPhase.guiding || f == null || f.at == _lastFixSeen) return;
    _lastFixSeen = f.at;
    final follower = _follower;
    if (follower == null) return;
    int? liftId;
    final index = App.instance.pistes.index;
    if (_onLift && index != null) {
      liftId = index.nearest(f.lat, f.lon, MapWayKind.lift, maxDistanceM: 40, namedOnly: false)?.id;
    }
    final p = follower.update(f.lat, f.lon, liftWayId: liftId);
    progress = p;
    final now = clock();
    final quiet = reroutedAt != null && now.difference(reroutedAt!) > const Duration(seconds: 30);
    if (p.newStep || quiet) {
      reroutedAt = null;
      rerouteReason = null;
    }
    if (p.arrived) {
      _stopGuiding();
      phase = DirectionsPhase.arrived;
      _syncGuide();
      Haptics.transition();
    } else if (p.offRoute && (_lastPlan == null || now.difference(_lastPlan!) >= replanEvery)) {
      _replan();
    } else if (p.newStep && App.instance.settings.routeStepHaptics) {
      Haptics.tick();
    }
    notifyListeners();
  }

  void _replan() {
    final d = destination;
    if (d == null) return;
    // Planned aside first: while a new piste map is being read, guidance
    // carries on along the old way until it can be planned again.
    final from = myFix();
    final why = _problem(d, from);
    _replanDue = why == RouteProblem.building;
    if (_replanDue) return;
    _apply(why == null ? _ways(d, from) : null, why);
    final r = route;
    if (r == null) {
      // Nothing from here: say so, and stop pretending to guide.
      _stopGuiding();
      phase = DirectionsPhase.overview;
      problem ??= RouteProblem.noRoute;
      return;
    }
    _follower = RouteFollower(r);
    final f = myFix();
    if (f != null) progress = _follower!.update(f.lat, f.lon);
    reroutedAt = clock();
    rerouteReason = null;
    if (App.instance.settings.routeStepHaptics) Haptics.tick();
  }

  /// The overview, planned again when I have moved a fair way from where it
  /// was planned (cheap: only on a fix there is anyway).
  void refreshOverview() {
    if (phase != DirectionsPhase.overview) return;
    final f = myFix();
    final from = _plannedFrom;
    if (f == null && from == null) return;
    final moved = f == null || from == null ? double.infinity : _metres(f.lat, f.lon, from.lat, from.lon);
    if (moved < 150 && !(problem == RouteProblem.noPosition && f != null)) return;
    if (_lastPlan != null && clock().difference(_lastPlan!) < replanEvery && problem != RouteProblem.noPosition) return;
    _plan();
  }

  // ---- what to say about a route ----

  /// When to set off on [r] to make every lift on it before it closes, by
  /// today's (unofficial) closing times; null when none is known, or when
  /// the time has passed already (the route then names the late lift).
  LeaveBy? leaveByOf(PlannedRoute r) {
    final board = App.instance.slopeStatus.board;
    if (board.isEmpty) return null;
    final latest = latestDeparture(r.route, board.forWay);
    if (latest == null) return null;
    final slack = latest.minutes - SlopeClock.minutes();
    if (slack <= 0) return null;
    return LeaveBy(clock().add(Duration(seconds: (slack * 60).floor())), latest.lift, latest.closes);
  }

  /// While guided: how long there is to spare before a lift still ahead
  /// closes (one being ridden no longer counts), as the time to be moving
  /// by. Null when not guiding, nothing known, or the time has passed.
  LeaveBy? spareAhead() {
    final r = route, p = progress;
    final board = App.instance.slopeStatus.board;
    if (!guiding || r == null || p == null || board.isEmpty) return null;
    final nowS = r.remainingS(p.alongM);
    final nowMin = SlopeClock.minutes();
    LeaveBy? best;
    double? bestSlack;
    for (var k = p.step; k < r.steps.length; k++) {
      final st = r.steps[k];
      if (!st.isLift) continue;
      final len = r.stepEndM(k) - r.stepStartM[k];
      // On it already: it no longer matters when it closes.
      if (k == p.step && len > 0 && (p.alongM - r.stepStartM[k]) / len >= 0.05) continue;
      MapWay? way;
      for (final l in r.route.legs) {
        if (l.way != null && l.way!.kind == MapWayKind.lift && st.wayIds.contains(l.way!.id)) {
          way = l.way;
          break;
        }
      }
      if (way == null) continue;
      final closes = board.forWay(way)?.closes;
      final c = clockMinutes(closes);
      if (c == null) continue;
      final reachS = k == p.step ? st.waitS : nowS - r.remainingS(r.stepStartM[k]) + st.waitS;
      final slack = c - nowMin - reachS / 60;
      if (bestSlack == null || slack < bestSlack) {
        bestSlack = slack;
        best = LeaveBy(clock().add(Duration(seconds: (slack * 60).floor())), way, closes!);
      }
    }
    return bestSlack == null || bestSlack <= 0 ? null : best;
  }

  /// The lifts on [r] with no closing time known, while some are known.
  int liftsWithoutHoursOn(PlannedRoute r) {
    final board = App.instance.slopeStatus.board;
    return board.isEmpty ? r.route.lifts.length : liftsWithoutHours(r.route, board.forWay);
  }

  /// A lift of [r]'s steps closes within the hour of reaching it: its
  /// closing time, else null.
  String? closesSoon(PlannedRoute r, int step) {
    final s = r.steps[step];
    if (!s.isLift) return null;
    final board = App.instance.slopeStatus.board;
    if (board.isEmpty) return null;
    final index = App.instance.pistes.index;
    MapWay? way;
    for (final w in index?.ways ?? const <MapWay>[]) {
      if (s.wayIds.contains(w.id)) way = w;
    }
    final closes = way == null ? null : board.forWay(way)?.closes;
    final c = clockMinutes(closes);
    if (c == null) return null;
    var t = 0.0;
    for (var i = 0; i < step; i++) {
      t += r.steps[i].seconds;
    }
    final reach = SlopeClock.minutes() + t / 60;
    return c - reach <= 60 ? closes : null;
  }

  LeaveBy? _homeLeave;
  Object? _homeKey;
  DateTime? _homeAt;
  ({double lat, double lon})? _homeFrom;

  /// Lift status this old or older is not trusted to warn by.
  static const Duration trustStatusFor = Duration(minutes: 90);

  /// While recording with a home saved: when to set off home to make every
  /// lift on the way before it closes. Null when there is no home, no recent
  /// position, no fresh lift status (within [trustStatusFor]), no way, or no
  /// closing time on it. Worked out again at most every minute, or after
  /// moving 200 m.
  LeaveBy? get homeLeaveBy {
    final app = App.instance;
    final home = app.settings.home;
    if (home == null || !app.tracking.isRecording) return null;
    final checked = app.slopeStatus.checkedAt;
    final board = app.slopeStatus.board;
    if (board.isEmpty || checked == null || app.slopeStatus.now.difference(checked) > trustStatusFor) return null;
    final f = myFix();
    if (f == null) return null;
    final key = (home.lat, home.lon, identityHashCode(board), avoidBlack, choice);
    final from = _homeFrom;
    final moved = from == null ? double.infinity : _metres(f.lat, f.lon, from.lat, from.lon);
    if (key == _homeKey && _homeAt != null && clock().difference(_homeAt!) < const Duration(minutes: 1) && moved < 200) {
      return _homeLeave;
    }
    _homeKey = key;
    _homeAt = clock();
    _homeFrom = f;
    if (_metres(f.lat, f.lon, home.lat, home.lon) <= arrivedM) return _homeLeave = null;
    final r = _ways(Destination.fromSaved(home, kind: DestinationKind.home), f).chosen(easy: choice == RouteChoice.easiest);
    return _homeLeave = r == null ? null : leaveByOf(r);
  }

  static final Expando<RouteHeights> _heights = Expando();
  static final Expando<bool> _measuring = Expando();

  /// Up and down on [r]; null until worked out (from the relief's stored
  /// heights, which may not be there: then both are null).
  RouteHeights? heightsOf(PlannedRoute r) => _heights[r];

  void _measure(PlannedRoute r) {
    if (_heights[r] != null || _measuring[r] == true) return;
    _measuring[r] = true;
    final heights = TerrainHeights.of(App.instance.tiles);
    () async {
      double climb = 0, descent = 0;
      var known = true;
      try {
        for (final s in r.steps) {
          if (s.kind == StepKind.walk || s.path.length < 4) continue;
          final a = await heights.heightAt(s.path[0], s.path[1]);
          final b = await heights.heightAt(s.path[s.path.length - 2], s.path.last);
          if (a == null || b == null) {
            known = false;
            break;
          }
          if (s.isLift) {
            climb += math.max(0, b - a);
          } else if (s.kind == StepKind.ski) {
            descent += math.max(0, a - b);
          }
        }
      } catch (_) {
        known = false;
      }
      _heights[r] = known ? RouteHeights(climb, descent) : const RouteHeights(null, null);
      if (identical(route, r) || identical(fastest, r) || identical(easiest, r)) notifyListeners();
    }();
  }

  /// About how long from here to [way] the quickest way; null when not
  /// known (no recent position, no graph yet, no way).
  SkiRoute? estimateTo(MapWay way) {
    final d = destinationOf(way);
    return d == null ? null : estimateToPoint(d.lat, d.lon);
  }

  /// [estimateTo] for a point: the way directions would take.
  SkiRoute? estimateToPoint(double lat, double lon) {
    final f = myFix();
    if (f == null || _metres(f.lat, f.lon, lat, lon) <= arrivedM) return null;
    return _ways(Destination(lat, lon, ''), f).chosen(easy: choice == RouteChoice.easiest)?.route;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SkiRoutes.instance.removeListener(_onGraph);
    final app = App.instance;
    app.tracking.removeListener(_onTracking);
    app.tracking.beforeStart.remove(_guide.pause);
    app.settings.removeListener(_onSettings);
    app.slopeStatus.removeListener(_onStatus);
    app.friends.removeListener(_onFriends);
    _guide.removeListener(_onGuideFix);
    _guide.dispose();
    super.dispose();
  }
}

String _wayName(MapWay w) => w.name.isEmpty ? 'A ${w.kind == MapWayKind.lift ? 'lift' : 'piste'} on the way' : w.name;

/// Where a way is gone to: a lift's bottom station (or its top, with
/// [top]), a piste's top. Null for a piste drawn as an area (the router does
/// not use those).
Destination? destinationOf(MapWay way, {bool top = false}) {
  if (way.pointCount < 2 || way.isArea) return null;
  if (way.kind == MapWayKind.lift) {
    final type = liftTypeName(way.detail).toLowerCase();
    final name = way.name.isEmpty ? 'the $type' : '${way.name} $type';
    if (top) {
      return Destination(way.coords[way.coords.length - 2], way.coords.last, 'the top of $name', kind: DestinationKind.liftTop);
    }
    return Destination(way.coords[0], way.coords[1], name, kind: DestinationKind.lift);
  }
  final index = App.instance.pistes.index;
  final chain = index == null ? null : PisteChains.of(index).chainFor(way);
  final lat = chain?.startLat ?? way.coords[0], lon = chain?.startLon ?? way.coords[1];
  return Destination(lat, lon, way.name.isEmpty ? 'the top of this piste' : 'the top of ${way.name}',
      kind: DestinationKind.piste);
}

double _metres(double lat1, double lon1, double lat2, double lon2) {
  final dy = (lat2 - lat1) * 111320;
  final dx = (lon2 - lon1) * 111320 * math.cos(lat1 * math.pi / 180);
  return math.sqrt(dx * dx + dy * dy);
}

/// Hands the [DirectionsController] to what is under the map.
class DirectionsScope extends InheritedNotifier<DirectionsController> {
  const DirectionsScope({super.key, required DirectionsController controller, required super.child})
    : super(notifier: controller);

  static DirectionsController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DirectionsScope>()?.notifier;
}

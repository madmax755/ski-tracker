/// A route by piste and lift as directions: the steps to read out, and where
/// along them someone is as their position comes in (pure Dart).
///
/// The router's legs are pieces of map lines, many of them a few metres
/// long; a step is what a skier would call one thing to do: "ski Chasse",
/// "take Roc 1", "walk 150 m".
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'pistes.dart';
import 'ski_route.dart';

enum StepKind { ski, lift, liftDown, walk }

/// Off the route by more than this, a fix counts towards re-planning.
const double offRouteM = 120;

/// This many fixes in a row off the route and it is re-planned.
const int offRouteFixes = 3;

/// Within this of the destination, near the end of the route: arrived.
const double arrivedM = 90;

/// One thing to do on the way.
class RouteStep {
  final StepKind kind;

  /// The piste's or lift's name; '' when the map has none.
  final String name;

  /// The piste's difficulty or the lift's type; '' for a walk.
  final String detail;
  final double seconds;

  /// Of [seconds], the wait to board (a lift; zero elsewhere).
  final double waitS;
  final double lengthM;

  /// Lat, lon pairs in order.
  final List<double> path;

  /// The map ways the step uses.
  final Set<int> wayIds;

  const RouteStep({
    required this.kind,
    required this.name,
    required this.detail,
    required this.seconds,
    required this.lengthM,
    required this.path,
    this.waitS = 0,
    this.wayIds = const {},
  });

  bool get isLift => kind == StepKind.lift || kind == StepKind.liftDown;
  double get moveS => math.max(0, seconds - waitS);
}

String _key(String name) => name.trim().toLowerCase();

List<double> _joinPaths(List<double> a, List<double> b) {
  if (a.isEmpty) return b;
  if (b.length >= 2 && a[a.length - 2] == b[0] && a.last == b[1]) return [...a, ...b.skip(2)];
  return [...a, ...b];
}

RouteStep _merge(RouteStep a, RouteStep b, {StepKind? kind, String? name, String? detail}) => RouteStep(
  kind: kind ?? a.kind,
  name: name ?? a.name,
  detail: detail ?? a.detail,
  seconds: a.seconds + b.seconds,
  waitS: a.waitS + b.waitS,
  lengthM: a.lengthM + b.lengthM,
  path: _joinPaths(a.path, b.path),
  wayIds: {...a.wayIds, ...b.wayIds},
);

/// Too short to be a step of its own: a few skating steps between two
/// lines, a stub of piste joining two others.
bool _connector(RouteStep s) => switch (s.kind) {
  StepKind.walk => s.lengthM < 40,
  StepKind.ski => s.lengthM < 60 || (s.name.isEmpty && s.lengthM < 150),
  _ => false,
};

String _harder(String a, String b) => difficultyRank(b) > difficultyRank(a) ? b : a;

/// [route]'s legs as steps, in order.
List<RouteStep> buildSteps(SkiRoute route) {
  final raw = <RouteStep>[];
  for (final l in route.legs) {
    final w = l.way;
    final kind = switch (l.kind) {
      'piste' => StepKind.ski,
      'lift' => StepKind.lift,
      'liftDown' => StepKind.liftDown,
      _ => StepKind.walk,
    };
    var wait = 0.0;
    if (w != null && (kind == StepKind.lift || kind == StepKind.liftDown)) {
      // Riding already (the start was on the lift): no wait.
      wait = (l.seconds - l.lengthM / liftSpeed(w.detail)).clamp(0.0, liftBoardS(w.detail) + rideDownExtraS);
    }
    raw.add(
      RouteStep(
        kind: kind,
        name: w?.name.trim() ?? '',
        detail: w?.detail ?? '',
        seconds: l.seconds,
        waitS: wait,
        lengthM: l.lengthM,
        path: l.path,
        wayIds: w == null ? const {} : {w.id},
      ),
    );
  }
  if (raw.isEmpty) return const [];

  // Connectors go with the step they lead to (the last ones with the step
  // before them).
  final real = <RouteStep>[];
  RouteStep? pending;
  for (final s in raw) {
    if (_connector(s)) {
      pending = pending == null ? s : _merge(pending, s);
      continue;
    }
    real.add(pending == null ? s : _merge(pending, s, kind: s.kind, name: s.name, detail: s.detail));
    pending = null;
  }
  if (pending != null) {
    if (real.isEmpty) {
      real.add(pending);
    } else {
      real.add(_merge(real.removeLast(), pending));
    }
  }

  // One piste in several pieces is one step; so is a stretch without a
  // name next to a named one, and a walk next to a walk.
  final out = <RouteStep>[];
  for (final s in real) {
    final prev = out.isEmpty ? null : out.last;
    if (prev != null &&
        prev.kind == StepKind.ski &&
        s.kind == StepKind.ski &&
        (prev.name.isEmpty || s.name.isEmpty || _key(prev.name) == _key(s.name))) {
      out[out.length - 1] = _merge(
        prev,
        s,
        name: prev.name.isNotEmpty ? prev.name : s.name,
        detail: _harder(prev.detail, s.detail),
      );
    } else if (prev != null && prev.kind == StepKind.walk && s.kind == StepKind.walk) {
      out[out.length - 1] = _merge(prev, s);
    } else {
      out.add(s);
    }
  }
  return out;
}

double _metres(double lat1, double lon1, double lat2, double lon2) {
  final dy = (lat2 - lat1) * 111320;
  final dx = (lon2 - lon1) * 111320 * math.cos(lat1 * math.pi / 180);
  return math.sqrt(dx * dx + dy * dy);
}

/// Where someone is relative to a route: how far along it and how far off.
typedef RouteFix = ({double alongM, double offM});

/// A route ready to follow: its steps, one line through them, and what is
/// worth saying about it.
class PlannedRoute {
  final SkiRoute route;
  final List<RouteStep> steps;
  final double toLat, toLon;

  /// The whole way as one line: points and the metres to each.
  final Float64List _lat, _lon, _cum;

  /// Metres along the line where each step starts.
  final List<double> stepStartM;

  PlannedRoute._(this.route, this.steps, this.toLat, this.toLon, this._lat, this._lon, this._cum, this.stepStartM);

  factory PlannedRoute(SkiRoute route, {required double toLat, required double toLon}) {
    final steps = buildSteps(route);
    final lat = <double>[], lon = <double>[], cum = <double>[];
    final starts = <double>[];
    for (final s in steps) {
      starts.add(cum.isEmpty ? 0 : cum.last);
      for (var i = 0; i + 1 < s.path.length; i += 2) {
        final la = s.path[i], lo = s.path[i + 1];
        if (lat.isNotEmpty && lat.last == la && lon.last == lo) continue;
        cum.add(lat.isEmpty ? 0 : cum.last + _metres(lat.last, lon.last, la, lo));
        lat.add(la);
        lon.add(lo);
      }
    }
    return PlannedRoute._(
      route,
      steps,
      toLat,
      toLon,
      Float64List.fromList(lat),
      Float64List.fromList(lon),
      Float64List.fromList(cum),
      starts,
    );
  }

  double get seconds => route.seconds;

  /// Length of the line drawn, metres.
  double get lengthM => _cum.isEmpty ? 0 : _cum.last;

  int get pointCount => _lat.length;
  ({double lat, double lon}) pointAt(int i) => (lat: _lat[i], lon: _lon[i]);

  double stepEndM(int i) => i + 1 < stepStartM.length ? stepStartM[i + 1] : lengthM;

  /// The hardest piste on the way (an OSM difficulty), '' with none.
  String get hardest {
    var h = '';
    for (final s in steps) {
      if (s.kind == StepKind.ski && (h.isEmpty || difficultyRank(s.detail) > difficultyRank(h))) h = s.detail;
    }
    return h;
  }

  int get hardestRank => hardest.isEmpty ? 0 : difficultyRank(hardest);

  /// Metres of red and harder, the black and expert ones counted twice.
  double get hardMetres {
    var m = 0.0;
    for (final s in steps) {
      if (s.kind != StepKind.ski) continue;
      final r = difficultyRank(s.detail);
      if (r >= 3) m += s.lengthM * (r >= 4 ? 2 : 1);
    }
    return m;
  }

  bool get hasBlack => steps.any((s) => s.kind == StepKind.ski && difficultyRank(s.detail) == 4);
  bool get hasExpert => steps.any((s) => s.kind == StepKind.ski && difficultyRank(s.detail) >= 5);

  Set<int> get liftIds => {
    for (final s in steps)
      if (s.isLift) ...s.wayIds,
  };

  /// Whether [easier] is worth offering beside this route: it avoids a
  /// harder colour, or a good part of the reds and blacks.
  bool easierBy(PlannedRoute easier) {
    if (easier.hardestRank < hardestRank) return true;
    final saved = hardMetres - easier.hardMetres;
    return saved >= 200 && saved >= hardMetres * 0.25;
  }

  /// Seconds still to go from [alongM] metres along, by the steps' times.
  double remainingS(double alongM) {
    if (steps.isEmpty) return 0;
    final i = stepAt(alongM);
    final s = steps[i];
    final len = stepEndM(i) - stepStartM[i];
    final f = len <= 0 ? 1.0 : ((alongM - stepStartM[i]) / len).clamp(0.0, 1.0);
    // At the bottom of a lift the wait is still ahead; once moving up it is done.
    var t = s.moveS * (1 - f) + (f < 0.05 ? s.waitS : 0);
    for (var k = i + 1; k < steps.length; k++) {
      t += steps[k].seconds;
    }
    return t;
  }

  /// The step [alongM] metres along falls in.
  int stepAt(double alongM) {
    var i = 0;
    while (i + 1 < stepStartM.length && stepStartM[i + 1] <= alongM + 0.5) {
      i++;
    }
    return i;
  }

  /// The nearest place on the line to ([lat], [lon]), looking only between
  /// [minM] and [maxM] metres along.
  RouteFix locate(double lat, double lon, {double minM = 0, double maxM = double.infinity}) {
    var bestOff = double.infinity, bestAlong = 0.0;
    if (_lat.length == 1) return (alongM: 0, offM: _metres(lat, lon, _lat[0], _lon[0]));
    final k = math.cos(lat * math.pi / 180);
    for (var i = 0; i + 1 < _lat.length; i++) {
      if (_cum[i + 1] < minM || _cum[i] > maxM) continue;
      final ax = (_lon[i] - lon) * 111320 * k, ay = (_lat[i] - lat) * 111320;
      final bx = (_lon[i + 1] - lon) * 111320 * k, by = (_lat[i + 1] - lat) * 111320;
      final dx = bx - ax, dy = by - ay;
      final l2 = dx * dx + dy * dy;
      final t = l2 == 0 ? 0.0 : (-(ax * dx + ay * dy) / l2).clamp(0.0, 1.0);
      final cx = ax + t * dx, cy = ay + t * dy;
      final d = math.sqrt(cx * cx + cy * cy);
      final along = _cum[i] + t * (_cum[i + 1] - _cum[i]);
      if (along < minM || along > maxM) continue;
      if (d < bestOff) {
        bestOff = d;
        bestAlong = along;
      }
    }
    return (alongM: bestAlong, offM: bestOff);
  }
}

/// What following a route says after a fix.
class RouteProgress {
  final int step;
  final double alongM;

  /// Metres from the route (the part of it ahead).
  final double offM;
  final double remainingS;

  /// The step changed with this fix.
  final bool newStep;

  /// Off the route for long enough to plan again.
  final bool offRoute;
  final bool arrived;
  const RouteProgress({
    required this.step,
    required this.alongM,
    required this.offM,
    required this.remainingS,
    this.newStep = false,
    this.offRoute = false,
    this.arrived = false,
  });
}

/// Follows someone along a [PlannedRoute] fix by fix. Progress only goes
/// forward, so a run beside the lift just taken is not mistaken for it.
class RouteFollower {
  final PlannedRoute route;
  double _along = 0;
  int _step = 0;
  int _offFixes = 0, _wrongLift = 0;
  RouteFollower(this.route);

  double get alongM => _along;
  int get step => _step;

  /// The progress after a fix at ([lat], [lon]). [liftWayId]: the lift the
  /// recording says is being ridden, if any.
  RouteProgress update(double lat, double lon, {int? liftWayId}) {
    // Ahead of where we were, give or take; a long way ahead only when the
    // fix is right on the line (after a gap in the fixes).
    var hit = route.locate(lat, lon, minM: _along - 80, maxM: _along + 2500);
    final anywhere = route.locate(lat, lon, minM: _along - 80);
    if (anywhere.offM < 40 && anywhere.offM < hit.offM - 30) hit = anywhere;
    final onIt = hit.offM <= offRouteM;
    if (onIt) {
      _along = math.max(_along, hit.alongM);
      _offFixes = 0;
    } else {
      _offFixes++;
    }
    // On a lift the route does not take: no need to wait for the distance.
    _wrongLift = liftWayId != null && !route.liftIds.contains(liftWayId) && hit.offM > 40 ? _wrongLift + 1 : 0;
    final step = route.stepAt(_along);
    final newStep = step != _step;
    _step = step;
    final toEnd = _metres(lat, lon, route.toLat, route.toLon);
    final arrived = toEnd <= arrivedM && (route.lengthM - _along <= 400 || step == route.steps.length - 1);
    return RouteProgress(
      step: step,
      alongM: _along,
      offM: hit.offM,
      remainingS: route.remainingS(_along),
      newStep: newStep,
      offRoute: !arrived && (_offFixes >= offRouteFixes || _wrongLift >= 2),
      arrived: arrived,
    );
  }
}

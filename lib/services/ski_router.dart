import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../core/pace.dart';
import '../core/pistes.dart';
import '../core/route_guide.dart';
import '../core/ski_route.dart';
import '../core/slope_status.dart';
import 'app.dart';
import 'slope_status_service.dart';

/// The one router of the app: directions on the map, the meet-up's "leave
/// by" and the way home all ask here, with the same piste map, the same
/// lift status, the same pace and the same preference, so they agree.
///
/// The routing graph is built once per download of the piste map: in
/// another isolate for a real ski area, so the screen never waits for it.
/// Listen to hear when it is ready.
class SkiRoutes extends ChangeNotifier {
  static final SkiRoutes instance = SkiRoutes();

  /// Up to this many ways the graph is built at once (a few milliseconds).
  static const int buildNowUpTo = 150;

  PisteIndex? _building;
  final Map<String, SkiRoute?> _cache = {};
  final Map<String, RouteWays> _ways = {};

  static final Expando<bool> _unreadable = Expando();

  /// Every build fails, as with damaged data.
  @visibleForTesting
  static bool failBuildsForTesting = false;

  /// No graph could be made of [index] (damaged data): not worth waiting for.
  bool unreadable(PisteIndex? index) => index != null && _unreadable[index] == true;

  /// The graph of [index], or null while it is still being built (or when
  /// it cannot be: see [unreadable]).
  SkiGraph? graphFor(PisteIndex? index) {
    if (index == null || index.isEmpty || unreadable(index)) return null;
    if (SkiGraph.isBuilt(index) || index.ways.length <= buildNowUpTo) return SkiGraph.of(index);
    if (!identical(_building, index)) {
      _building = index;
      final ways = index.ways;
      // The work is a top-level function given only the ways: a closure
      // written here would carry this object and its listeners along, which
      // cannot be sent to another isolate.
      void done(SkiGraph g) {
        SkiGraph.remember(index, g);
        if (identical(_building, index)) _building = null;
        notifyListeners();
      }

      (failBuildsForTesting ? Future<SkiGraph>.error('test') : _graphOffThread(ways)).then(done, onError: (Object _) {
        // Never left waiting: built here instead, late but there.
        try {
          if (failBuildsForTesting) throw StateError('test');
          done(SkiGraph(ways));
        } catch (_) {
          _unreadable[index] = true;
          if (identical(_building, index)) _building = null;
          notifyListeners();
        }
      });
    }
    return null;
  }

  static String _key(SkiGraph graph, double fromLat, double fromLon, double toLat, double toLon, bool onLift, Pace pace,
      SlopeBoard? board, int? nowMinutes, Object profile) {
    String r(double v) => (v * 5000).round().toString();
    return [
      identityHashCode(graph), r(fromLat), r(fromLon), r(toLat), r(toLon), onLift, pace.hashCode, identityHashCode(learnedLiftSpeeds), //
      identityHashCode(board), nowMinutes == null ? '' : nowMinutes ~/ 5, profile,
    ].join('|');
  }

  /// [SkiGraph.route] with what is known of today's lifts and pistes,
  /// remembered for a place to within about 20 m, so a screen that redraws
  /// asks the graph again only when someone has moved.
  ///
  /// Closed lifts and pistes are left out. When the only way uses one, that
  /// way is still given, with them in [SkiRoute.closedWays].
  SkiRoute? route(SkiGraph graph,
      {required double fromLat,
      required double fromLon,
      required double toLat,
      required double toLon,
      bool onLift = false,
      double scale = 1,
      Pace? pace,
      SlopeBoard? board,
      int? nowMinutes,
      RouteProfile profile = RouteProfile.fastest}) {
    final p = pace ?? Pace(scale);
    final key = _key(graph, fromLat, fromLon, toLat, toLon, onLift, p, board, nowMinutes, profile.hashCode);
    if (_cache.containsKey(key)) return _cache[key];
    final useBoard = board != null && !board.isEmpty;
    SkiRoute? go(StatusOf? status) => graph.route(
          fromLat: fromLat,
          fromLon: fromLon,
          toLat: toLat,
          toLon: toLon,
          onLift: onLift,
          pace: p,
          statusOf: status,
          nowMinutes: useBoard ? nowMinutes : null,
          profile: profile,
        );
    var route = go(useBoard ? board.forWay : null);
    if (route == null && useBoard) {
      // Closed lines as if nothing were known of them; the hours still count.
      final loose = go((w) {
        final s = board.forWay(w);
        return s != null && (s.state == SlopeState.closed || s.state == SlopeState.offSeason) ? null : s;
      });
      if (loose != null) route = loose.withClosed(closedOn(loose, board.forWay));
    }
    if (_cache.length > 64) _cache.remove(_cache.keys.first);
    _cache[key] = route;
    return route;
  }

  /// The quickest way, and an easier one when it is worth offering (see
  /// [PlannedRoute.easierBy]). With [avoidBlack] and no way without a black,
  /// the quickest way with one, saying so.
  RouteWays ways(SkiGraph graph,
      {required double fromLat,
      required double fromLon,
      required double toLat,
      required double toLon,
      required bool avoidBlack,
      bool onLift = false,
      Pace pace = Pace.ordinary,
      SlopeBoard? board,
      int? nowMinutes}) {
    final key = '${_key(graph, fromLat, fromLon, toLat, toLon, onLift, pace, board, nowMinutes, avoidBlack)}|w';
    final known = _ways[key];
    if (known != null) return known;
    SkiRoute? go(RouteProfile profile) => route(graph,
        fromLat: fromLat,
        fromLon: fromLon,
        toLat: toLat,
        toLon: toLon,
        onLift: onLift,
        pace: pace,
        board: board,
        nowMinutes: nowMinutes,
        profile: profile);
    var unavoidable = false;
    var fast = go(RouteProfile(avoidBlack: avoidBlack));
    if (fast == null && avoidBlack) {
      fast = go(RouteProfile.fastest);
      unavoidable = fast != null;
    }
    RouteWays out;
    if (fast == null) {
      out = const RouteWays(null, null, false);
    } else {
      final fastest = PlannedRoute(fast, toLat: toLat, toLon: toLon);
      final easy = go(RouteProfile(easy: true, avoidBlack: avoidBlack && !unavoidable));
      final easier = easy == null ? null : PlannedRoute(easy, toLat: toLat, toLon: toLon);
      out = RouteWays(fastest, easier != null && fastest.easierBy(easier) ? easier : null, unavoidable);
    }
    if (_ways.length > 32) _ways.remove(_ways.keys.first);
    _ways[key] = out;
    return out;
  }

  /// [ways] as this skier would take them: their pace when it is [me], the
  /// preference set in directions, and today's lift status.
  RouteWays waysFor(SkiGraph graph,
      {required App app,
      required double fromLat,
      required double fromLon,
      required double toLat,
      required double toLon,
      bool onLift = false,
      bool me = true,
      DateTime? at}) {
    return ways(graph,
        fromLat: fromLat,
        fromLon: fromLon,
        toLat: toLat,
        toLon: toLon,
        avoidBlack: app.settings.routeAvoidBlack,
        onLift: onLift,
        pace: me ? myPace(app) : Pace.ordinary,
        board: app.slopeStatus.board,
        nowMinutes: resortMinutesNow(at ?? resortNow(app.slopeStatus)));
  }
}

/// The quickest way somewhere and, when worth it, an easier one.
Future<SkiGraph> _graphOffThread(List<MapWay> ways) => Isolate.run(() => SkiGraph(ways));

class RouteWays {
  final PlannedRoute? fastest, easiest;

  /// "Avoid blacks" is on, but every way there has one.
  final bool blackUnavoidable;
  const RouteWays(this.fastest, this.easiest, this.blackUnavoidable);

  /// The one the skier prefers: the easier when they asked for it and there
  /// is one worth taking.
  PlannedRoute? chosen({required bool easy}) => easy && easiest != null ? easiest : fastest;
}

/// Set by tests to fix the time of day lift hours are judged by.
DateTime Function()? resortClockOverride;

/// The time lift hours are judged by (the map's and the router's alike).
DateTime resortNow(SlopeStatusService status) => resortClockOverride?.call() ?? status.now;

/// The day the pace was last worked out for, and the answer.
Pace? _pace;
Object? _paceFor;

/// This phone's skier's pace: their earlier days kept in the settings and
/// today's runs so far; an ordinary skier's with too little to go by.
Pace myPace(App app) {
  final day = app.tracking.todayAnalysis;
  final log = app.settings.paceLog;
  final key = (identityHashCode(log), day.day, day.stats.runCount, day.stats.skiMs);
  if (_paceFor == key && _pace != null) return _pace!;
  _paceFor = key;
  return _pace = log.pace(except: day.day, today: tallyRuns(day.runs));
}

/// Keep today's runs for the pace of later days (called when a recording
/// stops; a day is replaced, never counted twice).
Future<void> rememberPace(App app) async {
  final day = app.tracking.todayAnalysis;
  if (day.isEmpty) return;
  await app.settings.setPaceLog(app.settings.paceLog.withDay(day.day, tallyRuns(day.runs)));
}

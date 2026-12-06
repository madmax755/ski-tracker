import 'dart:math' as math;

import 'package:skitracker/core/geo.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/track_point.dart';

typedef Place = ({double lat, double lon});

/// Draws a recording leg by leg over known ground, for tests that must know
/// exactly where the lifts stand: every leg starts where the last one ended,
/// and [here] can be noted down as a station of a lift line.
///
/// Fixes come every [everyS] seconds. The position error wanders slowly
/// within about [jitterM] and the altitude error within a few metres, as
/// they do on a decent receiver (from one second to the next a real track is
/// smooth). [bare] leaves out speed and accuracy, like an imported GPX.
class TrackSketch {
  final math.Random _rng;
  final int everyS;
  final double jitterM;
  final double altNoiseM;
  final bool bare;

  double _lat = 45.39, _lon = 6.57, _alt = 1450;
  int _t; // seconds since epoch
  double _drift = 0, _east = 0, _north = 0;
  final List<TrackPoint> points = [];

  TrackSketch({
    int seed = 1,
    this.everyS = 1,
    this.jitterM = 2.5,
    this.altNoiseM = 1.5,
    this.bare = false,
    DateTime? start,
  })  : _rng = math.Random(seed),
        _t = (start ?? DateTime.utc(2026, 2, 3, 8, 0)).millisecondsSinceEpoch ~/ 1000;

  Place get here => (lat: _lat, lon: _lon);
  double get altitude => _alt;
  int get timeMs => _t * 1000;

  double _gauss() {
    final u1 = math.max(_rng.nextDouble(), 1e-12);
    return math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * _rng.nextDouble());
  }

  void _step(double speed, double vertRate, double bearingDeg, {bool recorded = true}) {
    final d = destination(_lat, _lon, bearingDeg, speed);
    _lat = d.lat;
    _lon = d.lon;
    _alt += vertRate;
    _t += 1;
    _drift = (0.985 * _drift + _gauss() * 0.35).clamp(-5.0, 5.0);
    _east = 0.97 * _east + _gauss() * 0.243 * jitterM;
    _north = 0.97 * _north + _gauss() * 0.243 * jitterM;
    if (!recorded || _t % everyS != 0) return;
    final off = destination(_lat, _lon, 90, _east + _gauss() * 0.3);
    final j = destination(off.lat, off.lon, 0, _north + _gauss() * 0.3);
    points.add(TrackPoint(
      t: _t * 1000,
      lat: j.lat,
      lon: j.lon,
      alt: _alt + _drift + _gauss() * altNoiseM,
      speed: bare ? -1 : math.max(0, speed + _gauss() * 0.4),
      accuracy: bare ? -1 : 4 + _rng.nextDouble() * 8,
    ));
  }

  /// Stand still (queue, top of a lift, lunch). With [every] > 1 only one
  /// fix in so many seconds is recorded, as loggers do that wait for movement.
  void stand(int seconds, {int every = 1}) {
    for (int i = 0; i < seconds; i++) {
      _step(0, 0, 0, recorded: i % every == 0);
    }
  }

  /// Shuffle about on foot, heading roughly [bearing].
  void walk(int seconds, {double speed = 0.9, double bearing = 90, double vertRate = 0}) {
    for (int i = 0; i < seconds; i++) {
      _step(speed, vertRate, bearing + 40 * math.sin(i / 7));
    }
  }

  /// Travel [alongM] dead straight at [speed], gaining [gainM] evenly (a lift;
  /// with [gainM] negative a lift ridden down or a schuss). [recorded] false
  /// leaves a hole in the recording (a cabin without sky).
  void straight({
    required double alongM,
    required double gainM,
    required double speed,
    required double bearing,
    bool recorded = true,
  }) {
    final seconds = (alongM / speed).round();
    for (int i = 0; i < seconds; i++) {
      _step(alongM / seconds, gainM / seconds, bearing, recorded: recorded);
    }
  }

  /// Ski down [dropM] with linked turns either side of [bearing]: [speed]
  /// m/s on average, losing [slope] metres per metre travelled.
  void ski({
    required double dropM,
    required double speed,
    required double bearing,
    double slope = 0.25,
    double turnDeg = 35,
    double turnPeriodS = 22,
  }) {
    double remaining = dropM;
    for (int i = 0; remaining > 0; i++) {
      final v = speed * (1 + 0.2 * math.sin(i / 9.0));
      final vr = math.min(v * slope, remaining);
      _step(v, -vr, bearing + turnDeg * math.sin(2 * math.pi * i / turnPeriodS));
      remaining -= vr;
    }
  }

  /// Ski to [target], wherever it is from here, losing [dropM] on the way,
  /// at [speed] m/s give or take a quarter as the slope comes and goes.
  void skiTo(Place target, {required double dropM, required double speed, double turnDeg = 35}) {
    final dist = haversine(_lat, _lon, target.lat, target.lon);
    final seconds = math.max(1, (dist / (speed * math.cos(turnDeg * math.pi / 360))).round());
    for (int i = 0; i < seconds; i++) {
      final left = haversine(_lat, _lon, target.lat, target.lon);
      final b = bearing(_lat, _lon, target.lat, target.lon);
      // Turns die out on the approach so that the leg ends at the target.
      final swing = left > 4 * speed ? turnDeg * math.sin(2 * math.pi * i / 22) : 0.0;
      final v = speed * (1 + 0.25 * math.sin(i / 9.0));
      _step(math.min(v, left), -dropM / seconds, b + swing);
    }
    _lat = target.lat;
    _lon = target.lon;
  }
}

/// A point [distanceM] from [from] towards [bearingDeg].
Place towards(Place from, double bearingDeg, double distanceM) => destination(from.lat, from.lon, bearingDeg, distanceM);

int _wayId = 0;

/// A lift line through [stations], as the map has it.
MapWay liftLine(String name, String detail, List<Place> stations) => MapWay(
      id: ++_wayId,
      kind: MapWayKind.lift,
      name: name,
      detail: detail,
      coords: [
        for (final s in stations) ...[s.lat, s.lon],
      ],
    );

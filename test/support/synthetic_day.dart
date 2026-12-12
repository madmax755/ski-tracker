import 'dart:math' as math;

import 'package:skitracker/core/geo.dart';
import 'package:skitracker/core/track_point.dart';

/// Ground truth for a generated day.
class SyntheticTruth {
  int runCount = 0;
  int liftCount = 0;
  double verticalDescentM = 0;
  double skiDistanceM = 0;
  double topSpeed = 0;
  double liftSeconds = 0;
  double skiSeconds = 0;
  double idleSeconds = 0;
  double maxAltitudeM = 0;
  double liftVerticalM = 0;
}

class SyntheticDay {
  final List<TrackPoint> points;
  final SyntheticTruth truth;
  SyntheticDay(this.points, this.truth);
}

enum _Kind { idle, lift, ski }

/// Generates a noisy GPS recording of a ski day, the way a phone would log it:
/// a fix at most once per second, only after moving ~5 m (distance filter),
/// with horizontal jitter, slowly wandering altitude error of up to about
/// +/-10 m, occasional altitude and speed spikes, varying reported accuracy,
/// bad-accuracy fixes and a complete GPS outage.
class SyntheticDayGenerator {
  final math.Random _rng;
  final double distanceFilterM;
  final bool noise;

  // True state.
  double _lat = 45.3250;
  double _lon = 6.5400;
  double _alt = 1850;
  double _t; // seconds since epoch

  // Noise state.
  double _altDrift = 0;
  double _lastEmitLat = double.nan;
  double _lastEmitLon = double.nan;
  double _gapUntil = -1;

  final List<TrackPoint> _points = [];
  final SyntheticTruth truth = SyntheticTruth();

  SyntheticDayGenerator({int seed = 1, this.distanceFilterM = 5, this.noise = true, DateTime? start})
      : _rng = math.Random(seed),
        _t = (start ?? DateTime.utc(2026, 12, 7, 8, 0)).millisecondsSinceEpoch / 1000.0 {
    truth.maxAltitudeM = _alt;
  }

  double get altitude => _alt;
  double get timeSeconds => _t;
  List<TrackPoint> get points => _points;

  double _gauss() {
    // Box-Muller.
    final u1 = math.max(_rng.nextDouble(), 1e-12);
    final u2 = _rng.nextDouble();
    return math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2);
  }

  /// Start a GPS outage lasting [seconds] from now.
  void gpsGap(double seconds) {
    _gapUntil = _t + seconds;
  }

  void _step(_Kind kind, double speed, double vertRate, double bearingDeg, {bool force = false}) {
    // Advance the truth by one second.
    final d = destination(_lat, _lon, bearingDeg, speed);
    _lat = d.lat;
    _lon = d.lon;
    _alt += vertRate;
    _t += 1;
    if (_alt > truth.maxAltitudeM) truth.maxAltitudeM = _alt;
    switch (kind) {
      case _Kind.ski:
        truth.skiSeconds += 1;
        truth.skiDistanceM += math.sqrt(speed * speed + vertRate * vertRate);
        if (vertRate < 0) truth.verticalDescentM += -vertRate;
        // Along the slope, as the classifier gives it.
        final along = math.sqrt(speed * speed + vertRate * vertRate);
        if (along > truth.topSpeed) truth.topSpeed = along;
      case _Kind.lift:
        truth.liftSeconds += 1;
        truth.liftVerticalM += vertRate;
      case _Kind.idle:
        truth.idleSeconds += 1;
    }
    _emit(speed, bearingDeg, force: force);
  }

  void _emit(double trueSpeed, double bearingDeg, {bool force = false}) {
    // Altitude error wanders slowly (AR(1)) within roughly +/-10 m.
    if (noise) {
      _altDrift = 0.985 * _altDrift + _gauss() * 0.7;
      _altDrift = _altDrift.clamp(-10.0, 10.0);
    }
    if (_t < _gapUntil) return;
    double lat = _lat, lon = _lon, alt = _alt, speed = trueSpeed, acc = 5;
    if (noise) {
      final j = destination(_lat, _lon, _rng.nextDouble() * 360, (_gauss() * 2.5).abs());
      lat = j.lat;
      lon = j.lon;
      alt = _alt + _altDrift + _gauss() * 2.0;
      acc = 4 + _rng.nextDouble() * 10;
      speed = math.max(0, trueSpeed + _gauss() * 0.4);
      final r = _rng.nextDouble();
      if (r < 0.004) {
        // Altitude spike.
        alt += (_rng.nextBool() ? 1 : -1) * (50 + _rng.nextDouble() * 80);
      } else if (r < 0.007) {
        // Speed spike on a single fix.
        speed = 40 + _rng.nextDouble() * 15;
      } else if (r < 0.012) {
        // A poor fix: far off and flagged with bad accuracy.
        final far = destination(_lat, _lon, _rng.nextDouble() * 360, 60 + _rng.nextDouble() * 80);
        lat = far.lat;
        lon = far.lon;
        acc = 45 + _rng.nextDouble() * 60;
      }
    }
    // Distance filter as applied by the OS on the measured position.
    if (!force && !_lastEmitLat.isNaN) {
      if (haversine(_lastEmitLat, _lastEmitLon, lat, lon) < distanceFilterM) return;
    }
    _lastEmitLat = lat;
    _lastEmitLon = lon;
    _points.add(TrackPoint(
      t: (_t * 1000).round(),
      lat: lat,
      lon: lon,
      alt: alt,
      speed: speed,
      accuracy: acc,
      heading: bearingDeg % 360,
    ));
  }

  /// Standing still (lift queue, lunch, waiting for friends).
  void idle(double seconds) {
    for (int i = 0; i < seconds; i++) {
      _step(_Kind.idle, 0, 0, 0);
    }
  }

  /// Shuffling around on foot / in a queue.
  void shuffle(double seconds, {double speed = 0.8, double bearingDeg = 90}) {
    for (int i = 0; i < seconds; i++) {
      _step(_Kind.idle, speed, 0, bearingDeg + 40 * math.sin(i / 7));
    }
  }

  /// Ride a lift that climbs [gainM] at [speed] m/s along [bearingDeg].
  /// [stallAt] (0..1) inserts a slow, flat mid-station section of [stallSeconds].
  void lift({
    required double gainM,
    required double speed,
    required double vertRate,
    double bearingDeg = 200,
    double? stallAt,
    double stallSeconds = 40,
  }) {
    truth.liftCount++;
    final seconds = (gainM / vertRate).round();
    for (int i = 0; i < seconds; i++) {
      if (stallAt != null && i == (seconds * stallAt).round()) {
        for (int k = 0; k < stallSeconds; k++) {
          _step(_Kind.lift, 1.0, 0, bearingDeg);
        }
      }
      _step(_Kind.lift, speed, vertRate, bearingDeg);
    }
  }

  /// Ride a gondola DOWN: dead straight, constant speed.
  void liftDown({required double dropM, double speed = 5.5, double vertRate = 1.4, double bearingDeg = 20}) {
    truth.liftCount++;
    final seconds = (dropM / vertRate).round();
    for (int i = 0; i < seconds; i++) {
      // A touch of sway and pylon slow-downs, as on a real cabin.
      _step(_Kind.lift, speed * (1 + 0.03 * math.sin(i / 25.0)), -vertRate, bearingDeg);
    }
  }

  /// Ski down [dropM] with linked turns. [speed] is the average, the actual
  /// speed oscillates by +/-[speedVariation] (fraction). [slope] is the vertical
  /// metres lost per metre travelled horizontally.
  void ski({
    required double dropM,
    required double speed,
    double slope = 0.25,
    double bearingDeg = 20,
    double speedVariation = 0.25,
    double turnDeg = 35,
    bool countRun = false,
  }) {
    if (countRun) truth.runCount++;
    double remaining = dropM;
    int i = 0;
    while (remaining > 0) {
      final v = speed * (1 + speedVariation * math.sin(i / 9.0));
      double vr = v * slope;
      if (vr > remaining) vr = remaining;
      _step(_Kind.ski, v, -vr, bearingDeg + turnDeg * math.sin(i / 3.5));
      remaining -= vr;
      i++;
    }
  }

  /// Hold an exact speed in a straight line (a schuss) for [seconds].
  void schuss({required double seconds, required double speed, double slope = 0.3, double bearingDeg = 20}) {
    for (int i = 0; i < seconds; i++) {
      _step(_Kind.ski, speed, -speed * slope, bearingDeg);
    }
  }

  /// Slow, nearly flat traverse along a cat track.
  void catTrack({required double seconds, double speed = 4, double vertRate = -0.15, double bearingDeg = 80}) {
    for (int i = 0; i < seconds; i++) {
      _step(_Kind.ski, speed + 0.6 * math.sin(i / 5), vertRate, bearingDeg + 8 * math.sin(i / 11));
    }
  }

  /// Short uphill skate/herringbone in the middle of a run.
  void skateUphill({required double seconds, double speed = 1.6, double vertRate = 0.3, double bearingDeg = 80}) {
    for (int i = 0; i < seconds; i++) {
      _step(_Kind.ski, speed, vertRate, bearingDeg);
    }
  }

  SyntheticDay build() => SyntheticDay(List.unmodifiable(_points), truth);

  /// A full day: chairlift, gondola with mid-station, long drag lift, four runs,
  /// lunch in the middle of a run, a GPS outage, a cat track and an uphill skate.
  static SyntheticDay fullDay({int seed = 1, bool noise = true}) {
    final g = SyntheticDayGenerator(seed: seed, noise: noise);
    // Leave the chalet, shuffle to the first lift, queue.
    g.idle(60);
    g.shuffle(90);
    g.idle(120);

    // 1. Chairlift, +504 m in 7 min.
    g.lift(gainM: 504, speed: 5.0, vertRate: 1.2, bearingDeg: 200);
    g.shuffle(15, speed: 1.5);
    g.idle(60);
    // Run 1: back down the same vertical.
    g.ski(dropM: 504, speed: 14, slope: 0.25, bearingDeg: 20, countRun: true);
    g.shuffle(20);
    g.idle(180); // lift queue

    // 2. Gondola with a slow mid-station, +900 m in 10 min.
    g.lift(gainM: 900, speed: 6.0, vertRate: 1.5, bearingDeg: 215, stallAt: 0.5);
    g.shuffle(20, speed: 1.2);
    g.idle(45);
    // Run 2: long descent with lunch, GPS outage, cat track and a short skate.
    g.ski(dropM: 450, speed: 13, slope: 0.28, bearingDeg: 35, countRun: true);
    g.shuffle(15);
    g.idle(45 * 60); // lunch on the terrace
    g.shuffle(15);
    g.ski(dropM: 150, speed: 12, slope: 0.25, bearingDeg: 35);
    g.gpsGap(90);
    g.ski(dropM: 150, speed: 12, slope: 0.25, bearingDeg: 30);
    g.catTrack(seconds: 150); // -22.5 m
    g.skateUphill(seconds: 30); // +9 m
    final left = g.altitude - 1850;
    g.ski(dropM: left, speed: 11, slope: 0.22, bearingDeg: 50);
    g.shuffle(20);
    g.idle(240);

    // 3. Long drag lift: slow and shallow, +288 m in 8 min.
    g.lift(gainM: 288, speed: 3.0, vertRate: 0.6, bearingDeg: 185);
    g.shuffle(10);
    g.idle(30);
    // Run 3: gentle blue at beginner pace.
    g.ski(dropM: 288, speed: 7, slope: 0.17, bearingDeg: 5, countRun: true);
    g.idle(120);

    // 4. Chairlift again, then a fast last run with a straight schuss.
    g.lift(gainM: 504, speed: 5.0, vertRate: 1.2, bearingDeg: 200);
    g.idle(40);
    g.ski(dropM: 200, speed: 15, slope: 0.3, bearingDeg: 20, countRun: true);
    g.schuss(seconds: 10, speed: 24, slope: 0.3);
    g.ski(dropM: g.altitude - 1850, speed: 14, slope: 0.26, bearingDeg: 25);
    g.shuffle(30);
    g.idle(180);
    return g.build();
  }
}

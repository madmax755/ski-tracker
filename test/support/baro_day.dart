import 'dart:math' as math;

import 'package:skitracker/core/geo.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/track_point.dart';

import 'track_sketch.dart';

/// What the skier is really doing in a second of a [BaroDay].
enum Phase { idle, ski, chair, cabin }

/// A day recorded by a phone with a barometer, with the truth beside it.
///
/// GPS altitude wanders slowly by up to about 10 m in the open and swings by
/// 50-150 m, with missing fixes, inside a cabin. Pressure comes from the true
/// height through an atmosphere [tempOffsetK] off the standard one, plus a
/// weather drift of [driftHpa] over the day, sensor noise, wind gusts on
/// open chairs, a door slamming at each cabin station and the phone moving
/// from pocket to hand now and then. It starts [lateS] after the recording,
/// drops out for six minutes (at lunch, or with [gapInCabin] near the top
/// of a cabin ride) and misses one reading in fifty.
class BaroDay {
  final math.Random _rng;
  final double tempOffsetK;
  final double driftHpa;
  final int lateS;
  final bool cabins;

  /// The barometer stops for six minutes near the top of the long cabin
  /// ride instead of at lunch.
  final bool gapInCabin;

  double _lat = 45.30, _lon = 6.53, _h = 1800;
  int _s = 0; // seconds since the start
  final int _t0 = DateTime.utc(2026, 12, 6, 8, 30).millisecondsSinceEpoch;

  // Noise state.
  double _gpsDrift = 0, _east = 0, _north = 0;
  double _cabinAmp = 0, _cabinP1 = 100, _cabinP2 = 170, _cabinPh1 = 0, _cabinPh2 = 0;
  final List<({int from, int to, double hPa})> _bumps = [];
  int _noPressureFrom = -100000;
  int get _noPressureTo => _noPressureFrom + 360;

  final List<TrackPoint> points = [];

  /// Per recorded fix: the true height and phase.
  final List<double> trueAlt = [];
  final List<Phase> phases = [];

  /// Per second: the true height and phase.
  final List<double> secondAlt = [];
  final List<Phase> secondPhase = [];

  final List<MapWay> lines = [];
  int lifts = 0, runs = 0;
  double descentM = 0, climbM = 0, maxAltM = 0;

  BaroDay({int seed = 1, this.tempOffsetK = -12, this.driftHpa = -3, this.lateS = 45, this.cabins = true, this.gapInCabin = false})
      : _rng = math.Random(seed) {
    _plan();
  }

  double _gauss() {
    final u1 = math.max(_rng.nextDouble(), 1e-12);
    return math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * _rng.nextDouble());
  }

  /// Pressure (hPa) at height [h] in an atmosphere [tempOffsetK] off standard.
  double _pressureAt(double h) {
    final ts = 288.15 + tempOffsetK;
    return 1013.25 * math.pow(1 - 0.0065 * h / ts, 5.25588);
  }

  void _second(Phase phase, double speed, double vertRate, double bearing) {
    final d = destination(_lat, _lon, bearing, speed);
    _lat = d.lat;
    _lon = d.lon;
    _h += vertRate;
    _s++;
    maxAltM = math.max(maxAltM, _h);
    secondAlt.add(_h);
    secondPhase.add(phase);
    if (phase == Phase.ski && vertRate < 0) descentM -= vertRate;
    if (phase == Phase.chair || phase == Phase.cabin) climbM += vertRate;
    _emit(phase, speed, bearing);
  }

  void _emit(Phase phase, double speed, double bearing) {
    _gpsDrift = (0.985 * _gpsDrift + _gauss() * 0.7).clamp(-10.0, 10.0);
    _east = 0.97 * _east + _gauss() * 0.6;
    _north = 0.97 * _north + _gauss() * 0.6;
    final inCabin = phase == Phase.cabin;
    if (phase == Phase.idle && _s % 5 != 0) return; // standing: fewer fixes
    if (inCabin && _rng.nextDouble() < 0.08) return;
    double alt = _h + _gpsDrift + _gauss() * 2;
    double acc = 4 + _rng.nextDouble() * 8;
    if (inCabin) {
      alt += _cabinAmp *
              (0.7 * math.sin(2 * math.pi * _s / _cabinP1 + _cabinPh1) +
                  0.3 * math.sin(2 * math.pi * _s / _cabinP2 + _cabinPh2)) +
          _gauss() * 5;
      acc = 12 + _rng.nextDouble() * 22;
    }
    final off = destination(_lat, _lon, 90, _east * (inCabin ? 3 : 1));
    final pos = destination(off.lat, off.lon, 0, _north * (inCabin ? 3 : 1));
    points.add(TrackPoint(
      t: _t0 + _s * 1000,
      lat: pos.lat,
      lon: pos.lon,
      alt: alt,
      speed: math.max(0, speed + _gauss() * (inCabin ? 1.0 : 0.4)),
      accuracy: acc,
      heading: bearing % 360,
      pressure: _pressure(phase),
    ));
    trueAlt.add(_h);
    phases.add(phase);
  }

  double _pressure(Phase phase) {
    if (_s < lateS) return -1;
    if (_s >= _noPressureFrom && _s < _noPressureTo) return -1;
    if (_rng.nextDouble() < 0.02) return -1;
    final dayFrac = _s / (8 * 3600);
    final base = _pressureAt(_h);
    double p = base + (driftHpa * dayFrac + 0.4 * math.sin(2 * math.pi * dayFrac * 1.5)) * base / 1013.25;
    p += _gauss() * 0.03;
    // Wind on an open chair: gusts of a few seconds.
    if (phase == Phase.chair && _rng.nextDouble() < 0.06) {
      final len = 2 + _rng.nextInt(4);
      _bumps.add((from: _s, to: _s + len, hPa: (_rng.nextBool() ? 1 : -1) * (0.1 + _rng.nextDouble() * 0.3)));
    }
    // The phone from pocket to hand and back.
    if (_rng.nextDouble() < 1 / 900) {
      _bumps.add((from: _s, to: _s + 3, hPa: (_rng.nextBool() ? 1 : -1) * 0.25));
    }
    for (final b in _bumps) {
      if (_s >= b.from && _s < b.to) p += b.hPa * math.sin(math.pi * (_s - b.from + 0.5) / (b.to - b.from));
    }
    _bumps.removeWhere((b) => b.to < _s);
    return p;
  }

  Place get _here => (lat: _lat, lon: _lon);

  void stand(int seconds) {
    for (int i = 0; i < seconds; i++) {
      _second(Phase.idle, 0, 0, 0);
    }
  }

  void walk(int seconds, {double bearing = 90}) {
    for (int i = 0; i < seconds; i++) {
      _second(Phase.idle, 0.9, 0, bearing + 40 * math.sin(i / 7));
    }
  }

  void ski(double dropM, {double speed = 12, double bearing = 30, double slope = 0.25}) {
    runs++;
    double left = dropM;
    for (int i = 0; left > 0; i++) {
      final v = speed * (1 + 0.25 * math.sin(i / 9.0));
      final vr = math.min(v * slope, left);
      _second(Phase.ski, v, -vr, bearing + 35 * math.sin(2 * math.pi * i / 22));
      left -= vr;
    }
  }

  void lift(String name, {required double gainM, required double alongM, required double speed, required double bearing, bool cabin = false}) {
    lifts++;
    final from = _here;
    final seconds = (alongM / speed).round();
    final phase = cabin && cabins ? Phase.cabin : Phase.chair;
    if (phase == Phase.cabin) {
      _cabinAmp = 50 + _rng.nextDouble() * 100;
      _cabinP1 = 60 + _rng.nextDouble() * 80;
      _cabinP2 = 120 + _rng.nextDouble() * 80;
      _cabinPh1 = _rng.nextDouble() * 6.3;
      _cabinPh2 = _rng.nextDouble() * 6.3;
      _bumps.add((from: _s, to: _s + 2, hPa: 0.35));
    }
    // A hole of 30-60 s somewhere in a cabin ride (a pylon, the station roof).
    final holeAt = phase == Phase.cabin ? seconds ~/ 4 + _rng.nextInt(seconds ~/ 2) : -1;
    final holeLen = 30 + _rng.nextInt(30);
    for (int i = 0; i < seconds; i++) {
      if (i >= holeAt && i < holeAt + holeLen && holeAt >= 0) {
        final d = destination(_lat, _lon, bearing, alongM / seconds);
        _lat = d.lat;
        _lon = d.lon;
        _h += gainM / seconds;
        _s++;
        climbM += gainM / seconds;
        maxAltM = math.max(maxAltM, _h);
        secondAlt.add(_h);
        secondPhase.add(phase);
        continue;
      }
      _second(phase, alongM / seconds, gainM / seconds, bearing);
    }
    if (phase == Phase.cabin) _bumps.add((from: _s, to: _s + 2, hPa: 0.35));
    lines.add(liftLine(name, cabin ? LiftType.gondola : LiftType.chairLift, [from, _here]));
  }

  void _plan() {
    stand(120);
    walk(60);
    lift('Masse 1', gainM: 520, alongM: 2300, speed: 5, bearing: 200, cabin: true);
    stand(60);
    ski(520, bearing: 20);
    walk(30);
    stand(150);
    if (gapInCabin) _noPressureFrom = _s + 600;
    lift('Pointe de la Masse', gainM: 950, alongM: 3900, speed: 5, bearing: 205, cabin: true);
    stand(45);
    ski(450, bearing: 30);
    stand(150);
    lift('Granges', gainM: 300, alongM: 1000, speed: 2.4, bearing: 190);
    stand(40);
    ski(500, speed: 14, bearing: 15);
    walk(20);
    if (!gapInCabin) _noPressureFrom = _s + 600;
    stand(50 * 60); // lunch
    walk(20);
    lift('Stade', gainM: 220, alongM: 900, speed: 2.8, bearing: 180);
    ski(520, bearing: 35, speed: 10);
    stand(120);
    lift('Bruyeres', gainM: 480, alongM: 1500, speed: 2.4, bearing: 190);
    stand(30);
    ski(300, bearing: 10);
    stand(90);
    lift('Roc', gainM: 260, alongM: 1100, speed: 2.3, bearing: 200);
    ski(_h - 1800, bearing: 25, speed: 13);
    walk(40);
    stand(180);
  }

  /// The same fixes as a phone without a barometer would have stored them.
  List<TrackPoint> get withoutPressure => [
        for (final p in points)
          TrackPoint(
              t: p.t, lat: p.lat, lon: p.lon, alt: p.alt, speed: p.speed, accuracy: p.accuracy, heading: p.heading),
      ];

  /// The fixes with their true height and no pressure: the best the
  /// classifier could do.
  List<TrackPoint> get perfect => [
        for (int i = 0; i < points.length; i++)
          TrackPoint(
              t: points[i].t,
              lat: points[i].lat,
              lon: points[i].lon,
              alt: trueAlt[i],
              speed: points[i].speed,
              accuracy: points[i].accuracy,
              heading: points[i].heading),
      ];

  /// The true height at time [t] (ms).
  double trueAt(int t) => secondAlt[((t - _t0) ~/ 1000 - 1).clamp(0, secondAlt.length - 1)];

  Activity truthAt(int t) => switch (secondPhase[((t - _t0) ~/ 1000 - 1).clamp(0, secondPhase.length - 1)]) {
        Phase.idle => Activity.idle,
        Phase.ski => Activity.skiing,
        Phase.chair || Phase.cabin => Activity.lift,
      };
}

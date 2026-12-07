import 'dart:math' as math;

import 'track_point.dart';

/// Altitude from the barometer, held to GPS.
///
/// Pressure gives the shape of the day to within a metre or two: from one
/// second to the next, in a cabin as in the open. What it lacks is an origin
/// (the weather moves it by 10 m per hPa, several hPa a day) and an exact
/// scale (the air is rarely the temperature the standard atmosphere assumes:
/// 10 K colder makes every climb read about 4 % too big). GPS has both, but
/// wanders by 5-10 m in the open and by 50-150 m inside a cabin. So the
/// pressure height x of each fix is mapped onto GPS by a straight line
///
///     altitude = Y + k (x - X)
///
/// fitted to (x, GPS) over the last [timeConstantS] or so, each fix weighted
/// by its reported accuracy and by how well it agrees with the line already
/// fitted (Huber: a fix far off pulls by [huberM] at most, so a cabin's wild
/// GPS, a cold start or a reflection hardly moves it). The slope k leans on
/// 1 until the fixes span enough height to say otherwise.
///
/// Strictly causal: the altitude of a fix depends only on the fixes up to
/// it, so a stretch [IncrementalAnalyzer] has frozen keeps its altitude, and
/// a stored day gives exactly what was seen live. Fixes without a pressure
/// keep their GPS altitude, carrying over the difference to the last fused
/// value at first, so a missing reading makes no step; a recording without
/// any pressure comes out exactly as GPS.
class AltitudeFusion {
  /// How long the fit remembers, seconds. Long enough to sit out a cabin ride
  /// and the GPS wander, short enough to follow the weather.
  static const double timeConstantS = 1200;

  /// Residual (m) beyond which a fix pulls with a fixed force only.
  static const double huberM = 8;

  /// Spread of pressure height (m) the fixes must cover before their own
  /// slope counts as much as the standard atmosphere's.
  static const double priorSpreadM = 80;

  /// The slope is kept between these: -40 °C to +40 °C off standard.
  static const double minScale = 0.85;
  static const double maxScale = 1.15;

  /// The longest stretch of time one fix stands for (s): fixes come every
  /// second while moving, more rarely when standing still.
  static const double maxFixWeightS = 5;

  /// Without a pressure, the difference to GPS of the last fused fix is kept
  /// for [gapHoldMs], then fades over [gapFadeMs].
  static const int gapHoldMs = 10000;
  static const int gapFadeMs = 60000;

  /// Plausible readings, hPa (as [PressureTrack]).
  static bool usable(double hPa) => hPa >= 300 && hPa <= 1100;

  /// Height (m) of [hPa] in the standard atmosphere.
  static double standardHeight(double hPa) => 44330.77 * (1 - math.pow(hPa / 1013.25, 0.1902632));

  /// One value per fix added, in order.
  final List<double> values = [];

  bool _started = false;
  double _x0 = 0, _y0 = 0;
  double _w = 0, _sx = 0, _sy = 0, _sxx = 0, _sxy = 0;
  int _lastT = 0;
  double _gap = 0;

  /// Whether any fix so far had a pressure.
  bool get usesPressure => _started;

  /// The altitude of [p], which follows the fixes added before.
  double add(TrackPoint p) {
    final y = p.alt;
    double out;
    if (!usable(p.pressure)) {
      out = _started ? y + _gap * math.exp(-math.max(0, p.t - _lastT - gapHoldMs) / gapFadeMs) : y;
    } else if (!_started) {
      _started = true;
      _x0 = standardHeight(p.pressure);
      _y0 = y;
      _learn(0, 0, 1, _weight(p, 0));
      out = y;
    } else {
      final x = standardHeight(p.pressure) - _x0;
      final dt = (p.t - _lastT) / 1000;
      // Never to nothing: after a very long pause the old fit still stands
      // until the new fixes outweigh it.
      final fade = math.max(1e-9, math.exp(-math.max(0, dt) / timeConstantS));
      _w *= fade;
      _sx *= fade;
      _sy *= fade;
      _sxx *= fade;
      _sxy *= fade;
      final mx = _sx / _w, my = _sy / _w;
      final cxx = math.max(0.0, _sxx / _w - mx * mx), cxy = _sxy / _w - mx * my;
      const prior = priorSpreadM * priorSpreadM;
      final k = ((cxy + prior) / (cxx + prior)).clamp(minScale, maxScale);
      final fit = my + k * (x - mx);
      final r = y - _y0 - fit;
      _learn(x, y - _y0, math.min(dt, maxFixWeightS), _weight(p, r));
      out = _y0 + fit;
    }
    if (usable(p.pressure)) {
      _gap = out - y;
      _lastT = p.t;
    }
    values.add(out);
    return out;
  }

  void _learn(double x, double y, double seconds, double w) {
    final ww = math.max(0.0, seconds) * w;
    _w += ww;
    _sx += ww * x;
    _sy += ww * y;
    _sxx += ww * x * x;
    _sxy += ww * x * y;
  }

  /// Weight of a fix [r] metres off the fit: by its accuracy, then Huber.
  static double _weight(TrackPoint p, double r) {
    final acc = p.accuracy;
    final a = acc <= 10 ? 1.0 : 100 / (acc * acc);
    return r.abs() <= huberM ? a : a * huberM / r.abs();
  }
}

/// [AltitudeFusion] over [pts]: one altitude per fix. Without any pressure
/// the fixes' own altitudes, unchanged.
List<double> fusedAltitude(List<TrackPoint> pts) {
  final f = AltitudeFusion();
  for (final p in pts) {
    f.add(p);
  }
  return f.values;
}

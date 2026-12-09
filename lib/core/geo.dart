import 'dart:math' as math;

const double earthRadiusM = 6371008.8;
const double _deg2rad = math.pi / 180.0;

/// Great-circle distance in metres.
double haversine(double lat1, double lon1, double lat2, double lon2) {
  final dLat = (lat2 - lat1) * _deg2rad;
  final dLon = (lon2 - lon1) * _deg2rad;
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * _deg2rad) * math.cos(lat2 * _deg2rad) * math.sin(dLon / 2) * math.sin(dLon / 2);
  return 2 * earthRadiusM * math.asin(math.min(1.0, math.sqrt(a)));
}

/// Distance in metres between two nearby points, the earth taken as flat
/// around the first: cheap, and right to within a metre across a ski area.
double flatDistanceM(double lat1, double lon1, double lat2, double lon2) {
  final dy = (lat2 - lat1) * 111320;
  final dx = (lon2 - lon1) * 111320 * math.cos(lat1 * math.pi / 180);
  return math.sqrt(dx * dx + dy * dy);
}

/// Initial bearing from point 1 to point 2 in degrees [0, 360).
double bearing(double lat1, double lon1, double lat2, double lon2) {
  final p1 = lat1 * _deg2rad;
  final p2 = lat2 * _deg2rad;
  final dl = (lon2 - lon1) * _deg2rad;
  final y = math.sin(dl) * math.cos(p2);
  final x = math.cos(p1) * math.sin(p2) - math.sin(p1) * math.cos(p2) * math.cos(dl);
  return (math.atan2(y, x) / _deg2rad + 360.0) % 360.0;
}

/// Point reached by travelling [distanceM] from (lat, lon) on [bearingDeg].
({double lat, double lon}) destination(double lat, double lon, double bearingDeg, double distanceM) {
  final d = distanceM / earthRadiusM;
  final b = bearingDeg * _deg2rad;
  final p1 = lat * _deg2rad;
  final l1 = lon * _deg2rad;
  final p2 = math.asin(math.sin(p1) * math.cos(d) + math.cos(p1) * math.sin(d) * math.cos(b));
  final l2 = l1 + math.atan2(math.sin(b) * math.sin(d) * math.cos(p1), math.cos(d) - math.sin(p1) * math.sin(p2));
  return (lat: p2 / _deg2rad, lon: l2 / _deg2rad);
}

/// Distance in metres from point P to the segment A-B (flat-earth approximation,
/// fine for the few hundred metres we use it over).
double distanceToSegment(
    double pLat, double pLon, double aLat, double aLon, double bLat, double bLon) {
  final mPerDegLat = earthRadiusM * _deg2rad;
  final mPerDegLon = mPerDegLat * math.cos(pLat * _deg2rad);
  final ax = (aLon - pLon) * mPerDegLon;
  final ay = (aLat - pLat) * mPerDegLat;
  final bx = (bLon - pLon) * mPerDegLon;
  final by = (bLat - pLat) * mPerDegLat;
  final dx = bx - ax;
  final dy = by - ay;
  final len2 = dx * dx + dy * dy;
  double t = len2 == 0 ? 0 : -(ax * dx + ay * dy) / len2;
  if (t < 0) t = 0;
  if (t > 1) t = 1;
  final cx = ax + t * dx;
  final cy = ay + t * dy;
  return math.sqrt(cx * cx + cy * cy);
}

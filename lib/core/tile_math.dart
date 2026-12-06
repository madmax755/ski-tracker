import 'dart:math' as math;

/// A lat/lon box.
class GeoBounds {
  final double south;
  final double west;
  final double north;
  final double east;
  const GeoBounds({required this.south, required this.west, required this.north, required this.east});

  bool contains(double lat, double lon) => lat >= south && lat <= north && lon >= west && lon <= east;

  double get centerLat => (south + north) / 2;
  double get centerLon => (west + east) / 2;

  bool intersects(GeoBounds o) => o.south <= north && o.north >= south && o.west <= east && o.east >= west;

  /// Approximate ground size in kilometres (width at the middle latitude).
  double get widthKm => (east - west) * 111.32 * math.cos(centerLat * math.pi / 180.0);
  double get heightKm => (north - south) * 111.32;

  /// Grown by [fraction] of its size on every side.
  GeoBounds expanded(double fraction) {
    final dLat = (north - south) * fraction, dLon = (east - west) * fraction;
    return GeoBounds(south: south - dLat, west: west - dLon, north: north + dLat, east: east + dLon);
  }

  List<double> toJson() => [south, west, north, east];

  static GeoBounds? fromJson(Object? j) {
    if (j is! List || j.length != 4 || j.any((v) => v is! num)) return null;
    final v = [for (final e in j) (e as num).toDouble()];
    if (v[0] >= v[2] || v[1] >= v[3]) return null;
    return GeoBounds(south: v[0], west: v[1], north: v[2], east: v[3]);
  }

  @override
  String toString() => 'GeoBounds($south, $west, $north, $east)';
}

/// Web-Mercator position of a longitude / latitude as a fraction of the world
/// (0..1, origin top-left): multiply by `256 * 2^zoom` for map pixels.
double mercatorX(double lon) => (lon + 180.0) / 360.0;

double mercatorY(double lat) {
  final r = lat.clamp(-85.05112878, 85.05112878) * math.pi / 180.0;
  return (1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2;
}

double lonFromMercatorX(double x) => x * 360.0 - 180.0;

double latFromMercatorY(double y) => math.atan(_sinh(math.pi * (1 - 2 * y))) * 180.0 / math.pi;

double _sinh(double v) => (math.exp(v) - math.exp(-v)) / 2;

/// Les Trois Vallees: Courchevel, Meribel, Les Menuires, Val Thorens, Orelle.
const threeValleysBounds = GeoBounds(south: 45.25, west: 6.45, north: 45.45, east: 6.70);

class TileId {
  final int z;
  final int x;
  final int y;
  const TileId(this.z, this.x, this.y);

  @override
  bool operator ==(Object other) => other is TileId && other.z == z && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(z, x, y);

  @override
  String toString() => '$z/$x/$y';
}

int lonToTileX(double lon, int z) {
  final n = 1 << z;
  return (((lon + 180.0) / 360.0) * n).floor().clamp(0, n - 1);
}

int latToTileY(double lat, int z) {
  final n = 1 << z;
  final r = lat * math.pi / 180.0;
  final y = (1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2 * n;
  return y.floor().clamp(0, n - 1);
}

/// Number of tiles covering [b] for zooms [minZoom]..[maxZoom], without
/// building the list.
int tileCountForBounds(GeoBounds b, int minZoom, int maxZoom) {
  int n = 0;
  for (int z = minZoom; z <= maxZoom; z++) {
    n += (lonToTileX(b.east, z) - lonToTileX(b.west, z) + 1) * (latToTileY(b.south, z) - latToTileY(b.north, z) + 1);
  }
  return n;
}

/// All slippy-map tiles covering [b] for zooms [minZoom]..[maxZoom], low zoom first.
List<TileId> tilesForBounds(GeoBounds b, int minZoom, int maxZoom) {
  final out = <TileId>[];
  for (int z = minZoom; z <= maxZoom; z++) {
    final x0 = lonToTileX(b.west, z);
    final x1 = lonToTileX(b.east, z);
    final y0 = latToTileY(b.north, z);
    final y1 = latToTileY(b.south, z);
    for (int x = x0; x <= x1; x++) {
      for (int y = y0; y <= y1; y++) {
        out.add(TileId(z, x, y));
      }
    }
  }
  return out;
}

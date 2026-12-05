import 'dart:math' as math;

/// A lat/lon box.
class GeoBounds {
  final double south;
  final double west;
  final double north;
  final double east;
  const GeoBounds({required this.south, required this.west, required this.north, required this.east});

  bool contains(double lat, double lon) => lat >= south && lat <= north && lon >= west && lon <= east;
}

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

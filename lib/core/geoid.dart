import 'dart:typed_data';

/// Height of the geoid ("sea level") above the WGS84 ellipsoid, from a coarse
/// EGM96 grid.
///
/// Android's GPS altitude is height above the ellipsoid; subtracting this
/// value for the same place gives height above sea level, which is what maps
/// and piste signs show. The difference is about +52 m in the French Alps,
/// -13 m in Colorado, +34 m in Hokkaido.
///
/// The grid (built by tool/make_geoid.py from NGA's 15-minute EGM96 grid) has
/// a node every 30 arc-minutes and is read with bilinear interpolation: within
/// about a metre of the full model in mountains, much better elsewhere.
class GeoidModel {
  final int rows;
  final int columns;
  final int cellsPerDegree;
  final ByteData _data;
  final int _offset;

  GeoidModel._(this.rows, this.columns, this.cellsPerDegree, this._data, this._offset);

  static const int _headerBytes = 12;

  /// Parse the asset. Throws [FormatException] if it is not a complete grid
  /// covering the whole globe.
  factory GeoidModel.parse(ByteData data) {
    if (data.lengthInBytes < _headerBytes ||
        data.getUint8(0) != 0x47 || // G
        data.getUint8(1) != 0x45 || // E
        data.getUint8(2) != 0x4F || // O
        data.getUint8(3) != 0x44) {
      throw const FormatException('not a geoid grid');
    }
    final version = data.getUint16(4, Endian.little);
    final rows = data.getUint16(6, Endian.little);
    final columns = data.getUint16(8, Endian.little);
    final perDegree = data.getUint16(10, Endian.little);
    if (version != 1 || perDegree < 1 || rows != 180 * perDegree + 1 || columns != 360 * perDegree) {
      throw FormatException('unexpected geoid grid: v$version, $rows x $columns, $perDegree per degree');
    }
    if (data.lengthInBytes != _headerBytes + rows * columns * 2) {
      throw FormatException('geoid grid has ${data.lengthInBytes} bytes, expected ${_headerBytes + rows * columns * 2}');
    }
    return GeoidModel._(rows, columns, perDegree, data, _headerBytes);
  }

  // Node value in metres. Rows run from 90 S northwards, columns from 180 W
  // eastwards; values are centimetres.
  double _node(int row, int column) =>
      _data.getInt16(_offset + (row * columns + column) * 2, Endian.little) / 100.0;

  /// Geoid height in metres at [lat], [lon] (degrees; any longitude, east
  /// positive). Subtract it from an ellipsoidal height to get height above
  /// sea level.
  double undulation(double lat, double lon) {
    if (!lat.isFinite || !lon.isFinite) throw ArgumentError('position is not finite');
    final y = (lat.clamp(-90.0, 90.0) + 90.0) * cellsPerDegree;
    // Dart's % is never negative for a positive divisor.
    final x = ((lon + 180.0) % 360.0) * cellsPerDegree;
    int row = y.floor();
    if (row > rows - 2) row = rows - 2;
    final fy = y - row;
    final xf = x.floor();
    final fx = x - xf;
    final c0 = xf % columns;
    final c1 = (c0 + 1) % columns;
    final south = _node(row, c0) * (1 - fx) + _node(row, c1) * fx;
    final north = _node(row + 1, c0) * (1 - fx) + _node(row + 1, c1) * fx;
    return south * (1 - fy) + north * fy;
  }
}

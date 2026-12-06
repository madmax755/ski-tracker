import 'dart:io' show ZLibDecoder;
import 'dart:math' as math;
import 'dart:typed_data';

import 'format.dart';
import 'tile_math.dart';

/// Heights from the elevation tiles the map already draws its relief from
/// ("terrarium" PNGs: height = R * 256 + G + B / 256 - 32768 metres).

/// The zooms heights are read at, best first: 12 is the data's own
/// resolution (about 30 m a pixel in the Alps); 11 is still close enough
/// for the top and bottom of a piste. Coarser tiles would blur a summit.
const List<int> heightZooms = [12, 11];

/// Metres from one terrarium pixel.
double terrariumMetres(int r, int g, int b) => r * 256.0 + g + b / 256.0 - 32768.0;

/// One elevation tile decoded: metres per pixel, row by row. NaN where the
/// tile has no data (a transparent pixel).
class TerrainGrid {
  final int width, height;
  final Float32List metres;
  const TerrainGrid(this.width, this.height, this.metres);

  /// Height at pixel position ([px], [py]) (0..width, 0..height across the
  /// tile), between the four nearest pixel centres. Null where there is no
  /// data or it is not a height on this planet.
  double? at(double px, double py) {
    if (px.isNaN || py.isNaN || px < 0 || py < 0 || px > width || py > height) return null;
    final fx = (px - 0.5).clamp(0.0, width - 1.0), fy = (py - 0.5).clamp(0.0, height - 1.0);
    final x0 = fx.floor(), y0 = fy.floor();
    final x1 = math.min(x0 + 1, width - 1), y1 = math.min(y0 + 1, height - 1);
    final tx = fx - x0, ty = fy - y0;
    double v = 0;
    // A pixel without data spoils the height only if it counts towards it.
    void add(int x, int y, double w) {
      if (w > 0) v += metres[y * width + x] * w;
    }

    add(x0, y0, (1 - tx) * (1 - ty));
    add(x1, y0, tx * (1 - ty));
    add(x0, y1, (1 - tx) * ty);
    add(x1, y1, tx * ty);
    // Deeper than the Dead Sea or higher than Everest: bad data.
    if (v.isNaN || v < -450 || v > 8900) return null;
    return v;
  }
}

/// The tile at zoom [z] holding a point, and where in it the point falls in
/// pixels of a [size]-pixel tile.
({TileId tile, double px, double py}) terrainPixel(double lat, double lon, int z, {int size = 256}) {
  final n = (1 << z).toDouble();
  final wx = mercatorX(lon) * n, wy = mercatorY(lat) * n;
  final x = wx.floor().clamp(0, (1 << z) - 1), y = wy.floor().clamp(0, (1 << z) - 1);
  return (tile: TileId(z, x, y), px: (wx - x) * size, py: (wy - y) * size);
}

/// Decode a terrarium PNG. Null for anything that is not an 8-bit RGB or
/// RGBA picture (the transparent stand-in stored for a missing tile, a
/// damaged file).
TerrainGrid? decodeTerrarium(Uint8List png) {
  final rgba = decodePngRgba(png);
  if (rgba == null) return null;
  final n = rgba.width * rgba.height;
  final out = Float32List(n);
  final p = rgba.pixels;
  for (int i = 0, j = 0; i < n; i++, j += 4) {
    out[i] = p[j + 3] == 0 ? double.nan : terrariumMetres(p[j], p[j + 1], p[j + 2]);
  }
  return TerrainGrid(rgba.width, rgba.height, out);
}

/// A minimal PNG reader: 8-bit truecolour (with or without alpha), not
/// interlaced, which is what elevation tiles are. Null for anything else.
({int width, int height, Uint8List pixels})? decodePngRgba(Uint8List png) {
  const signature = [137, 80, 78, 71, 13, 10, 26, 10];
  if (png.length < 33) return null;
  for (int i = 0; i < 8; i++) {
    if (png[i] != signature[i]) return null;
  }
  final data = ByteData.sublistView(png);
  int width = 0, height = 0, channels = 0;
  final idat = BytesBuilder(copy: false);
  int pos = 8;
  while (pos + 8 <= png.length) {
    final length = data.getUint32(pos);
    final type = String.fromCharCodes(png, pos + 4, pos + 8);
    final start = pos + 8, end = start + length;
    if (end + 4 > png.length) return null;
    if (type == 'IHDR') {
      if (length < 13) return null;
      width = data.getUint32(start);
      height = data.getUint32(start + 4);
      final depth = png[start + 8], colour = png[start + 9], interlace = png[start + 12];
      if (depth != 8 || interlace != 0) return null;
      channels = switch (colour) { 2 => 3, 6 => 4, _ => 0 };
      if (channels == 0 || width == 0 || height == 0 || width > 4096 || height > 4096) return null;
    } else if (type == 'IDAT') {
      idat.add(Uint8List.sublistView(png, start, end));
    } else if (type == 'IEND') {
      break;
    }
    pos = end + 4; // past the CRC
  }
  if (channels == 0) return null;
  final List<int> raw;
  try {
    raw = ZLibDecoder().convert(idat.takeBytes());
  } catch (_) {
    return null;
  }
  final stride = width * channels;
  if (raw.length < height * (stride + 1)) return null;
  final rows = Uint8List(height * stride);
  for (int y = 0; y < height; y++) {
    final filter = raw[y * (stride + 1)];
    final src = y * (stride + 1) + 1, dst = y * stride, up = dst - stride;
    for (int i = 0; i < stride; i++) {
      final x = raw[src + i];
      final a = i >= channels ? rows[dst + i - channels] : 0;
      final b = y > 0 ? rows[up + i] : 0;
      final c = y > 0 && i >= channels ? rows[up + i - channels] : 0;
      final int v;
      switch (filter) {
        case 0:
          v = x;
        case 1:
          v = x + a;
        case 2:
          v = x + b;
        case 3:
          v = x + ((a + b) >> 1);
        case 4:
          final p = a + b - c, pa = (p - a).abs(), pb = (p - b).abs(), pc = (p - c).abs();
          v = x + (pa <= pb && pa <= pc ? a : (pb <= pc ? b : c));
        default:
          return null;
      }
      rows[dst + i] = v & 0xff;
    }
  }
  if (channels == 4) return (width: width, height: height, pixels: rows);
  final out = Uint8List(width * height * 4);
  for (int i = 0, j = 0; i < rows.length; i += 3, j += 4) {
    out[j] = rows[i];
    out[j + 1] = rows[i + 1];
    out[j + 2] = rows[i + 2];
    out[j + 3] = 255;
  }
  return (width: width, height: height, pixels: out);
}

/// Below this, a difference of two heights read off 30 m pixels is mostly
/// the pixels: not worth saying.
const double minVerticalM = 20;

/// Up or down between two ends in metres, to the nearest 10, or null when
/// either height is unknown or the difference is too small to trust.
double? verticalBetween(double? a, double? b) {
  if (a == null || b == null) return null;
  final d = (a - b).abs();
  if (d < minVerticalM) return null;
  return (d / 10).round() * 10.0;
}

/// The read-out of a tapped piste or lift: "Red piste · 2.4 km", and under
/// it "610 m drop · avg 25%". Length when there is one worth giving, the
/// vertical only when it is known, the average gradient only with both. The
/// vertical has a line of its own so that a narrow card never breaks the
/// first line in the middle.
String wayFactsLine({required String kind, required bool lift, double? lengthM, double? verticalM}) {
  final length = lengthM != null && lengthM >= 100 ? lengthM : null;
  final what = [
    if (kind.isNotEmpty) kind,
    if (length != null) '${formatDistance(length)} $distanceUnit',
  ].join(' · ');
  final steep = [
    if (verticalM != null) '${formatMetres(verticalM)} m ${lift ? 'climb' : 'drop'}',
    if (!lift && verticalM != null && length != null) 'avg ${(verticalM / length * 100).round()}%',
  ].join(' · ');
  return [what, steep].where((s) => s.isNotEmpty).join('\n');
}

/// Heights along a piste from top to bottom, or a lift from bottom to top:
/// what its profile looks like from the side.
class HeightProfile {
  /// Metres along the way from the left end of the profile, and the height
  /// there; only places whose height is known.
  final List<double> atM, heightM;
  const HeightProfile(this.atM, this.heightM);

  double get lengthM => atM.last;
  double get top => heightM.reduce(math.max);
  double get bottom => heightM.reduce(math.min);

  /// The stretch, about a sixth of the way long, that falls (or climbs)
  /// most for its length: from and to an index of [atM].
  ({int from, int to}) get steepest {
    final span = math.max(1, (atM.length / 6).round());
    var best = (from: 0, to: math.min(span, atM.length - 1));
    double bestGrade = -1;
    for (int i = 0; i + 1 < atM.length; i++) {
      final j = math.min(atM.length - 1, i + span);
      // Only full-length stretches, unless the profile is that short.
      if (j - i < span && i > 0) break;
      final run = atM[j] - atM[i];
      if (run <= 0) continue;
      final grade = (heightM[j] - heightM[i]).abs() / run;
      if (grade > bestGrade) {
        bestGrade = grade;
        best = (from: i, to: j);
      }
    }
    return best;
  }
}

/// A [HeightProfile] from heights read at places [atM] metres along a way
/// (null where not known), turned to run downhill left to right, or uphill
/// for a [climb]. Null when either end is unknown, when more than a quarter
/// of the places are, or when more than two in a row are: a gap would have
/// to be made up.
HeightProfile? heightProfile(List<double> atM, List<double?> heights, {required bool climb}) {
  final n = heights.length;
  if (n < 2 || atM.length != n || heights.first == null || heights.last == null) return null;
  int missing = 0, run = 0;
  for (final h in heights) {
    if (h != null) {
      run = 0;
      continue;
    }
    missing++;
    if (++run > 2) return null;
  }
  if (missing * 4 > n) return null;
  final flip = climb ? heights.first! > heights.last! : heights.first! < heights.last!;
  final total = atM.last;
  final at = <double>[], hs = <double>[];
  for (int k = 0; k < n; k++) {
    final i = flip ? n - 1 - k : k;
    final h = heights[i];
    if (h == null) continue;
    at.add(flip ? total - atM[i] : atM[i]);
    hs.add(h);
  }
  return HeightProfile(at, hs);
}

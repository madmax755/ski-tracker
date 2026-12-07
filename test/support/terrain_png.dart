import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;

// Elevation tiles for tests, written the way the Terrain Tiles servers do.

/// Terrarium colour of a height.
(int, int, int) terrariumRgb(double metres) {
  final v = metres + 32768;
  final r = v ~/ 256, g = (v - r * 256).floor(), b = ((v - r * 256 - g) * 256).round();
  return (r, g, b);
}

/// A PNG of [width] x [height] pixels with the given heights, written with a
/// different row filter per row so that every one is read back.
Uint8List terrariumPng(int width, int height, double Function(int x, int y) metres, {bool alpha = false}) {
  final channels = alpha ? 4 : 3;
  final stride = width * channels;
  final raw = Uint8List(height * stride);
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final (r, g, b) = terrariumRgb(metres(x, y));
      final o = y * stride + x * channels;
      raw[o] = r;
      raw[o + 1] = g;
      raw[o + 2] = b;
      if (alpha) raw[o + 3] = 255;
    }
  }
  final filtered = BytesBuilder();
  for (int y = 0; y < height; y++) {
    final f = y % 5;
    filtered.addByte(f);
    for (int i = 0; i < stride; i++) {
      final x = raw[y * stride + i];
      final a = i >= channels ? raw[y * stride + i - channels] : 0;
      final b = y > 0 ? raw[(y - 1) * stride + i] : 0;
      final c = y > 0 && i >= channels ? raw[(y - 1) * stride + i - channels] : 0;
      final p = a + b - c, pa = (p - a).abs(), pb = (p - b).abs(), pc = (p - c).abs();
      final pred = switch (f) {
        0 => 0,
        1 => a,
        2 => b,
        3 => (a + b) >> 1,
        _ => pa <= pb && pa <= pc ? a : (pb <= pc ? b : c),
      };
      filtered.addByte((x - pred) & 0xff);
    }
  }
  final out = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
  void chunk(String type, List<int> data) {
    final len = ByteData(4)..setUint32(0, data.length);
    final body = [...type.codeUnits, ...data];
    final crc = ByteData(4)..setUint32(0, getCrc32(body));
    out
      ..add(len.buffer.asUint8List())
      ..add(body)
      ..add(crc.buffer.asUint8List());
  }

  final ihdr = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8)
    ..setUint8(9, alpha ? 6 : 2);
  chunk('IHDR', ihdr.buffer.asUint8List());
  final z = ZLibEncoder().convert(filtered.toBytes());
  // Split over two IDAT chunks, as encoders do.
  chunk('IDAT', z.sublist(0, z.length ~/ 2));
  chunk('IDAT', z.sublist(z.length ~/ 2));
  chunk('IEND', []);
  return out.toBytes();
}

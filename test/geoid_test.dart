import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/geoid.dart';
import 'package:skitracker/services/geoid_asset.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final bytes = File(geoidAssetPath).readAsBytesSync();
  final model = GeoidModel.parse(ByteData.sublistView(bytes));

  test('the bundled grid is the half-degree EGM96 grid', () {
    expect([model.rows, model.columns, model.cellsPerDegree], [361, 720, 2]);
    expect(bytes.length, 12 + 361 * 720 * 2);
  });

  test("matches NGA's published EGM96 check values", () {
    // Latitude, east longitude, geoid height (m): the test points NGA ships
    // with its EGM96 15-minute grid. The app's grid keeps every second node,
    // which costs a few decimetres.
    const checks = [
      [38.6281550, 269.7791550, -31.628],
      [-14.6212170, 305.0211140, -2.969],
      [46.8743190, 102.4487290, -43.575],
      [-23.6174460, 133.8747120, 15.871],
      [38.6254730, 359.9995000, 50.066],
      [-0.4667440, 0.0023000, 17.329],
    ];
    for (final c in checks) {
      expect(model.undulation(c[0], c[1]), closeTo(c[2], 0.3), reason: '${c[0]}, ${c[1]}');
    }
  });

  test('matches the GeographicLib documentation example (Timbuktu, 28.7068 m)', () {
    expect(model.undulation(16 + 46 / 60 + 33 / 3600, -(3 + 34 / 3600)), closeTo(28.7068, 0.3));
  });

  test('is close to the 51 m the app used to assume in the Three Valleys', () {
    final n = model.undulation(45.298, 6.580); // Val Thorens
    expect(n, greaterThan(50.5));
    expect(n, lessThan(54));
  });

  test('longitude wraps and is continuous across 180 and 0', () {
    expect(model.undulation(45, 6.58), closeTo(model.undulation(45, 6.58 + 360), 1e-6));
    expect(model.undulation(45, 6.58), closeTo(model.undulation(45, 6.58 - 360), 1e-6));
    expect(model.undulation(-45, 180), model.undulation(-45, -180));
    expect(model.undulation(-45, 179.999), closeTo(model.undulation(-45, -179.999), 0.05));
    expect(model.undulation(10, -0.001), closeTo(model.undulation(10, 0.001), 0.05));
  });

  test('the poles and out-of-range latitudes are handled', () {
    // One value at each pole whatever the longitude (EGM96: 13.6 m north, -29.5 m south).
    expect(model.undulation(90, 0), closeTo(13.6, 0.2));
    expect(model.undulation(90, 123), model.undulation(90, -50));
    expect(model.undulation(-90, 0), closeTo(-29.5, 0.2));
    expect(model.undulation(95, 10), model.undulation(90, 10));
    expect(() => model.undulation(double.nan, 0), throwsArgumentError);
  });

  test('the whole grid is within what EGM96 can be', () {
    double lo = double.infinity, hi = -double.infinity;
    for (double lat = -90; lat <= 90; lat += 0.5) {
      for (double lon = -180; lon < 180; lon += 0.5) {
        final n = model.undulation(lat, lon);
        if (n < lo) lo = n;
        if (n > hi) hi = n;
      }
    }
    // EGM96 spans about -107 m (south of India) to +85 m (New Guinea).
    expect(lo, closeTo(-107, 1.5));
    expect(hi, closeTo(85.4, 1.5));
  });

  test('a truncated or foreign file is refused', () {
    expect(() => GeoidModel.parse(ByteData(4)), throwsFormatException);
    expect(() => GeoidModel.parse(ByteData.sublistView(bytes, 0, bytes.length - 2)), throwsFormatException);
    final wrong = Uint8List.fromList(bytes)..[0] = 0x58;
    expect(() => GeoidModel.parse(ByteData.sublistView(wrong)), throwsFormatException);
  });

  test('the app can load it as an asset', () async {
    final loaded = await loadGeoidModel();
    expect(loaded, isNotNull);
    expect(loaded!.undulation(45.298, 6.580), model.undulation(45.298, 6.580));
  });
}

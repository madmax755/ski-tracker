import 'package:flutter/services.dart';

import '../core/geoid.dart';

const geoidAssetPath = 'assets/geoid/egm96_30min.bin';

/// Read the bundled geoid grid, or null if that fails for any reason (the
/// recorder then falls back to the fixed altitude correction).
Future<GeoidModel?> loadGeoidModel() async {
  try {
    final data = await rootBundle.load(geoidAssetPath).timeout(const Duration(seconds: 3));
    return GeoidModel.parse(data);
  } catch (_) {
    return null;
  }
}

import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/pistes.dart';
import '../core/tile_math.dart';
import 'tile_cache.dart';

/// Piste and lift lines from OpenStreetMap (via Overpass), cached on disk.
class PisteService extends ChangeNotifier {
  static const overpassUrl = 'https://overpass-api.de/api/interpreter';

  final Directory dir;
  PisteService(this.dir);

  PisteIndex? index;
  DateTime? downloadedAt;
  bool busy = false;

  File get _file => File(p.join(dir.path, 'pistes_three_valleys.json'));

  int get pisteCount => index?.ways.where((w) => w.kind == MapWayKind.piste).length ?? 0;
  int get liftCount => index?.ways.where((w) => w.kind == MapWayKind.lift).length ?? 0;

  Future<void> load() async {
    try {
      if (!await _file.exists()) return;
      final body = await _file.readAsString();
      final ways = await Isolate.run(() => decodeWays(body));
      index = PisteIndex(ways);
      downloadedAt = await _file.lastModified();
      notifyListeners();
    } catch (_) {
      // A broken cache just means no names until the next download.
    }
  }

  /// Fetch pistes and lifts for [bounds] and replace the cache.
  Future<void> download([GeoBounds bounds = threeValleysBounds]) async {
    if (busy) return;
    busy = true;
    notifyListeners();
    try {
      final query = overpassQuery(south: bounds.south, west: bounds.west, north: bounds.north, east: bounds.east);
      final res = await http.post(
        Uri.parse(overpassUrl),
        headers: {'User-Agent': tileUserAgent},
        body: {'data': query},
      ).timeout(const Duration(seconds: 120));
      if (res.statusCode != 200) {
        throw HttpException('Overpass answered HTTP ${res.statusCode}');
      }
      final body = res.body;
      final encoded = await Isolate.run(() => encodeWays(parseOverpass(body)));
      final ways = decodeWays(encoded);
      if (ways.isEmpty) throw const FormatException('Overpass returned no pistes');
      await dir.create(recursive: true);
      final tmp = File('${_file.path}.part');
      await tmp.writeAsString(encoded, flush: true);
      await tmp.rename(_file.path);
      index = PisteIndex(ways);
      downloadedAt = DateTime.now();
    } finally {
      busy = false;
      notifyListeners();
    }
  }
}

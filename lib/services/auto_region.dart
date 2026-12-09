import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/pistes.dart';
import '../core/tile_math.dart';
import 'app.dart';
import 'offline_regions.dart';

/// Saves the ski area you are looking at without being asked: where the map
/// has no pistes of its own, the resort around that spot is found and
/// downloaded like any area saved by hand in Offline maps. Where the friend
/// server has piste tiles, those cover the spot and nothing is saved here.
///
/// Privacy: the search names the spot rounded to about 5 km and asks the same
/// servers a manual download does. Only from the map on screen, never from
/// the background recorder, and not at all when switched off.
class AutoRegion extends ChangeNotifier {
  final OfflineRegions regions;
  final Directory dir;
  final DateTime Function() _now;

  AutoRegion(this.regions, this.dir, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  static final Expando<AutoRegion> _instances = Expando();

  static AutoRegion of([App? app]) {
    final a = app ?? App.instance;
    return _instances[a] ??= AutoRegion(OfflineRegions.of(a), a.pistes.dir);
  }

  /// A spot with no ski area near it is not asked about again for this long.
  static const retryNothing = Duration(hours: 12);

  /// After a failure (no signal, a busy server).
  static const retryFailed = Duration(minutes: 10);

  /// How far a resort's box may be from the spot and still be "here".
  static const nearKm = 3.0;

  /// The box saved when no mapped resort outline fits: about 16 km across.
  static const boxLat = 0.07, boxLon = 0.10;

  /// More than this is not fetched unasked: a whole domain is saved by hand.
  static const maxBytes = 40 * 1024 * 1024;

  /// Looking for, or downloading, an area right now.
  bool busy = false;

  Map<String, int>? _tried;
  File get _file => File(p.join(dir.path, 'auto_region.json'));

  static double _round(double v) => (v * 20).round() / 20;
  static String _cell(double lat, double lon) => '${_round(lat).toStringAsFixed(2)},${_round(lon).toStringAsFixed(2)}';

  Future<Map<String, int>> _load() async {
    if (_tried != null) return _tried!;
    final out = <String, int>{};
    try {
      if (_file.existsSync()) {
        final j = jsonDecode(await _file.readAsString());
        if (j is Map) {
          for (final e in j.entries) {
            if (e.value is num) out['${e.key}'] = (e.value as num).toInt();
          }
        }
      }
    } catch (_) {
      // Start again.
    }
    return _tried = out;
  }

  Future<void> _note(String cell, Duration wait) async {
    final tried = await _load();
    final now = _now().millisecondsSinceEpoch;
    tried.removeWhere((_, until) => until < now);
    tried[cell] = now + wait.inMilliseconds;
    try {
      await _file.writeAsString(jsonEncode(tried));
    } catch (_) {
      // Remembered for this run.
    }
  }

  /// The area to save for a spot, from the resorts [found] around it
  /// (nearest first): the smallest outline holding the spot that is not too
  /// much to fetch, else a box around the spot named after the nearest one.
  /// Null when no resort is near.
  ({String name, GeoBounds bounds})? choose(List<ResortArea> found, double lat, double lon) {
    ({String name, GeoBounds bounds})? best;
    String? nearest;
    for (final r in found) {
      final box = GeoBounds(south: r.south, west: r.west, north: r.north, east: r.east);
      final dLat = nearKm / 111.32, dLon = nearKm / (111.32 * 0.7);
      final near = GeoBounds(south: box.south - dLat, west: box.west - dLon, north: box.north + dLat, east: box.east + dLon);
      if (!near.contains(lat, lon)) continue;
      nearest ??= r.name;
      if (!box.contains(lat, lon)) continue;
      final bounds = box.expanded(0.06);
      final plan = regions.plan(bounds, RegionDetail.standard);
      if (plan.tooLarge || plan.estimatedBytes > maxBytes) continue;
      if (best == null || bounds.widthKm * bounds.heightKm < best.bounds.widthKm * best.bounds.heightKm) {
        best = (name: r.name, bounds: bounds);
      }
    }
    if (best != null) return best;
    if (nearest == null) return null;
    return (
      name: nearest,
      bounds: GeoBounds(south: lat - boxLat, west: lon - boxLon, north: lat + boxLat, east: lon + boxLon),
    );
  }

  /// The map shows ([lat], [lon]) and has no pistes for it: save the ski
  /// area there, if there is one and nothing says not to. Cheap to call
  /// often. True when an area was saved.
  Future<bool> consider(double lat, double lon) async {
    if (busy || !regions.settings.autoPisteMaps) return false;
    busy = true;
    try {
      await regions.load();
      final pistes = regions.pistes;
      if (!pistes.loaded) await pistes.load();
      if (pistes.covers(lat, lon) || regions.isDownloading || regions.downloader.isRunning) return false;
      // The friend server's piste tiles first: they need no Overpass search
      // and no download. Only without them (no server, offline, an older
      // server) is the area saved as before.
      if (await pistes.fromServer(lat, lon)) return false;
      // An area begun here by hand (or by us, cut short) is theirs to resume.
      if (regions.savedRegionAt(lat, lon) != null) return false;
      final cell = _cell(lat, lon);
      final until = (await _load())[cell];
      if (until != null && until > _now().millisecondsSinceEpoch) return false;
      notifyListeners();
      final List<ResortArea> found;
      try {
        found = await pistes.findResorts(_round(lat), _round(lon), radiusM: 15000);
      } catch (_) {
        await _note(cell, retryFailed);
        return false;
      }
      final area = choose(found, lat, lon);
      if (area == null) {
        await _note(cell, retryNothing);
        return false;
      }
      final region = await regions.download(area.name, area.bounds, RegionDetail.standard);
      if (region == null) return false;
      final got = pistes.countsOf(region.id);
      if (got.pistes + got.lifts == 0) {
        // Nothing to ski after all: not an area worth keeping.
        await regions.delete(region);
        await _note(cell, regions.lastError?.startsWith('No pistes') ?? false ? retryNothing : retryFailed);
        return false;
      }
      return true;
    } finally {
      busy = false;
      notifyListeners();
    }
  }
}

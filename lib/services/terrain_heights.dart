import 'dart:async';
import 'dart:collection';

import '../core/piste_chain.dart';
import '../core/pistes.dart';
import '../core/terrain.dart';
import '../core/tile_math.dart';
import 'tile_cache.dart';

/// Heights of places from the elevation tiles stored on the phone: those the
/// map's relief has shown, and those of saved offline regions. Never fetches
/// anything; where no tile is stored the answer is "not known".
class TerrainHeights {
  final TileStore store;
  TerrainHeights(this.store);

  static final Expando<TerrainHeights> _of = Expando();

  /// One per tile store, shared by every map.
  static TerrainHeights of(TileStore store) => _of[store] ??= TerrainHeights(store);

  // Decoded tiles, most recently used last. A tile is 256 KB decoded; a tap
  // needs one or two.
  static const int _keep = 8;
  final LinkedHashMap<TileId, TerrainGrid?> _grids = LinkedHashMap();
  final Map<TileId, Future<TerrainGrid?>> _loading = {};

  /// Up or down between the ends of a chain, by where its ends are.
  final Map<int, double> _verticals = {};

  Future<TerrainGrid?> _grid(TileId t) async {
    if (_grids.containsKey(t)) return _grids[t] = _grids.remove(t);
    final loading = _loading[t] ??= () async {
      final bytes = await store.read(terrainLayerName, t.z, t.x, t.y);
      return bytes == null ? null : decodeTerrarium(bytes);
    }();
    final g = await loading;
    _loading.remove(t);
    // A missing tile is not remembered: the map may store it any moment.
    if (g != null) {
      _grids[t] = g;
      if (_grids.length > _keep) _grids.remove(_grids.keys.first);
    }
    return g;
  }

  /// Height in metres at a place, from the sharpest stored tile, or null.
  Future<double?> heightAt(double lat, double lon) async {
    for (final z in heightZooms) {
      final p = terrainPixel(lat, lon, z);
      final g = await _grid(p.tile);
      if (g == null) continue;
      final scale = g.width / 256;
      final h = g.at(p.px * scale, p.py * scale);
      if (h != null) return h;
    }
    return null;
  }

  /// The vertical between the two ends of [chain], kept once known.
  double? knownVertical(PisteChain chain) => _verticals[_chainKey(chain)];

  Future<double?> verticalOf(PisteChain chain) async {
    final key = _chainKey(chain);
    final known = _verticals[key];
    if (known != null) return known;
    if (chain.endsMeet) return null;
    final a = await heightAt(chain.startLat, chain.startLon);
    if (a == null) return null;
    final v = verticalBetween(a, await heightAt(chain.endLat, chain.endLon));
    if (v != null) _verticals[key] = v;
    return v;
  }

  /// Profiles of chains, by where their ends are.
  final Map<int, HeightProfile> _profiles = {};

  /// The profile of [chain], kept once known.
  HeightProfile? knownProfile(PisteChain chain) => _profiles[_chainKey(chain)];

  /// Heights at [samples] places evenly along [chain], as a profile from
  /// top to bottom (bottom to top for a lift). Null when the stored tiles
  /// leave too much of it unknown; nothing is made up.
  Future<HeightProfile?> profileOf(PisteChain chain, {int samples = 48}) async {
    final key = _chainKey(chain);
    final known = _profiles[key];
    if (known != null) return known;
    if (chain.endsMeet) return null;
    final places = samplesAlong(chainCoords(chain), samples);
    final heights = <double?>[];
    for (final p in places) {
      heights.add(await heightAt(p.lat, p.lon));
    }
    final profile =
        heightProfile([for (final p in places) p.atM], heights, climb: chain.pieces.first.way.kind == MapWayKind.lift);
    if (profile != null) _profiles[key] = profile;
    return profile;
  }

  static int _chainKey(PisteChain c) => Object.hash(c.startLat, c.startLon, c.endLat, c.endLon);
}

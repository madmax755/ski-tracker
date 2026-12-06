import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/tile_math.dart';
import '../data/settings.dart';
import 'app.dart';
import 'piste_service.dart';
import 'tile_cache.dart';

/// How deep the base map is stored for a region. Pistes and lifts are drawn
/// from vector data at any zoom, so the base only has to give context.
enum RegionDetail {
  standard('Standard', 14),
  detailed('Detailed', 16);

  final String label;
  final int maxZoom;
  const RegionDetail(this.label, this.maxZoom);
}

/// An area saved for use without signal.
class OfflineRegion {
  final String id;
  final String name;
  final GeoBounds bounds;

  /// Zoom range of the stored base map tiles.
  final int minZoom, maxZoom;
  final bool terrain;
  final int createdAt;

  /// False when the download was stopped or something failed: "Resume".
  final bool complete;
  final String baseUrl;

  const OfflineRegion({
    required this.id,
    required this.name,
    required this.bounds,
    required this.minZoom,
    required this.maxZoom,
    required this.terrain,
    required this.createdAt,
    required this.complete,
    required this.baseUrl,
  });

  /// The area downloaded by versions that only knew the Three Valleys.
  bool get isLegacy => id == PisteService.legacyRegionId;

  OfflineRegion copyWith({String? name, bool? complete, int? maxZoom}) => OfflineRegion(
        id: id,
        name: name ?? this.name,
        bounds: bounds,
        minZoom: minZoom,
        maxZoom: maxZoom ?? this.maxZoom,
        terrain: terrain,
        createdAt: createdAt,
        complete: complete ?? this.complete,
        baseUrl: baseUrl,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'bounds': bounds.toJson(),
        'minZoom': minZoom,
        'maxZoom': maxZoom,
        'terrain': terrain,
        'createdAt': createdAt,
        'complete': complete,
        'baseUrl': baseUrl,
      };

  static OfflineRegion? fromJson(Object? j) {
    if (j is! Map) return null;
    final bounds = GeoBounds.fromJson(j['bounds']);
    final id = j['id'];
    if (bounds == null || id is! String || id.isEmpty) return null;
    return OfflineRegion(
      id: id,
      name: (j['name'] ?? 'Offline area').toString(),
      bounds: bounds,
      minZoom: (j['minZoom'] as num?)?.toInt() ?? OfflineRegions.baseMinZoom,
      maxZoom: (j['maxZoom'] as num?)?.toInt() ?? RegionDetail.standard.maxZoom,
      terrain: j['terrain'] != false,
      createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
      complete: j['complete'] == true,
      baseUrl: (j['baseUrl'] ?? defaultBaseTileUrl).toString(),
    );
  }

  /// The tiles this region keeps, per layer folder.
  Map<String, List<TileId>> tiles() => isLegacy
      ? {
          baseLayerName: tilesForBounds(bounds, minZoom, maxZoom),
          pisteLayerName: tilesForBounds(bounds, minZoom, maxZoom),
        }
      : {
          baseLayerName: tilesForBounds(bounds, minZoom, maxZoom),
          if (terrain) terrainLayerName: tilesForBounds(bounds, OfflineRegions.terrainMinZoom, terrainMaxZoom),
        };
}

/// What a download would fetch, for the confirmation text.
class RegionPlan {
  final GeoBounds bounds;
  final RegionDetail detail;
  final int baseTiles, terrainTiles;

  /// Tiles of the plan that are stored already (null until counted).
  final int? stored;
  const RegionPlan(this.bounds, this.detail, this.baseTiles, this.terrainTiles, {this.stored});

  // Averages measured on mountain areas: OSM Carto tiles are small where
  // there is mostly rock and snow; elevation PNGs barely compress.
  static const int baseTileBytes = 22 * 1024;
  static const int terrainTileBytes = 130 * 1024;

  /// Piste and lift lines: about 3 kB per square kilometre in a dense resort
  /// (the Belleville valley measures 2.9), next to nothing elsewhere.
  int get pisteBytes => (bounds.widthKm * bounds.heightKm * 3000).round().clamp(20000, 6000000);

  int get tileCount => baseTiles + terrainTiles;
  int get estimatedBytes => baseTiles * baseTileBytes + terrainTiles * terrainTileBytes + pisteBytes;

  /// More than this is refused: it would be a burden on the free tile servers
  /// and is not what "the resort I am in" needs.
  static const int maxTiles = 4000;
  bool get tooLarge => tileCount > maxTiles;
}

/// Downloaded map regions: list, download, resume, delete.
///
/// A region is base map tiles for a modest zoom range, elevation tiles for
/// relief shading, and the piste and lift lines of the area. Tiles live in the
/// shared [TileStore] folders, so regions that overlap share them.
class OfflineRegions extends ChangeNotifier {
  static const int baseMinZoom = 6;
  static const int terrainMinZoom = 8;

  final TileStore store;
  final AreaDownloader downloader;
  final PisteService pistes;
  final AppSettings settings;
  final Directory dir;

  OfflineRegions({
    required this.store,
    required this.downloader,
    required this.pistes,
    required this.settings,
    required this.dir,
  }) {
    downloader.addListener(notifyListeners);
    pistes.addListener(notifyListeners);
  }

  static final Expando<OfflineRegions> _instances = Expando();

  /// The regions of [app] (the running app when omitted).
  static OfflineRegions of([App? app]) {
    final a = app ?? App.instance;
    return _instances[a] ??= OfflineRegions(
      store: a.tiles,
      downloader: a.downloader,
      pistes: a.pistes,
      settings: a.settings,
      dir: a.pistes.dir,
    );
  }

  final List<OfflineRegion> _saved = [];
  bool _legacyTiles = false;
  Future<void>? _loading;

  /// The region being downloaded, if any, and what it is busy with.
  String? activeId;
  String phase = '';

  /// Why the last download stopped short, in plain words.
  String? lastError;

  File get _file => File(p.join(dir.path, 'offline_regions.json'));

  bool get isDownloading => activeId != null;

  /// Saved regions, newest first, then the pre-regions download if it is
  /// still on the phone.
  List<OfflineRegion> get regions => [
        ..._saved.reversed,
        if (_hasLegacy) _legacyRegion,
      ];

  bool get _hasLegacy => _legacyTiles || pistes.regionIds.contains(PisteService.legacyRegionId);

  OfflineRegion get _legacyRegion => OfflineRegion(
        id: PisteService.legacyRegionId,
        name: 'Three Valleys (earlier download)',
        bounds: threeValleysBounds,
        minZoom: 11,
        maxZoom: 16,
        terrain: false,
        createdAt: pistes.downloadedAt?.millisecondsSinceEpoch ?? 0,
        complete: true,
        baseUrl: settings.baseTileUrl,
      );

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      if (await _file.exists()) {
        final j = jsonDecode(await _file.readAsString());
        for (final r in (j is Map ? j['regions'] : null) as List? ?? const []) {
          final region = OfflineRegion.fromJson(r);
          if (region != null) _saved.add(region);
        }
      }
    } catch (_) {
      // A damaged list loses the entries, not the tiles: they stay usable.
    }
    await _detectLegacyTiles();
    await verify();
    notifyListeners();
  }

  /// A region marked complete whose tiles are gone is shown as incomplete, so
  /// it can be resumed. That happens when the tile cache is cleared in
  /// Settings, and after a restore from a backup (which leaves tiles out).
  /// Two sampled tiles per region, not a full count.
  Future<void> verify() async {
    bool changed = false;
    for (int i = 0; i < _saved.length; i++) {
      final r = _saved[i];
      if (!r.complete || r.id == activeId) continue;
      final b = r.bounds;
      final centre = GeoBounds(south: b.centerLat, west: b.centerLon, north: b.centerLat, east: b.centerLon);
      final sample = [...tilesForBounds(centre, r.minZoom, r.minZoom), ...tilesForBounds(centre, r.maxZoom, r.maxZoom)];
      if ((await store.usageOf(baseLayerName, sample)).files == sample.length) continue;
      _saved[i] = r.copyWith(complete: false);
      changed = true;
    }
    if (!changed) return;
    await _save();
    notifyListeners();
  }

  /// Tiles fetched by the old "Download Three Valleys" have no region record.
  /// A sample of one zoom level tells whether they are there.
  Future<void> _detectLegacyTiles() async {
    final sample = tilesForBounds(threeValleysBounds, 13, 13);
    final have = await store.usageOf(baseLayerName, sample);
    _legacyTiles = have.files * 2 >= sample.length;
  }

  Future<void> _save() async {
    try {
      await dir.create(recursive: true);
      final tmp = File('${_file.path}.part');
      await tmp.writeAsString(jsonEncode({'v': 1, 'regions': [for (final r in _saved) r.toJson()]}), flush: true);
      await tmp.rename(_file.path);
    } catch (_) {
      // Shown regions stay correct for this run.
    }
  }

  RegionPlan plan(GeoBounds bounds, RegionDetail detail) => RegionPlan(
        bounds,
        detail,
        tileCountForBounds(bounds, baseMinZoom, detail.maxZoom),
        tileCountForBounds(bounds, terrainMinZoom, terrainMaxZoom),
      );

  /// [plan] with the tiles already on the phone counted.
  Future<RegionPlan> planCounted(GeoBounds bounds, RegionDetail detail) async {
    final base = tilesForBounds(bounds, baseMinZoom, detail.maxZoom);
    final terrain = tilesForBounds(bounds, terrainMinZoom, terrainMaxZoom);
    final a = await store.usageOf(baseLayerName, base);
    final b = await store.usageOf(terrainLayerName, terrain);
    return RegionPlan(bounds, detail, base.length, terrain.length, stored: a.files + b.files);
  }

  /// Bytes on the phone for [region]: its tiles plus its piste data.
  Future<int> sizeOf(OfflineRegion region) async {
    int bytes = await pistes.bytesOf(region.id);
    for (final e in region.tiles().entries) {
      bytes += (await store.usageOf(e.key, e.value)).bytes;
    }
    return bytes;
  }

  /// The region whose box holds this spot (smallest first), if any.
  OfflineRegion? regionAt(double lat, double lon) {
    OfflineRegion? best;
    for (final r in regions) {
      if (!r.bounds.contains(lat, lon)) continue;
      if (best == null || r.bounds.widthKm * r.bounds.heightKm < best.bounds.widthKm * best.bounds.heightKm) best = r;
    }
    return best;
  }

  /// Download a new region. Returns it (possibly incomplete, see [lastError]).
  Future<OfflineRegion?> download(String name, GeoBounds bounds, RegionDetail detail) async {
    await load();
    if (isDownloading || downloader.isRunning) return null;
    final region = OfflineRegion(
      id: 'r${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim().isEmpty ? 'Offline area' : name.trim(),
      bounds: bounds,
      minZoom: baseMinZoom,
      maxZoom: detail.maxZoom,
      terrain: true,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      complete: false,
      baseUrl: settings.baseTileUrl,
    );
    _saved.add(region);
    await _save();
    return _run(region);
  }

  /// Fetch whatever [region] still lacks.
  Future<OfflineRegion?> resume(OfflineRegion region) async {
    await load();
    if (isDownloading || downloader.isRunning || region.isLegacy) return null;
    return _run(region);
  }

  void cancel() => downloader.cancel();

  Future<OfflineRegion> _run(OfflineRegion region) async {
    activeId = region.id;
    lastError = null;
    bool pistesOk = pistes.regionIds.contains(region.id);
    try {
      if (!pistesOk) {
        phase = 'Pistes and lifts';
        notifyListeners();
        try {
          await pistes.downloadRegion(region.id, region.bounds);
          pistesOk = true;
        } catch (e) {
          lastError = 'Piste and lift data could not be fetched (${_plain(e)}).';
        }
      }
      phase = 'Map tiles';
      notifyListeners();
      final layers = {
        baseLayerName: DownloadLayer(baseLayerName, region.baseUrl),
        terrainLayerName: const DownloadLayer(terrainLayerName, terrainTileUrl),
      };
      final jobs = <TileJob>[
        for (final e in region.tiles().entries)
          for (final t in e.value) (layer: layers[e.key]!, tile: t),
      ]..sort((a, b) => a.tile.z.compareTo(b.tile.z)); // overview first: a stopped download is still useful
      await downloader.downloadJobs(jobs);
      final pr = downloader.progress;
      final tilesOk = !pr.cancelled && pr.failed == 0 && pr.done == pr.total;
      if (!tilesOk) {
        final what = pr.failed > 0 ? '${pr.failed} map tiles could not be fetched' : 'Stopped';
        lastError = [?lastError, '$what. Resume to fetch the rest.'].join(' ');
      }
      final done = region.copyWith(complete: pistesOk && tilesOk);
      final i = _saved.indexWhere((r) => r.id == region.id);
      if (i >= 0) _saved[i] = done;
      await _save();
      return done;
    } finally {
      activeId = null;
      phase = '';
      notifyListeners();
    }
  }

  Future<void> rename(OfflineRegion region, String name) async {
    final i = _saved.indexWhere((r) => r.id == region.id);
    if (i < 0 || name.trim().isEmpty) return;
    _saved[i] = region.copyWith(name: name.trim());
    await _save();
    notifyListeners();
  }

  /// Remove [region]: its piste data and every tile no other region needs.
  Future<void> delete(OfflineRegion region) async {
    if (activeId == region.id) return;
    final others = [
      for (final r in regions)
        if (r.id != region.id) r.tiles(),
    ];
    for (final e in region.tiles().entries) {
      final keep = <TileId>{
        for (final o in others) ...?o[e.key],
      };
      await store.deleteTiles(e.key, e.value.where((t) => !keep.contains(t)));
    }
    _saved.removeWhere((r) => r.id == region.id);
    if (region.isLegacy) _legacyTiles = false;
    await pistes.removeRegion(region.id);
    await _save();
    notifyListeners();
  }

  static String _plain(Object e) {
    if (e is SocketException || e is HttpException) return 'no connection or server busy';
    final s = e.toString();
    return s.length > 80 ? '${s.substring(0, 80)}…' : s;
  }

  @override
  void dispose() {
    downloader.removeListener(notifyListeners);
    pistes.removeListener(notifyListeners);
    super.dispose();
  }
}

/// "12.4 MB" / "640 kB".
String formatBytes(int bytes) {
  // From 0.95 MB up: "1000 kB" reads worse than "1.0 MB".
  if (bytes >= 996147) return '${(bytes / 1048576).toStringAsFixed(bytes >= 104857600 ? 0 : 1)} MB';
  if (bytes >= 1024) return '${(bytes / 1024).round()} kB';
  return '$bytes B';
}

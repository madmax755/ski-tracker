import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/pistes.dart';
import '../core/route_places.dart';
import '../core/tile_math.dart';
import 'tile_cache.dart';

/// Overpass answered, and there is no piste or lift in the area asked for.
class NoPistesFound implements Exception {
  const NoPistesFound();
  @override
  String toString() => 'no pistes or lifts found in this area';
}

/// A piste tile from the friend server, as held on the phone.
class _Tile {
  final List<MapWay> ways;
  final List<MapPlace> places;
  final DateTime fetchedAt;
  final String? etag;
  const _Tile(this.ways, this.places, this.fetchedAt, this.etag);
}

/// Piste and lift lines from OpenStreetMap, cached on disk.
///
/// Each offline region keeps its own file (`piste_regions/<id>.json`); the
/// file written by earlier versions (`pistes_three_valleys.json`) is still
/// read and still updated by [download]. Both come from Overpass (a region
/// from the server's tiles when it has them all).
///
/// On top of those, the friend server hands out the same data cut into
/// tiles of about 50 km (zoom 9 of the map grid): [coverView] fetches the
/// ones the map is looking at, without being asked, into `piste_tiles/`.
/// A server without them (older, unreachable, or none set) changes nothing:
/// regions and Overpass work as before. [index] is all of it together.
class PisteService extends ChangeNotifier {
  static const overpassUrl = 'https://overpass-api.de/api/interpreter';

  /// Public Overpass servers, tried in order: one of them being down on the
  /// morning of a ski day must not mean no piste map.
  static const overpassEndpoints = [
    overpassUrl,
    'https://overpass.private.coffee/api/interpreter',
    'https://overpass.openstreetmap.fr/api/interpreter',
  ];

  /// Region id of the file written by earlier versions.
  static const legacyRegionId = 'legacy';

  /// The zoom of the server's piste tiles: about 50 km square in the Alps.
  static const tileZoom = 9;

  /// The map asks for tiles only from this zoom in (pistes are drawn from
  /// 9.5), and at most this many for one view, nearest the middle first.
  static const tileViewMinZoom = 10.0;
  static const maxTilesPerView = 6;

  /// A tile is asked for again (with its ETag) after this long.
  static const tileStale = Duration(days: 30);

  /// After a failure (no signal, a server error) a tile waits this long.
  static const tileRetryFailed = Duration(minutes: 2);

  /// A server without piste tiles (404) is not asked again for this long.
  static const tileServerLacksFor = Duration(hours: 6);

  /// At most this many tiles are kept (a dense Alpine tile is a few MB in
  /// memory); at start the ones fetched longest ago go beyond that.
  static const maxTilesKept = 64;

  final Directory dir;

  /// Replaceable in tests.
  http.Client client;

  /// The friend server's address (as `AppSettings.serverUrl`), read each
  /// time; null or empty: no piste tiles, the app keeps to Overpass.
  String? Function()? serverUrl;

  final DateTime Function() _now;

  PisteService(this.dir, {http.Client? client, this.serverUrl, DateTime Function()? now})
      : client = client ?? http.Client(),
        _now = now ?? DateTime.now;

  PisteIndex? index;
  DateTime? downloadedAt;
  bool busy = false;

  /// True once [load] has read what is on disk.
  bool loaded = false;

  final Map<String, List<MapWay>> _regions = {};
  final Map<String, GeoBounds> _coverage = {};

  /// Villages, restaurants and huts by region; a region missing here was
  /// saved before places were fetched with the pistes.
  final Map<String, List<MapPlace>> _places = {};

  /// Server tiles held, by tile.
  final Map<TileId, _Tile> _tiles = {};

  /// Tiles being fetched right now.
  final Map<TileId, Future<void>> _inFlight = {};

  /// Tiles not to ask for before then (after a failure, or while the server
  /// fetches them).
  final Map<TileId, DateTime> _retryAt = {};
  final Map<TileId, Timer> _retryTimers = {};

  /// The tiles of the view last asked about: a tile the server is still
  /// fetching is asked for again only while it is one of these.
  Set<TileId> _wanted = const {};

  /// The server that answered 404 (it has no piste tiles), and until when
  /// that is believed.
  String? _lackingServer;
  DateTime? _lackingUntil;

  bool _disposed = false;
  List<MapPlace>? _placesCache;

  /// Every place of every region and tile (one per name and kind within 150 m).
  List<MapPlace> get places {
    if (_placesCache != null) return _placesCache!;
    final lists = [..._places.values, for (final t in _tiles.values) if (t.places.isNotEmpty) t.places];
    if (lists.length <= 1) return _placesCache = lists.firstOrNull ?? const [];
    final out = <MapPlace>[];
    // By kind and name: thousands of places must not be compared each with each.
    final byName = <String, List<MapPlace>>{};
    for (final list in lists) {
      for (final p in list) {
        final same = byName.putIfAbsent('${p.kind.name}|${p.name}', () => []);
        if (same.any((q) => (q.lat - p.lat).abs() < 0.0014 && (q.lon - p.lon).abs() < 0.002)) continue;
        same.add(p);
        out.add(p);
      }
    }
    return _placesCache = out;
  }

  /// Regions whose places have not been fetched yet.
  Iterable<String> get regionsWithoutPlaces => _regions.keys.where((id) => !_places.containsKey(id));

  bool placesBusy = false;

  File get _file => File(p.join(dir.path, 'pistes_three_valleys.json'));
  Directory get _regionDir => Directory(p.join(dir.path, 'piste_regions'));
  File _regionFile(String id) => File(p.join(_regionDir.path, '$id.json'));
  Directory get _tileDir => Directory(p.join(dir.path, 'piste_tiles'));
  File _tileFile(TileId t) => File(p.join(_tileDir.path, '${t.z}_${t.x}_${t.y}.json'));

  /// The server tile a spot is in.
  static TileId tileAt(double lat, double lon) => TileId(tileZoom, lonToTileX(lon, tileZoom), latToTileY(lat, tileZoom));

  /// How many server tiles are held.
  int get tileCount => _tiles.length;

  int get pisteCount => index?.ways.where((w) => w.kind == MapWayKind.piste).length ?? 0;
  int get liftCount => index?.ways.where((w) => w.kind == MapWayKind.lift).length ?? 0;

  /// Ids of the regions with piste data ([legacyRegionId] for the old file).
  /// Server tiles are not regions and are not listed.
  Iterable<String> get regionIds => _regions.keys;

  /// The box each region's piste data was fetched for.
  GeoBounds? coverageOf(String id) => _coverage[id];

  ({int pistes, int lifts}) countsOf(String id) {
    int pistes = 0, lifts = 0;
    for (final w in _regions[id] ?? const <MapWay>[]) {
      w.kind == MapWayKind.piste ? pistes++ : lifts++;
    }
    return (pistes: pistes, lifts: lifts);
  }

  /// Size on disk of a region's piste data.
  Future<int> bytesOf(String id) async {
    try {
      return await (id == legacyRegionId ? _file : _regionFile(id)).length();
    } on FileSystemException {
      return 0;
    }
  }

  /// Whether piste and lift lines have been fetched for this spot, i.e. the
  /// map can draw them itself there. A server tile with nothing in it covers
  /// its spot too: the server asked, and OpenStreetMap has no pistes there.
  bool covers(double lat, double lon) {
    for (final b in _coverage.values) {
      if (b.contains(lat, lon)) return true;
    }
    return _tiles.containsKey(tileAt(lat, lon));
  }

  /// The server is fetching the pistes of this spot, or will have them
  /// shortly: nothing to ask Overpass for.
  bool pendingAt(double lat, double lon) {
    final t = tileAt(lat, lon);
    return _inFlight.containsKey(t) || _retryTimers.containsKey(t);
  }

  Future<void> load() async {
    try {
      if (await _file.exists()) {
        final body = await _file.readAsString();
        final (ways, places) = await _legacyOffThread(body);
        _regions[legacyRegionId] = ways;
        if (places != null) _places[legacyRegionId] = places;
        _coverage[legacyRegionId] = _boundsOfWays(ways) ?? threeValleysBounds;
        downloadedAt = await _file.lastModified();
      }
    } catch (_) {
      // A broken cache just means no names until the next download.
    }
    try {
      if (await _regionDir.exists()) {
        await for (final e in _regionDir.list()) {
          if (e is! File || !e.path.endsWith('.json')) continue;
          try {
            final body = await e.readAsString();
            final parsed = await _regionOffThread(body);
            final id = p.basenameWithoutExtension(e.path);
            // An empty file is a request that went wrong, not "no pistes
            // here": it must not hide the offer to fetch them.
            if (parsed.ways.isEmpty) continue;
            _regions[id] = parsed.ways;
            if (parsed.places != null) _places[id] = parsed.places!;
            final b = parsed.bounds ?? _boundsOfWays(parsed.ways);
            if (b != null) _coverage[id] = b;
          } catch (_) {
            // Skip a damaged region file; downloading the region again repairs it.
          }
        }
      }
    } catch (_) {
      // No region folder yet.
    }
    await _loadTiles();
    loaded = true;
    _rebuild();
  }

  static final _tileName = RegExp(r'^(\d+)_(\d+)_(\d+)\.json$');

  /// The server tiles fetched on earlier days, read and parsed in another
  /// isolate, a batch at a time; the index is built once, after them all.
  Future<void> _loadTiles() async {
    final paths = <String>[];
    try {
      if (!await _tileDir.exists()) return;
      await for (final e in _tileDir.list()) {
        if (e is File && _tileName.hasMatch(p.basename(e.path))) paths.add(e.path);
      }
    } catch (_) {
      return;
    }
    if (paths.length > maxTilesKept) {
      // The longest unfetched go: all of them in memory would be too much
      // for a phone, and any of them comes back when looked at again.
      final age = <String, DateTime>{};
      for (final path in paths) {
        try {
          age[path] = await File(path).lastModified();
        } catch (_) {
          age[path] = DateTime(2000);
        }
      }
      paths.sort((a, b) => age[b]!.compareTo(age[a]!));
      for (final path in paths.sublist(maxTilesKept)) {
        try {
          await File(path).delete();
        } catch (_) {
          // Left for next time.
        }
      }
      paths.removeRange(maxTilesKept, paths.length);
    }
    for (int i = 0; i < paths.length; i += 16) {
      try {
        for (final t in await _tilesOffThread(paths.sublist(i, math.min(paths.length, i + 16)))) {
          final m = _tileName.firstMatch(p.basename(t.path))!;
          final id = TileId(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
          if (id.z != tileZoom) continue;
          _tiles[id] = _Tile(t.ways, t.places, DateTime.fromMillisecondsSinceEpoch(t.modifiedMs), t.etag);
        }
      } catch (_) {
        // Tiles that cannot be read are fetched again when looked at.
      }
    }
  }

  // ---- Server tiles --------------------------------------------------------

  /// The friend server's address without a trailing slash, or null when
  /// there is none to ask (none set, or it said it has no piste tiles).
  String? _serverBase() {
    final raw = serverUrl?.call()?.trim();
    if (raw == null || raw.isEmpty) return null;
    final base = raw.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(base);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    if (_lackingServer == base && _lackingUntil != null && _now().isBefore(_lackingUntil!)) return null;
    return base;
  }

  /// Whether a tile is to be asked for now: not held, or held for longer
  /// than [tileStale]; and not being fetched or waited for.
  bool _due(TileId t) {
    if (_inFlight.containsKey(t) || _retryTimers.containsKey(t)) return false;
    final after = _retryAt[t];
    if (after != null && _now().isBefore(after)) return false;
    final held = _tiles[t];
    return held == null || _now().difference(held.fetchedAt) >= tileStale;
  }

  /// The map shows [view] at [zoom]: fetch the server tiles it needs that
  /// are not on the phone, or are old. Cheap to call often; silent when
  /// offline or when the server has no tiles (the map then works as before).
  Future<void> coverView(GeoBounds view, {required double zoom}) async {
    if (!loaded || _disposed || zoom < tileViewMinZoom) return;
    final base = _serverBase();
    if (base == null) return;
    final b = GeoBounds(
      south: view.south.clamp(-85.0, 85.0),
      west: view.west.clamp(-180.0, 180.0),
      north: view.north.clamp(-85.0, 85.0),
      east: view.east.clamp(-180.0, 180.0),
    );
    if (b.south > b.north || b.west > b.east) return;
    var tiles = tilesForBounds(b, tileZoom, tileZoom);
    if (tiles.length > maxTilesPerView) {
      final n = 1 << tileZoom;
      final cx = mercatorX(b.centerLon) * n, cy = mercatorY(b.centerLat) * n;
      double d(TileId t) => (t.x + 0.5 - cx) * (t.x + 0.5 - cx) + (t.y + 0.5 - cy) * (t.y + 0.5 - cy);
      tiles.sort((a, c) => d(a).compareTo(d(c)));
      tiles = tiles.take(maxTilesPerView).toList();
    }
    _wanted = tiles.toSet();
    final due = tiles.where(_due).toList();
    if (due.isNotEmpty) await _fetchTiles(due, base);
  }

  /// Ask the server for the tile of one spot, as [coverView] would. True
  /// when the spot is covered now or the server is still fetching it, so
  /// there is no need to ask Overpass; false with no server, offline, or a
  /// server without piste tiles.
  Future<bool> fromServer(double lat, double lon) async {
    if (!loaded || _disposed) return false;
    final base = _serverBase();
    if (base == null) return covers(lat, lon);
    final t = tileAt(lat, lon);
    _wanted = {..._wanted, t};
    if (_due(t)) {
      await _fetchTiles([t], base);
    } else if (_inFlight[t] case final running?) {
      await running;
    }
    return covers(lat, lon) || pendingAt(lat, lon);
  }

  /// Fetch tiles all at once and put what came into the index in one go.
  Future<void> _fetchTiles(List<TileId> tiles, String base) async {
    final waiting = <Future<void>>[];
    final got = <TileId, _Tile>{};
    final mine = <TileId>[];
    for (final t in tiles) {
      final running = _inFlight[t];
      if (running != null) {
        waiting.add(running);
        continue;
      }
      final f = _fetchTile(t, base).then((tile) {
        if (tile != null) got[t] = tile;
      });
      _inFlight[t] = f;
      mine.add(t);
      waiting.add(f);
    }
    if (mine.isEmpty) {
      await Future.wait(waiting);
      return;
    }
    notifyListeners(); // pending
    await Future.wait(waiting);
    for (final t in mine) {
      _inFlight.remove(t);
    }
    if (_disposed) return;
    if (got.isEmpty) {
      notifyListeners();
      return;
    }
    _tiles.addAll(got);
    _rebuild();
  }

  /// One tile: the tile to hold now, or null (nothing new, or not now).
  Future<_Tile?> _fetchTile(TileId t, String base) async {
    final held = _tiles[t];
    try {
      final res = await client.get(Uri.parse('$base/api/pistes/${t.z}/${t.x}/${t.y}'), headers: {
        'User-Agent': tileUserAgent,
        'Accept': 'application/json',
        if (held?.etag != null) 'If-None-Match': held!.etag!,
      }).timeout(const Duration(seconds: 30));
      switch (res.statusCode) {
        case 200:
          final body = utf8.decode(res.bodyBytes, allowMalformed: true);
          final etag = res.headers['etag'];
          final parsed = await _tileOffThread(body);
          await _write(_tileFile(t), _withEtag(body, etag));
          _retryAt.remove(t);
          return _Tile(parsed.ways, parsed.places, _now(), etag);
        case 304 when held != null:
          // Unchanged: good for another [tileStale].
          final now = _now();
          _tiles[t] = _Tile(held.ways, held.places, now, held.etag);
          _retryAt.remove(t);
          try {
            await _tileFile(t).setLastModified(now);
          } catch (_) {
            // Then it is asked for again at the next start, that is all.
          }
          return null;
        case 202 || 429 || 503:
          // The server is fetching it (or busy): ask again when it says,
          // if the map is still looking there.
          final after = int.tryParse(res.headers['retry-after'] ?? '');
          _retryLater(t, Duration(seconds: (after ?? 30).clamp(2, 600)));
          return null;
        case 404:
          // A server from before piste tiles: leave it alone for a while.
          _lackingServer = base;
          _lackingUntil = _now().add(tileServerLacksFor);
          return null;
        default:
          _retryAt[t] = _now().add(tileRetryFailed);
          return null;
      }
    } catch (_) {
      // Offline, a timeout or a damaged answer: the map works as before.
      _retryAt[t] = _now().add(tileRetryFailed);
      return null;
    }
  }

  void _retryLater(TileId t, Duration wait) {
    _retryAt[t] = _now().add(wait);
    _retryTimers.remove(t)?.cancel();
    _retryTimers[t] = Timer(wait, () {
      _retryTimers.remove(t);
      _retryAt.remove(t);
      if (_disposed) return;
      final base = _serverBase();
      if (base == null || !_wanted.contains(t)) {
        notifyListeners(); // no longer pending
        return;
      }
      unawaited(_fetchTiles([t], base));
    });
  }

  /// The server's body as stored: with its ETag in it, which earlier
  /// readers of the format skip like any key they do not know.
  static String _withEtag(String body, String? etag) {
    if (etag == null) return body;
    final trimmed = body.trimLeft();
    if (!trimmed.startsWith('{')) return body;
    final rest = trimmed.substring(1).trimLeft();
    return '{"etag":${jsonEncode(etag)}${rest.startsWith('}') ? '' : ','}$rest';
  }

  /// The piste data of [bounds] from the server's tiles, in the stored form,
  /// or null when the server cannot give all of it (then Overpass is asked).
  Future<String?> _fromServerTiles(GeoBounds bounds) async {
    final base = _serverBase();
    if (base == null) return null;
    final tiles = tilesForBounds(bounds, tileZoom, tileZoom);
    if (tiles.length > 4) return null;
    final due = tiles.where(_due).toList();
    if (due.isNotEmpty) await _fetchTiles(due, base);
    for (final t in tiles) {
      if (_inFlight[t] case final running?) await running;
    }
    if (tiles.any((t) => !_tiles.containsKey(t))) return null;
    final seen = <int>{};
    final ways = <MapWay>[
      for (final t in tiles)
        for (final w in _tiles[t]!.ways)
          if (_touches(w, bounds) && seen.add(w.id)) w,
    ];
    // Nothing at all: Overpass has the last word, as before.
    if (ways.isEmpty) return null;
    final places = <MapPlace>[
      for (final t in tiles)
        for (final pl in _tiles[t]!.places)
          if (bounds.contains(pl.lat, pl.lon)) pl,
    ];
    return encodeWays(ways, places: places);
  }

  static bool _touches(MapWay w, GeoBounds b) {
    for (int i = 0; i + 1 < w.coords.length; i += 2) {
      if (b.contains(w.coords[i], w.coords[i + 1])) return true;
    }
    return false;
  }

  @override
  void dispose() {
    _disposed = true;
    for (final t in _retryTimers.values) {
      t.cancel();
    }
    _retryTimers.clear();
    super.dispose();
  }

  // ---- Regions -------------------------------------------------------------

  /// Fetch pistes and lifts for [bounds] and replace the cache.
  Future<void> download([GeoBounds bounds = threeValleysBounds]) async {
    if (busy) return;
    busy = true;
    notifyListeners();
    try {
      final encoded = await _fetch(bounds);
      final ways = decodeWays(encoded);
      if (ways.isEmpty) throw const FormatException('Overpass returned no pistes');
      await _write(_file, encoded);
      _regions[legacyRegionId] = ways;
      _places[legacyRegionId] = decodePlaces(encoded) ?? const [];
      _coverage[legacyRegionId] = bounds;
      downloadedAt = DateTime.now();
      _rebuild(notify: false);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Fetch pistes and lifts for an offline region and store them under [id]:
  /// from the server's tiles when it has all of them, else from Overpass.
  /// An answer without a single way throws [NoPistesFound] and stores
  /// nothing: recording "covered, and empty" would switch off both the offer
  /// to fetch the piste map and the raster overlay for that area.
  Future<({int pistes, int lifts, int bytes})> downloadRegion(String id, GeoBounds bounds) async {
    busy = true;
    notifyListeners();
    try {
      final encoded = await _fromServerTiles(bounds) ?? await _fetch(bounds);
      final ways = decodeWays(encoded);
      if (ways.isEmpty) throw const NoPistesFound();
      final j = jsonDecode(encoded) as Map;
      final body = jsonEncode({'v': 1, 'bounds': bounds.toJson(), 'ways': j['ways'], 'places': j['places'] ?? const []});
      await _write(_regionFile(id), body);
      _regions[id] = ways;
      _places[id] = decodePlaces(body) ?? const [];
      _coverage[id] = bounds;
      _rebuild(notify: false);
      final c = countsOf(id);
      return (pistes: c.pistes, lifts: c.lifts, bytes: body.length);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Forget a region's piste data ([legacyRegionId]: the old file).
  Future<void> removeRegion(String id) async {
    try {
      await (id == legacyRegionId ? _file : _regionFile(id)).delete();
    } on FileSystemException {
      // Already gone.
    }
    if (id == legacyRegionId) downloadedAt = null;
    _regions.remove(id);
    _coverage.remove(id);
    _places.remove(id);
    _rebuild();
  }

  /// Fetch the places of regions saved before places came with the pistes,
  /// and add them to their files (the ways in them are left as they are).
  /// True when every region has its places now.
  Future<bool> fetchMissingPlaces() async {
    if (placesBusy) return false;
    final ids = regionsWithoutPlaces.toList();
    if (ids.isEmpty) return true;
    placesBusy = true;
    notifyListeners();
    var ok = true;
    try {
      for (final id in ids) {
        final b = _coverage[id];
        if (b == null) continue;
        try {
          final body = await _overpass(
              placesQuery(south: b.south, west: b.west, north: b.north, east: b.east), const Duration(seconds: 60));
          final found = await _placesOffThread(body);
          final file = id == legacyRegionId ? _file : _regionFile(id);
          final stored = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
          stored['places'] = [for (final p in found) p.toJson()];
          await _write(file, jsonEncode(stored));
          _places[id] = found;
          _placesCache = null;
        } catch (_) {
          ok = false;
        }
      }
    } finally {
      placesBusy = false;
      notifyListeners();
    }
    return ok;
  }

  /// Put a region's ways in place without touching disk or network.
  @visibleForTesting
  void setRegionForTesting(String id, List<MapWay> ways, GeoBounds bounds, {List<MapPlace>? places}) {
    _regions[id] = ways;
    _coverage[id] = bounds;
    if (places != null) _places[id] = places;
    _rebuild();
  }

  /// Named ski areas around a point, nearest first.
  Future<List<ResortArea>> findResorts(double lat, double lon, {double radiusM = 40000}) async {
    final body = await _overpass(resortsQuery(lat: lat, lon: lon, radiusM: radiusM), const Duration(seconds: 50));
    return parseResorts(body, lat: lat, lon: lon);
  }

  /// The host the piste data comes from, for telling the user.
  static String get overpassHost => Uri.parse(overpassUrl).host;

  Future<String> _fetch(GeoBounds bounds) async {
    final query = overpassQuery(south: bounds.south, west: bounds.west, north: bounds.north, east: bounds.east);
    final body = await _overpass(query, const Duration(seconds: 120));
    return _encodeOffThread(body);
  }

  Future<String> _overpass(String query, Duration timeout) async {
    Object? lastError;
    for (final url in overpassEndpoints) {
      try {
        final res = await client
            .post(Uri.parse(url), headers: {'User-Agent': tileUserAgent}, body: {'data': query}).timeout(timeout);
        if (res.statusCode != 200) throw HttpException('Overpass answered HTTP ${res.statusCode}');
        // Bodies are UTF-8 whatever the header says (piste names have accents).
        final body = utf8.decode(res.bodyBytes, allowMalformed: true);
        // A server in trouble answers 200 with an HTML error page.
        if (!body.trimLeft().startsWith('{')) throw const FormatException('Overpass did not answer with JSON');
        final remark = overpassFailure(body);
        if (remark != null) throw HttpException('Overpass gave up: $remark');
        return body;
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? const HttpException('No Overpass server answered');
  }

  /// The server's own account of a query it did not finish (it still answers
  /// 200, with whatever it had, usually nothing), or null for a clean answer.
  @visibleForTesting
  static String? overpassFailure(String body) {
    // "remark" follows the elements; a tag of that name inside them is not it.
    final tail = body.substring(body.lastIndexOf(']') + 1);
    final m = RegExp(r'"remark"\s*:\s*"((?:[^"\\]|\\.)*)"').firstMatch(tail);
    if (m == null) return null;
    final remark = m.group(1)!;
    final lower = remark.toLowerCase();
    return lower.contains('error') || lower.contains('timed out') || lower.contains('out of memory') ? remark : null;
  }

  static Future<void> _write(File file, String body) async {
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.part');
    await tmp.writeAsString(body, flush: true);
    await tmp.rename(file.path);
  }

  /// One index over every region and server tile; a way two of them share
  /// (regions that overlap, a way across a tile edge) is kept once.
  void _rebuild({bool notify = true}) {
    _placesCache = null;
    final sources = [..._regions.values, for (final t in _tiles.values) if (t.ways.isNotEmpty) t.ways];
    if (sources.isEmpty) {
      index = null;
    } else if (sources.length == 1) {
      index = PisteIndex(sources.first);
    } else {
      final seen = <int>{};
      index = PisteIndex([
        for (final ways in sources)
          for (final w in ways)
            if (seen.add(w.id)) w,
      ]);
    }
    if (notify && !_disposed) notifyListeners();
  }

  static ({List<MapWay> ways, GeoBounds? bounds, List<MapPlace>? places}) _decodeRegion(String body) {
    final j = jsonDecode(body) as Map<String, dynamic>;
    return (ways: decodeWays(body), bounds: GeoBounds.fromJson(j['bounds']), places: decodePlaces(body));
  }

  static GeoBounds? _boundsOfWays(List<MapWay> ways) {
    double s = 90, w = 180, n = -90, e = -180;
    for (final way in ways) {
      for (int i = 0; i + 1 < way.coords.length; i += 2) {
        final lat = way.coords[i], lon = way.coords[i + 1];
        if (lat < s) s = lat;
        if (lat > n) n = lat;
        if (lon < w) w = lon;
        if (lon > e) e = lon;
      }
    }
    return s < n && w < e ? GeoBounds(south: s, west: w, north: n, east: e) : null;
  }
}

// The work sent to another isolate: top-level functions given only the text,
// so that nothing of the service (or whoever listens to it) goes along.
Future<(List<MapWay>, List<MapPlace>?)> _legacyOffThread(String body) =>
    Isolate.run(() => (decodeWays(body), decodePlaces(body)));

Future<({List<MapWay> ways, GeoBounds? bounds, List<MapPlace>? places})> _regionOffThread(String body) =>
    Isolate.run(() => PisteService._decodeRegion(body));

Future<List<MapPlace>> _placesOffThread(String body) => Isolate.run(() => parsePlaces(body));

Future<String> _encodeOffThread(String body) =>
    Isolate.run(() => encodeWays(parseOverpass(body), places: parsePlaces(body)));

/// A server tile, checked and parsed; throws on anything that is not one.
Future<({List<MapWay> ways, List<MapPlace> places})> _tileOffThread(String body) => Isolate.run(() {
      final j = jsonDecode(body);
      if (j is! Map || j['ways'] is! List) throw const FormatException('not a piste tile');
      return (ways: decodeWays(body), places: decodePlaces(body) ?? const <MapPlace>[]);
    });

typedef _SavedTile = ({String path, List<MapWay> ways, List<MapPlace> places, String? etag, int modifiedMs});

/// Saved server tiles, read and parsed together; a damaged file is left out.
Future<List<_SavedTile>> _tilesOffThread(List<String> paths) => Isolate.run(() => [for (final path in paths) ?_readTile(path)]);

_SavedTile? _readTile(String path) {
  try {
    final file = File(path);
    final body = file.readAsStringSync();
    final j = jsonDecode(body);
    if (j is! Map || j['ways'] is! List) return null;
    return (
      path: path,
      ways: decodeWays(body),
      places: decodePlaces(body) ?? const <MapPlace>[],
      etag: j['etag'] is String ? j['etag'] as String : null,
      modifiedMs: file.lastModifiedSync().millisecondsSinceEpoch,
    );
  } catch (_) {
    return null;
  }
}

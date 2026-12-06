import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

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

/// Piste and lift lines from OpenStreetMap (via Overpass), cached on disk.
///
/// Each offline region keeps its own file (`piste_regions/<id>.json`); the
/// file written by earlier versions (`pistes_three_valleys.json`) is still
/// read and still updated by [download]. [index] is all of them together.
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

  final Directory dir;

  /// Replaceable in tests.
  http.Client client;

  PisteService(this.dir, {http.Client? client}) : client = client ?? http.Client();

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

  /// Every place of every region (one per name and kind within 150 m).
  List<MapPlace> get places {
    if (_places.length <= 1) return _places.values.firstOrNull ?? const [];
    final out = <MapPlace>[];
    for (final list in _places.values) {
      for (final p in list) {
        final dup = out.any((q) => q.kind == p.kind && q.name == p.name && (q.lat - p.lat).abs() < 0.0014 && (q.lon - p.lon).abs() < 0.002);
        if (!dup) out.add(p);
      }
    }
    return out;
  }

  /// Regions whose places have not been fetched yet.
  Iterable<String> get regionsWithoutPlaces => _regions.keys.where((id) => !_places.containsKey(id));

  bool placesBusy = false;

  File get _file => File(p.join(dir.path, 'pistes_three_valleys.json'));
  Directory get _regionDir => Directory(p.join(dir.path, 'piste_regions'));
  File _regionFile(String id) => File(p.join(_regionDir.path, '$id.json'));

  int get pisteCount => index?.ways.where((w) => w.kind == MapWayKind.piste).length ?? 0;
  int get liftCount => index?.ways.where((w) => w.kind == MapWayKind.lift).length ?? 0;

  /// Ids of the regions with piste data ([legacyRegionId] for the old file).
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
  /// map can draw them itself there.
  bool covers(double lat, double lon) {
    for (final b in _coverage.values) {
      if (b.contains(lat, lon)) return true;
    }
    return false;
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
    loaded = true;
    _rebuild();
  }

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

  /// Fetch pistes and lifts for an offline region and store them under [id].
  /// An answer without a single way throws [NoPistesFound] and stores
  /// nothing: recording "covered, and empty" would switch off both the offer
  /// to fetch the piste map and the raster overlay for that area.
  Future<({int pistes, int lifts, int bytes})> downloadRegion(String id, GeoBounds bounds) async {
    busy = true;
    notifyListeners();
    try {
      final encoded = await _fetch(bounds);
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

  /// One index over every region; a way two regions share is kept once.
  void _rebuild({bool notify = true}) {
    if (_regions.isEmpty) {
      index = null;
    } else if (_regions.length == 1) {
      index = PisteIndex(_regions.values.first);
    } else {
      final seen = <int>{};
      index = PisteIndex([
        for (final ways in _regions.values)
          for (final w in ways)
            if (seen.add(w.id)) w,
      ]);
    }
    if (notify) notifyListeners();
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

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/tile_math.dart';

const tileUserAgent = 'SkiTracker/1.0 (com.maxkendall.skitracker; personal ski tracking app)';

/// Elevation tiles ("terrarium" encoding) from the Terrain Tiles open data set
/// on AWS. They are turned into relief shading on the phone.
const terrainTileUrl = 'https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png';

/// The elevation data is about 30 m per pixel in the mountains, which is zoom
/// 12; deeper tiles would only be the same data upsampled.
const terrainMaxZoom = 12;

/// Layer folder names under the tile root.
const baseLayerName = 'base';
const pisteLayerName = 'pistes';
const terrainLayerName = 'terrain';

/// Whether [urlTemplate] points at the OpenStreetMap Foundation's own tile
/// servers, whose usage policy sets limits the app has to respect.
bool isOsmTileHost(String urlTemplate) {
  final host = Uri.tryParse(urlTemplate.replaceAll(RegExp(r'[{}]'), ''))?.host.toLowerCase() ?? '';
  return host == 'tile.openstreetmap.org' ||
      host.endsWith('.tile.openstreetmap.org') ||
      host == 'tile.osm.org' ||
      host.endsWith('.tile.osm.org');
}

class _Notifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

/// On-disk tile store: `<root>/<layer>/<z>/<x>/<y>.png`.
class TileStore {
  final Directory root;
  final http.Client client = http.Client();

  TileStore(this.root);

  File fileFor(String layer, int z, int x, int y) => File(p.join(root.path, layer, '$z', '$x', '$y.png'));

  static String urlFor(String template, int z, int x, int y) =>
      template.replaceAll('{z}', '$z').replaceAll('{x}', '$x').replaceAll('{y}', '$y').replaceAll('{s}', 'a').replaceAll('{r}', '');

  /// Download one tile to disk. Returns the bytes. A 404 (no data for that
  /// tile, common for the piste overlay) is stored as a transparent tile.
  Future<Uint8List> fetch(String url, File file, {Duration timeout = const Duration(seconds: 15)}) async {
    final res = await client.get(Uri.parse(url), headers: {'User-Agent': tileUserAgent}).timeout(timeout);
    Uint8List bytes;
    if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
      bytes = res.bodyBytes;
    } else if (res.statusCode == 404 || res.statusCode == 204) {
      bytes = TileProvider.transparentImage;
    } else {
      throw HttpException('HTTP ${res.statusCode}', uri: Uri.parse(url));
    }
    try {
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.part');
      await tmp.writeAsBytes(bytes, flush: false);
      await tmp.rename(file.path);
    } catch (_) {
      // A full disk must not stop the map from showing the tile.
    }
    return bytes;
  }

  /// The stored tile, or null when it is missing or empty.
  Future<Uint8List?> read(String layer, int z, int x, int y) async {
    try {
      final bytes = await fileFor(layer, z, x, y).readAsBytes();
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    }
  }

  // --- Fetching for the map on screen -------------------------------------
  //
  // On a mountain the usual state is "no signal" or "one bar". Tiles asked for
  // by the map go through a small queue (newest first, a few at a time), and
  // after a run of failures the network is left alone for a while: the map
  // then draws from what is stored without a request per tile per pan.

  static const int _viewConcurrency = 4;
  static const int _failuresBeforePause = 4;
  int _active = 0;
  final List<Completer<void>> _waiting = [];
  int _failStreak = 0;
  DateTime? _pausedUntil;

  /// The first pause after a run of failures; later ones are longer.
  @visibleForTesting
  Duration pauseUnit = const Duration(seconds: 15);
  bool _allowNetwork = true;

  /// A tile the map wanted and did not get; asked for again by [probe].
  ({String url, File file})? _probe;
  bool _probing = false;

  /// Tiles were refused since the map layers were last told to reload.
  bool _missed = false;
  DateTime _lastRecovery = DateTime.fromMillisecondsSinceEpoch(0);

  final _Notifier _status = _Notifier();
  final StreamController<void> _recovered = StreamController<void>.broadcast();

  /// Notifies when [offline], [allowNetwork] or [refusals] change.
  Listenable get status => _status;

  /// An event when tiles that were refused can be had again (the first
  /// success after a spell without signal, or downloads being allowed again):
  /// the map reloads its tiles on it, since flutter_map never asks twice for
  /// a tile it has given up on.
  Stream<void> get networkRecovered => _recovered.stream;

  /// False: "use saved maps only". Nothing is fetched for the map on screen
  /// and stored tiles are not renewed; a download the user starts ([fetch])
  /// still works.
  bool get allowNetwork => _allowNetwork;
  set allowNetwork(bool allowed) {
    if (allowed == _allowNetwork) return;
    _allowNetwork = allowed;
    if (allowed) _announceRecovery(now: true);
    _status.notify();
  }

  /// False while fetching is paused after repeated failures.
  bool get networkUsable => _pausedUntil == null || DateTime.now().isAfter(_pausedUntil!);

  /// The network has kept failing and nothing has succeeded since.
  bool get offline => _failStreak >= _failuresBeforePause;

  /// End of the current pause, if one is running.
  DateTime? get pausedUntil => networkUsable ? null : _pausedUntil;

  /// How many tiles the map on screen asked for and was refused (offline, or
  /// saved maps only). Only ever grows.
  int refusals = 0;

  Never _refuse(String url, File file, String why) {
    _probe = (url: url, file: file);
    _missed = true;
    refusals++;
    _status.notify();
    throw SocketException('tile not fetched ($why)');
  }

  void _succeeded() {
    final wasOffline = offline;
    _failStreak = 0;
    _pausedUntil = null;
    if (!wasOffline) return;
    _announceRecovery();
    _status.notify();
  }

  void _failed() {
    if (++_failStreak < _failuresBeforePause) return;
    // 15 s, then 30, 60 and at most 120 for as long as nothing gets through.
    _pausedUntil = DateTime.now().add(pauseUnit * (1 << math.min(3, _failStreak ~/ _failuresBeforePause - 1)));
    final waiting = List.of(_waiting);
    _waiting.clear();
    for (final w in waiting) {
      w.completeError(const SocketException('tile fetching paused (offline)'));
    }
    _status.notify();
  }

  void _announceRecovery({bool now = false}) {
    if (!_missed) return;
    // A connection that comes and goes must not make the map reload over
    // and over (the user's own switch is another matter).
    final time = DateTime.now();
    if (!now && time.difference(_lastRecovery) < const Duration(seconds: 5)) return;
    _lastRecovery = time;
    _missed = false;
    _recovered.add(null);
  }

  /// [fetch] for tiles the map is showing: queued, and refused straight away
  /// while the network looks down or only saved maps are to be used.
  Future<Uint8List> fetchForView(String url, File file) async {
    if (!_allowNetwork) _refuse(url, file, 'saved maps only');
    if (!networkUsable) _refuse(url, file, 'offline');
    if (_active >= _viewConcurrency) {
      final turn = Completer<void>();
      _waiting.add(turn);
      // Tiles panned past long ago are not worth a request any more.
      if (_waiting.length > 48) _waiting.removeAt(0).completeError(const SocketException('superseded'));
      await turn.future;
      if (!_allowNetwork) _refuse(url, file, 'saved maps only');
      if (!networkUsable) _refuse(url, file, 'offline');
    }
    _active++;
    try {
      final bytes = await fetch(url, file);
      _succeeded();
      return bytes;
    } catch (_) {
      _probe = (url: url, file: file);
      _missed = true;
      _failed();
      rethrow;
    } finally {
      _active--;
      if (_waiting.isNotEmpty) _waiting.removeLast().complete();
    }
  }

  /// After a spell without signal: ask once for a tile that was refused. If
  /// it comes, [networkRecovered] fires; if not, the pause starts again. One
  /// request per pause instead of a screenful.
  Future<bool> probe() async {
    final p = _probe;
    if (p == null || !_allowNetwork || !offline || !networkUsable || _probing) return false;
    _probing = true;
    try {
      await fetch(p.url, p.file);
      _succeeded();
      return true;
    } catch (_) {
      _failed();
      return false;
    } finally {
      _probing = false;
    }
  }

  static const Duration _refreshSpacing = Duration(seconds: 3);
  bool _refreshing = false;
  DateTime _lastRefresh = DateTime.fromMillisecondsSinceEpoch(0);

  /// Renew a stored tile that has grown old. Strictly a trickle: one at a
  /// time, a few seconds apart, and never while missing tiles are being
  /// fetched, so a region saved last season is not downloaded again in one go
  /// just because it is looked at. Returns whether a request was made.
  Future<bool> refreshForView(String url, File file) async {
    if (!_allowNetwork || !networkUsable || offline || _refreshing || _active > 0) return false;
    final now = DateTime.now();
    if (now.difference(_lastRefresh) < _refreshSpacing) return false;
    _refreshing = true;
    _lastRefresh = now;
    try {
      await fetch(url, file);
    } catch (_) {
      // The stored tile stays in use.
    } finally {
      _refreshing = false;
    }
    return true;
  }

  /// Size of a stored file (a seam for tests).
  @protected
  Future<int> lengthOf(File file) => file.length();

  Future<({int files, int bytes})> usage() async {
    int files = 0, bytes = 0;
    if (!await root.exists()) return (files: 0, bytes: 0);
    await for (final e in root.list(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      try {
        bytes += await lengthOf(e);
        files++;
      } on FileSystemException {
        // Gone since it was listed: a download renames its `.part` files.
      }
    }
    return (files: files, bytes: bytes);
  }

  /// How many of [tiles] of [layer] are stored, and their size.
  Future<({int files, int bytes})> usageOf(String layer, Iterable<TileId> tiles) async {
    int files = 0, bytes = 0;
    for (final t in tiles) {
      try {
        final len = await fileFor(layer, t.z, t.x, t.y).length();
        if (len > 0) {
          files++;
          bytes += len;
        }
      } on FileSystemException {
        // Not stored.
      }
    }
    return (files: files, bytes: bytes);
  }

  /// Delete [tiles] of [layer]. Returns how many files went.
  Future<int> deleteTiles(String layer, Iterable<TileId> tiles) async {
    int n = 0;
    for (final t in tiles) {
      try {
        await fileFor(layer, t.z, t.x, t.y).delete();
        n++;
      } on FileSystemException {
        // Already gone.
      }
    }
    return n;
  }

  Future<void> clear() async {
    if (await root.exists()) await root.delete(recursive: true);
  }
}

/// flutter_map tile provider that reads tiles from [TileStore] and falls back
/// to the network, saving what it downloads ("cache as you view").
///
/// With [hillshade] the layer's tiles are elevation data and are drawn as
/// relief shading.
class CachedTileProvider extends TileProvider {
  final TileStore store;
  final String layer;
  final bool hillshade;

  CachedTileProvider(this.store, this.layer, {this.hillshade = false});

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return CachedTileImage(
      store: store,
      layer: layer,
      url: getTileUrl(coordinates, options),
      z: coordinates.z,
      x: coordinates.x,
      y: coordinates.y,
      hillshade: hillshade,
    );
  }
}

/// One map tile, from disk when stored.
///
/// A tile that is not stored is first drawn from a stored tile of a lower
/// zoom, enlarged, so an offline region saved up to zoom 14 still gives a
/// (softer) picture at zoom 17; the sharp tile replaces it when the network
/// delivers it.
class CachedTileImage extends ImageProvider<CachedTileImage> {
  final TileStore store;
  final String layer;
  final String url;
  final int z, x, y;
  final bool hillshade;

  /// Cached tiles older than this are refreshed in the background when online.
  static const Duration refreshAfter = Duration(days: 30);

  /// How many zoom levels up to look for a stored tile to enlarge.
  static const int maxAncestorLevels = 5;

  const CachedTileImage({
    required this.store,
    required this.layer,
    required this.url,
    required this.z,
    required this.x,
    required this.y,
    this.hillshade = false,
  });

  File get file => store.fileFor(layer, z, x, y);

  @override
  Future<CachedTileImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(CachedTileImage key, ImageDecoderCallback decode) => _TileCompleter(key);

  Future<ui.Image> _decode(Uint8List bytes, int tileZ, int tileY) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    if (!hillshade) return image;
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      if (data == null) throw const FormatException('elevation tile could not be read');
      final w = image.width, h = image.height;
      final lat = latFromMercatorY((tileY + 0.5) / (1 << tileZ));
      final metresPerPixel = 156543.03392 * math.cos(lat * math.pi / 180.0) / (1 << tileZ) * 256 / w;
      final shaded = hillshadeFromTerrarium(data.buffer.asUint8List(), w, h, metresPerPixel: metresPerPixel);
      final done = Completer<ui.Image>();
      ui.decodeImageFromPixels(shaded, w, h, ui.PixelFormat.rgba8888, done.complete);
      return await done.future;
    } finally {
      image.dispose();
    }
  }

  // Enlarging sixteen neighbours from the same parent should decode it once.
  static final LinkedHashMap<String, Future<ui.Image?>> _parents = LinkedHashMap();

  Future<ui.Image?> _parent(int pz, int px, int py) {
    final key = '${store.root.path}|$layer|$hillshade|$pz/$px/$py';
    final hit = _parents.remove(key);
    if (hit != null) return _parents[key] = hit;
    final loading = () async {
      final bytes = await store.read(layer, pz, px, py);
      if (bytes == null) return null;
      try {
        return await _decode(bytes, pz, py);
      } catch (_) {
        return null;
      }
    }();
    _parents[key] = loading;
    if (_parents.length > 24) _parents.remove(_parents.keys.first);
    return loading;
  }

  /// This tile cut out of the nearest stored lower-zoom tile, or null.
  Future<ui.Image?> _fromAncestor() async {
    for (int up = 1; up <= maxAncestorLevels && z - up >= 0; up++) {
      final parent = await _parent(z - up, x >> up, y >> up);
      if (parent == null) continue;
      final n = 1 << up;
      final sw = parent.width / n, sh = parent.height / n;
      final src = Rect.fromLTWH((x % n) * sw, (y % n) * sh, sw, sh);
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawImageRect(
        parent,
        src,
        Rect.fromLTWH(0, 0, parent.width.toDouble(), parent.height.toDouble()),
        Paint()..filterQuality = FilterQuality.medium,
      );
      final picture = recorder.endRecording();
      try {
        return await picture.toImage(parent.width, parent.height);
      } finally {
        picture.dispose();
      }
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is CachedTileImage &&
      other.url == url &&
      other.layer == layer &&
      other.hillshade == hillshade &&
      identical(other.store, store);

  @override
  int get hashCode => Object.hash(url, layer, hillshade);
}

class _TileCompleter extends ImageStreamCompleter {
  _TileCompleter(this.key) {
    _run();
  }

  final CachedTileImage key;

  Future<void> _run() async {
    bool shown = false;
    try {
      final stored = await key.store.read(key.layer, key.z, key.x, key.y);
      if (stored != null) {
        try {
          setImage(ImageInfo(image: await key._decode(stored, key.z, key.y), debugLabel: key.url));
          _refreshIfOld();
          return;
        } catch (_) {
          // A damaged file: fetch it again below.
        }
      }
      final enlarged = await key._fromAncestor();
      if (enlarged != null) {
        setImage(ImageInfo(image: enlarged, debugLabel: key.url));
        shown = true;
      }
      final bytes = await key.store.fetchForView(key.url, key.file);
      setImage(ImageInfo(image: await key._decode(bytes, key.z, key.y), debugLabel: key.url));
    } catch (e, stack) {
      // Do not keep a failed (or stand-in) tile in the image cache: try again
      // when it is next shown.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      // A tile that scrolled away meanwhile has nobody left to tell, and an
      // image error nobody listens for is reported as an app error.
      if (!shown && _errorListeners.isNotEmpty) {
        reportError(exception: e, stack: stack, silent: true);
      }
    }
  }

  final List<ImageStreamListener> _errorListeners = [];

  @override
  void addListener(ImageStreamListener listener) {
    if (listener.onError != null) _errorListeners.add(listener);
    super.addListener(listener);
  }

  @override
  void removeListener(ImageStreamListener listener) {
    _errorListeners.remove(listener);
    super.removeListener(listener);
  }

  Future<void> _refreshIfOld() async {
    try {
      final age = DateTime.now().difference(await key.file.lastModified());
      // Only a tile something is still showing.
      if (age > CachedTileImage.refreshAfter && hasListeners) {
        await key.store.refreshForView(key.url, key.file);
      }
    } catch (_) {
      // The stored tile stays in use.
    }
  }
}

/// Relief shading from "terrarium" elevation pixels (straight RGBA).
///
/// The result is premultiplied RGBA: white where the slope faces the light
/// (from the north-west, as on printed maps), black where it faces away, and
/// transparent on flat ground, so the same tile sits on a dark or a light base
/// map.
Uint8List hillshadeFromTerrarium(Uint8List rgba, int width, int height, {required double metresPerPixel}) {
  final n = width * height;
  final elevation = Float32List(n);
  for (int i = 0, j = 0; i < n; i++, j += 4) {
    elevation[i] = rgba[j] * 256.0 + rgba[j + 1] + rgba[j + 2] / 256.0 - 32768.0;
  }
  // Sun 45 degrees up in the north-west; slopes exaggerated a little so
  // gentle pistes still show.
  const sinAlt = 0.70710678, lightHoriz = 0.70710678 * 0.70710678;
  const exaggeration = 1.6;
  const maxLight = 0.20, maxShadow = 0.50;
  final k = exaggeration / (2 * metresPerPixel);
  final out = Uint8List(n * 4);
  for (int y = 0; y < height; y++) {
    final yUp = y == 0 ? 0 : y - 1, yDown = y == height - 1 ? y : y + 1;
    final ySpan = (yDown - yUp) == 2 ? 1.0 : 2.0;
    for (int x = 0; x < width; x++) {
      final xLeft = x == 0 ? 0 : x - 1, xRight = x == width - 1 ? x : x + 1;
      final xSpan = (xRight - xLeft) == 2 ? 1.0 : 2.0;
      final dzdx = (elevation[y * width + xRight] - elevation[y * width + xLeft]) * k * xSpan; // east
      final dzdy = (elevation[yDown * width + x] - elevation[yUp * width + x]) * k * ySpan; // south
      // normal = (-dzdx, -dzdy, 1); light towards (-east, -south, up).
      final shade = (dzdx * lightHoriz + dzdy * lightHoriz + sinAlt) / math.sqrt(dzdx * dzdx + dzdy * dzdy + 1);
      final d = shade - sinAlt;
      final o = (y * width + x) * 4;
      if (d > 0) {
        final a = (math.min(1.0, d / (1 - sinAlt)) * maxLight * 255).round();
        out[o] = a;
        out[o + 1] = a;
        out[o + 2] = a;
        out[o + 3] = a;
      } else {
        out[o + 3] = (math.min(1.0, -d / sinAlt) * maxShadow * 255).round();
      }
    }
  }
  return out;
}

class DownloadLayer {
  final String name;
  final String urlTemplate;
  const DownloadLayer(this.name, this.urlTemplate);
}

/// One tile of one layer to fetch.
typedef TileJob = ({DownloadLayer layer, TileId tile});

class DownloadProgress {
  final int total;
  final int done;
  final int downloaded;
  final int skipped;
  final int failed;

  /// Bytes fetched from the network in this run.
  final int bytes;
  final bool finished;
  final bool cancelled;
  const DownloadProgress({
    this.total = 0,
    this.done = 0,
    this.downloaded = 0,
    this.skipped = 0,
    this.failed = 0,
    this.bytes = 0,
    this.finished = false,
    this.cancelled = false,
  });

  double? get fraction => total == 0 ? null : done / total;
}

/// Pre-fetches an area for offline use, politely: at most two connections,
/// a pause between requests, and it stops early if the server keeps refusing.
class AreaDownloader extends ChangeNotifier {
  final TileStore store;
  AreaDownloader(this.store);

  static const int concurrency = 2;
  static const Duration pause = Duration(milliseconds: 150);

  /// Least time between two requests to OpenStreetMap's own tile servers:
  /// two a second, whatever the connection could do.
  Duration osmSpacing = const Duration(milliseconds: 500);
  DateTime _nextOsmRequest = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _osmTurn() async {
    final now = DateTime.now();
    final at = _nextOsmRequest.isAfter(now) ? _nextOsmRequest : now;
    _nextOsmRequest = at.add(osmSpacing);
    if (at.isAfter(now)) await Future<void>.delayed(at.difference(now));
  }

  DownloadProgress progress = const DownloadProgress();
  bool _running = false;
  bool _cancel = false;

  bool get isRunning => _running;

  static int tileCount(GeoBounds bounds, int minZoom, int maxZoom, int layers) =>
      tilesForBounds(bounds, minZoom, maxZoom).length * layers;

  void cancel() => _cancel = true;

  Future<void> download(GeoBounds bounds, int minZoom, int maxZoom, List<DownloadLayer> layers) {
    final tiles = tilesForBounds(bounds, minZoom, maxZoom);
    return downloadJobs([
      for (final t in tiles)
        for (final l in layers) (layer: l, tile: t),
    ]);
  }

  /// Fetch every job that is not stored yet. Running it again after a stop
  /// carries on where it left off.
  Future<void> downloadJobs(List<TileJob> jobs) async {
    if (_running) return;
    _running = true;
    _cancel = false;
    int done = 0, downloaded = 0, skipped = 0, failed = 0, next = 0, failedInARow = 0, bytes = 0;
    void report({bool finished = false}) {
      progress = DownloadProgress(
        total: jobs.length,
        done: done,
        downloaded: downloaded,
        skipped: skipped,
        failed: failed,
        bytes: bytes,
        finished: finished,
        cancelled: finished && _cancel,
      );
      notifyListeners();
    }

    report();
    Future<void> worker() async {
      while (!_cancel) {
        if (next >= jobs.length) return;
        final job = jobs[next++];
        final t = job.tile;
        final file = store.fileFor(job.layer.name, t.z, t.x, t.y);
        bool fetched = false;
        try {
          if (await file.exists() && await file.length() > 0) {
            skipped++;
          } else {
            if (osmSpacing > Duration.zero && isOsmTileHost(job.layer.urlTemplate)) await _osmTurn();
            if (_cancel) break;
            final got = await store.fetch(TileStore.urlFor(job.layer.urlTemplate, t.z, t.x, t.y), file);
            bytes += got.length;
            downloaded++;
            fetched = true;
            failedInARow = 0;
          }
        } catch (_) {
          failed++;
          failedInARow++;
          fetched = true;
          // Offline or being refused: stop rather than hammer the server.
          if (failedInARow >= 20) _cancel = true;
        }
        done++;
        if (done % 10 == 0) report();
        if (fetched) await Future<void>.delayed(pause);
      }
    }

    try {
      await Future.wait([for (int i = 0; i < concurrency; i++) worker()]);
    } finally {
      _running = false;
      report(finished: true);
    }
  }
}

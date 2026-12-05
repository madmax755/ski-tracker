import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/tile_math.dart';

const tileUserAgent = 'SkiTracker/1.0 (com.maxkendall.skitracker; personal ski tracking app)';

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

  Future<({int files, int bytes})> usage() async {
    int files = 0, bytes = 0;
    if (!await root.exists()) return (files: 0, bytes: 0);
    await for (final e in root.list(recursive: true, followLinks: false)) {
      if (e is File) {
        files++;
        bytes += await e.length();
      }
    }
    return (files: files, bytes: bytes);
  }

  Future<void> clear() async {
    if (await root.exists()) await root.delete(recursive: true);
  }
}

/// flutter_map tile provider that reads tiles from [TileStore] and falls back
/// to the network, saving what it downloads ("cache as you view").
class CachedTileProvider extends TileProvider {
  final TileStore store;
  final String layer;

  CachedTileProvider(this.store, this.layer);

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return CachedTileImage(
      store: store,
      url: getTileUrl(coordinates, options),
      file: store.fileFor(layer, coordinates.z, coordinates.x, coordinates.y),
    );
  }
}

class CachedTileImage extends ImageProvider<CachedTileImage> {
  final TileStore store;
  final String url;
  final File file;

  /// Cached tiles older than this are refreshed in the background when online.
  static const Duration refreshAfter = Duration(days: 30);

  const CachedTileImage({required this.store, required this.url, required this.file});

  @override
  Future<CachedTileImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(CachedTileImage key, ImageDecoderCallback decode) {
    return MultiFrameImageStreamCompleter(
      codec: _load(key, decode),
      scale: 1,
      debugLabel: url,
    );
  }

  Future<ui.Codec> _load(CachedTileImage key, ImageDecoderCallback decode) async {
    try {
      Uint8List? bytes;
      try {
        if (await file.exists()) {
          bytes = await file.readAsBytes();
          if (bytes.isEmpty) {
            bytes = null;
          } else if (DateTime.now().difference(await file.lastModified()) > refreshAfter) {
            unawaited(store.fetch(url, file).then<void>((_) {}).catchError((Object _) {}));
          }
        }
      } catch (_) {
        bytes = null;
      }
      bytes ??= await store.fetch(url, file);
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      // Do not keep a failed tile in the image cache: retry when it is next shown.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) => other is CachedTileImage && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

class DownloadLayer {
  final String name;
  final String urlTemplate;
  const DownloadLayer(this.name, this.urlTemplate);
}

class DownloadProgress {
  final int total;
  final int done;
  final int downloaded;
  final int skipped;
  final int failed;
  final bool finished;
  final bool cancelled;
  const DownloadProgress({
    this.total = 0,
    this.done = 0,
    this.downloaded = 0,
    this.skipped = 0,
    this.failed = 0,
    this.finished = false,
    this.cancelled = false,
  });
}

/// Pre-fetches an area for offline use, politely: at most two connections,
/// a pause between requests, and it stops early if the server keeps refusing.
class AreaDownloader extends ChangeNotifier {
  final TileStore store;
  AreaDownloader(this.store);

  static const int concurrency = 2;
  static const Duration pause = Duration(milliseconds: 150);

  DownloadProgress progress = const DownloadProgress();
  bool _running = false;
  bool _cancel = false;

  bool get isRunning => _running;

  static int tileCount(GeoBounds bounds, int minZoom, int maxZoom, int layers) =>
      tilesForBounds(bounds, minZoom, maxZoom).length * layers;

  void cancel() => _cancel = true;

  Future<void> download(GeoBounds bounds, int minZoom, int maxZoom, List<DownloadLayer> layers) async {
    if (_running) return;
    _running = true;
    _cancel = false;
    final tiles = tilesForBounds(bounds, minZoom, maxZoom);
    final jobs = <(DownloadLayer, TileId)>[
      for (final t in tiles)
        for (final l in layers) (l, t),
    ];
    int done = 0, downloaded = 0, skipped = 0, failed = 0, next = 0, failedInARow = 0;
    void report({bool finished = false}) {
      progress = DownloadProgress(
        total: jobs.length,
        done: done,
        downloaded: downloaded,
        skipped: skipped,
        failed: failed,
        finished: finished,
        cancelled: finished && _cancel,
      );
      notifyListeners();
    }

    report();
    Future<void> worker() async {
      while (!_cancel) {
        if (next >= jobs.length) return;
        final (layer, t) = jobs[next++];
        final file = store.fileFor(layer.name, t.z, t.x, t.y);
        bool fetched = false;
        try {
          if (await file.exists() && await file.length() > 0) {
            skipped++;
          } else {
            await store.fetch(TileStore.urlFor(layer.urlTemplate, t.z, t.x, t.y), file);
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

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/tile_math.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/offline_regions.dart';
import 'package:skitracker/services/piste_service.dart';
import 'package:skitracker/services/tile_cache.dart';
import 'package:skitracker/ui/map/map_style.dart';

/// A tile server that never leaves the test: every fetch writes a small file.
class FakeTiles extends TileStore {
  FakeTiles(super.root);
  final fetched = <String>[];
  bool Function(String url)? failWhen;
  void Function(int count)? onFetch;

  @override
  Future<Uint8List> fetch(String url, File file, {Duration timeout = const Duration(seconds: 15)}) async {
    fetched.add(url);
    onFetch?.call(fetched.length);
    if (failWhen?.call(url) ?? false) throw const HttpException('refused');
    final bytes = Uint8List(url.contains('terrarium') ? 400 : 100);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
    return bytes;
  }
}

/// Two pistes and a lift around Les Menuires, as Overpass would answer.
String overpassBody() => jsonEncode({
      'elements': [
        {
          'type': 'way',
          'id': 1,
          'tags': {'piste:type': 'downhill', 'name': 'Jérusalem', 'piste:difficulty': 'intermediate'},
          'geometry': [
            {'lat': 45.3250, 'lon': 6.5400},
            {'lat': 45.3220, 'lon': 6.5390},
          ],
        },
        {
          'type': 'way',
          'id': 2,
          'tags': {'piste:type': 'downhill', 'name': 'Biolley', 'piste:difficulty': 'easy'},
          'geometry': [
            {'lat': 45.3220, 'lon': 6.5390},
            {'lat': 45.3200, 'lon': 6.5380},
          ],
        },
        {
          'type': 'way',
          'id': 3,
          'tags': {'aerialway': 'chair_lift', 'name': 'Roc 1'},
          'geometry': [
            {'lat': 45.3200, 'lon': 6.5380},
            {'lat': 45.3250, 'lon': 6.5400},
          ],
        },
      ],
    });

// About 1.5 km around Les Menuires: a handful of tiles per zoom.
const _menuires = GeoBounds(south: 45.316, west: 6.530, north: 45.328, east: 6.548);
const _next = GeoBounds(south: 45.322, west: 6.540, north: 45.334, east: 6.560); // overlaps _menuires

void main() {
  late Directory dir;
  late FakeTiles tiles;
  late PisteService pistes;
  late AppSettings settings;
  late int overpassCalls;

  // (Requests to the OpenStreetMap servers are spaced out; not in a test.)
  OfflineRegions makeRegions({bool bulkBaseTilesFromOsm = true}) => OfflineRegions(
        store: tiles,
        downloader: AreaDownloader(tiles)..osmSpacing = Duration.zero,
        pistes: pistes,
        settings: settings,
        dir: dir,
        bulkBaseTilesFromOsm: bulkBaseTilesFromOsm,
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('ski-regions-test-');
    tiles = FakeTiles(Directory('${dir.path}/tiles'));
    overpassCalls = 0;
    pistes = PisteService(dir, client: MockClient((req) async {
      overpassCalls++;
      return http.Response.bytes(utf8.encode(overpassBody()), 200);
    }));
    settings = AppSettings();
    await settings.load();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  bool stored(String layer, TileId t) => tiles.fileFor(layer, t.z, t.x, t.y).existsSync();

  test('a plan counts the tiles, estimates the size and refuses a whole country', () {
    final regions = makeRegions();
    final plan = regions.plan(_menuires, RegionDetail.standard);
    expect(plan.baseTiles, tilesForBounds(_menuires, 6, 14).length);
    expect(plan.terrainTiles, tilesForBounds(_menuires, 8, terrainMaxZoom).length);
    expect(plan.estimatedBytes,
        plan.baseTiles * RegionPlan.baseTileBytes + plan.terrainTiles * RegionPlan.terrainTileBytes + plan.pisteBytes);
    expect(plan.tooLarge, isFalse);
    // A resort is a few megabytes, not hundreds.
    final resort = regions.plan(threeValleysBounds, RegionDetail.standard);
    expect(resort.estimatedBytes, inInclusiveRange(2 << 20, 20 << 20));
    expect(resort.tooLarge, isFalse);
    final detailed = regions.plan(_menuires, RegionDetail.detailed);
    expect(detailed.baseTiles, greaterThan(plan.baseTiles));
    expect(detailed.terrainTiles, plan.terrainTiles);
    const alps = GeoBounds(south: 44, west: 5, north: 48, east: 15);
    expect(regions.plan(alps, RegionDetail.standard).tooLarge, isTrue);
    expect(formatBytes(640 * 1024), '640 kB');
    expect(formatBytes(1000 * 1024), '1.0 MB');
    expect(formatBytes(12 * 1048576 + 400000), '12.4 MB');
  });

  test('download: tiles overview first, piste data, a saved region that survives a restart', () async {
    final regions = makeRegions();
    final region = (await regions.download('  Les Menuires ', _menuires, RegionDetail.standard))!;
    expect(region.name, 'Les Menuires');
    expect(region.complete, isTrue);
    expect(regions.lastError, isNull);
    expect(regions.isDownloading, isFalse);

    final wanted = region.tiles();
    expect(wanted.keys, [baseLayerName, terrainLayerName]);
    for (final e in wanted.entries) {
      for (final t in e.value) {
        expect(stored(e.key, t), isTrue, reason: '${e.key} $t');
      }
    }
    expect(tiles.fetched.length, wanted.values.fold<int>(0, (n, l) => n + l.length));
    expect(tiles.fetched.where((u) => u.startsWith('https://tile.openstreetmap.org/')).length, wanted[baseLayerName]!.length);
    expect(tiles.fetched.where((u) => u.contains('elevation-tiles-prod/terrarium/')).length, wanted[terrainLayerName]!.length);
    // Low zooms come first, so a download that is stopped early is still a map.
    int zoomOf(String url) => int.parse(RegExp(r'/(\d+)/\d+/\d+\.png$').firstMatch(url)!.group(1)!);
    final zooms = tiles.fetched.map(zoomOf).toList();
    // (Two workers: the first two may land either way round.)
    expect(zooms.take(2), contains(6));
    expect(zooms.skip(zooms.length - 2), contains(14));
    // (Two workers: neighbours may swap, the trend may not.)
    for (int i = 2; i < zooms.length; i++) {
      expect(zooms[i], greaterThanOrEqualTo(zooms[i - 2] - 1));
    }

    expect(overpassCalls, 1);
    expect(pistes.regionIds, [region.id]);
    expect(pistes.countsOf(region.id), (pistes: 2, lifts: 1));
    expect(pistes.covers(45.322, 6.539), isTrue);
    expect(pistes.covers(45.40, 6.60), isFalse);
    expect(pistes.index!.ways.map((w) => w.name), containsAll(['Jérusalem', 'Roc 1']));
    expect(await regions.sizeOf(region), greaterThan(wanted[baseLayerName]!.length * 100));
    expect(regions.regionAt(45.322, 6.539)?.id, region.id);
    expect(regions.regionAt(45.40, 6.60), isNull);

    // A new start: the list and the piste data come back from disk.
    final pistes2 = PisteService(dir, client: MockClient((_) async => http.Response('', 500)));
    await pistes2.load();
    expect(pistes2.countsOf(region.id), (pistes: 2, lifts: 1));
    expect(pistes2.coverageOf(region.id)!.south, _menuires.south);
    final again = OfflineRegions(
        store: tiles, downloader: AreaDownloader(tiles), pistes: pistes2, settings: settings, dir: dir);
    await again.load();
    expect(again.regions.single.id, region.id);
    expect(again.regions.single.name, 'Les Menuires');
    expect(again.regions.single.complete, isTrue);

    await regions.rename(region, 'Menuires');
    expect(regions.regions.single.name, 'Menuires');
  });

  test('the saved region around a position, for other screens', () async {
    final regions = makeRegions();
    await regions.download('Les Menuires', _menuires, RegionDetail.standard);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    const valley = GeoBounds(south: 45.25, west: 6.45, north: 45.40, east: 6.65);
    await regions.download('Belleville', valley, RegionDetail.standard);
    // Inside both: the smaller one is the better name for where I am.
    final here = regions.savedRegionAt(45.322, 6.539)!;
    expect(here.name, 'Les Menuires');
    expect(here.bounds.south, _menuires.south);
    expect(regions.savedRegionAt(45.38, 6.50)!.name, 'Belleville');
    expect(regions.savedRegionAt(46.0, 7.7), isNull);
    expect(savedRegionCovering(regions.regions, 45.322, 6.539)!.name, 'Les Menuires');
    expect(savedRegionCovering(const [], 45.322, 6.539), isNull);
  });

  test('saves of the region list do not run into each other', () async {
    final regions = makeRegions();
    final region = (await regions.download('Menuires', _menuires, RegionDetail.standard))!;
    // A burst of changes, none awaited before the next: they share one
    // temporary file.
    await Future.wait([
      for (int i = 0; i < 12; i++) regions.rename(region, 'Name $i'),
    ]);
    expect(regions.regions.single.name, 'Name 11');
    expect(File('${dir.path}/offline_regions.json.part').existsSync(), isFalse);
    final again = makeRegions();
    await again.load();
    expect(again.regions.single.name, 'Name 11');
  });

  test('an Overpass timeout answered as 200 is not piste data; a region is never done without a way', () async {
    const timedOut = '{"version":0.6,"elements":[],'
        '"remark":"runtime error: Query timed out in \\"query\\" at line 1 after 91 seconds."}';
    expect(PisteService.overpassFailure(timedOut), contains('timed out'));
    expect(PisteService.overpassFailure(overpassBody()), isNull);
    // A tag called "remark" on a way is not the server's remark.
    expect(PisteService.overpassFailure('{"elements":[{"tags":{"remark":"error in tagging"}}]}'), isNull);

    // One server times out: the next is asked.
    final asked = <String>[];
    pistes.client = MockClient((req) async {
      asked.add(req.url.host);
      return http.Response.bytes(utf8.encode(asked.length == 1 ? timedOut : overpassBody()), 200);
    });
    final got = await pistes.downloadRegion('r1', _menuires);
    expect(asked.length, 2);
    expect(got.pistes, 2);
    await pistes.removeRegion('r1');

    // All of them time out: no piste data, and the region says so.
    pistes.client = MockClient((_) async => http.Response(timedOut, 200));
    final regions = makeRegions();
    final region = (await regions.download('Menuires', _menuires, RegionDetail.standard))!;
    expect(region.complete, isFalse);
    expect(regions.lastError, contains('Piste and lift data could not be fetched'));
    expect(pistes.regionIds, isEmpty);
    // The map still knows it has no pistes here: the offer and the raster overlay stay.
    expect(pistes.covers(45.322, 6.539), isFalse);
    expect(File('${dir.path}/piste_regions/${region.id}.json').existsSync(), isFalse);

    // A clean but empty answer is not "done" either.
    pistes.client = MockClient((_) async => http.Response('{"elements":[]}', 200));
    final empty = (await regions.resume(regions.regions.single))!;
    expect(empty.complete, isFalse);
    expect(regions.lastError, contains('No pistes or lifts were found'));
    expect(pistes.covers(45.322, 6.539), isFalse);

    // Resume with the server well again: the pistes arrive, no tile is fetched twice.
    tiles.fetched.clear();
    pistes.client = MockClient((_) async => http.Response.bytes(utf8.encode(overpassBody()), 200));
    final done = (await regions.resume(regions.regions.single))!;
    expect(done.complete, isTrue);
    expect(tiles.fetched, isEmpty);
    expect(pistes.covers(45.322, 6.539), isTrue);

    // An empty file left by an earlier version: ignored when read, and its
    // region shown as incomplete so that it can be resumed.
    File('${dir.path}/piste_regions/${done.id}.json')
        .writeAsStringSync(jsonEncode({'v': 1, 'bounds': _menuires.toJson(), 'ways': []}));
    final pistes2 = PisteService(dir, client: MockClient((_) async => http.Response('', 500)));
    await pistes2.load();
    expect(pistes2.regionIds, isEmpty);
    expect(pistes2.covers(45.322, 6.539), isFalse);
    final again = OfflineRegions(
        store: tiles, downloader: AreaDownloader(tiles), pistes: pistes2, settings: settings, dir: dir);
    await again.load();
    expect(again.regions.single.complete, isFalse);
  });

  test('with bulk base tiles from OpenStreetMap switched off, a region is pistes, lifts and relief', () async {
    expect(allowBulkBaseTilesFromOsm, isTrue); // today's behaviour until the owner decides
    expect(isOsmTileHost(settings.baseTileUrl), isTrue);
    final regions = makeRegions(bulkBaseTilesFromOsm: false);
    final plan = regions.plan(_menuires, RegionDetail.detailed);
    expect(plan.baseLeftOut, isTrue);
    expect(plan.baseTiles, 0);
    expect(plan.tileCount, plan.terrainTiles);
    expect(plan.estimatedBytes, plan.terrainTiles * RegionPlan.terrainTileBytes + plan.pisteBytes);
    expect((await regions.planCounted(_menuires, RegionDetail.detailed)).baseTiles, 0);
    // The same view with the switch on counts the base map.
    final full = makeRegions().plan(_menuires, RegionDetail.detailed);
    expect(full.baseLeftOut, isFalse);
    expect(full.baseTiles, greaterThan(0));
    expect(full.estimatedBytes, greaterThan(plan.estimatedBytes));

    final region = (await regions.download('Menuires', _menuires, RegionDetail.standard))!;
    expect(region.complete, isTrue);
    expect(region.base, isFalse);
    expect(tiles.fetched.where((u) => u.contains('openstreetmap')), isEmpty);
    expect(tiles.fetched.length, tilesForBounds(_menuires, 8, terrainMaxZoom).length);
    expect(region.tiles().keys, [terrainLayerName]);
    expect(pistes.countsOf(region.id), (pistes: 2, lifts: 1));
    // Complete as it stands: not flagged for the base tiles it never had.
    await regions.verify();
    expect(regions.regions.single.complete, isTrue);
    final again = makeRegions(bulkBaseTilesFromOsm: false);
    await again.load();
    expect(again.regions.single.base, isFalse);
    expect(again.regions.single.complete, isTrue);

    // A region begun before the switch was turned off: resumed without its base map.
    final before = makeRegions();
    tiles.failWhen = (url) => url.contains('openstreetmap') && url.contains('/14/');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final half = (await before.download('Next', _next, RegionDetail.standard))!;
    expect(half.complete, isFalse);
    expect(half.base, isTrue);
    tiles
      ..failWhen = null
      ..fetched.clear();
    final after = makeRegions(bulkBaseTilesFromOsm: false);
    await after.load();
    final resumed = (await after.resume(after.regions.firstWhere((r) => r.id == half.id)))!;
    expect(resumed.complete, isTrue);
    expect(resumed.base, isFalse);
    expect(tiles.fetched.where((u) => u.contains('openstreetmap')), isEmpty);

    // Another tile server (set in the advanced settings) is downloaded in full.
    await settings.setBaseTileUrl('https://tiles.example.org/{z}/{x}/{y}.png');
    final own = makeRegions(bulkBaseTilesFromOsm: false);
    expect(own.plan(_menuires, RegionDetail.standard).baseTiles, tilesForBounds(_menuires, 6, 14).length);
    tiles.fetched.clear();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    // (The overview tiles it shares with the region next door are there already.)
    final missing = tilesForBounds(_menuires, 6, 14).where((t) => !stored(baseLayerName, t)).length;
    expect(missing, greaterThan(0));
    final mine = (await own.download('Own server', _menuires, RegionDetail.standard))!;
    expect(mine.base, isTrue);
    expect(mine.complete, isTrue);
    expect(tiles.fetched.where((u) => u.startsWith('https://tiles.example.org/')).length, missing);
  });

  test('tiles that fail leave the region incomplete; resume fetches only what is missing', () async {
    final regions = makeRegions();
    tiles.failWhen = (url) => url.contains('/14/');
    final region = (await regions.download('Menuires', _menuires, RegionDetail.standard))!;
    final z14 = tilesForBounds(_menuires, 14, 14).length;
    expect(region.complete, isFalse);
    expect(regions.lastError, contains('$z14 map tiles could not be fetched'));
    expect(regions.regions.single.complete, isFalse);
    expect(pistes.regionIds, [region.id]); // the piste data is there all the same

    tiles
      ..failWhen = null
      ..fetched.clear();
    final done = (await regions.resume(regions.regions.single))!;
    expect(done.complete, isTrue);
    expect(regions.lastError, isNull);
    expect(tiles.fetched.length, z14);
    expect(tiles.fetched.every((u) => u.contains('/14/')), isTrue);
    expect(overpassCalls, 1); // not fetched twice
  });

  test('stop keeps what was fetched; a failed piste request is retried on resume', () async {
    final regions = makeRegions();
    pistes.client = MockClient((_) async => http.Response('busy', 504));
    tiles.onFetch = (n) {
      if (n == 4) regions.cancel();
    };
    final region = (await regions.download('Menuires', _menuires, RegionDetail.standard))!;
    expect(region.complete, isFalse);
    expect(regions.lastError, contains('Piste and lift data could not be fetched'));
    expect(regions.lastError, contains('Stopped'));
    final kept = tiles.fetched.length;
    expect(kept, inInclusiveRange(4, 6));
    expect(pistes.index, isNull);

    tiles
      ..onFetch = null
      ..fetched.clear();
    pistes.client = MockClient((_) async => http.Response.bytes(utf8.encode(overpassBody()), 200));
    final done = (await regions.resume(regions.regions.single))!;
    expect(done.complete, isTrue);
    expect(pistes.countsOf(done.id).lifts, 1);
    final all = done.tiles().values.fold<int>(0, (n, l) => n + l.length);
    expect(tiles.fetched.length, all - kept);
  });

  test('deleting a region keeps the tiles another region needs', () async {
    final regions = makeRegions();
    final a = (await regions.download('A', _menuires, RegionDetail.standard))!;
    // Region ids are timestamps.
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final b = (await regions.download('B', _next, RegionDetail.standard))!;
    expect(regions.regions.map((r) => r.name), ['B', 'A']); // newest first

    final aTiles = a.tiles()[baseLayerName]!.toSet(), bTiles = b.tiles()[baseLayerName]!.toSet();
    final shared = aTiles.intersection(bTiles), onlyA = aTiles.difference(bTiles);
    expect(shared, isNotEmpty);
    expect(onlyA, isNotEmpty);

    await regions.delete(a);
    expect(regions.regions.map((r) => r.name), ['B']);
    for (final t in shared) {
      expect(stored(baseLayerName, t), isTrue);
    }
    for (final t in onlyA) {
      expect(stored(baseLayerName, t), isFalse);
    }
    for (final t in bTiles) {
      expect(stored(baseLayerName, t), isTrue);
    }
    expect(pistes.regionIds, [b.id]);
    expect(File('${dir.path}/piste_regions/${a.id}.json').existsSync(), isFalse);
    expect(File('${dir.path}/piste_regions/${b.id}.json').existsSync(), isTrue);

    await regions.delete(b);
    expect(regions.regions, isEmpty);
    expect(pistes.index, isNull);
    expect((await tiles.usage()).files, 0);
  });

  test('a region whose tiles were cleared is shown as incomplete again', () async {
    final regions = makeRegions();
    final region = (await regions.download('Menuires', _menuires, RegionDetail.standard))!;
    expect(region.complete, isTrue);
    await regions.verify();
    expect(regions.regions.single.complete, isTrue);
    await tiles.clear();
    await regions.verify();
    expect(regions.regions.single.complete, isFalse);
    tiles.fetched.clear();
    final done = (await regions.resume(regions.regions.single))!;
    expect(done.complete, isTrue);
    expect(tiles.fetched.length, done.tiles().values.fold<int>(0, (n, l) => n + l.length));
  });

  test('the earlier Three Valleys download is still used, listed as a region, and can be deleted', () async {
    // What a previous version left behind: one piste file and raster tiles.
    File('${dir.path}/pistes_three_valleys.json').writeAsStringSync(encodeWays(parseOverpass(overpassBody())));
    for (final t in tilesForBounds(threeValleysBounds, 11, 13)) {
      for (final layer in [baseLayerName, pisteLayerName]) {
        tiles.fileFor(layer, t.z, t.x, t.y)
          ..createSync(recursive: true)
          ..writeAsBytesSync(Uint8List(50));
      }
    }
    await pistes.load();
    expect(pistes.index!.ways.length, 3);
    expect(pistes.regionIds, [PisteService.legacyRegionId]);
    expect(pistes.covers(45.322, 6.539), isTrue);
    expect(pistes.pisteCount, 2);
    expect(pistes.liftCount, 1);
    expect(pistes.downloadedAt, isNotNull);

    final regions = makeRegions();
    await regions.load();
    final legacy = regions.regions.single;
    expect(legacy.isLegacy, isTrue);
    expect(legacy.name, 'Three Valleys (earlier download)');
    expect(legacy.complete, isTrue);
    expect(await regions.sizeOf(legacy), greaterThan(1000));
    expect(await regions.resume(legacy), isNull); // nothing to resume

    // A new region next to it: both sets of pistes are on the map, each way once.
    final region = (await regions.download('Menuires', _menuires, RegionDetail.standard))!;
    expect(regions.regions.map((r) => r.id), [region.id, PisteService.legacyRegionId]);
    expect(pistes.index!.ways.length, 3);

    await regions.delete(legacy);
    expect(regions.regions.map((r) => r.id), [region.id]);
    expect(File('${dir.path}/pistes_three_valleys.json').existsSync(), isFalse);
    expect(pistes.regionIds, [region.id]);
    // The old raster piste tiles are gone; base tiles the new region uses stay.
    expect(Directory('${tiles.root.path}/$pisteLayerName').listSync(recursive: true).whereType<File>(), isEmpty);
    for (final t in region.tiles()[baseLayerName]!) {
      expect(stored(baseLayerName, t), isTrue);
    }
  });

  test('no phantom earlier download: browsing the valley is not one, and a deleted one stays deleted', () async {
    void writeBase() {
      for (final t in tilesForBounds(threeValleysBounds, 13, 13)) {
        tiles.fileFor(baseLayerName, t.z, t.x, t.y)
          ..createSync(recursive: true)
          ..writeAsBytesSync(Uint8List(50));
      }
    }

    // Base tiles alone: the map was looked at, or a new region covers the valley.
    writeBase();
    final browsed = makeRegions();
    await browsed.load();
    expect(browsed.regions, isEmpty);

    // With the raster piste tiles the old download fetched, it is one, even
    // without its piste file.
    tiles.fileFor(pisteLayerName, 13, 4244, 2936)
      ..createSync(recursive: true)
      ..writeAsBytesSync(Uint8List(50));
    final regions = makeRegions();
    await regions.load();
    expect(regions.regions.single.isLegacy, isTrue);

    // Deleted, and then the same tiles turn up again (browsing, another
    // region): it does not come back.
    await regions.delete(regions.regions.single);
    expect(regions.regions, isEmpty);
    writeBase();
    tiles.fileFor(pisteLayerName, 13, 4244, 2936)
      ..createSync(recursive: true)
      ..writeAsBytesSync(Uint8List(50));
    final later = makeRegions();
    await later.load();
    expect(later.regions, isEmpty);

    // Downloaded again with the old button, it is back: that is a new download.
    await pistes.download();
    expect(later.regions.single.isLegacy, isTrue);
  });

  test('Overpass: the next server is tried, and an error page served as 200 is not taken for data', () async {
    final asked = <String>[];
    pistes.client = MockClient((req) async {
      asked.add(req.url.host);
      expect(req.headers['User-Agent'], tileUserAgent);
      expect(req.bodyFields['data'], contains('piste:type'));
      return switch (asked.length) {
        1 => http.Response('Gateway Timeout', 504),
        2 => http.Response('<html><body>The server is probably too busy</body></html>', 200),
        _ => http.Response.bytes(utf8.encode(overpassBody()), 200),
      };
    });
    final got = await pistes.downloadRegion('r1', _menuires);
    expect(asked, [for (final u in PisteService.overpassEndpoints) Uri.parse(u).host]);
    expect(asked.toSet().length, 3);
    expect((got.pistes, got.lifts), (2, 1));
    expect(pistes.index!.ways.firstWhere((w) => w.id == 1).name, 'Jérusalem'); // UTF-8 whatever the header

    // Every server down: the error reaches the caller, nothing is stored.
    pistes.client = MockClient((_) async => http.Response('no', 503));
    await expectLater(pistes.downloadRegion('r2', _next), throwsA(isA<HttpException>()));
    expect(pistes.regionIds, ['r1']);
    expect(pistes.busy, isFalse);

    // The call the Settings screen still makes writes the old file.
    pistes.client = MockClient((_) async => http.Response.bytes(utf8.encode(overpassBody()), 200));
    await pistes.download();
    expect(File('${dir.path}/pistes_three_valleys.json').existsSync(), isTrue);
    expect(pistes.regionIds, containsAll(['r1', PisteService.legacyRegionId]));
    expect(pistes.index!.ways.length, 3); // the same ways from two regions, once

    await pistes.removeRegion('r1');
    await pistes.removeRegion(PisteService.legacyRegionId);
    expect(pistes.index, isNull);
    expect(pistes.downloadedAt, isNull);
  });

  test('resort lookup goes through the same servers', () async {
    pistes.client = MockClient((req) async {
      expect(req.bodyFields['data'], contains('winter_sports'));
      return http.Response.bytes(
          utf8.encode(jsonEncode({
            'elements': [
              {
                'type': 'relation',
                'id': 5,
                'tags': {'name': 'Les Ménuires'},
                'bounds': {'minlat': 45.30, 'minlon': 6.50, 'maxlat': 45.35, 'maxlon': 6.56},
              },
            ],
          })),
          200);
    });
    final found = await pistes.findResorts(45.32, 6.54);
    expect(found.single.name, 'Les Ménuires');
  });

  test('map preferences: style, legend, camera and last position are remembered', () async {
    SharedPreferences.setMockInitialValues({'map.style': 'snow', 'map.fixLat': 45.32, 'map.fixLon': 6.54});
    final prefs = MapPrefs.instance;
    await prefs.reset();
    expect(prefs.loaded, isTrue);
    expect(prefs.style, MapStyle.snow);
    expect(prefs.legendOpen, isFalse);
    expect(prefs.lastFix, const LatLng(45.32, 6.54));
    expect(prefs.lastCenter, isNull);

    int notified = 0;
    void listener() => notified++;
    prefs.addListener(listener);
    prefs.setStyle(MapStyle.classic);
    prefs.setStyle(MapStyle.classic);
    prefs.setLegendOpen(true);
    expect(notified, 2);
    expect(prefs.savedMapsOnly, isFalse); // downloads while browsing are allowed unless switched off
    prefs.setSavedMapsOnly(true);
    expect(notified, 3);
    prefs.removeListener(listener);
    prefs.rememberCamera(const LatLng(46.0, 7.75), 12.5);
    prefs.rememberFix(const LatLng(46.01, 7.76));
    prefs.persist();

    await prefs.reset(); // reads storage again
    expect(prefs.style, MapStyle.classic);
    expect(prefs.legendOpen, isTrue);
    expect(prefs.savedMapsOnly, isTrue);
    expect(prefs.lastCenter, const LatLng(46.0, 7.75));
    expect(prefs.lastZoom, 12.5);
    expect(prefs.lastFix, const LatLng(46.01, 7.76));

    // Nonsense in storage falls back to the defaults.
    SharedPreferences.setMockInitialValues({'map.style': 'neon', 'map.lat': 300.0, 'map.lon': 6.0});
    await prefs.reset();
    expect(prefs.style, MapStyle.night);
    expect(prefs.savedMapsOnly, isFalse);
    expect(prefs.lastCenter, isNull);
    for (final style in MapStyle.values) {
      expect(style.label, isNotEmpty);
      expect(style.palette.piste(Difficulty.easy), isNot(style.palette.piste(Difficulty.intermediate)));
    }
    expect(MapStyle.night.palette.dark, isTrue);
    expect(MapStyle.snow.palette.dark, isFalse);
  });

  test('places come with a region; one saved before them keeps its pistes and gets them later', () async {
    final withPlaces = jsonEncode({
      'elements': [
        ...(jsonDecode(overpassBody()) as Map)['elements'] as List,
        {'type': 'node', 'id': 9, 'lat': 45.3215, 'lon': 6.5375, 'tags': {'place': 'village', 'name': 'La Croisette'}},
      ],
    });
    pistes.client = MockClient((_) async => http.Response.bytes(utf8.encode(withPlaces), 200));
    await pistes.downloadRegion('r1', _menuires);
    expect(pistes.places.single.name, 'La Croisette');
    expect(pistes.regionsWithoutPlaces, isEmpty);

    // As an older version saved it: the same file, no places in it.
    final file = File('${dir.path}/piste_regions/r1.json');
    final old = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    final ways = old['ways'];
    old.remove('places');
    file.writeAsStringSync(jsonEncode(old));
    final again = PisteService(dir, client: MockClient((_) async => http.Response('', 500)));
    await again.load();
    expect(again.index!.ways.length, 3);
    expect(again.places, isEmpty);
    expect(again.regionsWithoutPlaces, ['r1']);
    // The server is down: nothing lost, asked again next time.
    expect(await again.fetchMissingPlaces(), isFalse);
    expect(again.regionsWithoutPlaces, ['r1']);
    expect(again.index!.ways.length, 3);

    final calls = <String>[];
    again.client = MockClient((req) async {
      calls.add(req.body.isNotEmpty ? Uri.decodeQueryComponent(req.body) : req.url.query);
      return http.Response.bytes(utf8.encode(withPlaces), 200);
    });
    expect(await again.fetchMissingPlaces(), isTrue);
    expect(calls.single, contains('place'));
    expect(again.places.single.name, 'La Croisette');
    // The pistes in the file are as they were; the places added beside them.
    final now = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    expect(jsonEncode(now['ways']), jsonEncode(ways));
    expect((now['places'] as List).length, 1);
    final third = PisteService(dir, client: MockClient((_) async => http.Response('', 500)));
    await third.load();
    expect(third.places.single.name, 'La Croisette');
    expect(third.regionsWithoutPlaces, isEmpty);
    expect(decodeWays(file.readAsStringSync()).length, 3);
  });
}

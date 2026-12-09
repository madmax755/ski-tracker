import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/route_places.dart';
import 'package:skitracker/core/tile_math.dart';
import 'package:skitracker/services/piste_service.dart';

// Piste tiles from the friend server (GET /api/pistes/9/{x}/{y}), against a
// fake server: nothing here reaches the network.

const _server = 'https://friends.example.org';

// Les Menuires is in zoom 9 tile 265/183; 266/183 is its neighbour to the east.
const _menuires = TileId(9, 265, 183);
const _east = TileId(9, 266, 183);

GeoBounds _boundsOf(TileId t) {
  final n = 1 << t.z;
  return GeoBounds(
    south: latFromMercatorY((t.y + 1) / n),
    west: lonFromMercatorX(t.x / n),
    north: latFromMercatorY(t.y / n),
    east: lonFromMercatorX((t.x + 1) / n),
  );
}

Map<String, Object> _way(int id, String kind, String name, List<double> c, {String detail = 'easy'}) =>
    {'id': id, 'k': kind, 'n': name, 'd': detail, 'c': c};

/// A tile as the server sends it.
String _tileBody(TileId t, List<Map<String, Object>> ways, {List<Map<String, Object>> places = const []}) =>
    jsonEncode({'v': 1, 'bounds': _boundsOf(t).toJson(), 'ways': ways, 'places': places});

// A lift that crosses the edge between the two tiles (lon 7.03125): the
// server puts it, whole, in both.
final _acrossEdge = _way(7, 'l', 'Col de la Edge', [45.30, 7.02, 45.31, 7.04], detail: 'chair_lift');

final _menuiresBody = _tileBody(_menuires, [
  _way(1, 'p', 'Jérusalem', [45.325, 6.54, 45.322, 6.539], detail: 'intermediate'),
  _way(3, 'l', 'Roc 1', [45.32, 6.538, 45.325, 6.54], detail: 'chair_lift'),
  _acrossEdge,
], places: [
  {'n': 'Chalet 2000', 't': 'food', 'la': 45.3215, 'lo': 6.5395},
]);

final _eastBody = _tileBody(_east, [
  _acrossEdge,
  _way(8, 'p', 'Piste Est', [45.30, 7.10, 45.29, 7.11]),
], places: [
  // The same restaurant, as found from the other tile.
  {'n': 'Chalet 2000', 't': 'food', 'la': 45.3216, 'lo': 6.5396},
  {'n': 'Refuge Est', 't': 'hut', 'la': 45.30, 'lo': 7.10},
]);

/// What the fake server saw.
class _Seen {
  final requests = <http.Request>[];
  Iterable<String> get tilePaths => requests.where((r) => r.url.path.startsWith('/api/pistes/')).map((r) => r.url.path);
  int get overpass => requests.where((r) => r.method == 'POST').length;
}

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('ski-piste-tiles-test-'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// A service whose server answers tile requests with [tile] (null: 404)
  /// and Overpass with a small valid answer.
  PisteService service(_Seen seen, FutureOr<http.Response> Function(TileId t, http.Request req) tile,
      {String? server = _server, DateTime Function()? now}) {
    return PisteService(dir, serverUrl: () => server, now: now, client: MockClient((req) async {
      seen.requests.add(req);
      if (req.method == 'POST') {
        return http.Response.bytes(utf8.encode(jsonEncode({'elements': []})), 200);
      }
      final m = RegExp(r'^/api/pistes/(\d+)/(\d+)/(\d+)$').firstMatch(req.url.path);
      if (m == null) return http.Response('{"error":"not_found"}', 404);
      return tile(TileId(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!)), req);
    }));
  }

  http.Response ok(String body, {String etag = '"e1"'}) =>
      http.Response.bytes(utf8.encode(body), 200, headers: {'etag': etag, 'content-type': 'application/json; charset=utf-8'});

  http.Response tiles(TileId t) => switch (t) {
        _menuires => ok(_menuiresBody, etag: '"m1"'),
        _east => ok(_eastBody, etag: '"e1"'),
        _ => ok(_tileBody(t, const [])),
      };

  // A view across the edge of the two tiles, zoomed in.
  const acrossView = GeoBounds(south: 45.28, west: 6.98, north: 45.34, east: 7.08);

  Future<void> waitFor(bool Function() done, {Duration timeout = const Duration(seconds: 8)}) async {
    final end = DateTime.now().add(timeout);
    while (!done()) {
      if (DateTime.now().isAfter(end)) fail('timed out');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  test('the tiles of the view are fetched, kept on disk and indexed; a way across a tile edge is there once', () async {
    final seen = _Seen();
    final pistes = service(seen, (t, _) => tiles(t));
    await pistes.load();
    expect(pistes.covers(45.32, 6.54), isFalse);
    var notified = 0;
    pistes.addListener(() => notified++);

    await pistes.coverView(acrossView, zoom: 12);
    expect(seen.tilePaths.toSet(), {'/api/pistes/9/265/183', '/api/pistes/9/266/183'});
    expect(seen.requests.first.headers['User-Agent'], contains('SkiTracker'));
    final ids = pistes.index!.ways.map((w) => w.id).toList();
    expect(ids..sort(), [1, 3, 7, 8]);
    expect(pistes.covers(45.32, 6.54), isTrue);
    expect(pistes.covers(45.30, 7.10), isTrue);
    expect(pistes.covers(46.0, 8.0), isFalse);
    expect(pistes.tileCount, 2);
    // Tiles are not regions: the offline maps list is unchanged.
    expect(pistes.regionIds, isEmpty);
    // Both tiles came in one batch: the index was built once (one "pending", one "done").
    expect(notified, 2);
    // Places of both, the restaurant found twice kept once.
    expect(pistes.places.map((p) => p.name), unorderedEquals(['Chalet 2000', 'Refuge Est']));
    expect(pistes.places.firstWhere((p) => p.name == 'Refuge Est').kind, PlaceKind.hut);

    // Saved where earlier versions never look, with the ETag.
    final file = File('${dir.path}/piste_tiles/9_265_183.json');
    expect(file.existsSync(), isTrue);
    expect(jsonDecode(file.readAsStringSync())['etag'], '"m1"');
    expect(decodeWays(file.readAsStringSync()).length, 3);

    // Looking again asks for nothing.
    await pistes.coverView(acrossView, zoom: 13);
    expect(seen.tilePaths.length, 2);
    expect(seen.overpass, 0);

    // The next start reads them back without the network.
    final seen2 = _Seen();
    final again = service(seen2, (t, _) => throw const SocketException('offline'));
    await again.load();
    expect(again.index!.ways.map((w) => w.id).toList()..sort(), [1, 3, 7, 8]);
    expect(again.covers(45.32, 6.54), isTrue);
    await again.coverView(acrossView, zoom: 12);
    expect(seen2.requests, isEmpty);
  });

  test('zoomed out nothing is asked; a wide view asks only for the six tiles nearest its middle', () async {
    final seen = _Seen();
    final pistes = service(seen, (t, _) => tiles(t));
    await pistes.load();
    await pistes.coverView(acrossView, zoom: 9);
    expect(seen.requests, isEmpty);

    const wide = GeoBounds(south: 44.0, west: 5.0, north: 47.0, east: 9.0);
    await pistes.coverView(wide, zoom: 10);
    expect(seen.tilePaths.length, PisteService.maxTilesPerView);
    final middle = PisteService.tileAt(wide.centerLat, wide.centerLon);
    expect(seen.tilePaths, contains('/api/pistes/9/${middle.x}/${middle.y}'));
    expect(seen.tilePaths, isNot(contains('/api/pistes/9/${lonToTileX(5.0, 9)}/${latToTileY(47.0, 9)}')));
  });

  test('a tile the server is still fetching is asked for again when it says, while the map looks there', () async {
    final seen = _Seen();
    var calls = 0;
    final pistes = service(seen, (t, _) {
      if (t != _menuires) return tiles(t);
      calls++;
      return calls == 1
          ? http.Response('{"status":"queued","retryAfter":2}', 202, headers: {'retry-after': '2'})
          : tiles(t);
    });
    await pistes.load();
    const view = GeoBounds(south: 45.30, west: 6.50, north: 45.34, east: 6.58);
    await pistes.coverView(view, zoom: 13);
    expect(calls, 1);
    expect(pistes.covers(45.32, 6.54), isFalse);
    expect(pistes.pendingAt(45.32, 6.54), isTrue, reason: 'the map can say it is getting the piste map');
    // Asking again before the time does not send another request.
    await pistes.coverView(view, zoom: 13);
    expect(calls, 1);
    await waitFor(() => pistes.covers(45.32, 6.54));
    expect(calls, 2);
    expect(pistes.pendingAt(45.32, 6.54), isFalse);
    expect(pistes.index!.ways.map((w) => w.name), contains('Jérusalem'));
  });

  test('a tile still being fetched is let go once the map looks elsewhere', () async {
    final seen = _Seen();
    final pistes = service(
        seen, (t, _) => http.Response('{"status":"queued","retryAfter":2}', 202, headers: {'retry-after': '2'}));
    await pistes.load();
    await pistes.coverView(const GeoBounds(south: 45.30, west: 6.50, north: 45.34, east: 6.58), zoom: 13);
    expect(seen.tilePaths.length, 1);
    // Off to Chamonix (another tile) before the server is done.
    await pistes.coverView(const GeoBounds(south: 45.90, west: 6.85, north: 45.94, east: 6.90), zoom: 13);
    expect(seen.tilePaths.length, 2);
    await Future<void>.delayed(const Duration(milliseconds: 2400));
    // Chamonix is asked again; Les Menuires is not.
    expect(seen.tilePaths.where((p) => p == '/api/pistes/9/265/183').length, 1);
    expect(seen.tilePaths.length, 3);
    pistes.dispose();
  });

  test('offline, a server error or an older server: silent, nothing changes, and no hammering', () async {
    // Offline.
    var seen = _Seen();
    var pistes = service(seen, (t, _) => throw const SocketException('no signal'));
    await pistes.load();
    await pistes.coverView(acrossView, zoom: 12);
    expect(pistes.index, isNull);
    expect(pistes.covers(45.32, 6.54), isFalse);
    expect(pistes.pendingAt(45.32, 6.54), isFalse);
    final asked = seen.requests.length;
    await pistes.coverView(acrossView, zoom: 12);
    expect(seen.requests.length, asked, reason: 'not again within ${PisteService.tileRetryFailed}');
    expect(await pistes.fromServer(45.32, 6.54), isFalse, reason: 'so that the old way is taken');

    // A server error, or something that is not a tile, is a failure too.
    seen = _Seen();
    pistes = service(seen, (t, _) => t == _menuires ? http.Response('oops', 500) : ok('{"not":"a tile"}'));
    await pistes.load();
    await pistes.coverView(acrossView, zoom: 12);
    expect(pistes.index, isNull);
    expect(Directory('${dir.path}/piste_tiles').existsSync() && Directory('${dir.path}/piste_tiles').listSync().isNotEmpty,
        isFalse);

    // A server from before piste tiles: 404, and it is left alone.
    seen = _Seen();
    pistes = service(seen, (t, _) => http.Response('{"error":"not_found"}', 404));
    await pistes.load();
    await pistes.coverView(acrossView, zoom: 12);
    final after404 = seen.requests.length;
    await pistes.coverView(const GeoBounds(south: 45.90, west: 6.85, north: 45.94, east: 6.90), zoom: 13);
    expect(seen.requests.length, after404);
    expect(await pistes.fromServer(45.92, 6.87), isFalse);

    // No server set: nothing asked at all.
    seen = _Seen();
    pistes = service(seen, (t, _) => tiles(t), server: '');
    await pistes.load();
    await pistes.coverView(acrossView, zoom: 12);
    expect(seen.requests, isEmpty);
  });

  test('the files of earlier versions still load, untouched, beside the tiles', () async {
    // The old single file, a region and a tile, all at once.
    final legacy = encodeWays([
      const MapWay(id: 1, kind: MapWayKind.piste, name: 'Jérusalem (old)', detail: 'intermediate', coords: [45.325, 6.54, 45.322, 6.539]),
      const MapWay(id: 100, kind: MapWayKind.lift, name: 'Old lift', detail: 'gondola', coords: [45.40, 6.60, 45.41, 6.61]),
    ]);
    File('${dir.path}/pistes_three_valleys.json').writeAsStringSync(legacy);
    final region = jsonEncode({
      'v': 1,
      'bounds': [45.0, 6.9, 45.1, 7.0],
      'ways': [
        {'id': 200, 'k': 'p', 'n': 'Region piste', 'd': 'easy', 'c': [45.05, 6.95, 45.06, 6.96]},
      ],
      'places': [
        {'n': 'Chalet 2000', 't': 'food', 'la': 45.3215, 'lo': 6.5395},
      ],
    });
    Directory('${dir.path}/piste_regions').createSync();
    File('${dir.path}/piste_regions/r1.json').writeAsStringSync(region);
    Directory('${dir.path}/piste_tiles').createSync();
    File('${dir.path}/piste_tiles/9_265_183.json').writeAsStringSync(_menuiresBody);
    // A damaged tile, and something that is not a tile at all, are skipped.
    File('${dir.path}/piste_tiles/9_266_183.json').writeAsStringSync('{"ways": [');
    File('${dir.path}/piste_tiles/notes.txt').writeAsStringSync('hello');

    final seen = _Seen();
    final pistes = service(seen, (t, _) => throw const SocketException('offline'));
    await pistes.load();
    expect(pistes.regionIds, unorderedEquals([PisteService.legacyRegionId, 'r1']));
    expect(pistes.countsOf(PisteService.legacyRegionId), (pistes: 1, lifts: 1));
    expect(pistes.countsOf('r1'), (pistes: 1, lifts: 0));
    expect(pistes.covers(45.05, 6.95), isTrue);
    // Way 1 is in the old file and in the tile: once, as the old file has it.
    final ways = pistes.index!.ways;
    expect(ways.map((w) => w.id).toList()..sort(), [1, 3, 7, 100, 200]);
    expect(ways.firstWhere((w) => w.id == 1).name, 'Jérusalem (old)');
    expect(pistes.places.where((p) => p.name == 'Chalet 2000').length, 1);
    // Nothing was rewritten.
    expect(File('${dir.path}/pistes_three_valleys.json').readAsStringSync(), legacy);
    expect(File('${dir.path}/piste_regions/r1.json').readAsStringSync(), region);
    expect(seen.requests, isEmpty);
  });

  test('a tile older than 30 days is asked for again with its ETag: 304 keeps it, 200 replaces it', () async {
    var now = DateTime(2027, 1, 10, 9);
    final seen = _Seen();
    var answer = 304;
    final pistes = service(seen, now: () => now, (t, req) {
      if (answer == 304 && req.headers['If-None-Match'] == '"m1"') return http.Response('', 304, headers: {'etag': '"m1"'});
      return ok(_tileBody(t, [_way(9, 'p', 'New piste', [45.31, 6.53, 45.30, 6.52])]), etag: '"m2"');
    });
    Directory('${dir.path}/piste_tiles').createSync();
    final file = File('${dir.path}/piste_tiles/9_265_183.json')
      ..writeAsStringSync(_menuiresBody.replaceFirst('{', '{"etag":"\\"m1\\"",'));
    file.setLastModifiedSync(now.subtract(const Duration(days: 40)));
    await pistes.load();
    expect(pistes.covers(45.32, 6.54), isTrue);
    const view = GeoBounds(south: 45.30, west: 6.50, north: 45.34, east: 6.58);

    await pistes.coverView(view, zoom: 13);
    expect(seen.tilePaths.length, 1);
    expect(seen.requests.single.headers['If-None-Match'], '"m1"');
    expect(pistes.index!.ways.map((w) => w.name), contains('Jérusalem'));
    expect(file.lastModifiedSync().difference(now).inSeconds.abs(), lessThan(5));
    // Fresh again: not asked for during the next 30 days.
    now = now.add(const Duration(days: 29));
    await pistes.coverView(view, zoom: 13);
    expect(seen.tilePaths.length, 1);

    // A month later it has changed.
    now = now.add(const Duration(days: 2));
    answer = 200;
    await pistes.coverView(view, zoom: 13);
    expect(seen.tilePaths.length, 2);
    expect(pistes.index!.ways.map((w) => w.name), ['New piste']);
    expect(jsonDecode(file.readAsStringSync())['etag'], '"m2"');
  });

  test('past ${PisteService.maxTilesKept} tiles, those fetched longest ago are let go at start', () async {
    Directory('${dir.path}/piste_tiles').createSync();
    final now = DateTime(2027, 1, 10);
    final total = PisteService.maxTilesKept + 2;
    for (int i = 0; i < total; i++) {
      final t = TileId(9, 200 + i, 180);
      File('${dir.path}/piste_tiles/9_${t.x}_180.json')
        ..writeAsStringSync(_tileBody(t, const []))
        ..setLastModifiedSync(now.subtract(Duration(days: i)));
    }
    final pistes = service(_Seen(), (t, _) => throw const SocketException('offline'));
    await pistes.load();
    expect(pistes.tileCount, PisteService.maxTilesKept);
    expect(File('${dir.path}/piste_tiles/9_200_180.json').existsSync(), isTrue);
    expect(File('${dir.path}/piste_tiles/9_${200 + total - 1}_180.json').existsSync(), isFalse);
    expect(Directory('${dir.path}/piste_tiles').listSync().length, PisteService.maxTilesKept);
  });

  test('a tile with nothing in it covers its spot: no offer to fetch pistes where there are none', () async {
    final seen = _Seen();
    final pistes = service(seen, (t, _) => ok(_tileBody(t, const [])));
    await pistes.load();
    expect(await pistes.fromServer(48.85, 2.35), isTrue);
    expect(pistes.covers(48.85, 2.35), isTrue);
    expect(pistes.index, isNull);
    expect(seen.overpass, 0);
  });

  test('a region download takes its pistes from the server tiles, and falls back to Overpass', () async {
    final seen = _Seen();
    var serverHasIt = true;
    final pistes = service(seen, (t, _) => serverHasIt
        ? tiles(t)
        : http.Response('{"status":"queued","retryAfter":30}', 202, headers: {'retry-after': '30'}));
    await pistes.load();
    // Around Les Menuires, inside one tile.
    const area = GeoBounds(south: 45.31, west: 6.52, north: 45.33, east: 6.56);
    final got = await pistes.downloadRegion('r1', area);
    expect(seen.overpass, 0);
    expect(got, (pistes: 1, lifts: 1, bytes: got.bytes));
    final stored = jsonDecode(File('${dir.path}/piste_regions/r1.json').readAsStringSync()) as Map;
    expect(stored['bounds'], area.toJson());
    // Only the ways that touch the area (not the lift across the tile edge, 30 km away).
    expect([for (final w in stored['ways'] as List) w['id']], [1, 3]);
    expect([for (final p in stored['places'] as List) p['n']], ['Chalet 2000']);
    expect(pistes.regionIds, ['r1']);

    // The server does not have the tiles yet: Overpass, as before.
    serverHasIt = false;
    await expectLater(pistes.downloadRegion('r2', const GeoBounds(south: 45.90, west: 6.85, north: 45.94, east: 6.90)),
        throwsA(isA<NoPistesFound>()));
    expect(seen.overpass, 1);
    pistes.dispose();
  });
}

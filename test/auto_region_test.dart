import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/auto_region.dart';
import 'package:skitracker/services/offline_regions.dart';
import 'package:skitracker/services/piste_service.dart';
import 'package:skitracker/services/tile_cache.dart';

class _Tiles extends TileStore {
  _Tiles(super.root);
  int fetched = 0;
  @override
  Future<Uint8List> fetch(String url, File file, {Duration timeout = const Duration(seconds: 15)}) async {
    fetched++;
    final bytes = Uint8List(64);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
    return bytes;
  }
}

String _ways() => jsonEncode({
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
      ],
    });

Map<String, Object> _resort(String name, double s, double w, double n, double e) => {
      'type': 'way',
      'id': name.hashCode,
      'tags': {'name': name, 'landuse': 'winter_sports'},
      'bounds': {'minlat': s, 'minlon': w, 'maxlat': n, 'maxlon': e},
    };

void main() {
  late Directory dir;
  late _Tiles tiles;
  late AppSettings settings;
  late List<String> asked;
  late List<Map<String, Object>> resorts;
  late bool down, noWays;
  late DateTime now;
  late OfflineRegions regions;
  late AutoRegion auto;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('ski-auto-test-');
    tiles = _Tiles(Directory('${dir.path}/tiles'));
    asked = [];
    down = false;
    noWays = false;
    now = DateTime(2026, 12, 6, 9);
    // A small resort around the spot, inside a domain far too big to fetch.
    resorts = [
      _resort('Les Menuires', 45.316, 6.530, 45.328, 6.548),
      _resort('Les 3 Vallées', 45.0, 6.2, 45.6, 6.9),
    ];
    final pistes = PisteService(dir, client: MockClient((req) async {
      final q = Uri.decodeQueryComponent(req.body);
      asked.add(q);
      if (down) return http.Response('busy', 504);
      if (q.contains('winter_sports')) return http.Response.bytes(utf8.encode(jsonEncode({'elements': resorts})), 200);
      return http.Response.bytes(utf8.encode(noWays ? jsonEncode({'elements': []}) : _ways()), 200);
    }));
    settings = AppSettings();
    await settings.load();
    regions = OfflineRegions(
      store: tiles,
      downloader: AreaDownloader(tiles)..osmSpacing = Duration.zero,
      pistes: pistes,
      settings: settings,
      dir: dir,
    );
    auto = AutoRegion(regions, dir, now: () => now);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('saves the resort around the spot, once, and names it', () async {
    expect(await auto.consider(45.322, 6.539), isTrue);
    expect(regions.regions.single.name, 'Les Menuires');
    expect(regions.regions.single.complete, isTrue);
    expect(regions.pistes.covers(45.322, 6.539), isTrue);
    expect(tiles.fetched, greaterThan(0));
    // The search names the spot only roughly.
    expect(asked.first, contains('45.3,6.55'));
    expect(asked.first, isNot(contains('45.322')));
    final n = asked.length;
    expect(await auto.consider(45.322, 6.539), isFalse, reason: 'covered now');
    expect(asked.length, n);
    expect(auto.busy, isFalse);
  });

  test('where the friend server has piste tiles, the base map around them is saved with no search; an older server changes nothing',
      () async {
    final pistes = regions.pistes;
    final overpass = pistes.client;
    var tileAnswer = 200;
    final tileRequests = <String>[];
    pistes.serverUrl = () => 'https://friends.example.org';
    pistes.client = MockClient((req) async {
      if (req.method == 'POST') return overpass.post(req.url, body: req.body);
      tileRequests.add(req.url.path);
      if (tileAnswer == 404) return http.Response('{"error":"not_found"}', 404);
      return http.Response.bytes(
          utf8.encode(jsonEncode({
            'v': 1,
            'bounds': [45.0, 6.3, 45.6, 7.0],
            'ways': [
              {'id': 1, 'k': 'p', 'n': 'Jérusalem', 'd': 'intermediate', 'c': [45.325, 6.54, 45.322, 6.539]},
            ],
            'places': [],
          })),
          200);
    });
    expect(await auto.consider(45.322, 6.539), isTrue);
    expect(tileRequests.toSet(), {'/api/pistes/9/265/183'});
    expect(asked, isEmpty, reason: 'no Overpass search');
    expect(pistes.covers(45.322, 6.539), isTrue);
    // The base map and relief of the cell around the pistes are kept.
    expect(regions.regions.single.bounds.contains(45.322, 6.539), isTrue);
    expect(tiles.fetched, greaterThan(0));
    final saved = tiles.fetched;
    expect(await auto.consider(45.323, 6.54), isFalse, reason: 'saved already');
    expect(tiles.fetched, saved);

    // Somewhere else, with a server from before piste tiles: saved as before.
    tileAnswer = 404;
    resorts = [_resort('Chamonix', 45.90, 6.85, 45.94, 6.90)];
    expect(await auto.consider(45.92, 6.87), isTrue);
    expect(tileRequests.last, '/api/pistes/9/265/182');
    expect(asked, isNotEmpty);
    expect(regions.regions.map((r) => r.name), contains('Chamonix'));
  });

  test('switched off, it asks nobody', () async {
    await settings.setAutoPisteMaps(false);
    expect(await auto.consider(45.322, 6.539), isFalse);
    expect(asked, isEmpty);
  });

  test('nowhere near a resort: nothing saved, and not asked again for hours', () async {
    resorts = [];
    expect(await auto.consider(48.85, 2.35), isFalse);
    expect(regions.regions, isEmpty);
    expect(tiles.fetched, 0);
    expect(asked.length, 1);
    expect(await auto.consider(48.851, 2.351), isFalse);
    expect(asked.length, 1);
    // Remembered across a restart.
    expect(await AutoRegion(regions, dir, now: () => now).consider(48.85, 2.35), isFalse);
    expect(asked.length, 1);
    now = now.add(const Duration(hours: 13));
    await auto.consider(48.85, 2.35);
    expect(asked.length, 2);
  });

  test('a domain too big to fetch becomes a box around the spot', () async {
    resorts = [_resort('Les 3 Vallées', 45.0, 6.2, 45.6, 6.9)];
    final area = auto.choose(parseResorts(jsonEncode({'elements': resorts}), lat: 45.322, lon: 6.539), 45.322, 6.539)!;
    expect(area.name, 'Les 3 Vallées');
    expect(area.bounds.contains(45.322, 6.539), isTrue);
    expect(area.bounds.heightKm, lessThan(20));
    expect(regions.plan(area.bounds, RegionDetail.standard).tooLarge, isFalse);
    final mb = regions.plan(area.bounds, RegionDetail.standard).estimatedBytes / 1048576;
    printOnFailure('box is $mb MB');
    expect(mb, lessThan(25));
  });

  test('no signal: tried again in minutes, nothing half-saved', () async {
    down = true;
    expect(await auto.consider(45.322, 6.539), isFalse);
    expect(regions.regions, isEmpty);
    final n = asked.length;
    expect(await auto.consider(45.322, 6.539), isFalse);
    expect(asked.length, n);
    down = false;
    now = now.add(const Duration(minutes: 11));
    expect(await auto.consider(45.322, 6.539), isTrue);
  });

  test('a resort outline with nothing to ski in it is not kept', () async {
    noWays = true;
    expect(await auto.consider(45.322, 6.539), isFalse);
    expect(regions.regions, isEmpty);
  });
}

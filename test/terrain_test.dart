import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_map/flutter_map.dart' show TileProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/piste_chain.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/terrain.dart';
import 'package:skitracker/core/tile_math.dart';
import 'package:skitracker/services/terrain_heights.dart';
import 'package:skitracker/services/tile_cache.dart';

import 'support/terrain_png.dart';

/// A tilted plane of heights: 2000 m at the tile's top-left, falling 1 m a
/// pixel to the east and 2 m a pixel to the south.
double _plane(int x, int y) => 2000 - x - 2.0 * y;

/// A tile store that can never fetch.
class _NoNetwork extends TileStore {
  _NoNetwork(super.root);
  int fetches = 0;
  @override
  Future<Uint8List> fetch(String url, File file, {Duration timeout = const Duration(seconds: 15)}) {
    fetches++;
    throw const SocketException('no');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('terrarium heights', () {
    test('pixels to metres', () {
      expect(terrariumMetres(128, 0, 0), 0);
      expect(terrariumMetres(135, 208, 0), 2000);
      expect(terrariumMetres(135, 208, 128), 2000.5);
      expect(terrariumMetres(127, 255, 0), -1);
      for (final m in [0.0, 812.25, 2104.5, 3230.0, 4808.75]) {
        final (r, g, b) = terrariumRgb(m);
        expect(terrariumMetres(r, g, b), m);
      }
    });

    test('a PNG with every row filter reads back exactly', () {
      for (final alpha in [false, true]) {
        final grid = decodeTerrarium(terrariumPng(37, 23, (x, y) => 1500 + x * 7.5 - y * 13.25 + (x * y % 11), alpha: alpha))!;
        expect(grid.width, 37);
        expect(grid.height, 23);
        for (int y = 0; y < 23; y++) {
          for (int x = 0; x < 37; x++) {
            expect(grid.metres[y * 37 + x], 1500 + x * 7.5 - y * 13.25 + (x * y % 11));
          }
        }
      }
    });

    test('a PNG written by the engine reads back the same', () async {
      final rgba = Uint8List(64 * 64 * 4);
      for (int y = 0; y < 64; y++) {
        for (int x = 0; x < 64; x++) {
          final (r, g, b) = terrariumRgb(_plane(x, y));
          rgba.setAll((y * 64 + x) * 4, [r, g, b, 255]);
        }
      }
      final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
      final descriptor = ui.ImageDescriptor.raw(buffer, width: 64, height: 64, pixelFormat: ui.PixelFormat.rgba8888);
      final codec = await descriptor.instantiateCodec();
      final image = (await codec.getNextFrame()).image;
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      final grid = decodeTerrarium(png)!;
      expect(grid.metres[0], 2000);
      expect(grid.metres[63 * 64 + 63], _plane(63, 63));
      expect(grid.at(10.5, 20.5), _plane(10, 20));
    });

    test('what is not an elevation tile is not read as one', () {
      expect(decodeTerrarium(Uint8List(0)), isNull);
      expect(decodeTerrarium(Uint8List.fromList(List.filled(100, 7))), isNull);
      final good = terrariumPng(8, 8, _plane);
      expect(decodeTerrarium(Uint8List.sublistView(good, 0, good.length - 30)), isNull);
      // The transparent stand-in stored for a tile the server did not have.
      final stand = decodeTerrarium(TileProvider.transparentImage);
      expect(stand == null || stand.at(0.5, 0.5) == null, isTrue);
    });

    test('heights between pixel centres, nothing outside the tile', () {
      final grid = decodeTerrarium(terrariumPng(16, 16, _plane))!;
      expect(grid.at(0.5, 0.5), 2000);
      expect(grid.at(1.0, 0.5), 1999.5);
      expect(grid.at(4.5, 6.0), closeTo(2000 - 4 - 2 * 5.5, 1e-9));
      // The outer half-pixel takes the edge pixel.
      expect(grid.at(0, 0), 2000);
      expect(grid.at(16, 16), _plane(15, 15));
      expect(grid.at(-1, 3), isNull);
      expect(grid.at(3, 17), isNull);
      expect(grid.at(double.nan, 3), isNull);
      final holes = TerrainGrid(2, 1, Float32List.fromList([1000, double.nan]));
      expect(holes.at(0.5, 0.5), 1000);
      expect(holes.at(1.5, 0.5), isNull);
      expect(TerrainGrid(1, 1, Float32List.fromList([-32768])).at(0.5, 0.5), isNull);
    });

    test('a place falls in the tile the map would draw it in', () {
      for (final z in heightZooms) {
        final p = terrainPixel(45.3215, 6.5375, z);
        expect(p.tile, TileId(z, lonToTileX(6.5375, z), latToTileY(45.3215, z)));
        expect(p.px, inInclusiveRange(0, 256));
        expect(p.py, inInclusiveRange(0, 256));
        // Back from the pixel to the place.
        final n = 1 << z;
        expect(lonFromMercatorX((p.tile.x + p.px / 256) / n), closeTo(6.5375, 1e-9));
        expect(latFromMercatorY((p.tile.y + p.py / 256) / n), closeTo(45.3215, 1e-9));
      }
    });
  });

  group('the read-out line', () {
    tearDown(() => useMiles = false);

    test('verticals: to 10 m, and only when both ends are known and apart', () {
      expect(verticalBetween(2614, 2001), 610);
      expect(verticalBetween(2001, 2614), 610);
      expect(verticalBetween(2001, null), isNull);
      expect(verticalBetween(null, 2001), isNull);
      expect(verticalBetween(2010, 2001), isNull);
      expect(verticalBetween(2025, 2001), 20);
    });

    test('kind, length, drop, gradient', () {
      expect(wayFactsLine(kind: 'Red piste', lift: false, lengthM: 2412, verticalM: 610), 'Red piste · 2.4 km\n610 m drop · avg 25%');
      expect(wayFactsLine(kind: 'Red piste', lift: false, lengthM: 2412), 'Red piste · 2.4 km');
      expect(wayFactsLine(kind: 'Chairlift', lift: true, lengthM: 1530, verticalM: 420), 'Chairlift · 1.5 km\n420 m climb');
      expect(wayFactsLine(kind: '', lift: true, lengthM: 1530, verticalM: 1420), '1.5 km\n1,420 m climb');
      // Too short a piece to measure, or no line at all (an area).
      expect(wayFactsLine(kind: 'Blue piste', lift: false, lengthM: 40, verticalM: 30), 'Blue piste\n30 m drop');
      expect(wayFactsLine(kind: 'Blue piste', lift: false), 'Blue piste');
      expect(wayFactsLine(kind: '', lift: false), '');
      expect(wayFactsLine(kind: '', lift: false, verticalM: 200), '200 m drop');
      useMiles = true;
      expect(wayFactsLine(kind: 'Red piste', lift: false, lengthM: 2412, verticalM: 610), 'Red piste · 1.5 mi\n610 m drop · avg 25%');
    });
  });

  group('profiles', () {
    test('places evenly along a line, ends included', () {
      // Two legs of 1 km and 3 km due north.
      const k = 1000 / 111320;
      final line = [45.0, 6.5, 45.0 + k, 6.5, 45.0 + 4 * k, 6.5];
      final s = samplesAlong(line, 5);
      expect(s.length, 5);
      expect([for (final x in s) x.atM.round()], [0, 1000, 2000, 3000, 4000]);
      expect([for (final x in s) ((x.lat - 45) / k).toStringAsFixed(2)], ['0.00', '1.00', '2.00', '3.00', '4.00']);
      expect(s.last.lat, line[4]);
      expect(samplesAlong(line, 2).map((x) => x.atM.round()), [0, 4000]);
    });

    test('a piste runs downhill and a lift uphill, left to right', () {
      const at = <double>[0, 100, 200, 300];
      final down = heightProfile(at, [1800, 1900, 2000, 2100], climb: false)!;
      expect(down.heightM, [2100, 2000, 1900, 1800]);
      expect(down.atM, [0, 100, 200, 300]);
      expect(heightProfile(at, [1800, 1900, 2000, 2100], climb: true)!.heightM, [1800, 1900, 2000, 2100]);
      expect(down.top, 2100);
      expect(down.bottom, 1800);
    });

    test('gaps are skipped, never filled; too many leave no profile', () {
      final at = [for (int i = 0; i < 12; i++) i * 10.0];
      final one = heightProfile(at, [for (int i = 0; i < 12; i++) i == 5 ? null : 2000.0 - i], climb: false)!;
      expect(one.atM.length, 11);
      expect(one.atM, isNot(contains(50)));
      // An end unknown, three in a row, or more than a quarter of them.
      expect(heightProfile(at, [null, for (int i = 1; i < 12; i++) 2000.0 - i], climb: false), isNull);
      expect(heightProfile(at, [for (int i = 0; i < 12; i++) i >= 4 && i <= 6 ? null : 2000.0 - i], climb: false), isNull);
      expect(heightProfile(at, [for (int i = 0; i < 12; i++) i.isOdd && i < 8 ? null : 2000.0 - i], climb: false), isNull);
    });

    test('the steepest stretch', () {
      final at = [for (int i = 0; i < 12; i++) i * 100.0];
      final hs = <double>[2000, 1990, 1980, 1970, 1960, 1900, 1840, 1830, 1820, 1810, 1800, 1790];
      expect(heightProfile(at, hs, climb: false)!.steepest, (from: 4, to: 6));
    });
  });

  group('heights from stored tiles', () {
    late Directory dir;
    late _NoNetwork store;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('terrain-');
      store = _NoNetwork(dir);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    void storeTile(TileId t, Uint8List png) {
      final f = store.fileFor(terrainLayerName, t.z, t.x, t.y);
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(png);
    }

    // A real tile's worth of the tilted plane.
    final tile = terrariumPng(256, 256, _plane);
    const lat = 45.3215, lon = 6.5375;

    test('read at zoom 12, else 11, else not known; never fetched', () async {
      final heights = TerrainHeights(store);
      expect(await heights.heightAt(lat, lon), isNull);
      final p11 = terrainPixel(lat, lon, 11), p12 = terrainPixel(lat, lon, 12);
      storeTile(p11.tile, tile);
      expect(await heights.heightAt(lat, lon), closeTo(2000 - (p11.px - 0.5) - 2 * (p11.py - 0.5), 1e-3));
      storeTile(p12.tile, terrariumPng(256, 256, (x, y) => 1000.0 + x + y));
      // Missing tiles are not remembered as missing.
      expect(await heights.heightAt(lat, lon), closeTo(1000 + (p12.px - 0.5) + (p12.py - 0.5), 1e-3));
      expect(store.fetches, 0);
    });

    test('the drop of a piste between its ends', () async {
      // Two points on the same zoom-12 tile, 40 px apart east and 60 south.
      final p = terrainPixel(lat, lon, 12);
      storeTile(p.tile, tile);
      final n = 1 << 12;
      double latAt(double py) => latFromMercatorY((p.tile.y + py / 256) / n);
      double lonAt(double px) => lonFromMercatorX((p.tile.x + px / 256) / n);
      final way = MapWay(
          id: 1, kind: MapWayKind.piste, name: 'Bettex', detail: 'easy', coords: [latAt(20), lonAt(30), latAt(80), lonAt(70)]);
      final chain = chainThrough(way, [way]);
      final heights = TerrainHeights.of(store);
      expect(identical(TerrainHeights.of(store), heights), isTrue);
      expect(heights.knownVertical(chain), isNull);
      // 40 px east and 60 px south: 40 + 120 = 160 m.
      expect(await heights.verticalOf(chain), 160);
      expect(heights.knownVertical(chain), 160);
      // Ends in one place: no drop to give.
      final loop = MapWay(id: 2, kind: MapWayKind.piste, name: 'Boucle', detail: 'easy', coords: [
        latAt(20), lonAt(30), latAt(80), lonAt(70), latAt(20.01), lonAt(30.01), //
      ]);
      expect(await heights.verticalOf(chainThrough(loop, [loop])), isNull);
      expect(store.fetches, 0);
    });

    test('a profile along the piste, top to bottom; a lift bottom to top', () async {
      final p = terrainPixel(lat, lon, 12);
      storeTile(p.tile, tile);
      final n = 1 << 12;
      double latAt(double py) => latFromMercatorY((p.tile.y + py / 256) / n);
      double lonAt(double px) => lonFromMercatorX((p.tile.x + px / 256) / n);
      // Drawn uphill, 100 px south to north: the profile still starts at the top.
      final way = MapWay(id: 4, kind: MapWayKind.piste, name: 'Bettex', detail: 'easy', coords: [
        latAt(120), lonAt(50), latAt(70), lonAt(50), latAt(20), lonAt(50), //
      ]);
      final heights = TerrainHeights(store);
      final chain = chainThrough(way, [way]);
      expect(heights.knownProfile(chain), isNull);
      final profile = (await heights.profileOf(chain, samples: 11))!;
      expect(profile.atM.length, 11);
      expect(profile.atM.first, 0);
      expect(profile.lengthM, closeTo(chain.lengthM, 1));
      // 2 m a pixel southwards: 200 m from end to end, falling all the way.
      expect(profile.heightM.first - profile.heightM.last, closeTo(200, 1));
      for (int i = 1; i < 11; i++) {
        expect(profile.heightM[i], lessThan(profile.heightM[i - 1]));
        expect(profile.atM[i] - profile.atM[i - 1], closeTo(chain.lengthM / 10, 1));
      }
      expect(identical(heights.knownProfile(chain), profile), isTrue);

      final lift = MapWay(id: 5, kind: MapWayKind.lift, name: '', detail: 'chair_lift', coords: [latAt(20), lonAt(50), latAt(120), lonAt(50)]);
      final up = (await heights.profileOf(chainThrough(lift, [lift]), samples: 5))!;
      expect(up.heightM.last - up.heightM.first, closeTo(200, 1));

      // Mostly off the stored tiles: no profile, nothing made up.
      final off = MapWay(id: 6, kind: MapWayKind.piste, name: 'Loin', detail: 'easy', coords: [lat, lon, lat - 0.2, lon]);
      expect(await heights.profileOf(chainThrough(off, [off])), isNull);
      expect(store.fetches, 0);
    });

    test('an end off the stored tiles leaves the drop unknown', () async {
      final p = terrainPixel(lat, lon, 12);
      storeTile(p.tile, tile);
      final way = MapWay(id: 3, kind: MapWayKind.lift, name: '', detail: 'chair_lift', coords: [lat, lon, lat + 0.2, lon]);
      expect(await TerrainHeights(store).verticalOf(chainThrough(way, [way])), isNull);
    });
  });
}

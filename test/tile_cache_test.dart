import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/tile_math.dart';
import 'package:skitracker/services/tile_cache.dart';

/// Terrarium pixels for a width x height grid of elevations in metres.
Uint8List terrarium(int width, int height, double Function(int x, int y) elevation) {
  final out = Uint8List(width * height * 4);
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final v = elevation(x, y) + 32768.0;
      final o = (y * width + x) * 4;
      out[o] = v ~/ 256;
      out[o + 1] = v.floor() % 256;
      out[o + 2] = ((v - v.floor()) * 256).floor();
      out[o + 3] = 255;
    }
  }
  return out;
}

/// A tile server driven by the test.
class ScriptedTiles extends TileStore {
  ScriptedTiles(super.root);
  final calls = <String>[];
  final pending = <Completer<Uint8List>>[];
  Uint8List? answer;
  bool fail = false;
  bool hold = false;
  int inFlight = 0, maxInFlight = 0;

  @override
  Future<Uint8List> fetch(String url, File file, {Duration timeout = const Duration(seconds: 15)}) async {
    calls.add(url);
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    try {
      if (hold) {
        final c = Completer<Uint8List>();
        pending.add(c);
        return await c.future;
      }
      if (fail || answer == null) throw const SocketException('no signal');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(answer!);
      return answer!;
    } finally {
      inFlight--;
    }
  }
}

/// A 64 px PNG with four plain quadrants: red, green / blue, white.
Future<Uint8List> quadrantPng() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const colors = [Color(0xFFFF0000), Color(0xFF00FF00), Color(0xFF0000FF), Color(0xFFFFFFFF)];
  for (int i = 0; i < 4; i++) {
    canvas.drawRect(Rect.fromLTWH((i % 2) * 32.0, (i ~/ 2) * 32.0, 32, 32), Paint()..color = colors[i]);
  }
  final image = await recorder.endRecording().toImage(64, 64);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

Future<Uint8List> plainPng(Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 64, 64), Paint()..color = color);
  final image = await recorder.endRecording().toImage(64, 64);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

Future<List<int>> centrePixel(ui.Image image) async {
  final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final o = ((image.height ~/ 2) * image.width + image.width ~/ 2) * 4;
  return [data.getUint8(o), data.getUint8(o + 1), data.getUint8(o + 2), data.getUint8(o + 3)];
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('ski-tiles-test-'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('relief shading', () {
    List<int> middle(Uint8List shaded, int w, int h) {
      final o = ((h ~/ 2) * w + w ~/ 2) * 4;
      return shaded.sublist(o, o + 4);
    }

    test('flat ground is transparent, so the same tile sits on any base map', () {
      final shaded = hillshadeFromTerrarium(terrarium(8, 8, (x, y) => 1850), 8, 8, metresPerPixel: 30);
      expect(shaded.every((v) => v == 0), isTrue);
      // Below sea level and high up decode alike.
      for (final e in [-120.0, 0.0, 4807.5]) {
        expect(hillshadeFromTerrarium(terrarium(4, 4, (x, y) => e), 4, 4, metresPerPixel: 30).every((v) => v == 0),
            isTrue);
      }
    });

    test('slopes facing the north-west light are lit (white), those facing away are shaded (black)', () {
      // Rising towards the south-east: the slope looks north-west.
      final lit = middle(hillshadeFromTerrarium(terrarium(9, 9, (x, y) => 2000 + 12.0 * (x + y)), 9, 9, metresPerPixel: 30), 9, 9);
      expect(lit[3], greaterThan(10));
      expect(lit.sublist(0, 3), [lit[3], lit[3], lit[3]]); // premultiplied white
      // Rising towards the north-west: in its own shadow.
      final dark = middle(hillshadeFromTerrarium(terrarium(9, 9, (x, y) => 2400 - 12.0 * (x + y)), 9, 9, metresPerPixel: 30), 9, 9);
      expect(dark.sublist(0, 3), [0, 0, 0]);
      expect(dark[3], greaterThan(30));

      // Steeper is stronger, up to a ceiling that keeps the map readable.
      int light(double gain) =>
          middle(hillshadeFromTerrarium(terrarium(9, 9, (x, y) => 2000 + gain * (x + y)), 9, 9, metresPerPixel: 30), 9, 9)[3];
      int shadow(double gain) =>
          middle(hillshadeFromTerrarium(terrarium(9, 9, (x, y) => 3000 - gain * (x + y)), 9, 9, metresPerPixel: 30), 9, 9)[3];
      expect(light(4), lessThan(light(12)));
      expect(shadow(4), lessThan(shadow(12)));
      expect(light(12), lessThanOrEqualTo(52)); // 20 %
      expect(shadow(400), lessThanOrEqualTo(128)); // 50 %
      // The same slope seen in a coarser tile (more metres per pixel) is gentler.
      final coarse = middle(hillshadeFromTerrarium(terrarium(9, 9, (x, y) => 3000 - 12.0 * (x + y)), 9, 9, metresPerPixel: 120), 9, 9);
      expect(coarse[3], lessThan(dark[3]));
    });

    test('a ridge running north-south is lit on its west side and shaded on its east side', () {
      final shaded = hillshadeFromTerrarium(
          terrarium(16, 4, (x, y) => 2500 - 15.0 * (x - 7.5).abs()), 16, 4, metresPerPixel: 30);
      List<int> at(int x) => shaded.sublist((1 * 16 + x) * 4, (1 * 16 + x) * 4 + 4);
      expect(at(3)[0], greaterThan(0)); // west flank: white
      expect(at(12)[0], 0); // east flank: black
      expect(at(12)[3], greaterThan(at(3)[3]));
    });
  });

  group('tile store', () {
    test('stored tiles are counted and deleted per layer', () async {
      final store = TileStore(Directory('${dir.path}/tiles'));
      const a = TileId(13, 4244, 2936), b = TileId(13, 4245, 2936), c = TileId(14, 1, 1);
      for (final t in [a, b]) {
        store.fileFor(baseLayerName, t.z, t.x, t.y)
          ..createSync(recursive: true)
          ..writeAsBytesSync(Uint8List(300));
      }
      store.fileFor(terrainLayerName, a.z, a.x, a.y)
        ..createSync(recursive: true)
        ..writeAsBytesSync(Uint8List(1000));
      store.fileFor(baseLayerName, c.z, c.x, c.y).createSync(recursive: true); // empty: a failed write

      expect(await store.read(baseLayerName, a.z, a.x, a.y), hasLength(300));
      expect(await store.read(baseLayerName, c.z, c.x, c.y), isNull);
      expect(await store.read(baseLayerName, 3, 1, 1), isNull);
      expect(await store.usageOf(baseLayerName, [a, b, c, const TileId(9, 9, 9)]), (files: 2, bytes: 600));
      expect(await store.usageOf(terrainLayerName, [a, b]), (files: 1, bytes: 1000));
      expect((await store.usage()).bytes, 1600);
      expect(await store.deleteTiles(baseLayerName, [a, const TileId(9, 9, 9)]), 1);
      expect(await store.usageOf(baseLayerName, [a, b]), (files: 1, bytes: 300));
      expect(await store.usageOf(terrainLayerName, [a]), (files: 1, bytes: 1000));
      expect(TileStore.urlFor('https://{s}.example.org/{z}/{x}/{y}{r}.png', 13, 4244, 2936),
          'https://a.example.org/13/4244/2936.png');
      await store.clear();
      expect((await store.usage()).files, 0);
    });

    test('tiles for the view: a few at a time, newest first', () async {
      final store = ScriptedTiles(dir)..hold = true;
      final results = <int, String>{};
      for (int i = 0; i < 9; i++) {
        store.fetchForView('u$i', File('${dir.path}/t$i')).then((_) => results[i] = 'ok', onError: (_) => results[i] = 'error');
      }
      await Future<void>.delayed(Duration.zero);
      expect(store.calls, ['u0', 'u1', 'u2', 'u3']);
      // One finishes: the tile asked for last goes next (it is what is on screen now).
      store.pending.removeAt(0).complete(Uint8List(1));
      await Future<void>.delayed(Duration.zero);
      expect(store.calls.last, 'u8');
      while (store.pending.isNotEmpty) {
        store.pending.removeAt(0).complete(Uint8List(1));
        await Future<void>.delayed(Duration.zero);
      }
      await Future<void>.delayed(Duration.zero);
      expect(store.maxInFlight, 4);
      expect(results.values.where((r) => r == 'ok').length, 9);
      expect(store.calls.sublist(4), ['u8', 'u7', 'u6', 'u5', 'u4']);
    });

    test('after a run of failures the network is left alone; stored tiles still work', () async {
      final store = ScriptedTiles(dir)..fail = true;
      expect(store.networkUsable, isTrue);
      for (int i = 0; i < 4; i++) {
        await expectLater(store.fetchForView('u$i', File('${dir.path}/t$i')), throwsA(isA<SocketException>()));
      }
      expect(store.networkUsable, isFalse);
      expect(store.calls.length, 4);
      // No request per tile per pan while there is no signal.
      for (int i = 0; i < 20; i++) {
        await expectLater(store.fetchForView('v$i', File('${dir.path}/v$i')), throwsA(isA<SocketException>()));
      }
      expect(store.calls.length, 4);
    });

    test('the area downloader skips what is stored, counts bytes and can be stopped', () async {
      final store = ScriptedTiles(dir)..answer = Uint8List(200);
      final downloader = AreaDownloader(store);
      const layer = DownloadLayer(baseLayerName, 'https://tiles.example/{z}/{x}/{y}.png');
      const bounds = GeoBounds(south: 45.316, west: 6.530, north: 45.328, east: 6.548);
      final tiles = tilesForBounds(bounds, 12, 14);
      store.fileFor(baseLayerName, tiles.first.z, tiles.first.x, tiles.first.y)
        ..createSync(recursive: true)
        ..writeAsBytesSync(Uint8List(10));
      int notified = 0;
      downloader.addListener(() => notified++);
      await downloader.download(bounds, 12, 14, const [layer]);
      final p = downloader.progress;
      expect((p.total, p.done, p.skipped, p.downloaded, p.failed), (tiles.length, tiles.length, 1, tiles.length - 1, 0));
      expect(p.bytes, (tiles.length - 1) * 200);
      expect(p.finished, isTrue);
      expect(p.cancelled, isFalse);
      expect(p.fraction, 1.0);
      expect(notified, greaterThanOrEqualTo(2));
      expect(store.maxInFlight, lessThanOrEqualTo(AreaDownloader.concurrency));
      expect(AreaDownloader.tileCount(bounds, 12, 14, 2), tiles.length * 2);

      // Offline: it gives up instead of hammering.
      store
        ..fail = true
        ..calls.clear();
      await downloader.download(const GeoBounds(south: 46.0, west: 7.0, north: 46.3, east: 7.4), 13, 13, const [layer]);
      expect(downloader.progress.cancelled, isTrue);
      expect(store.calls.length, inInclusiveRange(20, 21));
      expect(downloader.isRunning, isFalse);
    });
  });

  group('tile images', () {
    Future<List<ui.Image>> load(WidgetTester tester, CachedTileImage tile, {int expectImages = 1}) async {
      final images = <ui.Image>[];
      final errors = <Object>[];
      await tester.runAsync(() async {
        final stream = tile.resolve(ImageConfiguration.empty);
        stream.addListener(ImageStreamListener((info, _) => images.add(info.image), onError: (e, _) => errors.add(e)));
        for (int i = 0; i < 200 && images.length < expectImages && errors.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
      if (images.isEmpty && errors.isNotEmpty) throw errors.first;
      return images;
    }

    testWidgets('a stored tile is shown without asking the network', (tester) async {
      final store = ScriptedTiles(dir);
      late List<int> pixel;
      final png = (await tester.runAsync(() => plainPng(const Color(0xFF00FF00))))!;
      store.fileFor(baseLayerName, 13, 10, 20)
        ..createSync(recursive: true)
        ..writeAsBytesSync(png);
      final images = await load(tester, CachedTileImage(store: store, layer: baseLayerName, url: 'stored/13/10/20', z: 13, x: 10, y: 20));
      await tester.runAsync(() async => pixel = await centrePixel(images.single));
      expect(pixel, [0, 255, 0, 255]);
      expect(store.calls, isEmpty);
    });

    testWidgets('a missing tile is cut from a stored lower zoom; offline that is all, and no error', (tester) async {
      final store = ScriptedTiles(dir)..fail = true;
      final png = (await tester.runAsync(quadrantPng))!;
      store.fileFor(baseLayerName, 13, 10, 20)
        ..createSync(recursive: true)
        ..writeAsBytesSync(png);
      // z14 children of 13/10/20: (20,40) (21,40) / (20,41) (21,41); and a z15 grandchild.
      const expected = {
        (14, 20, 40): [255, 0, 0, 255],
        (14, 21, 40): [0, 255, 0, 255],
        (14, 20, 41): [0, 0, 255, 255],
        (14, 21, 41): [255, 255, 255, 255],
        (15, 43, 83): [255, 255, 255, 255],
        (15, 40, 80): [255, 0, 0, 255],
      };
      for (final e in expected.entries) {
        final (z, x, y) = e.key;
        final images =
            await load(tester, CachedTileImage(store: store, layer: baseLayerName, url: 'cut/$z/$x/$y', z: z, x: x, y: y));
        late List<int> pixel;
        await tester.runAsync(() async => pixel = await centrePixel(images.single));
        expect(pixel, e.value, reason: '$z/$x/$y');
        expect(images.single.width, 64);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('online, the stand-in is replaced by the real tile, which is stored', (tester) async {
      final store = ScriptedTiles(dir);
      final parent = (await tester.runAsync(quadrantPng))!;
      store.answer = (await tester.runAsync(() => plainPng(const Color(0xFF102030))))!;
      store.fileFor(baseLayerName, 13, 10, 20)
        ..createSync(recursive: true)
        ..writeAsBytesSync(parent);
      final images = await load(
          tester, CachedTileImage(store: store, layer: baseLayerName, url: 'real/14/21/40', z: 14, x: 21, y: 40),
          expectImages: 2);
      expect(images.length, 2);
      late List<int> first, second;
      await tester.runAsync(() async {
        first = await centrePixel(images[0]);
        second = await centrePixel(images[1]);
      });
      expect(first, [0, 255, 0, 255]);
      expect(second, [0x10, 0x20, 0x30, 255]);
      expect(store.calls, ['real/14/21/40']);
      expect(store.fileFor(baseLayerName, 14, 21, 40).existsSync(), isTrue);
    });

    testWidgets('with nothing stored and no network the error reaches whoever listens', (tester) async {
      final store = ScriptedTiles(dir)..fail = true;
      await expectLater(
        load(tester, CachedTileImage(store: store, layer: baseLayerName, url: 'none/14/1/1', z: 14, x: 1, y: 1)),
        throwsA(isA<SocketException>()),
      );
    });

    testWidgets('elevation tiles come out as relief shading', (tester) async {
      final store = ScriptedTiles(dir);
      // A plain elevation tile (2000 m everywhere) is flat: fully transparent.
      final flat = (await tester.runAsync(() => plainPng(const Color.fromARGB(255, 135, 208, 0))))!;
      store.fileFor(terrainLayerName, 12, 2122, 1468)
        ..createSync(recursive: true)
        ..writeAsBytesSync(flat);
      final images = await load(
          tester,
          CachedTileImage(
              store: store, layer: terrainLayerName, url: 'relief/12/2122/1468', z: 12, x: 2122, y: 1468, hillshade: true));
      late List<int> pixel;
      await tester.runAsync(() async => pixel = await centrePixel(images.single));
      expect(pixel, [0, 0, 0, 0]);
    });
  });
}

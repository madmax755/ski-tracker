import 'dart:convert';
import 'dart:io';

import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/tile_math.dart';

/// The box the fixture was extracted for.
const fixtureBounds = GeoBounds(south: 45.24, west: 6.44, north: 45.37, east: 6.64);

/// Real pistes and lifts around Les Menuires and Val Thorens: an Overpass
/// extract of OpenStreetMap data (c) OpenStreetMap contributors, ODbL 1.0.
/// See test/fixtures/ATTRIBUTION.txt.
String fixtureOverpassJson() =>
    utf8.decode(gzip.decode(File('test/fixtures/les_menuires_overpass.json.gz').readAsBytesSync()));

List<MapWay> fixtureWays() => parseOverpass(fixtureOverpassJson());

/// [copies] resorts' worth of ways (the fixture shifted east again and again):
/// a stand-in for a very large ski area or several downloaded regions.
List<MapWay> manyResorts(int copies) {
  final base = fixtureWays();
  return [
    for (int c = 0; c < copies; c++)
      for (final w in base)
        MapWay(
          id: w.id + c * 100000000000,
          kind: w.kind,
          name: w.name,
          detail: w.detail,
          coords: [
            for (int i = 0; i < w.coords.length; i += 2) ...[w.coords[i], w.coords[i + 1] + c * 0.21],
          ],
        ),
  ];
}

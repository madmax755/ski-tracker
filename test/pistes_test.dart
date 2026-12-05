import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/geo.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/tile_math.dart';
import 'package:skitracker/core/track_point.dart';

String overpassFixture() => jsonEncode({
      'version': 0.6,
      'elements': [
        {
          'type': 'way',
          'id': 1,
          'tags': {'piste:type': 'downhill', 'name': 'Jerusalem', 'piste:difficulty': 'intermediate'},
          'geometry': [
            {'lat': 45.3400, 'lon': 6.5400},
            {'lat': 45.3350, 'lon': 6.5400},
            {'lat': 45.3300, 'lon': 6.5400},
          ],
        },
        {
          'type': 'way',
          'id': 2,
          'tags': {'piste:type': 'downhill', 'piste:name': 'Biolley', 'piste:difficulty': 'easy'},
          'geometry': [
            {'lat': 45.3300, 'lon': 6.5400},
            {'lat': 45.3250, 'lon': 6.5430},
          ],
        },
        {
          'type': 'way',
          'id': 3,
          'tags': {'aerialway': 'chair_lift', 'name': 'Roc 1'},
          'geometry': [
            {'lat': 45.3250, 'lon': 6.5500},
            {'lat': 45.3400, 'lon': 6.5500},
          ],
        },
        {
          'type': 'way',
          'id': 4,
          'tags': {'piste:type': 'downhill'}, // unnamed
          'geometry': [
            {'lat': 45.3400, 'lon': 6.5300},
            {'lat': 45.3300, 'lon': 6.5300},
          ],
        },
        {'type': 'way', 'id': 5, 'tags': {'piste:type': 'nordic', 'name': 'Fond'}, 'geometry': [
          {'lat': 45.33, 'lon': 6.52}, {'lat': 45.34, 'lon': 6.52},
        ]},
        {'type': 'way', 'id': 6, 'tags': {'aerialway': 'pylon'}, 'geometry': [
          {'lat': 45.33, 'lon': 6.52}, {'lat': 45.34, 'lon': 6.52},
        ]},
        {'type': 'node', 'id': 7, 'lat': 45.33, 'lon': 6.54},
        {'type': 'way', 'id': 8, 'tags': {'piste:type': 'downhill', 'name': 'NoGeom'}},
      ],
    });

List<TrackPoint> line(double lat1, double lon1, double lat2, double lon2, int n, {int t0 = 0}) => [
      for (int i = 0; i < n; i++)
        TrackPoint(
          t: t0 + i * 1000,
          lat: lat1 + (lat2 - lat1) * i / (n - 1),
          lon: lon1 + (lon2 - lon1) * i / (n - 1),
          alt: 2000,
        ),
    ];

void main() {
  test('overpass query covers pistes and lifts in the bbox', () {
    final q = overpassQuery(south: 45.25, west: 6.45, north: 45.45, east: 6.7);
    expect(q, contains('way["piste:type"="downhill"](45.25,6.45,45.45,6.7);'));
    expect(q, contains('way["aerialway"](45.25,6.45,45.45,6.7);'));
    expect(q, contains('out tags geom;'));
  });

  test('parses overpass ways and round-trips the compact cache format', () {
    final ways = parseOverpass(overpassFixture());
    expect(ways.map((w) => w.id), [1, 2, 3, 4]);
    expect(ways[0].kind, MapWayKind.piste);
    expect(ways[0].name, 'Jerusalem');
    expect(ways[0].detail, 'intermediate');
    expect(ways[0].pointCount, 3);
    expect(ways[1].name, 'Biolley');
    expect(ways[2].kind, MapWayKind.lift);
    expect(ways[2].detail, 'chair_lift');
    expect(ways[3].name, '');
    final back = decodeWays(encodeWays(ways));
    expect(back.length, 4);
    expect(back[2].name, 'Roc 1');
    expect(back[2].kind, MapWayKind.lift);
    expect(back[0].coords, ways[0].coords);
    expect(parseOverpass('{"elements":[]}'), isEmpty);
  });

  test('nearest way lookup respects kind and distance', () {
    final index = PisteIndex(parseOverpass(overpassFixture()));
    // ~15 m east of Jerusalem.
    expect(index.nearest(45.3370, 6.5402, MapWayKind.piste)?.name, 'Jerusalem');
    expect(index.nearest(45.3370, 6.5402, MapWayKind.lift), isNull);
    expect(index.nearest(45.3320, 6.5502, MapWayKind.lift)?.name, 'Roc 1');
    // 300 m away from everything.
    expect(index.nearest(45.3370, 6.5450, MapWayKind.piste), isNull);
    // Unnamed piste only when asked for.
    expect(index.nearest(45.3350, 6.5300, MapWayKind.piste), isNull);
    expect(index.nearest(45.3350, 6.5300, MapWayKind.piste, namedOnly: false)?.id, 4);
  });

  test('runs are named after the pistes they follow, in order; lifts after the lift', () {
    final index = PisteIndex(parseOverpass(overpassFixture()));
    // Down Jerusalem then Biolley, 10 m off the centre line.
    final run = [
      ...line(45.3400, 6.54012, 45.3300, 6.54012, 60),
      ...line(45.3300, 6.54012, 45.3250, 6.5431, 30, t0: 60000),
    ];
    final m = index.matchSegment(run, 0, run.length - 1, MapWayKind.piste);
    expect(m?.name, 'Jerusalem · Biolley');
    expect(m?.difficulty, 'intermediate'); // hardest of the two

    final lift = line(45.3250, 6.5501, 45.3400, 6.5501, 50);
    expect(index.matchSegment(lift, 0, lift.length - 1, MapWayKind.lift)?.name, 'Roc 1');

    final offPiste = line(45.3400, 6.5450, 45.3300, 6.5450, 50);
    expect(index.matchSegment(offPiste, 0, offPiste.length - 1, MapWayKind.piste), isNull);

    // label() fills the analysis segments.
    final analysis = TrackAnalysis(
      points: run,
      altitude: List.filled(run.length, 2000),
      speed: List.filled(run.length, 10),
      segments: [
        Segment(type: SegmentType.run, startIndex: 0, endIndex: run.length - 1, startTime: 0, endTime: 90000),
      ],
      stats: DayStats.empty,
      config: const ClassifierConfig(),
    );
    index.label(analysis);
    expect(analysis.segments.single.name, 'Jerusalem · Biolley');
    expect(analysis.segments.single.difficulty, 'intermediate');
  });

  test('geo helpers', () {
    // One degree of latitude is ~111.2 km.
    expect(haversine(45, 6, 46, 6), closeTo(111195, 100));
    expect(bearing(45, 6, 46, 6), closeTo(0, 1e-6));
    expect(bearing(45, 6, 45, 7), closeTo(90, 1));
    final d = destination(45, 6, 90, 1000);
    expect(haversine(45, 6, d.lat, d.lon), closeTo(1000, 0.5));
    expect(distanceToSegment(45.0005, 6.0, 45.0, 5.99, 45.0, 6.01), closeTo(55.6, 0.5));
    // Beyond the end of the segment the distance is to the end point.
    expect(distanceToSegment(45.0, 6.02, 45.0, 5.99, 45.0, 6.01), closeTo(haversine(45, 6.02, 45, 6.01), 1));
  });

  test('tile enumeration for the Three Valleys download', () {
    // Known tile: zoom 10 over Les Menuires.
    expect(lonToTileX(6.54, 10), 530);
    expect(latToTileY(45.325, 10), 367);
    final z11 = tilesForBounds(threeValleysBounds, 11, 11);
    expect(z11.length, inInclusiveRange(4, 9));
    final all = tilesForBounds(threeValleysBounds, 11, 16);
    expect(all.toSet().length, all.length); // no duplicates
    expect(all.first.z, 11);
    expect(all.last.z, 16);
    // Each zoom level roughly quadruples; the whole set is a few thousand tiles.
    expect(all.length, inInclusiveRange(2500, 5000));
    final z16 = all.where((t) => t.z == 16).toList();
    for (final t in z16) {
      expect(t.x, inInclusiveRange(lonToTileX(6.45, 16), lonToTileX(6.70, 16)));
      expect(t.y, inInclusiveRange(latToTileY(45.45, 16), latToTileY(45.25, 16)));
    }
    expect(threeValleysBounds.contains(45.325, 6.54), isTrue); // Les Menuires
    expect(threeValleysBounds.contains(45.92, 6.87), isFalse); // Chamonix
  });
}

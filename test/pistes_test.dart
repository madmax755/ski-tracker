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
  test('funiculars are fetched and are lifts', () {
    final query = overpassQuery(south: 45.4, west: 6.9, north: 45.5, east: 7.0);
    expect(query, contains('way["railway"="funicular"](45.4,6.9,45.5,7.0);'));
    expect(query, contains('way["aerialway"]'));
    final ways = parseOverpass(jsonEncode({
      'elements': [
        {
          'type': 'way',
          'id': 7,
          'tags': {'railway': 'funicular', 'name': 'Funival', 'tunnel': 'yes'},
          'geometry': [
            {'lat': 45.4560, 'lon': 6.9750},
            {'lat': 45.4480, 'lon': 6.9600},
            {'lat': 45.4400, 'lon': 6.9450},
          ],
        },
        {
          'type': 'way',
          'id': 8,
          'tags': {'railway': 'rail', 'name': 'Not a lift'},
          'geometry': [
            {'lat': 45.45, 'lon': 6.97},
            {'lat': 45.46, 'lon': 6.98},
          ],
        },
      ],
    }));
    final funival = ways.single as Lift;
    expect((funival.name, funival.type), ('Funival', LiftType.funicular));
    expect(funival.type.liftClass, LiftClass.cabin);
    expect(funival.type.label, 'Funicular');
    // It survives the cache, and a ride on it is matched like any lift.
    final index = PisteIndex(decodeWays(encodeWays(ways)));
    expect(index.nearest(45.4481, 6.9601, MapWayKind.lift)?.name, 'Funival');
    final ride = [
      for (int i = 0; i <= 20; i++)
        TrackPoint(t: i * 10000, lat: 45.4560 - 0.0008 * i, lon: 6.9750 - 0.0015 * i, alt: 1800 + 40.0 * i),
    ];
    expect(index.matchSegment(ride, 0, ride.length - 1, MapWayKind.lift)?.name, 'Funival');
  });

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
    expect((ways[0] as Piste).difficulty, Difficulty.intermediate);
    expect(ways[0].pointCount, 3);
    expect(ways[1].name, 'Biolley');
    expect(ways[2].kind, MapWayKind.lift);
    expect((ways[2] as Lift).type, LiftType.chairLift);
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
    expect(m?.difficulty, Difficulty.intermediate); // hardest of the two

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
    expect(analysis.segments.single.difficulty, Difficulty.intermediate);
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

  test('a closed piste way is an area; a closed lift or an open piste is not', () {
    const ring = [45.30, 6.50, 45.30, 6.51, 45.31, 6.51, 45.30, 6.50];
    const open = [45.30, 6.50, 45.30, 6.51, 45.31, 6.51, 45.31, 6.50];
    Piste piste(List<double> coords) => Piste(id: 1, name: '', difficulty: Difficulty.easy, coords: coords);
    Lift lift(List<double> coords) => Lift(id: 1, name: '', type: LiftType.chairLift, coords: coords);
    expect(piste(ring).isArea, isTrue);
    expect(piste(open).isArea, isFalse);
    expect(lift(ring).isClosed, isTrue);
    expect(lift(ring).isArea, isFalse);
    // Out and back along the same two points is a line, not a surface.
    expect(piste(const [45.30, 6.50, 45.31, 6.51, 45.30, 6.50]).isArea, isFalse);
  });

  test('lift types group into the three ways they are drawn', () {
    LiftClass? classOf(String osm) => LiftType.parse(osm)?.liftClass;
    expect(classOf('gondola'), LiftClass.cabin);
    expect(classOf('cable_car'), LiftClass.cabin);
    expect(classOf('chair_lift'), LiftClass.chair);
    expect(classOf('drag_lift'), LiftClass.surface);
    expect(classOf('magic_carpet'), LiftClass.surface);
    expect(LiftType.parse('chair_lift')?.label, 'Chairlift');
    expect(LiftType.parse('platter')?.label, 'Drag lift');
    // What nobody rides is no lift; a kind once stored and since unknown is drawn as the plainest.
    expect(LiftType.parse('something_new'), isNull);
    expect(LiftType.parse('station'), isNull);
    expect((LiftType.other.liftClass, LiftType.other.label), (LiftClass.surface, 'Lift'));
  });

  test('resort lookup: the query asks for named ski areas, the answer is one box per name, nearest first', () {
    final q = resortsQuery(lat: 45.32, lon: 6.54);
    expect(q, contains('"landuse"="winter_sports"'));
    expect(q, contains('"site"="piste"'));
    expect(q, contains('around:40000,45.32,6.54'));
    expect(q, contains('out tags bb'));

    Map<String, Object> area(String? name, double s, double w, double n, double e) => {
          'type': 'relation',
          'id': 1,
          'tags': {'name': ?name},
          'bounds': {'minlat': s, 'minlon': w, 'maxlat': n, 'maxlon': e},
        };
    final body = jsonEncode({
      'elements': [
        area('Val Thorens', 45.27, 6.55, 45.31, 6.61),
        area('Les Menuires', 45.30, 6.50, 45.35, 6.56),
        area('Les Menuires', 45.31, 6.52, 45.33, 6.54), // a smaller duplicate
        area('Snowpark', 45.3200, 6.5400, 45.3210, 6.5410), // one slope
        area(null, 45.0, 6.0, 45.1, 6.1),
        {'type': 'way', 'id': 9, 'tags': {'name': 'No box'}},
      ],
    });
    final found = parseResorts(body, lat: 45.32, lon: 6.54);
    expect(found.map((r) => r.name), ['Les Menuires', 'Val Thorens']);
    expect(found.first.south, 45.30);
    expect(found.first.east, 6.56);
    expect(parseResorts(body).map((r) => r.name), ['Les Menuires', 'Val Thorens']); // by name without a position
    expect(parseResorts('{"elements": []}'), isEmpty);
  });

  test('bounds helpers, Mercator round trip and tile counts', () {
    const b = GeoBounds(south: 45.24, west: 6.44, north: 45.37, east: 6.64);
    expect(b.centerLat, closeTo(45.305, 1e-9));
    expect(b.widthKm, closeTo(15.66, 0.1));
    expect(b.heightKm, closeTo(14.47, 0.1));
    expect(b.intersects(threeValleysBounds), isTrue);
    expect(b.intersects(const GeoBounds(south: 46, west: 7, north: 47, east: 8)), isFalse);
    final grown = b.expanded(0.5);
    expect(grown.south, closeTo(45.175, 1e-9));
    expect(grown.east, closeTo(6.74, 1e-9));
    final back = GeoBounds.fromJson(jsonDecode(jsonEncode(b.toJson())))!;
    expect([back.south, back.west, back.north, back.east], [b.south, b.west, b.north, b.east]);
    expect(GeoBounds.fromJson([1, 2, 3]), isNull);
    expect(GeoBounds.fromJson([46.0, 6.0, 45.0, 7.0]), isNull); // upside down
    expect(GeoBounds.fromJson('x'), isNull);

    for (final (lat, lon) in [(45.3215, 6.5375), (-33.9, 151.2), (0.0, 0.0), (71.0, -156.8)]) {
      expect(latFromMercatorY(mercatorY(lat)), closeTo(lat, 1e-9));
      expect(lonFromMercatorX(mercatorX(lon)), closeTo(lon, 1e-9));
    }
    // The fraction of the world agrees with the tile numbering.
    expect((mercatorX(6.54) * 1024).floor(), lonToTileX(6.54, 10));
    expect((mercatorY(45.325) * 1024).floor(), latToTileY(45.325, 10));

    for (final (lo, hi) in [(6, 14), (8, 12), (11, 16)]) {
      expect(tileCountForBounds(b, lo, hi), tilesForBounds(b, lo, hi).length);
    }
  });
}

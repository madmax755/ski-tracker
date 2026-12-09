import 'dart:convert';
import 'dart:math' as math;

import 'geo.dart';
import 'map_way.dart';
import 'motion_classifier.dart';
import 'route_places.dart';
import 'track_point.dart';

export 'map_way.dart';

/// Overpass QL for downhill pistes and lifts inside a bounding box, and the
/// named places there (villages, restaurants, huts: see [parsePlaces]).
String overpassQuery({required double south, required double west, required double north, required double east}) {
  final bbox = '$south,$west,$north,$east';
  return '[out:json][timeout:90];'
      '('
      'way["piste:type"="downhill"]($bbox);'
      'way["aerialway"]($bbox);'
      // Funiculars are railways in OpenStreetMap, not aerialways.
      'way["railway"="funicular"]($bbox);'
      '${placeStatements(bbox)}'
      ');'
      'out tags geom;';
}

/// Overpass QL for named ski areas within [radiusM] of a point. `out tags bb`
/// keeps the answer small: a name and a bounding box per area.
String resortsQuery({required double lat, required double lon, double radiusM = 40000}) {
  final around = 'around:${radiusM.round()},$lat,$lon';
  return '[out:json][timeout:40];'
      '('
      'way["landuse"="winter_sports"]["name"]($around);'
      'relation["landuse"="winter_sports"]["name"]($around);'
      'relation["site"="piste"]["name"]($around);'
      ');'
      'out tags bb;';
}

/// A named ski area and the box around it.
class ResortArea {
  final String name;
  final double south, west, north, east;
  const ResortArea(this.name, this.south, this.west, this.north, this.east);

  double get centerLat => (south + north) / 2;
  double get centerLon => (west + east) / 2;
}

/// Parse an Overpass `out tags bb` answer to [resortsQuery]: one entry per
/// name (the largest box wins), nearest to ([lat], [lon]) first.
List<ResortArea> parseResorts(String body, {double? lat, double? lon}) {
  final decoded = jsonDecode(body);
  final elements = (decoded is Map ? decoded['elements'] : null) as List? ?? const [];
  final byName = <String, ResortArea>{};
  for (final e in elements) {
    if (e is! Map) continue;
    final name = ((e['tags'] as Map?)?['name'] ?? '').toString().trim();
    final b = e['bounds'];
    if (name.isEmpty || b is! Map) continue;
    final s = b['minlat'], w = b['minlon'], n = b['maxlat'], ea = b['maxlon'];
    if (s is! num || w is! num || n is! num || ea is! num) continue;
    final area = ResortArea(name, s.toDouble(), w.toDouble(), n.toDouble(), ea.toDouble());
    // Tiny boxes are single slopes or snow parks, not somewhere to download.
    if (area.north - area.south < 0.004 || area.east - area.west < 0.004) continue;
    final old = byName[name];
    double size(ResortArea a) => (a.north - a.south) * (a.east - a.west);
    if (old == null || size(area) > size(old)) byName[name] = area;
  }
  final out = byName.values.toList();
  if (lat != null && lon != null) {
    double d(ResortArea a) => haversine(lat, lon, a.centerLat, a.centerLon);
    out.sort((a, b) => d(a).compareTo(d(b)));
  } else {
    out.sort((a, b) => a.name.compareTo(b.name));
  }
  return out;
}

/// Parse an Overpass `out tags geom` JSON response into ways.
List<MapWay> parseOverpass(String body) {
  final decoded = jsonDecode(body);
  final elements = (decoded is Map ? decoded['elements'] : null) as List? ?? const [];
  final out = <MapWay>[];
  for (final e in elements) {
    if (e is! Map || e['type'] != 'way') continue;
    final tags = (e['tags'] as Map?) ?? const {};
    final geom = e['geometry'] as List?;
    if (geom == null || geom.length < 2) continue;
    final coords = <double>[];
    for (final g in geom) {
      if (g is Map && g['lat'] is num && g['lon'] is num) {
        coords.add((g['lat'] as num).toDouble());
        coords.add((g['lon'] as num).toDouble());
      }
    }
    if (coords.length < 4) continue;
    final id = (e['id'] as num).toInt();
    final lift = LiftType.parse(tags['aerialway'] ?? (tags['railway'] == 'funicular' ? 'funicular' : null));
    if (lift != null) {
      out.add(Lift(id: id, name: (tags['name'] ?? tags['ref'] ?? '').toString(), type: lift, coords: coords));
    } else if (tags['piste:type'] == 'downhill') {
      out.add(Piste(
        id: id,
        name: (tags['piste:name'] ?? tags['name'] ?? tags['piste:ref'] ?? tags['ref'] ?? '').toString(),
        difficulty: Difficulty.parse(tags['piste:difficulty']),
        coords: coords,
      ));
    }
  }
  return out;
}

/// The stored form of a piste map. [places] go in a key of their own that
/// earlier versions do not read (and still read the ways beside it); null
/// leaves the key out, which says "places not fetched".
String encodeWays(List<MapWay> ways, {List<MapPlace>? places}) => jsonEncode({
      'v': 1,
      'ways': [for (final w in ways) w.toJson()],
      if (places != null) 'places': [for (final p in places) p.toJson()],
    });

List<MapWay> decodeWays(String body) {
  final j = jsonDecode(body) as Map<String, dynamic>;
  return [for (final w in j['ways'] as List) MapWay.fromJson(w as Map<String, dynamic>)];
}

/// The places stored beside the ways; null when the file has none (saved
/// before places were, or by an earlier version).
List<MapPlace>? decodePlaces(String body) {
  final j = jsonDecode(body);
  final list = j is Map ? j['places'] : null;
  if (list is! List) return null;
  return [for (final e in list) ?MapPlace.fromJson(e)];
}

class _SegRef {
  final MapWay way;
  final int i; // segment from point i to i+1
  const _SegRef(this.way, this.i);
}

/// Spatial index over piste/lift segments for nearest-way lookups.
class PisteIndex {
  static const double _cellDeg = 0.002; // ~220 m N-S, ~155 m E-W at 45N
  final List<MapWay> ways;
  final Map<int, List<_SegRef>> _cells = {};

  PisteIndex(this.ways) {
    for (final w in ways) {
      for (int i = 0; i + 1 < w.pointCount; i++) {
        final lat1 = w.coords[2 * i], lon1 = w.coords[2 * i + 1];
        final lat2 = w.coords[2 * i + 2], lon2 = w.coords[2 * i + 3];
        final r0 = _row(math.min(lat1, lat2)), r1 = _row(math.max(lat1, lat2));
        final c0 = _col(math.min(lon1, lon2)), c1 = _col(math.max(lon1, lon2));
        // Guard against absurdly long segments blowing up the index.
        if ((r1 - r0) > 200 || (c1 - c0) > 200) continue;
        final ref = _SegRef(w, i);
        for (int r = r0; r <= r1; r++) {
          for (int c = c0; c <= c1; c++) {
            (_cells[_key(r, c)] ??= []).add(ref);
          }
        }
      }
    }
  }

  bool get isEmpty => ways.isEmpty;

  static int _row(double lat) => (lat / _cellDeg).floor();
  static int _col(double lon) => (lon / _cellDeg).floor();
  static int _key(int r, int c) => r * 1000003 + c;

  /// Nearest way of [kind] within [maxDistanceM] of the point, or null.
  MapWay? nearest(double lat, double lon, MapWayKind kind, {double maxDistanceM = 60, bool namedOnly = true}) {
    final r = _row(lat), c = _col(lon);
    MapWay? best;
    double bestD = maxDistanceM;
    for (int dr = -1; dr <= 1; dr++) {
      for (int dc = -1; dc <= 1; dc++) {
        final list = _cells[_key(r + dr, c + dc)];
        if (list == null) continue;
        for (final ref in list) {
          final w = ref.way;
          if (w.kind != kind) continue;
          if (namedOnly && w.name.isEmpty) continue;
          final i = ref.i;
          final d = distanceToSegment(
              lat, lon, w.coords[2 * i], w.coords[2 * i + 1], w.coords[2 * i + 2], w.coords[2 * i + 3]);
          if (d < bestD) {
            bestD = d;
            best = w;
          }
        }
      }
    }
    return best;
  }

  /// Fill in [Segment.name]/[Segment.difficulty] for the runs and lifts of an analysis.
  void label(TrackAnalysis analysis) {
    if (isEmpty) return;
    for (final seg in analysis.segments) {
      if (seg.type == SegmentType.idle || seg.name != null) continue;
      final kind = seg.type == SegmentType.run ? MapWayKind.piste : MapWayKind.lift;
      final match = matchSegment(analysis.points, seg.startIndex, seg.endIndex, kind);
      if (match != null) {
        seg.name = match.name;
        seg.difficulty = match.difficulty;
      }
    }
  }

  /// Name the stretch of track [start]..[end] after the ways it follows.
  ///
  /// Samples up to ~80 fixes, finds the nearest named way for each and keeps the
  /// names that account for a meaningful share, in the order first encountered
  /// (a run often links several pistes: "Jerusalem · Biolley").
  ({String name, Difficulty? difficulty})? matchSegment(List<TrackPoint> pts, int start, int end, MapWayKind kind) {
    final count = end - start + 1;
    if (count < 2) return null;
    final step = math.max(1, count ~/ 80);
    final votes = <String, int>{};
    final firstSeen = <String, int>{};
    final difficulties = <String, Map<Difficulty?, int>>{};
    int samples = 0;
    for (int i = start; i <= end; i += step) {
      samples++;
      final p = pts[i];
      final w = nearest(p.lat, p.lon, kind, maxDistanceM: kind == MapWayKind.lift ? 80 : 60);
      if (w == null) continue;
      votes[w.name] = (votes[w.name] ?? 0) + 1;
      firstSeen.putIfAbsent(w.name, () => i);
      if (w is Piste) {
        final dv = difficulties.putIfAbsent(w.name, () => {});
        dv[w.difficulty] = (dv[w.difficulty] ?? 0) + 1;
      }
    }
    if (votes.isEmpty) return null;
    final minShare = kind == MapWayKind.lift ? 0.4 : 0.15;
    final names = votes.keys.where((n) => votes[n]! / samples >= minShare).toList()
      ..sort((a, b) => firstSeen[a]!.compareTo(firstSeen[b]!));
    if (names.isEmpty) return null;
    final picked = kind == MapWayKind.lift ? [(names..sort((a, b) => votes[b]!.compareTo(votes[a]!))).first] : names.take(3).toList();
    // Difficulty of the hardest piste that makes up a real share of the run.
    Difficulty? difficulty;
    for (final n in picked) {
      final dv = difficulties[n];
      if (dv == null) continue; // a lift
      difficulty = harderOf(difficulty, dv.keys.reduce((a, b) => dv[a]! >= dv[b]! ? a : b));
    }
    return (name: picked.join(' · '), difficulty: difficulty);
  }
}

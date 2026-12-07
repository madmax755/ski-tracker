/// Places to go to that are not a lift or a piste: villages, hamlets,
/// restaurants and mountain huts from OpenStreetMap, and the places a skier
/// keeps (home, the last few destinations). Pure Dart.
library;

import 'dart:convert';

/// What a [MapPlace] is.
enum PlaceKind { village, food, hut }

/// A named place from OpenStreetMap.
class MapPlace {
  final String name;
  final PlaceKind kind;
  final double lat, lon;
  const MapPlace(this.name, this.kind, this.lat, this.lon);

  Map<String, dynamic> toJson() => {'n': name, 't': kind.name, 'la': lat, 'lo': lon};

  static MapPlace? fromJson(Object? j) {
    if (j is! Map) return null;
    final n = j['n'], t = j['t'], la = j['la'], lo = j['lo'];
    if (n is! String || n.trim().isEmpty || la is! num || lo is! num) return null;
    final kind = PlaceKind.values.where((k) => k.name == t).firstOrNull;
    return kind == null ? null : MapPlace(n.trim(), kind, la.toDouble(), lo.toDouble());
  }
}

/// The Overpass QL statements for named places inside [bbox]
/// (`south,west,north,east`), to sit inside the union of the piste query.
String placeStatements(String bbox) =>
    'node["place"~"^(town|village|hamlet|suburb|neighbourhood|locality)\$"]["name"]($bbox);'
    'nwr["amenity"~"^(restaurant|cafe|bar|pub|fast_food)\$"]["name"]($bbox);'
    'nwr["tourism"~"^(alpine_hut|wilderness_hut)\$"]["name"]($bbox);';

/// Overpass QL for the places alone (a region saved before places were).
String placesQuery({required double south, required double west, required double north, required double east}) =>
    '[out:json][timeout:60];(${placeStatements('$south,$west,$north,$east')});out tags center;';

/// The places in an Overpass answer: nodes, and ways or relations by their
/// centre (`out center`) or the middle of their outline (`out geom`). One
/// per name and kind within 150 m.
List<MapPlace> parsePlaces(String body) {
  final decoded = jsonDecode(body);
  final elements = (decoded is Map ? decoded['elements'] : null) as List? ?? const [];
  final out = <MapPlace>[];
  for (final e in elements) {
    if (e is! Map) continue;
    final tags = e['tags'];
    if (tags is! Map) continue;
    final name = (tags['name'] ?? '').toString().trim();
    if (name.isEmpty) continue;
    final place = tags['place'], amenity = tags['amenity'], tourism = tags['tourism'];
    final PlaceKind kind;
    if (tourism == 'alpine_hut' || tourism == 'wilderness_hut') {
      kind = PlaceKind.hut;
    } else if (const {'restaurant', 'cafe', 'bar', 'pub', 'fast_food'}.contains(amenity)) {
      kind = PlaceKind.food;
    } else if (const {'town', 'village', 'hamlet', 'suburb', 'neighbourhood', 'locality'}.contains(place) &&
        e['type'] == 'node') {
      kind = PlaceKind.village;
    } else {
      continue;
    }
    double? lat, lon;
    if (e['lat'] is num && e['lon'] is num) {
      lat = (e['lat'] as num).toDouble();
      lon = (e['lon'] as num).toDouble();
    } else if (e['center'] is Map && (e['center'] as Map)['lat'] is num) {
      lat = ((e['center'] as Map)['lat'] as num).toDouble();
      lon = ((e['center'] as Map)['lon'] as num).toDouble();
    } else if (e['geometry'] is List && (e['geometry'] as List).isNotEmpty) {
      var la = 0.0, lo = 0.0, n = 0;
      for (final g in e['geometry'] as List) {
        if (g is Map && g['lat'] is num && g['lon'] is num) {
          la += (g['lat'] as num).toDouble();
          lo += (g['lon'] as num).toDouble();
          n++;
        }
      }
      if (n > 0) {
        lat = la / n;
        lon = lo / n;
      }
    }
    if (lat == null || lon == null) continue;
    final dup = out.any((p) =>
        p.kind == kind && p.name.toLowerCase() == name.toLowerCase() && (p.lat - lat!).abs() < 0.0014 && (p.lon - lon!).abs() < 0.002);
    if (!dup) out.add(MapPlace(name, kind, lat, lon));
  }
  return out;
}

/// A place the skier keeps: home, or one of the last destinations.
class SavedPlace {
  final double lat, lon;
  final String name;

  /// What it was when chosen ("lift", "piste", "village", "pin", ...); free
  /// text, for the icon.
  final String kind;
  const SavedPlace(this.lat, this.lon, this.name, {this.kind = ''});

  Map<String, dynamic> toJson() => {'lat': lat, 'lon': lon, 'name': name, if (kind.isNotEmpty) 'kind': kind};

  static SavedPlace? fromJson(Object? j) {
    if (j is! Map) return null;
    final lat = j['lat'], lon = j['lon'], name = j['name'];
    if (lat is! num || lon is! num || name is! String) return null;
    return SavedPlace(lat.toDouble(), lon.toDouble(), name, kind: j['kind'] is String ? j['kind'] as String : '');
  }

  static SavedPlace? decode(String? s) {
    if (s == null || s.isEmpty) return null;
    try {
      return fromJson(jsonDecode(s));
    } catch (_) {
      return null;
    }
  }

  static List<SavedPlace> decodeList(String? s) {
    if (s == null || s.isEmpty) return const [];
    try {
      final j = jsonDecode(s);
      return j is List ? [for (final e in j) ?fromJson(e)] : const [];
    } catch (_) {
      return const [];
    }
  }

  /// Within about 60 m and the same name: the same place.
  bool sameAs(SavedPlace o) => name == o.name && (lat - o.lat).abs() < 0.0006 && (lon - o.lon).abs() < 0.0008;
}

/// [recents] with [place] first, a repeat of it removed, at most [keep].
List<SavedPlace> withRecent(List<SavedPlace> recents, SavedPlace place, {int keep = 6}) =>
    [place, ...recents.where((p) => !p.sameAs(place))].take(keep).toList();

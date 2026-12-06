import 'dart:math' as math;

import '../../core/geo.dart';
import '../../core/pistes.dart';
import 'friend_view.dart';

/// Lifts and pistes by name, for choosing a place to meet. Pure Dart.

/// A named lift or piste. A piste is usually many map ways with one name;
/// they are one place here.
class NamedPlace {
  final MapWayKind kind;
  final String name;

  /// The piste's difficulty or the lift's type, as on the map.
  final String detail;

  /// The point of it to meet at: the nearest point of a piste, the nearer
  /// end of a lift (a lift is boarded and left at its ends) when my position
  /// is known; otherwise the lift's first point or the middle of the piste.
  final double lat;
  final double lon;

  /// Metres from me to that point; null when my position is not known.
  final double? distanceM;

  const NamedPlace({
    required this.kind,
    required this.name,
    required this.detail,
    required this.lat,
    required this.lon,
    this.distanceM,
  });

  bool get isLift => kind == MapWayKind.lift;
}

/// "Chairlift", "Gondola", "Drag lift", ... for an OSM `aerialway` value.
String liftTypeName(String aerialway) => switch (aerialway) {
      'chair_lift' => 'Chairlift',
      'gondola' => 'Gondola',
      'cable_car' => 'Cable car',
      'mixed_lift' => 'Chairlift and gondola',
      'drag_lift' || 't-bar' || 'j-bar' || 'platter' => 'Drag lift',
      'rope_tow' => 'Rope tow',
      'magic_carpet' => 'Magic carpet',
      'funicular' => 'Funicular',
      _ => 'Lift',
    };

/// Every named lift and piste of [index], nearest to [me] first
/// (alphabetical when my position is unknown).
List<NamedPlace> namedPlaces(PisteIndex index, {MyPosition? me}) {
  final groups = <String, List<MapWay>>{};
  for (final w in index.ways) {
    final name = w.name.trim();
    if (name.isEmpty || w.pointCount < 2) continue;
    (groups['${w.kind.index}:${name.toLowerCase()}'] ??= []).add(w);
  }
  final out = <NamedPlace>[];
  for (final ways in groups.values) {
    final first = ways.first;
    // The hardest stretch names the piste's colour, as for a recorded run.
    var detail = first.detail;
    if (first.kind == MapWayKind.piste) {
      for (final w in ways) {
        if (difficultyRank(w.detail) > difficultyRank(detail)) detail = w.detail;
      }
    }
    double lat, lon;
    double? dist;
    if (me == null) {
      final longest = ways.reduce((a, b) => a.pointCount >= b.pointCount ? a : b);
      final i = first.kind == MapWayKind.lift ? 0 : (longest.pointCount ~/ 2) * 2;
      final w = first.kind == MapWayKind.lift ? first : longest;
      lat = w.coords[i];
      lon = w.coords[i + 1];
    } else {
      var best = double.infinity;
      lat = first.coords[0];
      lon = first.coords[1];
      for (final w in ways) {
        if (w.kind == MapWayKind.lift) {
          for (final i in [0, (w.pointCount - 1) * 2]) {
            final d = haversine(me.lat, me.lon, w.coords[i], w.coords[i + 1]);
            if (d < best) {
              best = d;
              lat = w.coords[i];
              lon = w.coords[i + 1];
            }
          }
        } else {
          for (var i = 0; i + 1 < w.pointCount; i++) {
            final p = _nearestOnSegment(
                me.lat, me.lon, w.coords[2 * i], w.coords[2 * i + 1], w.coords[2 * i + 2], w.coords[2 * i + 3]);
            final d = haversine(me.lat, me.lon, p.$1, p.$2);
            if (d < best) {
              best = d;
              lat = p.$1;
              lon = p.$2;
            }
          }
        }
      }
      dist = best;
    }
    out.add(NamedPlace(kind: first.kind, name: first.name.trim(), detail: detail, lat: lat, lon: lon, distanceM: dist));
  }
  out.sort((a, b) {
    final da = a.distanceM, db = b.distanceM;
    if (da != null && db != null && da != db) return da.compareTo(db);
    // Folded, so "Léo" sorts with "Leo" and not after every plain letter.
    return foldForSearch(a.name).compareTo(foldForSearch(b.name));
  });
  return out;
}

/// The point of the segment a-b nearest to p. Flat-earth maths: exact enough
/// over the length of a piste.
(double, double) _nearestOnSegment(double pLat, double pLon, double aLat, double aLon, double bLat, double bLon) {
  final k = math.cos(pLat * math.pi / 180);
  final ax = (aLon - pLon) * k, ay = aLat - pLat;
  final bx = (bLon - pLon) * k, by = bLat - pLat;
  final dx = bx - ax, dy = by - ay;
  final len2 = dx * dx + dy * dy;
  final t = len2 == 0 ? 0.0 : (-(ax * dx + ay * dy) / len2).clamp(0.0, 1.0);
  return (aLat + (bLat - aLat) * t, aLon + (bLon - aLon) * t);
}

/// Lower case without accents, so "telesiege" finds "Télésiège".
String foldForSearch(String s) {
  const from = 'àáâãäåçèéêëìíîïñòóôõöùúûüýÿ';
  const to = 'aaaaaaceeeeiiiinooooouuuuyy';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i < 0 ? ch : to[i]);
  }
  return b.toString();
}

/// [places] matching what was typed: names starting with it first, then
/// names containing it, each keeping the incoming (nearest first) order.
List<NamedPlace> searchPlaces(List<NamedPlace> places, String query) {
  final q = foldForSearch(query.trim());
  if (q.isEmpty) return places;
  final starts = <NamedPlace>[], contains = <NamedPlace>[];
  for (final p in places) {
    final n = foldForSearch(p.name);
    if (n.startsWith(q) || n.split(RegExp(r'[\s\-]+')).any((w) => w.startsWith(q))) {
      starts.add(p);
    } else if (n.contains(q)) {
      contains.add(p);
    }
  }
  return [...starts, ...contains];
}

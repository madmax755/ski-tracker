import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/slope_status.dart' show slopeNameKey;

/// One piste the skier has rated.
class PisteRating {
  final String name;

  /// 1..5.
  final int stars;

  /// Roughly where it is: the same name in another resort is another piste.
  final double lat, lon;

  /// When it was rated, ms since the epoch.
  final int at;
  const PisteRating({required this.name, required this.stars, required this.lat, required this.lon, required this.at});

  Map<String, dynamic> toJson() => {'n': name, 's': stars, 'lat': lat, 'lon': lon, 't': at};

  static PisteRating? fromJson(Object? j) {
    if (j is! Map) return null;
    final n = j['n'], s = j['s'], lat = j['lat'], lon = j['lon'], t = j['t'];
    if (n is! String || s is! num || lat is! num || lon is! num) return null;
    final stars = s.toInt();
    if (stars < 1 || stars > 5) return null;
    return PisteRating(name: n, stars: stars, lat: lat.toDouble(), lon: lon.toDouble(), at: t is num ? t.toInt() : 0);
  }
}

/// The skier's own star ratings of pistes, by name and place, kept in a small
/// file on the phone (never sent anywhere).
class RatingsService extends ChangeNotifier {
  /// Two pistes of one name this far apart are different pistes.
  static const sameResortM = 12000.0;

  final Directory dir;
  RatingsService(this.dir);

  final Map<String, List<PisteRating>> _byKey = {};
  Future<void>? _loading;

  /// Changes with every edit: something to key a cache on.
  int revision = 0;

  File get _file => File(p.join(dir.path, 'piste_ratings.json'));

  bool get isEmpty => _byKey.isEmpty;

  /// Every rating, best first, then newest first.
  List<PisteRating> get all => [for (final l in _byKey.values) ...l]
    ..sort((a, b) => b.stars != a.stars ? b.stars.compareTo(a.stars) : b.at.compareTo(a.at));

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      if (!_file.existsSync()) return;
      final j = jsonDecode(await _file.readAsString());
      final list = j is Map ? j['ratings'] : null;
      if (list is! List) return;
      for (final e in list) {
        final r = PisteRating.fromJson(e);
        if (r == null) continue;
        final key = slopeNameKey(r.name);
        if (key.isNotEmpty) (_byKey[key] ??= []).add(r);
      }
      revision++;
      notifyListeners();
    } catch (_) {
      // A damaged file: start again rather than fail.
    }
  }

  static double _metres(double lat1, double lon1, double lat2, double lon2) {
    final dy = (lat2 - lat1) * 111320;
    final dx = (lon2 - lon1) * 111320 * math.cos(lat1 * math.pi / 180);
    return math.sqrt(dx * dx + dy * dy);
  }

  PisteRating? _find(String name, double lat, double lon) {
    final list = _byKey[slopeNameKey(name)];
    if (list == null) return null;
    for (final r in list) {
      if (_metres(lat, lon, r.lat, r.lon) <= sameResortM) return r;
    }
    return null;
  }

  /// Stars given to the piste of this name near this place; null if unrated.
  int? starsFor(String? name, double lat, double lon) {
    if (name == null || name.isEmpty || _byKey.isEmpty) return null;
    return _find(name, lat, lon)?.stars;
  }

  /// Rate it [stars] (1..5); 0 takes the rating away.
  Future<void> rate(String name, double lat, double lon, int stars) async {
    final key = slopeNameKey(name);
    if (key.isEmpty) return;
    final old = _find(name, lat, lon);
    final list = _byKey[key] ??= [];
    if (old != null) list.remove(old);
    if (stars >= 1) {
      list.add(PisteRating(
          name: name, stars: stars.clamp(1, 5), lat: lat, lon: lon, at: DateTime.now().millisecondsSinceEpoch));
    }
    if (list.isEmpty) _byKey.remove(key);
    revision++;
    notifyListeners();
    try {
      final tmp = File('${_file.path}.tmp');
      await tmp.writeAsString(jsonEncode({
        'v': 1,
        'ratings': [for (final l in _byKey.values) for (final r in l) r.toJson()],
      }));
      await tmp.rename(_file.path);
    } catch (_) {
      // Kept in memory; written with the next change.
    }
  }
}

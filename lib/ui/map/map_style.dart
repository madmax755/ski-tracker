import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/pistes.dart';
import '../theme.dart';

/// How the map is drawn. The pistes, lifts, track and friends are always
/// ours; the style decides how far the raster base map steps back.
enum MapStyle {
  /// Near-black base with relief: matches the app, easy on the eyes on a lift.
  night('Night', Icons.dark_mode_outlined),

  /// White base like a printed piste map: the one to read in full sun.
  snow('Snow', Icons.wb_sunny_outlined),

  /// The base map as its server draws it.
  classic('Classic', Icons.map_outlined);

  final String label;
  final IconData icon;
  const MapStyle(this.label, this.icon);

  MapPalette get palette => switch (this) {
        MapStyle.night => MapPalette.night,
        MapStyle.snow => MapPalette.snow,
        MapStyle.classic => MapPalette.classic,
      };
}

/// Colours of one [MapStyle].
class MapPalette {
  /// Shown where no tile is stored.
  final Color background;

  /// Colour matrix applied to the base raster tiles (null: as served).
  final List<double>? baseFilter;

  /// Opacity of the relief shading layer.
  final double reliefOpacity;
  final bool dark;

  final Color novice, easy, intermediate, advanced, expert, unknown;

  /// Outline that separates a piste from whatever is underneath.
  final Color pisteCasing;

  /// Black pistes get a light outline instead so they read on a dark base.
  final Color advancedCasing;
  final Color lift, liftCasing;
  final Color labelHalo;

  /// Name colour of a black piste.
  final Color advancedLabel;
  final Color liftLabel;

  /// Outline of my own track, and what older runs fade towards.
  final Color trackCasing;
  final Color trackFade;

  const MapPalette({
    required this.background,
    required this.baseFilter,
    required this.reliefOpacity,
    required this.dark,
    required this.novice,
    required this.easy,
    required this.intermediate,
    required this.advanced,
    required this.expert,
    required this.unknown,
    required this.pisteCasing,
    required this.advancedCasing,
    required this.lift,
    required this.liftCasing,
    required this.labelHalo,
    required this.advancedLabel,
    required this.liftLabel,
    required this.trackCasing,
    required this.trackFade,
  });

  /// Piste colour in the European convention, by [difficultyRank].
  Color pisteOfRank(int rank) => switch (rank) {
        1 => novice,
        2 => easy,
        3 => intermediate,
        4 => advanced,
        5 => expert,
        _ => unknown,
      };

  Color piste(Difficulty? difficulty) => pisteOfRank(difficultyRank(difficulty));

  Color pisteLabel(Difficulty? difficulty) => difficulty == Difficulty.advanced ? advancedLabel : piste(difficulty);

  static final night = MapPalette(
    background: const Color(0xFF0C1014),
    baseFilter: _nightFilter,
    reliefOpacity: 1,
    dark: true,
    // The app's own difficulty colours (ui/theme.dart) on the dark base.
    novice: difficultyColor(Difficulty.novice),
    easy: difficultyColor(Difficulty.easy),
    intermediate: difficultyColor(Difficulty.intermediate),
    advanced: const Color(0xFF05070A),
    expert: difficultyColor(Difficulty.expert),
    unknown: const Color(0xFF8E99A6),
    pisteCasing: const Color(0xD9000000),
    advancedCasing: const Color(0xFFE8E8E8),
    lift: const Color(0xFFDCE3EA),
    liftCasing: const Color(0xE6000000),
    labelHalo: const Color(0xF2080B0E),
    advancedLabel: const Color(0xFFE8E8E8),
    liftLabel: const Color(0xFFDCE3EA),
    trackCasing: const Color(0xFFFFFFFF),
    trackFade: const Color(0xFF39424C),
  );

  static final snow = MapPalette(
    background: const Color(0xFFF3F5F7),
    baseFilter: _snowFilter,
    reliefOpacity: 0.85,
    dark: false,
    // Deeper than the dark-UI colours: these sit on white in sunlight.
    novice: const Color(0xFF0E9F4A),
    easy: const Color(0xFF1668E3),
    intermediate: const Color(0xFFE02B20),
    advanced: const Color(0xFF101214),
    expert: const Color(0xFFE08600),
    unknown: const Color(0xFF6B7682),
    pisteCasing: const Color(0xF2FFFFFF),
    advancedCasing: const Color(0xF2FFFFFF),
    lift: const Color(0xFF1A1F24),
    liftCasing: const Color(0xF2FFFFFF),
    labelHalo: const Color(0xF2FFFFFF),
    advancedLabel: const Color(0xFF101214),
    liftLabel: const Color(0xFF1A1F24),
    trackCasing: const Color(0xFF0A0C0E),
    trackFade: const Color(0xFFB9C2CB),
  );

  static const classic = MapPalette(
    background: Color(0xFFE9E6E0),
    baseFilter: null,
    reliefOpacity: 0.7,
    dark: false,
    novice: Color(0xFF0E9F4A),
    easy: Color(0xFF1668E3),
    intermediate: Color(0xFFE02B20),
    advanced: Color(0xFF101214),
    expert: Color(0xFFE08600),
    unknown: Color(0xFF6B7682),
    pisteCasing: Color(0xF2FFFFFF),
    advancedCasing: Color(0xF2FFFFFF),
    lift: Color(0xFF1A1F24),
    liftCasing: Color(0xF2FFFFFF),
    labelHalo: Color(0xF2FFFFFF),
    advancedLabel: Color(0xFF101214),
    liftLabel: Color(0xFF1A1F24),
    trackCasing: Color(0xFF0A0C0E),
    trackFade: Color(0xFFB9C2CB),
  );
}

// Colour matrices are 4 rows (R, G, B, A) of 5: four weights and an offset
// on the 0..255 scale. Built from named steps so the tuning stays readable.

const _lr = 0.2126, _lg = 0.7152, _lb = 0.0722;

/// [a] after [b].
List<double> _then(List<double> b, List<double> a) {
  final out = List<double>.filled(20, 0);
  for (int r = 0; r < 4; r++) {
    for (int c = 0; c < 5; c++) {
      double v = c == 4 ? a[r * 5 + 4] : 0;
      for (int k = 0; k < 4; k++) {
        v += a[r * 5 + k] * b[k * 5 + c];
      }
      out[r * 5 + c] = v;
    }
  }
  return out;
}

List<double> _chain(List<List<double>> steps) => steps.reduce(_then);

List<double> _saturation(double s) => [
      _lr + (1 - _lr) * s, _lg * (1 - s), _lb * (1 - s), 0, 0, //
      _lr * (1 - s), _lg + (1 - _lg) * s, _lb * (1 - s), 0, 0, //
      _lr * (1 - s), _lg * (1 - s), _lb + (1 - _lb) * s, 0, 0, //
      0, 0, 0, 1, 0, //
    ];

/// Lightness inverted, hue kept: a plain inversion followed by a half-turn of
/// the hue circle (forest stays green, water stays blue).
const List<double> _invertLightness = [
  1 - 2 * _lr, -2 * _lg, -2 * _lb, 0, 255, //
  -2 * _lr, 1 - 2 * _lg, -2 * _lb, 0, 255, //
  -2 * _lr, -2 * _lg, 1 - 2 * _lb, 0, 255, //
  0, 0, 0, 1, 0, //
];

List<double> _levels(double gain, double offset, {double r = 1, double g = 1, double b = 1}) => [
      gain * r, 0, 0, 0, offset * r, //
      0, gain * g, 0, 0, offset * g, //
      0, 0, gain * b, 0, offset * b, //
      0, 0, 0, 1, 0, //
    ];

/// Night: lightness inverted, most colour taken out, squeezed into the bottom
/// of the range with a cool cast so the base sits just above the app's black.
final List<double> _nightFilter = _chain([
  _saturation(0.55),
  _invertLightness,
  _levels(0.40, 30, r: 0.88, g: 1.0, b: 1.17),
]);

/// Snow: nearly grey and lifted towards white, so open land reads as snow and
/// only forest, water and labels keep a hint of themselves.
final List<double> _snowFilter = _chain([
  _saturation(0.30),
  _levels(0.78, 58, r: 0.985, g: 1.0, b: 1.02),
]);

/// The map's own preferences and memory (style, last camera, last position).
/// Kept apart from the app settings so the map can evolve on its own.
class MapPrefs extends ChangeNotifier {
  MapPrefs._();
  static final MapPrefs instance = MapPrefs._();

  SharedPreferences? _prefs;
  Future<void>? _loading;

  MapStyle style = MapStyle.night;
  bool legendOpen = false;

  /// "Use saved maps only": nothing is downloaded while browsing the map
  /// (roaming, a small data plan). Applied to the tile store by the map.
  bool savedMapsOnly = false;

  /// Where the map was last looking.
  LatLng? lastCenter;
  double? lastZoom;

  /// My last known position.
  LatLng? lastFix;

  /// True once storage has been read (or found missing).
  bool get loaded => _loaded;
  bool _loaded = false;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final p = await SharedPreferences.getInstance();
      _prefs = p;
      style = MapStyle.values.asNameMap()[p.getString('map.style')] ?? MapStyle.night;
      legendOpen = p.getBool('map.legendOpen') ?? false;
      savedMapsOnly = p.getBool('map.savedOnly') ?? false;
      lastCenter = _latLng(p.getDouble('map.lat'), p.getDouble('map.lon'));
      lastZoom = p.getDouble('map.zoom');
      lastFix = _latLng(p.getDouble('map.fixLat'), p.getDouble('map.fixLon'));
    } catch (_) {
      // No storage (tests without the plugin): defaults, kept in memory.
    }
    _loaded = true;
    notifyListeners();
  }

  /// Forget everything in memory and read again (tests).
  @visibleForTesting
  Future<void> reset() {
    _prefs = null;
    _loaded = false;
    _loading = null;
    style = MapStyle.night;
    legendOpen = false;
    savedMapsOnly = false;
    lastCenter = lastFix = null;
    lastZoom = null;
    return load();
  }

  static LatLng? _latLng(double? lat, double? lon) =>
      lat == null || lon == null || lat.abs() > 90 || lon.abs() > 180 ? null : LatLng(lat, lon);

  void setStyle(MapStyle s) {
    if (s == style) return;
    style = s;
    _prefs?.setString('map.style', s.name);
    notifyListeners();
  }

  void setLegendOpen(bool v) {
    if (v == legendOpen) return;
    legendOpen = v;
    _prefs?.setBool('map.legendOpen', v);
    notifyListeners();
  }

  void setSavedMapsOnly(bool v) {
    if (v == savedMapsOnly) return;
    savedMapsOnly = v;
    _prefs?.setBool('map.savedOnly', v);
    notifyListeners();
  }

  /// Remember the camera in memory (called on every frame of a pan).
  void rememberCamera(LatLng center, double zoom) {
    lastCenter = center;
    lastZoom = zoom;
  }

  /// Remember my position; written to storage at most every few seconds, or
  /// every few minutes with [background] (the map is not on screen: where it
  /// opens next time does not need to be exact, and storage is left alone).
  void rememberFix(LatLng fix, {bool background = false}) {
    lastFix = fix;
    final now = DateTime.now();
    if (now.difference(_lastWrite).inSeconds >= (background ? 300 : 10)) persist();
  }

  DateTime _lastWrite = DateTime.fromMillisecondsSinceEpoch(0);

  /// Write camera and position to storage (end of a gesture, leaving the map).
  void persist() {
    final p = _prefs;
    if (p == null) return;
    _lastWrite = DateTime.now();
    final c = lastCenter, f = lastFix;
    if (c != null) {
      p.setDouble('map.lat', c.latitude);
      p.setDouble('map.lon', c.longitude);
      p.setDouble('map.zoom', lastZoom ?? 13);
    }
    if (f != null) {
      p.setDouble('map.fixLat', f.latitude);
      p.setDouble('map.fixLon', f.longitude);
    }
  }
}

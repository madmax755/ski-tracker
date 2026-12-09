/// The lines of the piste map: pistes and lifts, as OpenStreetMap has them
/// (pure Dart).
library;

/// How hard a piste is (`piste:difficulty`), easiest first. A piste the map
/// gives no difficulty for has none: null wherever one is asked for.
enum Difficulty {
  novice(1, 'green'),
  easy(2, 'blue'),
  intermediate(3, 'red'),
  advanced(4, 'black'),
  expert(5, 'expert'),
  freeride(5, 'freeride'),
  extreme(5, 'expert');

  /// 1 (green) to 5 (expert and off-piste): what is harder than what.
  final int rank;

  /// The colour as people say it in the Alps: "blue", "black".
  final String colourWord;

  const Difficulty(this.rank, this.colourWord);

  /// The value of a `piste:difficulty` tag; null for none or one not known.
  static Difficulty? parse(Object? osm) => switch (osm) {
        'novice' => novice,
        'easy' => easy,
        'intermediate' => intermediate,
        'advanced' => advanced,
        'expert' => expert,
        'freeride' => freeride,
        'extreme' => extreme,
        _ => null,
      };

  /// The tag value [parse] reads.
  String get osm => name;

  bool get isBlack => this == advanced;
}

/// 0 for a piste of no known difficulty, else its [Difficulty.rank].
int difficultyRank(Difficulty? d) => d?.rank ?? 0;

/// The harder of two; one that is known over one that is not.
Difficulty? harderOf(Difficulty? a, Difficulty? b) => difficultyRank(b) > difficultyRank(a) ? b : a;

/// How a lift carries people, for drawing and wording.
enum LiftClass { cabin, chair, surface }

/// What kind of lift a line is (`aerialway`, or a funicular railway).
enum LiftType {
  cableCar('cable_car', LiftClass.cabin, 'Cable car'),
  gondola('gondola', LiftClass.cabin, 'Gondola'),
  mixedLift('mixed_lift', LiftClass.cabin, 'Gondola / chairlift'),
  funicular('funicular', LiftClass.cabin, 'Funicular'),
  chairLift('chair_lift', LiftClass.chair, 'Chairlift'),
  dragLift('drag_lift', LiftClass.surface, 'Drag lift'),
  tBar('t-bar', LiftClass.surface, 'Drag lift'),
  jBar('j-bar', LiftClass.surface, 'Drag lift'),
  platter('platter', LiftClass.surface, 'Drag lift'),
  ropeTow('rope_tow', LiftClass.surface, 'Rope tow'),
  magicCarpet('magic_carpet', LiftClass.surface, 'Magic carpet'),

  /// A lift in a stored map whose kind this version has no word for.
  other('', LiftClass.surface, 'Lift');

  /// The tag value in OpenStreetMap.
  final String osm;
  final LiftClass liftClass;

  /// In plain language: "Chairlift".
  final String label;

  const LiftType(this.osm, this.liftClass, this.label);

  static final Map<String, LiftType> _byOsm = {
    for (final t in values)
      if (t != other) t.osm: t,
  };

  /// The lift an `aerialway` value names; null when it is not one people
  /// ride (a goods lift, a pylon, a station).
  static LiftType? parse(Object? aerialway) => _byOsm[aerialway];
}

enum MapWayKind { piste, lift }

/// A piste or lift line from OpenStreetMap.
sealed class MapWay {
  final int id;
  final String name;

  /// Flat list lat0, lon0, lat1, lon1, ...
  final List<double> coords;

  const MapWay({required this.id, required this.name, required this.coords});

  MapWayKind get kind;

  int get pointCount => coords.length ~/ 2;

  /// First and last point coincide.
  bool get isClosed =>
      coords.length >= 8 && coords[0] == coords[coords.length - 2] && coords[1] == coords[coords.length - 1];

  /// A closed piste way outlines the groomed surface instead of tracing a
  /// centre line (`area=yes` in OpenStreetMap): it is filled, not stroked.
  bool get isArea;

  /// The same line under another id or name, or through other points.
  MapWay copyWith({int? id, String? name, List<double>? coords});

  Map<String, dynamic> toJson() => {
        'id': id,
        'k': switch (this) { Piste() => 'p', Lift() => 'l' },
        'n': name,
        'd': switch (this) { Piste(:final difficulty) => difficulty?.osm ?? '', Lift(:final type) => type.osm },
        'c': coords,
      };

  static MapWay fromJson(Map<String, dynamic> j) {
    final id = (j['id'] as num).toInt();
    final name = j['n'] as String? ?? '';
    final coords = [for (final v in j['c'] as List) (v as num).toDouble()];
    return j['k'] == 'l'
        ? Lift(id: id, name: name, type: LiftType.parse(j['d']) ?? LiftType.other, coords: coords)
        : Piste(id: id, name: name, difficulty: Difficulty.parse(j['d']), coords: coords);
  }
}

final class Piste extends MapWay {
  /// Null when the map does not say.
  final Difficulty? difficulty;

  const Piste({required super.id, required super.name, required super.coords, this.difficulty});

  @override
  MapWayKind get kind => MapWayKind.piste;

  @override
  bool get isArea => isClosed;

  @override
  Piste copyWith({int? id, String? name, List<double>? coords}) =>
      Piste(id: id ?? this.id, name: name ?? this.name, coords: coords ?? this.coords, difficulty: difficulty);
}

final class Lift extends MapWay {
  final LiftType type;

  const Lift({required super.id, required super.name, required super.coords, required this.type});

  @override
  MapWayKind get kind => MapWayKind.lift;

  @override
  bool get isArea => false;

  @override
  Lift copyWith({int? id, String? name, List<double>? coords}) =>
      Lift(id: id ?? this.id, name: name ?? this.name, coords: coords ?? this.coords, type: type);
}

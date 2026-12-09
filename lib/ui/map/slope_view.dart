import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/geo.dart';
import '../../core/pistes.dart';
import '../../core/slope_status.dart';
import '../../services/ski_router.dart' show resortClockOverride, resortNow;
import '../../services/slope_status_service.dart';
import '../theme.dart';

/// How the map words and counts the open/closed board: per lift or piste at
/// this time of day, and per valley.

/// The time the map judges opening hours by. Tests set [override].
class SlopeClock {
  /// The router keeps the same clock ([resortNow]).
  @visibleForTesting
  static DateTime Function()? get override => resortClockOverride;
  @visibleForTesting
  static set override(DateTime Function()? f) => resortClockOverride = f;

  static DateTime now(SlopeStatusService status) => resortNow(status);

  /// Minutes past midnight at the resort.
  static int minutes(SlopeStatusService status) => resortMinutesNow(now(status));
}

int? clockMinutes(String? t) => t == null || t.length < 5 ? null : int.parse(t.substring(0, 2)) * 60 + int.parse(t.substring(3, 5));

/// Open and not shut for the day yet. Before its opening time it counts: the
/// day is still ahead of it.
bool openNow(SlopeStatus s, int now) {
  if (!s.isOpen) return false;
  final closes = clockMinutes(s.closes);
  return closes == null || now < closes;
}

/// Open, and inside its hours where they are known.
bool runningNow(SlopeStatus s, int now) {
  if (!s.isOpen) return false;
  final opens = clockMinutes(s.opens), closes = clockMinutes(s.closes);
  return (opens == null || now >= opens) && (closes == null || now < closes);
}

/// Minutes left while it is running now and its closing time is known.
int? minutesToClose(SlopeStatus s, int now) {
  if (!s.isOpen) return null;
  final opens = clockMinutes(s.opens), closes = clockMinutes(s.closes);
  if (closes == null || now >= closes || (opens != null && now < opens)) return null;
  return closes - now;
}

/// Under this many minutes a closing time is a warning, not a fact.
const int closingSoonMinutes = 45;

/// "25 min", "1 h 10".
String formatMinutesLeft(int m) => m < 60 ? '$m min' : '${m ~/ 60} h${m % 60 == 0 ? '' : ' ${(m % 60).toString().padLeft(2, '0')}'}';

/// What a card says of one lift or piste: a word in a badge, then the hours.
class SlopeWording {
  /// "OPEN", "CLOSED", "OPENS 09:10".
  final String badge;
  final Color color;

  /// "until 16:45", "today · usually 09:00–16:30".
  final String detail;

  /// Minutes until it closes, when that is soon.
  final int? closingIn;
  const SlopeWording(this.badge, this.color, this.detail, {this.closingIn});
}

SlopeWording slopeWording(SlopeStatus s, int now) {
  final opens = clockMinutes(s.opens), closes = clockMinutes(s.closes);
  final hours = s.opens != null && s.closes != null ? '${s.opens}–${s.closes}' : null;
  switch (s.state) {
    case SlopeState.open:
      if (closes != null && now >= closes) return SlopeWording('CLOSED', AppColors.stop, 'for the day since ${s.closes}');
      if (opens != null && now < opens) {
        return SlopeWording('OPENS ${s.opens}', AppColors.warning, s.closes == null ? 'today' : 'today, until ${s.closes}');
      }
      final groomed = s.groomed == true ? ' · groomed' : '';
      final left = minutesToClose(s, now);
      return SlopeWording('OPEN', AppColors.start, s.closes == null ? 'now$groomed' : 'until ${s.closes}$groomed',
          closingIn: left != null && left <= closingSoonMinutes ? left : null);
    case SlopeState.scheduled:
      if (s.opens != null && (opens! > now)) return SlopeWording('OPENS ${s.opens}', AppColors.warning, 'expected today');
      return SlopeWording('NOT YET', AppColors.warning, hours == null ? 'expected today' : 'expected today · $hours');
    case SlopeState.closed:
      return SlopeWording('CLOSED', AppColors.stop, hours == null ? 'today' : 'today · usually $hours');
    case SlopeState.offSeason:
      return const SlopeWording('CLOSED', AppColors.textDim, 'for the season');
  }
}

/// Valley names as the resorts write them.
String valleyName(String areaId) => switch (areaId) {
      'courchevel' => 'Courchevel',
      'meribel' => 'Méribel',
      'les-menuires' => 'Les Menuires',
      'val-thorens' => 'Val Thorens',
      _ => areaId,
    };

/// The valley a place belongs to, of those the board covers: the nearest.
SlopeArea? valleyAt(double lat, double lon) {
  if (!slopeStatusCovers(lat, lon)) return null;
  SlopeArea? best;
  double bestD = double.infinity;
  final k = math.cos(lat * math.pi / 180);
  for (final a in slopeAreas) {
    final dy = a.lat - lat, dx = (a.lon - lon) * k;
    final d = dx * dx + dy * dy;
    if (d < bestD) {
      bestD = d;
      best = a;
    }
  }
  return best;
}

/// A source's "POINTE DE LA MASSE" as a sign would print it.
String slopeDisplayName(String name) {
  if (name.toUpperCase() != name || name.toLowerCase() == name) return name;
  const small = {'de', 'du', 'des', 'la', 'le', 'les', 'et', 'à', 'au', 'aux'};
  final words = name.toLowerCase().split(' ');
  return [
    for (int i = 0; i < words.length; i++)
      i > 0 && small.contains(words[i])
          ? words[i]
          : words[i].splitMapJoin(RegExp(r"[-']"),
              onNonMatch: (w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1)),
  ].join(' ');
}

/// The source's lift type in a word, '' when it gives none.
String sourceLiftType(String detail) => switch (detail) {
      'gondola' || 'mixed_lift' => 'Gondola',
      'cable_car' => 'Cable car',
      'funitel' => 'Funitel',
      'funicular' => 'Funicular',
      'chairlift' || 'detachable_chairlift' || 'chair_lift' => 'Chairlift',
      'magic_carpet' => 'Magic carpet',
      'surface_lift' || 'drag_lift' || 'platter' || 't-bar' || 'j-bar' => 'Drag lift',
      'rope_tow' => 'Rope tow',
      _ => '',
    };

/// The piste colours the sources use, as the map's own difficulties.
Difficulty? sourceDifficulty(String detail) => switch (detail) {
      'novice' || 'green' => Difficulty.novice,
      'easy' || 'blue' => Difficulty.easy,
      'intermediate' || 'red' => Difficulty.intermediate,
      'advanced' || 'expert' || 'black' => Difficulty.advanced,
      _ => null,
    };

/// One valley's board at one minute of the day.
class ValleyBoard {
  final String areaId;
  final int now;
  final List<SlopeStatus> lifts, pistes;

  ValleyBoard._(this.areaId, this.now, this.lifts, this.pistes);

  factory ValleyBoard(SlopeBoard board, String areaId, int now) {
    final lifts = <SlopeStatus>[], pistes = <SlopeStatus>[];
    for (final e in board.entries) {
      if (e.area != areaId) continue;
      (e.isLift ? lifts : pistes).add(e);
    }
    return ValleyBoard._(areaId, now, lifts, pistes);
  }

  static ValleyBoard? _last;
  static SlopeBoard? _lastBoard;

  /// The same answer for the same board, valley and minute: the chip asks on
  /// every frame of a pan.
  static ValleyBoard of(SlopeBoard board, String areaId, int now) {
    final last = _last;
    if (last != null && identical(board, _lastBoard) && last.areaId == areaId && last.now == now) return last;
    _lastBoard = board;
    return _last = ValleyBoard(board, areaId, now);
  }

  bool get isEmpty => lifts.isEmpty && pistes.isEmpty;
  String get name => valleyName(areaId);

  int get liftsOpen => lifts.where((e) => openNow(e, now)).length;
  int get pistesOpen => pistes.where((e) => openNow(e, now)).length;

  /// Lifts running now, the first to close first.
  List<SlopeStatus> get liftsByClosing {
    final out = [for (final e in lifts) if (openNow(e, now)) e];
    out.sort((a, b) {
      final ca = clockMinutes(a.closes) ?? 24 * 60, cb = clockMinutes(b.closes) ?? 24 * 60;
      return ca != cb ? ca.compareTo(cb) : a.name.compareTo(b.name);
    });
    return out;
  }

  /// Lifts in season that are not running now: closed today, not open yet,
  /// or done for the day.
  List<SlopeStatus> get liftsNotRunning => [
        for (final e in lifts)
          if (!openNow(e, now) && e.state != SlopeState.offSeason) e,
      ]..sort((a, b) => a.name.compareTo(b.name));

  /// When the first lift expected today opens ("08:45"), if one is still to.
  String? get firstOpening {
    String? first;
    int best = 24 * 60;
    for (final e in lifts) {
      final at = clockMinutes(e.opens);
      if (at == null || at <= now || e.state == SlopeState.closed || e.state == SlopeState.offSeason) continue;
      if (at < best) {
        best = at;
        first = e.opens;
      }
    }
    return first;
  }

  int get liftsOffSeason =>lifts.where((e) => e.state == SlopeState.offSeason).length;

  /// Pistes open and in all, per colour (novice..advanced), where the sources
  /// give the colour.
  List<({Difficulty difficulty, int open, int total})> get pistesByColour => [
        for (final d in const [Difficulty.novice, Difficulty.easy, Difficulty.intermediate, Difficulty.advanced])
          (
            difficulty: d,
            open: pistes.where((e) => sourceDifficulty(e.detail) == d && openNow(e, now)).length,
            total: pistes.where((e) => sourceDifficulty(e.detail) == d).length,
          ),
      ];

  /// The entry for a name of the map, if the valley lists it.
  SlopeStatus? named(String name, {required bool lift}) {
    final key = slopeNameKey(name);
    if (key.isEmpty) return null;
    for (final e in lift ? lifts : pistes) {
      if (slopeNameKey(e.name) == key) return e;
    }
    return null;
  }
}

/// The map's own way that [status] is about: what to show when it is picked
/// from a list.
MapWay? wayFor(PisteIndex index, SlopeBoard board, SlopeStatus status) {
  final kind = status.isLift ? MapWayKind.lift : MapWayKind.piste;
  for (final w in index.ways) {
    if (w.kind != kind || w.name.isEmpty) continue;
    if (identical(board.forWay(w), status)) return w;
  }
  return null;
}

/// What the board says of a piste I rated: through the map's own way of that
/// name nearest to where I rated it, as a tap on it would.
SlopeStatus? statusForRating(PisteIndex? index, SlopeBoard board, String name, double lat, double lon) {
  if (board.isEmpty) return null;
  final key = slopeNameKey(name);
  if (index != null && key.isNotEmpty) {
    MapWay? best;
    double bestD = 3000 * 3000;
    final k = math.cos(lat * math.pi / 180);
    for (final w in index.ways) {
      if (w is! Piste || w.name.isEmpty || slopeNameKey(w.name) != key) continue;
      final mid = (w.pointCount ~/ 2) * 2;
      final dy = (w.coords[mid] - lat) * metresPerDegree, dx = (w.coords[mid + 1] - lon) * metresPerDegree * k;
      final d = dx * dx + dy * dy;
      if (d < bestD) {
        bestD = d;
        best = w;
      }
    }
    if (best != null) return board.forWay(best);
  }
  final area = valleyAt(lat, lon);
  return area == null ? null : ValleyBoard(board, area.id, 0).named(name, lift: false);
}

/// Length of a way along the ground, in metres (no heights in the data).
double wayLengthM(MapWay way) {
  double total = 0;
  final c = way.coords;
  for (int i = 2; i + 1 < c.length; i += 2) {
    final lat = (c[i] + c[i - 2]) / 2 * math.pi / 180;
    final dy = (c[i] - c[i - 2]) * metresPerDegree;
    final dx = (c[i + 1] - c[i - 1]) * metresPerDegree * math.cos(lat);
    total += math.sqrt(dx * dx + dy * dy);
  }
  return total;
}

/// One number on a map card: "LENGTH 2.7 mi", "AVG SLOPE 27%".
class MapFact {
  final String label, value;
  final String? unit;
  const MapFact(this.label, this.value, [this.unit]);

  @override
  String toString() => unit == null ? '$label $value' : unit == '%' ? '$label $value%' : '$label $value $unit';
}

/// The numbers of a tapped piste or lift: its length when there is one worth
/// giving, the vertical or climb when the relief knows it, and a piste's average
/// slope with both. Length first, so that a drop arriving late is added
/// after it and moves nothing.
List<MapFact> wayFacts({required bool lift, double? lengthM, double? verticalM}) {
  final length = lengthM != null && lengthM >= 100 ? lengthM : null;
  return [
    if (length != null) MapFact('Length', formatDistance(length), distanceUnit),
    if (verticalM != null) MapFact(lift ? 'Climb' : 'Vertical', formatMetres(verticalM), 'm'),
    if (!lift && verticalM != null && length != null) MapFact('Avg slope', '${(verticalM / length * 100).round()}', '%'),
  ];
}

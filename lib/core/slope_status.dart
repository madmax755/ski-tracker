/// Whether lifts and pistes are open, from more than one source (pure Dart).
///
/// Two sources are read for the Three Valleys: the open-piste JSON API and the
/// lift company's own opening pages. Neither is an official API: every parser
/// here takes whatever it is given and returns what it could read, never throws.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'pistes.dart';

enum SlopeState {
  open,

  /// Closed today (weather, wind, snow, a fault).
  closed,

  /// Not open yet, expected to open today.
  scheduled,

  /// Closed for the season, or not opened yet this season.
  offSeason,
}

enum SlopeSource { openPiste, resortPage }

/// What one source says about one lift or piste.
class SlopeStatus {
  final String name;
  final bool isLift;
  final SlopeState state;

  /// "09:05", local time of the resort; null when the source gives none.
  final String? opens;
  final String? closes;

  /// The area the source lists it under (see [slopeAreas]).
  final String area;

  /// The source's lift type or piste colour, lower case; '' if not given.
  final String detail;
  final bool? groomed;

  /// When the source last checked, ms since the epoch.
  final int checkedAt;
  final SlopeSource source;

  const SlopeStatus({
    required this.name,
    required this.isLift,
    required this.state,
    required this.area,
    required this.checkedAt,
    required this.source,
    this.opens,
    this.closes,
    this.detail = '',
    this.groomed,
  });

  bool get isOpen => state == SlopeState.open;

  SlopeStatus _with({SlopeState? state, String? opens, String? closes, String? detail, bool? groomed, int? checkedAt, SlopeSource? source}) =>
      SlopeStatus(
        name: name,
        isLift: isLift,
        state: state ?? this.state,
        area: area,
        checkedAt: checkedAt ?? this.checkedAt,
        source: source ?? this.source,
        opens: opens ?? this.opens,
        closes: closes ?? this.closes,
        detail: detail ?? this.detail,
        groomed: groomed ?? this.groomed,
      );

  Map<String, dynamic> toJson() => {
        'n': name,
        'l': isLift,
        's': state.name,
        'a': area,
        't': checkedAt,
        'src': source.name,
        if (opens != null) 'o': opens,
        if (closes != null) 'c': closes,
        if (detail.isNotEmpty) 'd': detail,
        if (groomed != null) 'g': groomed,
      };

  static SlopeStatus? fromJson(Object? j) {
    if (j is! Map) return null;
    final name = j['n'], state = j['s'], area = j['a'], t = j['t'];
    if (name is! String || state is! String || area is! String || t is! num) return null;
    final s = SlopeState.values.where((v) => v.name == state).firstOrNull;
    if (s == null) return null;
    return SlopeStatus(
      name: name,
      isLift: j['l'] == true,
      state: s,
      area: area,
      checkedAt: t.toInt(),
      source: j['src'] == SlopeSource.resortPage.name ? SlopeSource.resortPage : SlopeSource.openPiste,
      opens: j['o'] is String ? j['o'] as String : null,
      closes: j['c'] is String ? j['c'] as String : null,
      detail: j['d'] is String ? j['d'] as String : '',
      groomed: j['g'] is bool ? j['g'] as bool : null,
    );
  }
}

/// A part of the ski area a source reports on, and roughly where it is (used
/// to tell apart two lifts of the same name in different valleys).
class SlopeArea {
  final String id;
  final double lat, lon;

  /// Slug of the open-piste resort(s) and of the resort page that cover it.
  final List<String> openPiste;
  final String? page;
  const SlopeArea(this.id, this.lat, this.lon, {this.openPiste = const [], this.page});
}

/// The Three Valleys, as the two sources divide them: one resort page per
/// valley (the pages of Brides, Saint-Martin and Orelle repeat their valley's).
const List<SlopeArea> slopeAreas = [
  SlopeArea('courchevel', 45.415, 6.634, openPiste: ['courchevel', 'la-tania'], page: 'courchevel'),
  SlopeArea('meribel', 45.385, 6.573, openPiste: ['meribel-alpina', 'meribel-mottaret'], page: 'meribel'),
  SlopeArea('les-menuires', 45.335, 6.530, openPiste: ['les-menuires', 'saint-martin-de-belleville'], page: 'les-menuires'),
  SlopeArea('val-thorens', 45.285, 6.582, openPiste: ['val-thorens', 'orelle'], page: 'val-thorens'),
];

/// Is this place in the ski area the sources cover (with a margin)?
bool slopeStatusCovers(double lat, double lon) => lat > 45.17 && lat < 45.50 && lon > 6.42 && lon < 6.75;

const _accents = {
  'à': 'a', 'â': 'a', 'ä': 'a', 'á': 'a', 'ç': 'c', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', //
  'î': 'i', 'ï': 'i', 'í': 'i', 'ô': 'o', 'ö': 'o', 'ó': 'o', 'ù': 'u', 'û': 'u', 'ü': 'u', 'ú': 'u', 'ÿ': 'y', 'ñ': 'n', 'œ': 'oe',
};

const _dropWords = {
  // Articles and joins.
  'de', 'du', 'des', 'la', 'le', 'les', 'l', 'd', 'a', 'au', 'aux', 'et',
  // What kind of thing it is: the map already knows.
  'telesiege', 'telecabine', 'teleski', 'telepherique', 'funitel', 'tapis', 'tsd', 'ts', 'tc', 'tk', 'tph', 'tsf', 'tcd', 'piste',
};

const _expand = {'bd': 'boulevard', 'blvd': 'boulevard', 'st': 'saint', 'ste': 'sainte', 'n': '', 'no': '', 'fred': 'frederic'};

/// A name reduced to what two spellings of it have in common: "Bd de la Tête"
/// and "Boulevard Tête", "TSD BECCA" and "Becca", "Sources." and "Sources".
String slopeNameKey(String name) {
  final b = StringBuffer();
  for (final r in name.toLowerCase().runes) {
    final ch = String.fromCharCode(r);
    final plain = _accents[ch] ?? ch;
    for (final u in plain.codeUnits) {
      final alnum = (u >= 0x30 && u <= 0x39) || (u >= 0x61 && u <= 0x7a);
      b.writeCharCode(alnum ? u : 0x20);
    }
  }
  final words = <String>[];
  for (var w in b.toString().split(' ')) {
    if (w.isEmpty) continue;
    w = _expand[w] ?? w;
    if (w.isEmpty || _dropWords.contains(w)) continue;
    words.add(w);
  }
  return words.join(' ');
}

/// "Mauduit 2" -> "mauduit", "Bettex Haut" -> "bettex": a section of
/// something the other side names once.
String _baseKey(String key) {
  final cut = key.lastIndexOf(' ');
  if (cut <= 0) return key;
  final last = key.substring(cut + 1);
  return int.tryParse(last) != null || last == 'haut' || last == 'bas' ? key.substring(0, cut) : key;
}

final _clock = RegExp(r'^([01]?\d|2[0-3])[:hH]([0-5]\d)$');

String? _time(Object? v) {
  if (v is! String) return null;
  final m = _clock.firstMatch(v.trim());
  if (m == null) return null;
  return '${m.group(1)!.padLeft(2, '0')}:${m.group(2)}';
}

SlopeState? _openPisteState(Object? v) => switch (v) {
      'open' => SlopeState.open,
      'closed' => SlopeState.closed,
      'on_hold' => SlopeState.closed,
      'scheduled' => SlopeState.scheduled,
      'out_of_period' => SlopeState.offSeason,
      _ => null,
    };

/// One resort of the open-piste API (`/resorts/:slug`). [fetchedAt] bounds the
/// source's own "last checked" time, which is otherwise believed.
List<SlopeStatus> parseOpenPiste(String body, String area, int fetchedAt) {
  final out = <SlopeStatus>[];
  try {
    final j = jsonDecode(body);
    if (j is! Map) return out;
    int checked(Object? v) {
      final t = v is String ? DateTime.tryParse(v)?.millisecondsSinceEpoch : null;
      return t == null ? fetchedAt : math.min(t, fetchedAt);
    }

    final liftsAt = checked(j['lifts_updated_at']), pistesAt = checked(j['pistes_updated_at']);
    void read(Object? list, bool lift) {
      if (list is! List) return;
      for (final e in list) {
        if (e is! Map) continue;
        final name = e['name'];
        final state = _openPisteState(e['status']);
        if (name is! String || name.trim().isEmpty || state == null) continue;
        if (!lift && e['activity_type'] != 'downhill') continue;
        final detail = lift ? e['lift_type'] : e['difficulty'];
        out.add(SlopeStatus(
          name: name.trim(),
          isLift: lift,
          state: state,
          area: area,
          checkedAt: lift ? liftsAt : pistesAt,
          source: SlopeSource.openPiste,
          opens: _time(e['opening_time']),
          closes: _time(e['closing_time']),
          detail: detail is String && detail != 'unknown' ? detail : '',
          groomed: switch (e['grooming']) { 'groomed' => true, 'not_groomed' => false, _ => null },
        ));
      }
    }

    read(j['lifts'], true);
    read(j['pistes'], false);
  } catch (_) {
    // Not the JSON we know: nothing from this source this time.
  }
  return out;
}

final _section = RegExp(r'prl__state-table-action-name">(.*?)</span>', dotAll: true);
final _item = RegExp(r'prl__state-track-item">(.*?)</div>', dotAll: true);
final _itemName = RegExp(r'prl__state-track-label-container">\s*<span>(.*?)</span>', dotAll: true);
final _itemTimes = RegExp(r'prl__state-track-label-schedule">\s*([0-2]?\d[:h][0-5]\d)\s+([0-2]?\d[:h][0-5]\d)');
final _itemTag = RegExp(r'class="tag tag--([a-z]+)"');
final _tags = RegExp(r'<[^>]*>');
final _svg = RegExp(r'<svg.*?</svg>', dotAll: true);

String _text(String html) => html
    .replaceAll(_tags, ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&#039;', "'")
    .replaceAll('&#39;', "'")
    .replaceAll('&apos;', "'")
    .replaceAll('&quot;', '"')
    .replaceAll('&nbsp;', ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// One resort's "lifts and trails opening" page of les3vallees.com (the
/// English one). Lifts and alpine pistes only; the colour of the tag is the
/// state, so the wording can change without breaking this.
List<SlopeStatus> parseResortPage(String html, String area, int fetchedAt) {
  final out = <SlopeStatus>[];
  try {
    final page = html.replaceAll(_svg, '');
    final sections = _section.allMatches(page).toList();
    for (int i = 0; i < sections.length; i++) {
      final title = _text(sections[i].group(1)!).toLowerCase();
      final bool lift;
      if (title.contains('lift') || title.contains('remont')) {
        lift = true;
      } else if (title.contains('alpin')) {
        lift = false;
      } else {
        continue; // sledges, walks, fun zones
      }
      final end = i + 1 < sections.length ? sections[i + 1].start : page.length;
      final body = page.substring(sections[i].end, end);
      for (final m in _item.allMatches(body)) {
        final chunk = m.group(0)!;
        final nameMatch = _itemName.firstMatch(chunk);
        final tag = _itemTag.firstMatch(chunk)?.group(1);
        if (nameMatch == null || tag == null) continue;
        final name = _text(nameMatch.group(1)!);
        final state = switch (tag) {
          'success' => SlopeState.open,
          'error' => SlopeState.closed,
          'warning' => SlopeState.scheduled,
          'disabled' => SlopeState.offSeason,
          _ => null,
        };
        if (name.isEmpty || state == null) continue;
        final times = _itemTimes.firstMatch(chunk);
        out.add(SlopeStatus(
          name: name,
          isLift: lift,
          state: state,
          area: area,
          checkedAt: fetchedAt,
          source: SlopeSource.resortPage,
          opens: _time(times?.group(1)),
          closes: _time(times?.group(2)),
        ));
      }
    }
  } catch (_) {
    // A page we cannot read: nothing from this source this time.
  }
  return out;
}

/// Two reports checked this close together count as equally fresh; the
/// resort's own page then wins.
const int _sameMomentMs = 10 * 60 * 1000;

/// One answer per lift and piste from everything the sources said.
///
/// The state comes from whichever source checked last, the resort's own page
/// on a tie. Hours, lift type, piste colour and grooming are filled in from
/// the other source where the winner has none. Two things of one name in one
/// area (a chairlift and a magic carpet both called Reberty) stay apart as
/// long as a source tells them apart by type.
List<SlopeStatus> mergeSlopeStatus(Iterable<SlopeStatus> reports) {
  final groups = <String, List<SlopeStatus>>{};
  for (final r in reports) {
    final key = slopeNameKey(r.name);
    if (key.isEmpty) continue;
    (groups['${r.area}|${r.isLift ? 'l' : 'p'}|$key'] ??= []).add(r);
  }
  final out = <SlopeStatus>[];
  for (final g in groups.values) {
    final typed = [for (final r in g) if (r.source == SlopeSource.openPiste) r];
    final page = [for (final r in g) if (r.source == SlopeSource.resortPage) r];
    if (typed.isEmpty) {
      // Only the page knows it. Several of one name cannot be told apart:
      // keep one if they agree, else say nothing rather than guess.
      if (page.map((r) => r.state).toSet().length == 1) out.add(page.first);
      continue;
    }
    if (page.isEmpty) {
      out.addAll(typed);
      continue;
    }
    SlopeStatus settle(SlopeStatus a, SlopeStatus b) {
      final pageWins = b.checkedAt + _sameMomentMs >= a.checkedAt;
      return pageWins
          ? a._with(
              state: b.state,
              opens: b.opens ?? a.opens,
              closes: b.closes ?? a.closes,
              checkedAt: b.checkedAt,
              source: SlopeSource.resortPage,
            )
          : a._with(opens: a.opens ?? b.opens, closes: a.closes ?? b.closes);
    }

    if (typed.length == 1 && page.length == 1) {
      out.add(settle(typed.first, page.first));
      continue;
    }
    // Several of one name. The page does not say which is which, so pair
    // each typed report with a page entry that says the same of it.
    final left = [...page];
    final unpaired = <SlopeStatus>[];
    for (final a in typed) {
      final k = left.indexWhere((b) => b.state == a.state);
      if (k < 0) {
        unpaired.add(a);
      } else {
        out.add(settle(a, left.removeAt(k)));
      }
    }
    if (unpaired.length == 1 && left.length == 1) {
      // One of each is left over: they are the same thing, seen differently.
      out.add(settle(unpaired.first, left.first));
    } else if (unpaired.isEmpty) {
      // The page lists more than the other source knows: things of their own.
      out.addAll(left);
    } else if (left.isNotEmpty && left.map((b) => b.state).toSet().length == 1) {
      for (final a in unpaired) {
        out.add(settle(a, left.first));
      }
    } else {
      out.addAll(unpaired);
    }
  }
  return out;
}

String _liftKind(String detail) => switch (detail) {
      'magic_carpet' => 'carpet',
      'surface_lift' || 'drag_lift' || 'platter' || 't-bar' || 'j-bar' || 'rope_tow' || 'zip_line' => 'surface',
      'chairlift' || 'detachable_chairlift' || 'chair_lift' => 'chair',
      'gondola' || 'mixed_lift' || 'cable_car' || 'funicular' || 'funitel' => 'cabin',
      _ => '',
    };

String _colour(String detail) => switch (detail) {
      'novice' || 'green' => 'green',
      'easy' || 'blue' => 'blue',
      'intermediate' || 'red' => 'red',
      'advanced' || 'expert' || 'black' => 'black',
      _ => '',
    };

/// The merged statuses, looked up by the map's own lifts and pistes.
class SlopeBoard {
  final List<SlopeStatus> entries;

  /// When the freshest entry was checked; 0 with none.
  final int checkedAt;
  final Map<String, List<SlopeStatus>> _byKey = {};
  final Map<String, List<SlopeStatus>> _byBase = {};
  final Map<int, SlopeStatus?> _ways = {};

  SlopeBoard(this.entries) : checkedAt = entries.fold(0, (m, e) => math.max(m, e.checkedAt)) {
    for (final e in entries) {
      final key = slopeNameKey(e.name);
      final kind = e.isLift ? 'l' : 'p';
      (_byKey['$kind|$key'] ??= []).add(e);
      final base = _baseKey(key);
      if (base != key) (_byBase['$kind|$base'] ??= []).add(e);
    }
  }

  static final SlopeBoard empty = SlopeBoard(const []);

  bool get isEmpty => entries.isEmpty;

  int get liftsOpen => entries.where((e) => e.isLift && e.isOpen).length;
  int get liftsInSeason => entries.where((e) => e.isLift && e.state != SlopeState.offSeason).length;
  int get pistesOpen => entries.where((e) => !e.isLift && e.isOpen).length;
  int get pistesInSeason => entries.where((e) => !e.isLift && e.state != SlopeState.offSeason).length;

  /// What is known about this way of the map; null when nothing is, which is
  /// never to be read as "closed".
  SlopeStatus? forWay(MapWay way) {
    if (entries.isEmpty || way.name.isEmpty) return null;
    return _ways.putIfAbsent(way.id, () => _find(way));
  }

  SlopeStatus? _find(MapWay way) {
    final mid = (way.pointCount ~/ 2) * 2;
    final lat = way.coords[mid], lon = way.coords[mid + 1];
    if (!slopeStatusCovers(lat, lon)) return null;
    final lift = way.kind == MapWayKind.lift;
    final kind = lift ? 'l' : 'p';
    final key = slopeNameKey(way.name);
    if (key.isEmpty) return null;
    var found = _byKey['$kind|$key'];
    if (found == null) {
      // "Mauduit" on the map, "Mauduit 1..3" in the report: fine if they agree.
      final parts = _byBase['$kind|$key'];
      if (parts != null && parts.map((e) => e.state).toSet().length == 1) found = [parts.first];
    }
    // And the other way round: "Plateau 1" on the map, "Plateau" in the report.
    if (found == null && _baseKey(key) != key) found = _byKey['$kind|${_baseKey(key)}'];
    if (found == null || found.isEmpty) return null;
    // The nearest area that lists the name, if it is near at all.
    String? area;
    double best = 14000;
    for (final a in slopeAreas) {
      if (!found.any((e) => e.area == a.id)) continue;
      final d = _metres(lat, lon, a.lat, a.lon);
      if (d < best) {
        best = d;
        area = a.id;
      }
    }
    if (area == null) return null;
    final here = [for (final e in found) if (e.area == area) e];
    if (here.length == 1) return here.first;
    // Same name twice in one area: tell them apart by what they are.
    final want = switch (way) {
      Lift(:final type) => _liftKind(type.osm),
      Piste(:final difficulty) => _colour(difficulty?.osm ?? ''),
    };
    String kindOf(SlopeStatus e) => lift ? _liftKind(e.detail) : _colour(e.detail);
    final same = [for (final e in here) if (want.isNotEmpty && kindOf(e) == want) e];
    if (same.length == 1) return same.first;
    // None of that kind: it is the one whose kind the sources did not give.
    final untyped = [for (final e in here) if (kindOf(e).isEmpty) e];
    if (same.isEmpty && untyped.length == 1) return untyped.first;
    final pool = same.isEmpty ? here : same;
    return pool.map((e) => e.state).toSet().length == 1 ? pool.first : null;
  }

  static double _metres(double lat1, double lon1, double lat2, double lon2) {
    final dy = (lat2 - lat1) * 111320;
    final dx = (lon2 - lon1) * 111320 * math.cos(lat1 * math.pi / 180);
    return math.sqrt(dx * dx + dy * dy);
  }
}

/// Minutes past midnight in the French Alps at [utcOrLocal]: the hours the
/// sources give are the resort's, whatever the phone's own time zone.
int resortMinutesNow(DateTime utcOrLocal) {
  final u = utcOrLocal.toUtc();
  // Summer time from the last Sunday of March to the last of October, 01:00 UTC.
  DateTime lastSunday(int month) {
    final d = DateTime.utc(u.year, month + 1, 0, 1);
    return d.subtract(Duration(days: d.weekday % 7));
  }

  final summer = !u.isBefore(lastSunday(3)) && u.isBefore(lastSunday(10));
  final t = u.add(Duration(hours: summer ? 2 : 1));
  return t.hour * 60 + t.minute;
}

/// "Open · closes 16:25", "Closed today", "Opens 09:10": one line for a card.
/// [nowMinutes] is the resort's local time of day, to say "closes" or "closed
/// at" the right way round.
String slopeStatusLine(SlopeStatus s, {int? nowMinutes}) {
  int? mins(String? t) => t == null ? null : int.parse(t.substring(0, 2)) * 60 + int.parse(t.substring(3));
  final opens = mins(s.opens), closes = mins(s.closes);
  final hours = s.opens != null && s.closes != null ? '${s.opens}–${s.closes}' : null;
  switch (s.state) {
    case SlopeState.open:
      if (closes != null && nowMinutes != null && nowMinutes >= closes) return 'Closed for the day at ${s.closes}';
      if (opens != null && nowMinutes != null && nowMinutes < opens) return 'Opens ${s.opens} · closes ${s.closes ?? '?'}';
      final groomed = s.groomed == true ? ' · groomed' : '';
      return s.closes == null ? 'Open$groomed' : 'Open · closes ${s.closes}$groomed';
    case SlopeState.scheduled:
      if (s.opens != null && (nowMinutes == null || opens! > nowMinutes)) return 'Not open yet · due ${s.opens}';
      return hours == null ? 'Not open yet today' : 'Not open yet today · $hours';
    case SlopeState.closed:
      return hours == null ? 'Closed today' : 'Closed today · usually $hours';
    case SlopeState.offSeason:
      return 'Closed for the season';
  }
}

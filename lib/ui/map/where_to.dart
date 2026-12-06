import 'package:material_ui/material_ui.dart';

import '../../core/piste_chain.dart' show groundDistanceM;
import '../../core/pistes.dart';
import '../friends/distance.dart';
import '../friends/friend_view.dart' show MyPosition;
import '../friends/places.dart';
import '../theme.dart';
import '../widgets.dart';
import 'directions.dart';

/// "Where to?": a lift, a piste or a village by name, nearest first. Pops
/// with the [Destination] chosen. The lifts and pistes are the meet-up
/// search's; villages are a short list of the Three Valleys' resorts.

/// A resort village: where its pistes come down.
class Village {
  final String name;
  final double lat, lon;
  const Village(this.name, this.lat, this.lon);
}

/// Village centres, at the foot of their pistes (approximate).
const List<Village> threeValleysVillages = [
  Village('Val Thorens', 45.2979, 6.5802),
  Village('Les Menuires', 45.3239, 6.5375),
  Village('Saint-Martin-de-Belleville', 45.3797, 6.5047),
  Village('Méribel', 45.3960, 6.5660),
  Village('Courchevel 1850', 45.4155, 6.6345),
];

/// One line of the search: a place and where to go for it.
class WhereToPlace {
  final String name;

  /// "Gondola", "Red piste", "Village".
  final String kind;
  final MapWayKind? wayKind;
  final String detail;
  final Destination destination;
  final double? distanceM;
  const WhereToPlace(this.name, this.kind, this.wayKind, this.detail, this.destination, this.distanceM);
}

/// Every place of [index] by name, and the villages the piste map covers,
/// nearest to [me] first.
List<WhereToPlace> whereToPlaces(PisteIndex index, {MyPosition? me, bool Function(double lat, double lon)? covers}) {
  final out = <(WhereToPlace, double?)>[];
  for (final p in namedPlaces(index, me: me)) {
    // A lift is gone to at its bottom, a piste at its top: the same as from
    // its card. The way of that name nearest the place found stands for it.
    MapWay? way;
    var best = double.infinity;
    for (final w in index.ways) {
      if (w.kind != p.kind || w.name.trim() != p.name || w.pointCount < 2 || w.isArea) continue;
      final d = _near(w, p.lat, p.lon);
      if (d < best) {
        best = d;
        way = w;
      }
    }
    final dest = way == null ? null : destinationOf(way);
    if (dest == null) continue;
    final colour = difficultyName(p.detail);
    final kind = p.isLift ? liftTypeName(p.detail) : (colour.isEmpty ? 'Piste' : '$colour piste');
    out.add((
      WhereToPlace(p.name, kind, p.kind, p.detail, Destination(dest.lat, dest.lon, dest.name), p.distanceM),
      p.distanceM,
    ));
  }
  for (final v in threeValleysVillages) {
    if (covers != null && !covers(v.lat, v.lon)) continue;
    final d = me == null ? null : groundDistanceM(me.lat, me.lon, v.lat, v.lon);
    out.add((WhereToPlace(v.name, 'Village', null, '', Destination(v.lat, v.lon, v.name), d), d));
  }
  if (me != null) out.sort((a, b) => (a.$2 ?? double.infinity).compareTo(b.$2 ?? double.infinity));
  return [for (final e in out) e.$1];
}

double _near(MapWay w, double lat, double lon) {
  var best = double.infinity;
  for (var i = 0; i + 1 < w.coords.length; i += 2) {
    final d = groundDistanceM(lat, lon, w.coords[i], w.coords[i + 1]);
    if (d < best) best = d;
  }
  return best;
}

/// [places] matching [query], names starting with it first.
List<WhereToPlace> searchWhereTo(List<WhereToPlace> places, String query) {
  final q = foldForSearch(query.trim());
  if (q.isEmpty) return places;
  final starts = <WhereToPlace>[], contains = <WhereToPlace>[];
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

class WhereToScreen extends StatefulWidget {
  final PisteIndex index;
  final MyPosition? me;
  final bool Function(double lat, double lon)? covers;
  const WhereToScreen({super.key, required this.index, this.me, this.covers});

  @override
  State<WhereToScreen> createState() => _WhereToScreenState();
}

class _WhereToScreenState extends State<WhereToScreen> {
  late final List<WhereToPlace> _all = whereToPlaces(widget.index, me: widget.me, covers: widget.covers);
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results = searchWhereTo(_all, _query.text);
    return Scaffold(
      appBar: AppBar(title: const Text('Where to?')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.gutter, Space.xs, Space.gutter, Space.sm),
              child: TextField(
                controller: _query,
                autofocus: true,
                autocorrect: false,
                textInputAction: TextInputAction.search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Lift, piste or village',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _query.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear the search',
                          icon: const Icon(Icons.close),
                          onPressed: () => setState(_query.clear),
                        ),
                ),
              ),
            ),
            if (_query.text.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.gutter + Space.xs, 0, Space.gutter, Space.xs),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(widget.me == null ? 'ALL PLACES' : 'NEAREST TO YOU', style: AppType.monoLabel),
                ),
              ),
            Expanded(
              child: results.isEmpty
                  ? EmptyState(
                      icon: Icons.search_off,
                      title: 'Nothing called “${_query.text.trim()}”',
                      message: 'Check the spelling, or go back and press and hold a place on the map.',
                    )
                  : ListView.separated(
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: results.length,
                      separatorBuilder: (_, _) => const Hairline(indent: 54),
                      itemBuilder: (context, i) {
                        final p = results[i];
                        return ListRow(
                          leading: SizedBox(
                            width: 24,
                            child: Center(
                              child: p.wayKind == MapWayKind.lift
                                  ? const Icon(Icons.cable, color: AppColors.lift)
                                  : p.wayKind == null
                                  ? const Icon(Icons.location_city_rounded, color: AppColors.textDim)
                                  : Container(
                                      width: 14,
                                      height: 14,
                                      decoration: BoxDecoration(
                                        color: difficultyColor(p.detail),
                                        shape: BoxShape.circle,
                                        border: Border.all(color: AppColors.text.withValues(alpha: 0.5), width: 0.8),
                                      ),
                                    ),
                            ),
                          ),
                          title: p.name,
                          subtitle: p.kind,
                          value: p.distanceM == null ? null : friendDistance(p.distanceM!),
                          chevron: false,
                          onTap: () => Navigator.pop(context, p.destination),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../../core/piste_chain.dart' show groundDistanceM;
import '../../core/pistes.dart';
import '../../core/route_places.dart';
import '../../services/app.dart';
import '../friends/distance.dart';
import '../friends/friend_view.dart' show MyPosition;
import '../friends/places.dart';
import '../theme.dart';
import '../widgets.dart';
import 'directions.dart';
import 'route_words.dart' show liftIcon;

/// "Where to?": home in one tap, the last few places, then every lift,
/// piste, village, restaurant and hut by name, nearest first. Pops with the
/// [Destination] chosen. Distances are to the very point the way goes to: a
/// lift's bottom (or top) station, a piste's top.

/// A resort village: where its pistes come down.
class Village {
  final String name;
  final double lat, lon;
  const Village(this.name, this.lat, this.lon);
}

/// Village centres, at the foot of their pistes (approximate): used only
/// where the piste map has no villages of its own yet.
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

  /// "Gondola · bottom station", "Red piste", "Village", "Restaurant".
  final String kind;
  final MapWayKind? wayKind;
  final String detail;
  final Destination destination;

  /// Metres from me to [destination]; null when my position is not known.
  final double? distanceM;
  const WhereToPlace(this.name, this.kind, this.wayKind, this.detail, this.destination, this.distanceM);

  bool get isTop => destination.kind == DestinationKind.liftTop;
}

/// Every place of [index] by name, the [places] of the piste map (or, with
/// no villages among them, the villages the map covers), nearest to [me]
/// first. A lift is listed at its bottom station; with [tops], at its top
/// as well (always for cabins, where the top is a place of its own).
List<WhereToPlace> whereToPlaces(
  PisteIndex index, {
  MyPosition? me,
  bool Function(double lat, double lon)? covers,
  List<MapPlace> places = const [],
  bool tops = true,
}) {
  final out = <WhereToPlace>[];
  double? from(Destination d) => me == null ? null : groundDistanceM(me.lat, me.lon, d.lat, d.lon);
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
    if (way == null) continue;
    final dest = destinationOf(way);
    if (dest == null) continue;
    if (p.isLift) {
      final type = liftTypeName(p.detail);
      out.add(WhereToPlace(p.name, '$type · bottom station', p.kind, p.detail, dest, from(dest)));
      if (tops || liftClass(p.detail) == LiftClass.cabin) {
        final top = destinationOf(way, top: true)!;
        out.add(WhereToPlace(p.name, '$type · top station', p.kind, p.detail, top, from(top)));
      }
    } else {
      final colour = difficultyName(p.detail);
      out.add(
        WhereToPlace(
          p.name,
          colour.isEmpty ? 'Piste · top' : '$colour piste · top',
          p.kind,
          p.detail,
          dest,
          from(dest),
        ),
      );
    }
  }
  final villages = places.any((p) => p.kind == PlaceKind.village);
  for (final p in places) {
    final (kind, dk) = switch (p.kind) {
      PlaceKind.village => ('Village', DestinationKind.village),
      PlaceKind.food => ('Restaurant', DestinationKind.food),
      PlaceKind.hut => ('Mountain hut', DestinationKind.hut),
    };
    final d = Destination(p.lat, p.lon, p.name, kind: dk);
    out.add(WhereToPlace(p.name, kind, null, '', d, from(d)));
  }
  if (!villages) {
    for (final v in threeValleysVillages) {
      if (covers != null && !covers(v.lat, v.lon)) continue;
      final d = Destination(v.lat, v.lon, v.name, kind: DestinationKind.village);
      out.add(WhereToPlace(v.name, 'Village', null, '', d, from(d)));
    }
  }
  if (me != null) {
    out.sort((a, b) => (a.distanceM ?? double.infinity).compareTo(b.distanceM ?? double.infinity));
  } else {
    out.sort((a, b) => foldForSearch(a.name).compareTo(foldForSearch(b.name)));
  }
  return out;
}

double _near(MapWay w, double lat, double lon) {
  var best = double.infinity;
  for (var i = 0; i + 1 < w.coords.length; i += 2) {
    final d = groundDistanceM(lat, lon, w.coords[i], w.coords[i + 1]);
    if (d < best) best = d;
  }
  return best;
}

/// [places] matching [query]: names starting with it first, then names
/// containing it, then places of that kind ("restaurant", "gondola").
List<WhereToPlace> searchWhereTo(List<WhereToPlace> places, String query) {
  final q = foldForSearch(query.trim());
  if (q.isEmpty) return places;
  final starts = <WhereToPlace>[], contains = <WhereToPlace>[], kinds = <WhereToPlace>[];
  for (final p in places) {
    final n = foldForSearch(p.name);
    if (n.startsWith(q) || n.split(RegExp(r'[\s\-]+')).any((w) => w.startsWith(q))) {
      starts.add(p);
    } else if (n.contains(q)) {
      contains.add(p);
    } else if (q.length >= 3 && foldForSearch(p.kind).split(RegExp(r'[\s·]+')).any((w) => w.startsWith(q))) {
      kinds.add(p);
    }
  }
  return [...starts, ...contains, ...kinds];
}

String _recentWords(DestinationKind k) => switch (k) {
  DestinationKind.lift => 'Lift · bottom station',
  DestinationKind.liftTop => 'Lift · top station',
  DestinationKind.piste => 'Piste · top',
  DestinationKind.village => 'Village',
  DestinationKind.food => 'Restaurant',
  DestinationKind.hut => 'Mountain hut',
  DestinationKind.home => 'Home',
  _ => 'Gone to lately',
};

bool _isLift(Destination d) => d.kind == DestinationKind.lift || d.kind == DestinationKind.liftTop;

IconData _iconOf(Destination d) => switch (d.kind) {
  DestinationKind.village => Icons.location_city_rounded,
  DestinationKind.food => Icons.restaurant_rounded,
  DestinationKind.hut => Icons.cabin_rounded,
  DestinationKind.home => Icons.home_rounded,
  DestinationKind.friend => Icons.person_pin_circle_rounded,
  DestinationKind.meetup => Icons.flag_rounded,
  DestinationKind.lift || DestinationKind.liftTop => Icons.cable,
  DestinationKind.piste => Icons.downhill_skiing_rounded,
  _ => Icons.place_rounded,
};

class WhereToScreen extends StatefulWidget {
  final PisteIndex index;
  final MyPosition? me;
  final bool Function(double lat, double lon)? covers;
  const WhereToScreen({super.key, required this.index, this.me, this.covers});

  @override
  State<WhereToScreen> createState() => _WhereToScreenState();
}

class _WhereToScreenState extends State<WhereToScreen> {
  late List<WhereToPlace> _all = _list();
  final _query = TextEditingController();

  List<WhereToPlace> _list() =>
      whereToPlaces(widget.index, me: widget.me, covers: widget.covers, places: App.instance.pistes.places);

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  double? _from(double lat, double lon) =>
      widget.me == null ? null : groundDistanceM(widget.me!.lat, widget.me!.lon, lat, lon);

  Future<void> _fetchPlaces() async {
    final ok = await App.instance.pistes.fetchMissingPlaces();
    if (!mounted) return;
    setState(() => _all = _list());
    if (!ok) showSnack(context, 'Could not fetch the places just now. Try again with a connection.');
  }

  @override
  Widget build(BuildContext context) {
    final app = App.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([app.settings, app.pistes]),
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final app = App.instance;
    final typed = _query.text.trim().isNotEmpty;
    final results = typed
        ? searchWhereTo(_all, _query.text)
        : _all.where((p) => !p.isTop || liftClass(p.detail) == LiftClass.cabin).toList();
    final home = app.settings.home;
    final recents = [
      for (final r in app.settings.routeRecents)
        if (home == null || !r.sameAs(home)) r,
    ];
    final missing = app.pistes.regionsWithoutPlaces.isNotEmpty;
    final header = <Widget>[
      if (!typed) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.gutter, 0, Space.gutter, Space.sm),
          child: Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              if (home != null)
                _QuickChip(
                  icon: Icons.home_rounded,
                  label: home.name,
                  detail: _from(home.lat, home.lon) == null ? null : friendDistance(_from(home.lat, home.lon)!),
                  onTap: () => Navigator.pop(context, Destination.fromSaved(home, kind: DestinationKind.home)),
                )
              else
                Text(
                  'Press and hold your chalet on the map to save it as home.',
                  style: AppType.caption.copyWith(fontSize: 13),
                ),
            ],
          ),
        ),
        if (recents.isNotEmpty) ...[
          _Label('RECENT'),
          // Built as the list below: the same marks, the same hairlines.
          for (final (i, r) in recents.indexed)
            _PlaceRow(
              icon: _iconOf(Destination.fromSaved(r)),
              iconColor: _isLift(Destination.fromSaved(r)) ? AppColors.lift : AppColors.textDim,
              title: r.name,
              subtitle: _recentWords(Destination.fromSaved(r).kind),
              distanceM: _from(r.lat, r.lon),
              divider: i > 0,
              onTap: () => Navigator.pop(context, Destination.fromSaved(r)),
            ),
          const SizedBox(height: Space.sm),
        ],
        _Label(widget.me == null ? 'ALL PLACES' : 'NEAREST TO YOU'),
      ],
    ];
    final footer = missing
        ? Padding(
            padding: const EdgeInsets.fromLTRB(Space.gutter, Space.md, Space.gutter, Space.lg),
            child: InlineBanner(
              icon: Icons.storefront_outlined,
              title: 'Villages, restaurants and huts',
              message: 'Not saved for this area yet: a small download, then they are here offline too.',
              trailing: app.pistes.placesBusy
                  ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3))
                  : null,
              actionLabel: app.pistes.placesBusy ? null : 'Get',
              onTap: app.pistes.placesBusy ? null : _fetchPlaces,
            ),
          )
        : null;
    return Scaffold(
      appBar: AppBar(title: const Text('Where to?')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.gutter, Space.xs, Space.gutter, Space.sm),
              child: TextField(
                controller: _query,
                autofocus: home == null && recents.isEmpty,
                autocorrect: false,
                textInputAction: TextInputAction.search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Lift, piste or place',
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
            Expanded(
              child: typed && results.isEmpty
                  ? EmptyState(
                      icon: Icons.search_off,
                      title: 'Nothing called “${_query.text.trim()}”',
                      message: 'Check the spelling, or go back and press and hold a place on the map.',
                    )
                  : ListView.builder(
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: header.length + results.length + (footer == null ? 0 : 1),
                      itemBuilder: (context, i) {
                        if (i < header.length) return header[i];
                        final k = i - header.length;
                        if (k == results.length) return footer!;
                        final p = results[k];
                        return _PlaceRow(
                          leading: _leading(p),
                          title: p.name,
                          subtitle: p.kind,
                          distanceM: p.distanceM,
                          divider: k > 0,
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

  Widget _leading(WhereToPlace p) {
    if (p.wayKind == MapWayKind.lift) {
      return Icon(liftIcon(p.detail), color: AppColors.lift);
    }
    if (p.wayKind == MapWayKind.piste) {
      return Container(
        width: 14,
        height: 14,
        decoration: BoxDecoration(
          color: difficultyColor(p.detail),
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.text.withValues(alpha: 0.5), width: 0.8),
        ),
      );
    }
    return Icon(_iconOf(p.destination), color: AppColors.textDim);
  }
}

class _Label extends StatelessWidget {
  final String text;
  const _Label(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Space.gutter + Space.xs, Space.xs, Space.gutter, Space.xs),
    child: Text(text, style: AppType.monoLabel),
  );
}

class _PlaceRow extends StatelessWidget {
  final Widget? leading;
  final IconData? icon;
  final Color? iconColor;
  final String title;
  final String subtitle;
  final double? distanceM;
  final bool divider;
  final VoidCallback onTap;
  const _PlaceRow({
    this.leading,
    this.icon,
    this.iconColor,
    required this.title,
    required this.subtitle,
    required this.distanceM,
    required this.onTap,
    this.divider = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (divider) const Hairline(indent: 54),
        ListRow(
          leading: SizedBox(
            width: 24,
            child: Center(child: leading ?? Icon(icon, color: iconColor)),
          ),
          title: title,
          subtitle: subtitle,
          value: distanceM == null ? null : (distanceM! < 15 ? 'here' : friendDistance(distanceM!)),
          chevron: false,
          onTap: onTap,
        ),
      ],
    );
  }
}

/// Home (or another kept place) as one big target.
class _QuickChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? detail;
  final VoidCallback onTap;
  const _QuickChip({required this.icon, required this.label, required this.onTap, this.detail});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Directions to $label${detail == null ? '' : ', $detail away'}',
      excludeSemantics: true,
      child: Material(
        color: AppColors.surfaceHigh,
        shape: const StadiumBorder(side: BorderSide(color: AppColors.hairline)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            Haptics.tick();
            onTap();
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: Sizes.tap + 4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.xs),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 22, color: AppColors.accent),
                  const SizedBox(width: Space.sm),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.body.copyWith(fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                  ),
                  if (detail != null) ...[
                    const SizedBox(width: Space.sm),
                    Text(detail!, style: AppType.mono.copyWith(fontSize: 14, color: AppColors.textDim)),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

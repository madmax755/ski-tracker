import 'distance.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/friends/whereabouts.dart';
import '../../core/pistes.dart';
import '../theme.dart';
import '../widgets.dart';
import 'friend_view.dart';
import 'places.dart';

/// Pick a lift or piste by name. Nearest first, so the lift you can see is at
/// the top before anything is typed. Pops with the chosen [NamedPlace].
class PlaceSearchScreen extends StatefulWidget {
  final PisteIndex index;
  final MyPosition? me;
  const PlaceSearchScreen({super.key, required this.index, this.me});

  @override
  State<PlaceSearchScreen> createState() => _PlaceSearchScreenState();
}

class _PlaceSearchScreenState extends State<PlaceSearchScreen> {
  late final List<NamedPlace> _all = namedPlaces(widget.index, me: widget.me);
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results = searchPlaces(_all, _query.text);
    return Scaffold(
      appBar: AppBar(title: const Text('Lift or piste')),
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
                  hintText: 'Search by name',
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
                  child: Text(widget.me == null ? 'ALL LIFTS AND PISTES' : 'NEAREST TO YOU', style: AppType.monoLabel),
                ),
              ),
            Expanded(
              child: results.isEmpty
                  ? EmptyState(
                      icon: Icons.search_off,
                      title: 'Nothing called “${_query.text.trim()}”',
                      message: 'Check the spelling, or go back and pick the place on the map instead.',
                    )
                  : ListView.separated(
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: results.length,
                      separatorBuilder: (_, _) => const Hairline(indent: 54),
                      itemBuilder: (context, i) => _PlaceRow(place: results[i], onTap: () => Navigator.pop(context, results[i])),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaceRow extends StatelessWidget {
  final NamedPlace place;
  final VoidCallback onTap;
  const _PlaceRow({required this.place, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = place;
    final colour = pisteColourWord(p.detail);
    final kind = p.isLift
        ? liftTypeName(p.detail)
        : colour == null
            ? 'Piste'
            : '${colour[0].toUpperCase()}${colour.substring(1)} piste';
    return ListRow(
      leading: SizedBox(
        width: 24,
        child: Center(
          child: p.isLift
              ? const Icon(Icons.cable, color: AppColors.lift)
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
      subtitle: kind,
      value: p.distanceM == null ? null : (p.distanceM! < 15 ? 'here' : friendDistance(p.distanceM!)),
      chevron: false,
      onTap: onTap,
    );
  }
}

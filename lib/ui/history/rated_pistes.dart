import 'package:material_ui/material_ui.dart';

import '../../services/ratings.dart';
import '../theme.dart';
import '../widgets.dart';

/// The pistes the skier starred, best first: which ones to go back to. The
/// first few, with the rest a tap away. Nothing when none are rated.
class RatedPistes extends StatefulWidget {
  final RatingsService ratings;
  const RatedPistes({super.key, required this.ratings});

  /// Shown before "Show all".
  static const shown = 5;

  @override
  State<RatedPistes> createState() => _RatedPistesState();
}

class _RatedPistesState extends State<RatedPistes> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.ratings,
      builder: (context, _) {
        final all = widget.ratings.all;
        if (all.isEmpty) return const SizedBox.shrink();
        final list = _all ? all : all.take(RatedPistes.shown).toList();
        return Padding(
          padding: const EdgeInsets.only(bottom: Space.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionHeader('PISTES YOU RATED', trailing: '${all.length}'),
              SurfaceCard(
                padding: const EdgeInsets.fromLTRB(14, Space.xxs, Space.md, Space.xxs),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (int i = 0; i < list.length; i++) ...[if (i > 0) const Hairline(), _RatedRow(rating: list[i])],
                    if (all.length > RatedPistes.shown) ...[
                      const Hairline(),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(0, Sizes.tap),
                            alignment: Alignment.centerLeft,
                          ),
                          onPressed: () => setState(() => _all = !_all),
                          child: Text(_all ? 'Show fewer' : 'Show all ${all.length} pistes'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Name and stars on one line.
class _RatedRow extends StatelessWidget {
  final PisteRating rating;
  const _RatedRow({required this.rating});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '${rating.name}, ${rating.stars} of 5 stars',
      container: true,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Sizes.tap),
        child: Row(
          children: [
            Expanded(
              child: Text(
                rating.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.body.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(width: Space.sm),
            for (int s = 1; s <= 5; s++)
              Icon(
                s <= rating.stars ? Icons.star_rounded : Icons.star_outline_rounded,
                size: 18,
                color: s <= rating.stars ? StarRating.gold : AppColors.textFaint,
              ),
          ],
        ),
      ),
    );
  }
}

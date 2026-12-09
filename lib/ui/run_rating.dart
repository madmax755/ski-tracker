import 'package:material_ui/material_ui.dart';

import 'app_scope.dart';
import 'map/chrome.dart';

/// The pistes a run went down, split from its name ("Jerusalem · Biolley").
List<String> pistesOfRun(String? name) =>
    name == null ? const [] : [for (final n in name.split(' · ')) if (n.trim().isNotEmpty) n.trim()];

/// My stars for the piste, or pistes, of a run at ([lat], [lon]): one row of
/// stars, or one named row each for a run that linked several.
class RunRating extends StatelessWidget {
  final String? name;
  final double lat, lon;
  const RunRating({super.key, required this.name, required this.lat, required this.lon});

  @override
  Widget build(BuildContext context) {
    final pistes = pistesOfRun(name);
    if (pistes.isEmpty) return const SizedBox.shrink();
    final ratings = AppScope.of(context).ratings;
    return ListenableBuilder(
      listenable: ratings,
      builder: (context, _) {
        Widget row(String piste, String label, {bool caps = true}) => RatingRow(
              label: label,
              caps: caps,
              stars: ratings.starsFor(piste, lat, lon),
              onRate: (s) => ratings.rate(piste, lat, lon, s),
            );
        if (pistes.length == 1) return row(pistes.single, 'My rating');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final piste in pistes) row(piste, piste, caps: false)],
        );
      },
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../services/app.dart';
import 'theme.dart';
import 'widgets.dart';

/// The pistes a run went down, split from its name ("Jerusalem · Biolley").
List<String> pistesOfRun(String? name) =>
    name == null ? const [] : [for (final n in name.split(' · ')) if (n.trim().isNotEmpty) n.trim()];

/// My stars for the piste, or pistes, of a run at ([lat], [lon]): one row of
/// stars, or one named row each for a run that linked several.
class RunRating extends StatelessWidget {
  final String? name;
  final double lat, lon;
  final double size;
  const RunRating({super.key, required this.name, required this.lat, required this.lon, this.size = 26});

  @override
  Widget build(BuildContext context) {
    final pistes = pistesOfRun(name);
    if (pistes.isEmpty) return const SizedBox.shrink();
    final ratings = App.instance.ratings;
    return ListenableBuilder(
      listenable: ratings,
      builder: (context, _) {
        Widget stars(String piste) => StarRating(
              size: size,
              stars: ratings.starsFor(piste, lat, lon),
              onRate: (s) => ratings.rate(piste, lat, lon, s),
            );
        if (pistes.length == 1) return stars(pistes.single);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final piste in pistes)
              Row(
                children: [
                  Expanded(child: Text(piste, style: AppType.caption, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  stars(piste),
                ],
              ),
          ],
        );
      },
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../../services/app.dart';
import '../theme.dart';
import '../widgets.dart';

/// The day's heart rate from the watch, when the health link is on and the
/// watch has synced: average and highest. Nothing at all otherwise.
class HeartRateCard extends StatelessWidget {
  final int day;
  final int fromMs, toMs;
  const HeartRateCard({super.key, required this.day, required this.fromMs, required this.toMs});

  static const Color heart = Color(0xFFFF5C7A);

  @override
  Widget build(BuildContext context) {
    final health = App.instance.health;
    return ListenableBuilder(
      listenable: health,
      builder: (context, _) {
        if (!health.enabled) return const SizedBox.shrink();
        // Asking is what makes it load.
        final series = health.dayOf(day);
        final s = series.between(fromMs, toMs);
        if (s == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: Space.md),
          child: SurfaceCard(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Semantics(
              label: 'Heart rate: average ${s.avg}, highest ${s.max} beats per minute',
              excludeSemantics: true,
              child: Row(
                children: [
                  const Icon(Icons.favorite, color: heart, size: Sizes.icon),
                  const SizedBox(width: Space.md),
                  Expanded(
                    child: StatStrip(
                      framed: false,
                      stats: [
                        InlineStat(label: 'Avg heart rate', value: '${s.avg}', unit: 'bpm'),
                        InlineStat(label: 'Highest', value: '${s.max}', unit: 'bpm', color: heart),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../../core/pistes.dart';
import '../theme.dart';
import '../widgets.dart';
import 'directions.dart';
import 'map_style.dart';
import 'route_layer.dart';
import 'route_words.dart';

/// "Directions · about 25 min" on a lift's or piste's card: the way to its
/// bottom station or its top. Nothing outside a map with directions, and
/// nothing for a piste drawn only as an outline (no way to route along it).
class RouteHereAction extends StatelessWidget {
  final MapWay way;

  /// Called once directions are asked for (the card closes).
  final VoidCallback? onStart;
  const RouteHereAction({super.key, required this.way, this.onStart});

  @override
  Widget build(BuildContext context) {
    final c = DirectionsScope.maybeOf(context);
    if (c == null || destinationOf(way) == null) return const SizedBox.shrink();
    final estimate = c.estimateTo(way);
    return Padding(
      padding: const EdgeInsets.only(top: Space.sm, right: Space.xs),
      child: SecondaryButton(
        label: estimate == null ? 'Directions' : 'Directions · ${aboutTime(estimate.seconds)}',
        icon: Icons.directions_rounded,
        color: routeColor(MapPrefs.instance.style.palette),
        onPressed: () {
          c.directionsToWay(way);
          onStart?.call();
        },
      ),
    );
  }
}

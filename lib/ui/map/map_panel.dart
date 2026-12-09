
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../widgets.dart';

/// A [GlassPanel] lifted off the map by a shadow.
class MapPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? tint;
  final bool glow;
  final VoidCallback? onTap;
  final String? semanticLabel;
  const MapPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm),
    this.radius = Radii.md,
    this.tint,
    this.glow = false,
    this.onTap,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(radius), boxShadow: Glow.overlay),
      child: GlassPanel(
        padding: padding,
        radius: radius,
        tint: tint,
        glow: glow,
        onTap: onTap,
        semanticLabel: semanticLabel,
        child: child,
      ),
    );
  }
}

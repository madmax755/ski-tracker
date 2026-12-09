import 'package:material_ui/material_ui.dart';

import 'haptics.dart';
import 'tokens.dart';

/// The feature surface of a screen: a glass panel with a vertical gradient, a
/// hairline edge and a soft highlight along the top.
///
/// Use one or two per screen for the things that matter most (the live
/// read-out, a day's headline). For dense repeated content use [SurfaceCard].
///
/// [tint] colours the edge (and, with [glow], adds a halo): the panel is
/// "live" in that colour. Tint and glow animate when they change.
/// With [onTap] or [onLongPress] the whole panel is a button with ink, focus
/// and semantics. [floating] gives it a drop shadow, for a panel that sits
/// over a map or a photo rather than on the page.
class GlassPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? tint;
  final bool glow;
  final double radius;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool floating;

  /// Read by screen readers instead of the content when [onTap] is set.
  final String? semanticLabel;

  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(Space.lg),
    this.tint,
    this.glow = false,
    this.radius = Radii.xl,
    this.onTap,
    this.onLongPress,
    this.floating = false,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final tint = this.tint;
    return AnimatedContainer(
      duration: Motion.of(context),
      curve: Motion.standard,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.surfaceHigh, AppColors.surface],
        ),
        border: Border.all(color: tint == null ? AppColors.hairline : AppColors.tintEdge(tint), width: 1.5),
        boxShadow: [
          if (floating) ...Glow.overlay,
          if (tint != null && glow) ...Glow.soft(tint),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius - 1.5),
        child: Stack(
          children: [
            const Positioned(
              left: 24,
              right: 24,
              top: 0,
              height: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                    gradient: LinearGradient(colors: [Colors.transparent, AppColors.highlight, Colors.transparent])),
              ),
            ),
            _Tappable(
              onTap: onTap,
              onLongPress: onLongPress,
              radius: radius - 1.5,
              semanticLabel: semanticLabel,
              child: Padding(padding: padding, child: child),
            ),
          ],
        ),
      ),
    );
  }
}

/// The everyday surface: a flat card with a hairline edge. For list items,
/// stat tiles, grouped settings. With [onTap] it is a button with ink, focus
/// and semantics (never wrap a card in a bare GestureDetector).
///
/// [tint] gives it a translucent coloured fill and edge (status cards).
/// [floating] gives it a drop shadow, for a card over a map.
/// [SurfaceCard.flat] has no fill and no edge: the quietest tier, for
/// supporting content laid straight on the background between [Hairline]s,
/// under a screen's panel and cards. It keeps the ink, focus and semantics.
class SurfaceCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? tint;
  final double radius;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool floating;
  final bool _flat;

  /// Read by screen readers instead of the content when [onTap] is set.
  final String? semanticLabel;

  const SurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(Space.md + 2),
    this.tint,
    this.radius = Radii.lg,
    this.onTap,
    this.onLongPress,
    this.floating = false,
    this.semanticLabel,
  }) : _flat = false;

  const SurfaceCard.flat({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: Space.xs, vertical: Space.md),
    this.radius = Radii.md,
    this.onTap,
    this.onLongPress,
    this.semanticLabel,
  })  : tint = null,
        floating = false,
        _flat = true;

  @override
  Widget build(BuildContext context) {
    final tint = this.tint;
    return AnimatedContainer(
      duration: Motion.of(context),
      curve: Motion.standard,
      clipBehavior: Clip.antiAlias,
      decoration: _flat
          ? BoxDecoration(borderRadius: BorderRadius.circular(radius))
          : BoxDecoration(
              color: tint == null ? AppColors.surface : Color.alphaBlend(AppColors.tintFill(tint), AppColors.background),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                  color: tint == null ? AppColors.hairline : AppColors.tintEdge(tint), width: tint == null ? 1 : 1.2),
              boxShadow: floating ? Glow.overlay : Glow.none,
            ),
      child: _Tappable(
        onTap: onTap,
        onLongPress: onLongPress,
        radius: _flat ? radius : radius - 1,
        semanticLabel: semanticLabel,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// Ink, focus ring and button semantics for a surface; inert without [onTap].
class _Tappable extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double radius;
  final String? semanticLabel;
  const _Tappable({required this.child, required this.onTap, this.onLongPress, required this.radius, this.semanticLabel});

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;
    if (onTap == null && onLongPress == null) return child;
    // One node for the whole surface: its texts are read together, as the
    // button's label, unless [semanticLabel] replaces them.
    return MergeSemantics(
      child: Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(radius),
          onTap: onTap == null
              ? null
              : () {
                  Haptics.tick();
                  onTap();
                },
          onLongPress: onLongPress,
          child: child,
        ),
      ),
      ),
    );
  }
}

/// A 1 px rule in the hairline colour, as wide as its parent allows. [indent]
/// leaves room on the left (to align with a row's text past its icon).
/// [Hairline.vertical] is as tall as its parent makes it (a stretching Row).
class Hairline extends StatelessWidget {
  final double indent;
  final bool vertical;
  const Hairline({super.key, this.indent = 0}) : vertical = false;
  const Hairline.vertical({super.key})
      : vertical = true,
        indent = 0;

  @override
  Widget build(BuildContext context) => vertical
      ? const SizedBox(width: 1, child: ColoredBox(color: AppColors.hairline))
      : Padding(
          padding: EdgeInsets.only(left: indent),
          child: const SizedBox(width: double.infinity, height: 1, child: ColoredBox(color: AppColors.hairline)),
        );
}

import 'package:material_ui/material_ui.dart';

import '../../core/day_profile.dart';
import '../theme.dart';

/// Small building blocks shared by the Day and History screens: the glass
/// panel, section label, instrument text styles and press feedback.

/// Monospace read-out text (times, units, axis labels).
TextStyle monoStyle({double size = 12, FontWeight weight = FontWeight.w600, Color color = AppColors.textDim, double? spacing}) =>
    TextStyle(
      fontSize: size,
      fontWeight: weight,
      color: color,
      letterSpacing: spacing,
      fontFamily: monoFamily,
      fontFamilyFallback: monoFallback,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

/// Heavy tabular figures for the numbers that matter.
TextStyle figureStyle({double size = 24, Color color = AppColors.text, FontWeight weight = FontWeight.w800}) => TextStyle(
      fontSize: size,
      height: 1.05,
      fontWeight: weight,
      letterSpacing: size >= 40 ? -1.5 : -0.3,
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

/// Small caps label above or beside a figure.
TextStyle capsStyle({double size = 11, Color color = AppColors.textDim}) =>
    TextStyle(fontSize: size, fontWeight: FontWeight.w700, letterSpacing: 1.4, color: color);

Color spanColor(SpanKind kind) => switch (kind) {
      SpanKind.run => AppColors.skiing,
      SpanKind.lift => AppColors.lift,
      SpanKind.stop => AppColors.idle,
      SpanKind.gap => AppColors.hairline,
    };

/// Zero when the user asked the system to reduce motion.
Duration motion(BuildContext context, [int ms = 220]) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : Duration(milliseconds: ms);

/// The app's instrument panel: a faint vertical gradient, hairline border and
/// a soft highlight along the top edge. [tint] colours the border and adds a
/// glow (selection, live recording).
class GlassPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? tint;

  /// Press feedback and tap handling; the ink is clipped to the panel.
  final VoidCallback? onTap;

  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = 20,
    this.tint,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tint = this.tint;
    final inner = BorderRadius.circular(radius - 1);
    return AnimatedContainer(
      duration: motion(context),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.surfaceHigh, AppColors.surface],
        ),
        border: Border.all(color: tint?.withValues(alpha: 0.75) ?? AppColors.hairline, width: tint == null ? 1 : 1.5),
        boxShadow: [if (tint != null) BoxShadow(color: tint.withValues(alpha: 0.16), blurRadius: 22)],
      ),
      child: ClipRRect(
        borderRadius: inner,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            splashColor: AppColors.accent.withValues(alpha: 0.10),
            highlightColor: AppColors.accent.withValues(alpha: 0.06),
            child: Stack(
              children: [
                const Positioned(
                  left: 24,
                  right: 24,
                  top: 0,
                  height: 1,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [Colors.transparent, AppColors.highlight, Colors.transparent]),
                    ),
                  ),
                ),
                Padding(padding: padding, child: child),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Section label with an accent tick and a hairline rule, as on the Track tab.
class SectionLabel extends StatelessWidget {
  final String text;

  /// Optional read-out at the right end of the rule.
  final String? trailing;
  const SectionLabel(this.text, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) {
    // The rule runs the full width behind; label and read-out sit on patches
    // of background, so neither can push the other off a narrow screen.
    Widget patch(Widget child, EdgeInsets padding) =>
        Container(color: Theme.of(context).scaffoldBackgroundColor, padding: padding, child: child);
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.only(left: 4, right: 2, bottom: 10),
        child: Stack(
          alignment: Alignment.center,
          children: [
            const Divider(height: 1, thickness: 1, color: AppColors.hairline),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: patch(
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(width: 3, height: 14, color: AppColors.accent),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, letterSpacing: 2.4, color: AppColors.text),
                          ),
                        ),
                      ],
                    ),
                    const EdgeInsets.only(right: 12),
                  ),
                ),
                if (trailing != null) patch(Text(trailing!, maxLines: 1, style: monoStyle(size: 12)), const EdgeInsets.only(left: 12)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A figure with its unit and a caps label underneath, e.g. "10.3 km / DISTANCE".
/// Shrinks to fit rather than wrapping or overflowing.
class Figure extends StatelessWidget {
  final String value;
  final String? unit;
  final String label;
  final double size;
  final Color color;
  final CrossAxisAlignment align;

  const Figure({
    super.key,
    required this.value,
    required this.label,
    this.unit,
    this.size = 24,
    this.color = AppColors.text,
    this.align = CrossAxisAlignment.start,
  });

  @override
  Widget build(BuildContext context) {
    final alignment = align == CrossAxisAlignment.start ? Alignment.centerLeft : Alignment.center;
    return Semantics(
      label: '$label ${unit == null ? value : '$value $unit'}',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: align,
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: alignment,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(value, maxLines: 1, style: figureStyle(size: size, color: color)),
                if (unit != null) ...[
                  SizedBox(width: size * 0.16),
                  Text(unit!, maxLines: 1, style: monoStyle(size: (size * 0.5).clamp(11, 18))),
                ],
              ],
            ),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: alignment,
            child: Text(label.toUpperCase(), maxLines: 1, style: capsStyle()),
          ),
        ],
      ),
    );
  }
}

/// Piste difficulty dot in the European colour.
class DifficultyDot extends StatelessWidget {
  final String? difficulty;
  final double size;
  const DifficultyDot(this.difficulty, {super.key, this.size = 11});

  @override
  Widget build(BuildContext context) {
    final black = difficulty == 'advanced';
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        // A black piste would vanish on a black screen: draw it as a black
        // dot with a light ring.
        color: black ? Colors.black : difficultyColor(difficulty),
        shape: BoxShape.circle,
        border: black ? Border.all(color: const Color(0xFFE8E8E8), width: 1.5) : null,
      ),
    );
  }
}

/// A small outlined tag ("FASTEST", "LIVE").
class Tag extends StatelessWidget {
  final String text;
  final IconData? icon;
  final Color color;

  /// Upper-case the text. Off for values with units ("+2,400 m").
  final bool caps;
  const Tag(this.text, {super.key, this.icon, this.color = AppColors.accent, this.caps = true});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(icon == null ? 8 : 6, 3, 8, 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              caps ? text.toUpperCase() : text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: caps ? 10.5 : 12,
                fontWeight: FontWeight.w800,
                letterSpacing: caps ? 1.1 : 0.2,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

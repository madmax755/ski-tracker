import 'package:material_ui/material_ui.dart';

import 'haptics.dart';
import 'tokens.dart';

/// A square glass button that is only an icon: map controls, a tool in a
/// card's corner. [tooltip] is also what a screen reader says. [active] lights
/// it in [color] ("following me"). [floating] adds the drop shadow for a
/// button over a map. Never smaller than [Sizes.tap].
class SquareIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool active;
  final Color color;
  final double size;
  final bool floating;

  const SquareIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.active = false,
    this.color = AppColors.accent,
    this.size = Sizes.tap,
    this.floating = false,
  }) : assert(size >= Sizes.tap);

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final radius = BorderRadius.circular(Radii.md);
    return Tooltip(
      message: tooltip,
      excludeFromSemantics: true,
      child: Semantics(
        container: true,
        button: true,
        enabled: enabled,
        toggled: active ? true : null,
        label: tooltip,
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.fast),
          width: size,
          height: size,
          decoration: BoxDecoration(
            borderRadius: radius,
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [AppColors.surfaceHigh, AppColors.surface],
            ),
            border: Border.all(color: active ? AppColors.tintEdge(color) : AppColors.hairline, width: 1.5),
            boxShadow: [
              if (floating) ...Glow.overlay,
              if (active) ...Glow.soft(color),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: enabled
                  ? () {
                      Haptics.tick();
                      onPressed!();
                    }
                  : null,
              child: Icon(icon,
                  size: Sizes.icon + 2, color: !enabled ? AppColors.textFaint : (active ? color : AppColors.text)),
            ),
          ),
        ),
      ),
    );
  }
}

/// A chip that is a choice or a filter: outlined, filled with [color] when
/// [selected]. At least [Sizes.tap] tall. ([Pill] is a state tag and never an
/// action; buttons carry no selected state.) Lay several out in a `Wrap`.
class ChoicePill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool selected;
  final Color color;
  final VoidCallback? onTap;

  /// Fully rounded (a filter chip) rather than the squarer choice tile.
  final bool round;

  /// What choosing it does, for screen readers ("Tells the group").
  final String? semanticsHint;

  const ChoicePill({
    super.key,
    required this.label,
    this.icon,
    this.selected = false,
    this.color = AppColors.accent,
    this.onTap,
    this.round = false,
    this.semanticsHint,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final fg = selected ? AppColors.onBright : (enabled ? AppColors.text : AppColors.textFaint);
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      enabled: enabled,
      hint: semanticsHint,
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.fast),
        constraints: const BoxConstraints(minHeight: Sizes.tap),
        decoration: BoxDecoration(
          color: selected ? color : AppColors.surface,
          borderRadius: BorderRadius.circular(round ? Radii.pill : Radii.md),
          border: Border.all(color: selected ? color : AppColors.hairline, width: 1.2),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: enabled
                ? () {
                    Haptics.tick();
                    onTap!();
                  }
                : null,
            child: Padding(
              padding: EdgeInsets.fromLTRB(icon == null ? 14 : 11, Space.sm, 14, Space.sm),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 20, color: selected ? AppColors.onBright : (enabled ? color : fg)),
                    const SizedBox(width: 7),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.body.copyWith(fontSize: 15, height: 1.2, fontWeight: FontWeight.w700, color: fg),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One option of a [SegmentedControl].
class SegmentOption<T> {
  final T value;
  final String label;
  final IconData? icon;
  const SegmentOption({required this.value, required this.label, this.icon});
}

/// Two to four exclusive options in one bar, all visible: units, map style,
/// a day/season switch. Full width, each option an equal share. For more
/// options, or labels longer than a word or two, use [ChoicePill]s in a Wrap.
class SegmentedControl<T> extends StatelessWidget {
  final List<SegmentOption<T>> options;
  final T value;
  final ValueChanged<T>? onChanged;

  const SegmentedControl({super.key, required this.options, required this.value, required this.onChanged});

  /// Below this the labels would be too small to read: the options wrap as
  /// [ChoicePill]s instead.
  static const double minScale = 0.8;

  static const _label = TextStyle(fontSize: 15, height: 1.2, fontWeight: FontWeight.w700);

  /// The one factor every label is drawn at in [width]: the smallest any of
  /// them needs, so "Top speed" is never smaller than "Vertical".
  double _scale(BuildContext context, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    // Bar edge and padding, then each segment's own edge and padding.
    final room = (width - 8) / options.length - 2 - 2 * Space.sm;
    var scale = 1.0;
    for (final o in options) {
      final tp = TextPainter(
        text: TextSpan(text: o.label, style: DefaultTextStyle.of(context).style.merge(AppType.body).merge(_label)),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final natural = tp.width + (o.icon == null ? 0 : 18 + 6);
      tp.dispose();
      if (natural > room) scale = scale < room / natural ? scale : room / natural;
    }
    return scale;
  }

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    return LayoutBuilder(builder: (context, box) {
      final scale = box.maxWidth.isFinite ? _scale(context, box.maxWidth) : 1.0;
      if (scale < minScale) {
        return Semantics(
          container: true,
          child: Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              for (final o in options)
                ChoicePill(
                    label: o.label,
                    icon: o.icon,
                    selected: o.value == value,
                    onTap: enabled
                        ? () {
                            if (o.value != value) onChanged!(o.value);
                          }
                        : null),
            ],
          ),
        );
      }
      return Container(
        constraints: const BoxConstraints(minHeight: Sizes.tap),
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: AppColors.surfaceLow,
          borderRadius: BorderRadius.circular(Radii.md),
          border: Border.all(color: AppColors.hairline),
        ),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final o in options)
                Expanded(
                  child: Semantics(
                    container: true,
                    button: true,
                    inMutuallyExclusiveGroup: true,
                    selected: o.value == value,
                    enabled: enabled,
                    child: AnimatedContainer(
                      duration: Motion.of(context, Motion.fast),
                      curve: Motion.standard,
                      constraints: const BoxConstraints(minHeight: Sizes.tap - 8),
                      decoration: BoxDecoration(
                        color: o.value == value ? AppColors.surfaceHigh : Colors.transparent,
                        borderRadius: BorderRadius.circular(Radii.sm),
                        border:
                            Border.all(color: o.value == value ? AppColors.tintEdge(AppColors.accent) : Colors.transparent),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Material(
                        type: MaterialType.transparency,
                        child: InkWell(
                          onTap: enabled && o.value != value
                              ? () {
                                  Haptics.tick();
                                  onChanged!(o.value);
                                }
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: 6),
                            child: Center(
                              // Every label at the same [scale]; the FittedBox
                              // only catches rounding.
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (o.icon != null) ...[
                                      Icon(o.icon,
                                          size: 18 * scale,
                                          color: o.value == value ? AppColors.accent : AppColors.textDim),
                                      SizedBox(width: 6 * scale),
                                    ],
                                    Text(
                                      o.label,
                                      maxLines: 1,
                                      style: AppType.body.merge(_label).copyWith(
                                            fontSize: 15 * scale,
                                            color: o.value == value ? AppColors.text : AppColors.textDim,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    });
  }
}

/// How far along something is: a slim rounded bar. [value] from 0 to 1 eases
/// to new values; null means "working, no idea how long" (a moving stripe, or
/// a steady half-lit bar with reduced motion). Give [semanticLabel] when no
/// text next to it says what is progressing.
class ProgressBar extends StatelessWidget {
  final double? value;
  final Color color;
  final double height;
  final String? semanticLabel;

  const ProgressBar({super.key, required this.value, this.color = AppColors.accent, this.height = 6, this.semanticLabel});

  @override
  Widget build(BuildContext context) {
    final v = value?.clamp(0.0, 1.0);
    final radius = BorderRadius.circular(height / 2);
    final Widget bar;
    if (v == null && !Motion.reduced(context)) {
      bar = LinearProgressIndicator(minHeight: height, color: color, backgroundColor: AppColors.hairline, borderRadius: radius);
    } else {
      bar = TweenAnimationBuilder<double>(
        tween: Tween(end: v ?? 0.5),
        duration: Motion.of(context, Motion.base),
        curve: Motion.standard,
        builder: (context, t, _) => DecoratedBox(
          decoration: BoxDecoration(color: AppColors.hairline, borderRadius: radius),
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: t,
            child: DecoratedBox(
              decoration: BoxDecoration(color: color.withValues(alpha: v == null ? 0.5 : 1), borderRadius: radius),
            ),
          ),
        ),
      );
    }
    return Semantics(
      label: semanticLabel,
      value: v == null ? null : '${(v * 100).round()}%',
      child: SizedBox(width: double.infinity, height: height, child: ExcludeSemantics(child: bar)),
    );
  }
}

/// A person: initials in a disc ringed with [color] (their state, usually).
/// [solid] fills it (for "me"), [dim] greys it (stale or unknown), [badge] is
/// a small icon on the rim (what they are doing). The disc does not grow with
/// the system text size; the name next to it does.
///
/// For a thing rather than a person (a lift, a setting), use `IconDisc`.
class Avatar extends StatelessWidget {
  final String initials;
  final Color color;
  final double size;
  final bool solid;
  final bool dim;
  final IconData? badge;

  const Avatar({
    super.key,
    required this.initials,
    this.color = AppColors.accent,
    this.size = 46,
    this.solid = false,
    this.dim = false,
    this.badge,
  });

  /// Up to two initials of a display name ("Max Kendall" gives "MK").
  static String initialsOf(String name) {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '?';
    final first = words.first.characters.first;
    return (words.length == 1 ? first : first + words.last.characters.first).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final edge = color.withValues(alpha: dim ? 0.55 : 1);
    final disc = SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: solid ? color : Color.alphaBlend(color.withValues(alpha: dim ? 0.08 : 0.16), AppColors.surfaceLow),
          border: Border.all(color: edge, width: size * (dim ? 0.035 : 0.055)),
        ),
        child: Center(
          child: MediaQuery.withNoTextScaling(
            child: Text(
              initials,
              maxLines: 1,
              style: AppType.heading.copyWith(
                fontSize: size * (initials.length > 1 ? 0.36 : 0.44),
                height: 1,
                color: solid ? AppColors.onBright : (dim ? AppColors.textDim : AppColors.text),
              ),
            ),
          ),
        ),
      ),
    );
    final badge = this.badge;
    return ExcludeSemantics(
      child: badge == null
          ? disc
          : SizedBox.square(
              dimension: size,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  disc,
                  Positioned(
                    right: -size * 0.06,
                    bottom: -size * 0.06,
                    child: Container(
                      width: size * 0.42,
                      height: size * 0.42,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppColors.surfaceLow,
                        border: Border.all(color: edge, width: 1.2),
                      ),
                      child: Icon(badge, size: size * 0.26, color: edge),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

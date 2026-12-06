import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../widgets.dart';

/// The few friends-only pieces the shared design system has no part for: the
/// member disc and a selectable chip. Everything else comes from `design/`.

/// A small mono read-out line in the given size and colour.
TextStyle monoValue({double size = 14, Color color = AppColors.text, FontWeight weight = FontWeight.w700}) =>
    AppType.mono.copyWith(fontSize: size, height: 1.2, fontWeight: weight, color: color);

/// A member's disc: initials inside a ring of their state colour. The same
/// disc is the marker on the map, so a face in the list is found again there.
/// (`IconDisc` has no ring, badge or stale look.)
class FriendAvatar extends StatelessWidget {
  final String initials;
  final Color color;
  final double size;

  /// Filled instead of ringed: used for "me".
  final bool solid;

  /// Greyed and thinner: an old or missing position.
  final bool dim;

  /// Small icon on the rim: what they are doing.
  final IconData? badge;

  const FriendAvatar({
    super.key,
    required this.initials,
    required this.color,
    this.size = 46,
    this.solid = false,
    this.dim = false,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    final edge = color.withValues(alpha: dim ? 0.55 : 1);
    final disc = SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: solid ? color : Color.alphaBlend(color.withValues(alpha: dim ? 0.08 : 0.16), AppColors.surfaceLow),
          border: Border.all(color: edge, width: size * (dim ? 0.035 : 0.055)),
        ),
        child: Center(
          // Names scale with the system font; the disc does not.
          child: MediaQuery.withNoTextScaling(
            child: Text(
              initials,
              maxLines: 1,
              style: AppType.heading.copyWith(
                fontSize: size * (initials.length > 1 ? 0.36 : 0.44),
                height: 1,
                fontWeight: FontWeight.w900,
                color: solid ? AppColors.onBright : (dim ? AppColors.textDim : AppColors.text),
              ),
            ),
          ),
        ),
      ),
    );
    final b = badge;
    if (b == null) return ExcludeSemantics(child: disc);
    final bs = size * 0.44;
    return ExcludeSemantics(
      child: SizedBox(
        width: size + bs * 0.18,
        height: size + bs * 0.18,
        child: Stack(
          children: [
            disc,
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: bs,
                height: bs,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.surfaceLow,
                  border: Border.all(color: edge, width: 1.2),
                ),
                child: Icon(b, size: bs * 0.62, color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A glove-sized chip that is a choice: outlined, filled with its colour when
/// chosen. (`Pill` is a state tag and never an action; the buttons do not
/// carry a selected state.)
class ChoiceTile extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool selected;
  final Color color;
  final VoidCallback? onTap;
  final String? semanticsHint;

  const ChoiceTile({
    super.key,
    required this.label,
    this.icon,
    this.selected = false,
    this.color = AppColors.accent,
    this.onTap,
    this.semanticsHint,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final fg = selected ? AppColors.onBright : (enabled ? AppColors.text : AppColors.textFaint);
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      hint: semanticsHint,
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.fast),
        constraints: const BoxConstraints(minHeight: Sizes.tap),
        decoration: BoxDecoration(
          color: selected ? color : AppColors.surface,
          borderRadius: BorderRadius.circular(Radii.md),
          border: Border.all(color: selected ? color : AppColors.hairline, width: 1.2),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap == null
                ? null
                : () {
                    Haptics.tick();
                    onTap!();
                  },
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

/// A line of quieter text inside a sheet or page that reports what went
/// wrong with the last attempt.
class ErrorLine extends StatelessWidget {
  final String? text;
  const ErrorLine(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return SwapFade(
      child: text == null
          ? const SizedBox(key: ValueKey('none'), width: double.infinity)
          : Padding(
              key: ValueKey(text),
              padding: const EdgeInsets.only(top: Space.md),
              child: Semantics(
                liveRegion: true,
                child: InlineBanner(tone: BannerTone.warning, title: text!),
              ),
            ),
    );
  }
}

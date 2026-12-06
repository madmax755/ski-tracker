import 'package:material_ui/material_ui.dart';

import 'buttons.dart';
import 'haptics.dart';
import 'tokens.dart';

/// What an [InlineBanner] is telling the user.
enum BannerTone {
  /// Good to know; nothing to do.
  info(AppColors.accent, Icons.info_outline),

  /// Something worked or is in a good state.
  success(AppColors.start, Icons.check_circle_outline),

  /// Still working, but something should be fixed.
  warning(AppColors.warning, Icons.warning_amber_rounded),

  /// Not working.
  error(AppColors.stop, Icons.error_outline);

  const BannerTone(this.color, this.icon);
  final Color color;
  final IconData icon;
}

/// A message inside the page flow about the state of things: a tinted bar
/// with an icon, a bold [title] and an optional [message]. With [onTap] the
/// whole banner is a button and shows a chevron (or [actionLabel]).
///
/// Use for conditions that persist ("Location is switched off"). For the
/// result of something the user just did, use `showSnack`.
///
/// On a narrow screen or at a large text size the [actionLabel] or
/// [trailing] widget moves under the text instead of squeezing it.
class InlineBanner extends StatelessWidget {
  final BannerTone tone;
  final String title;
  final String? message;
  final IconData? icon;
  final VoidCallback? onTap;

  /// Short label of what a tap does ("Fix"), shown instead of the chevron.
  final String? actionLabel;

  /// Custom widget at the right edge (a button, a spinner).
  final Widget? trailing;

  const InlineBanner({
    super.key,
    this.tone = BannerTone.info,
    required this.title,
    this.message,
    this.icon,
    this.onTap,
    this.actionLabel,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final color = tone.color;
    // Banners run the width of the page, so the page is the measure.
    final narrow = MediaQuery.sizeOf(context).width / ReadoutScale.of(context) < 340;
    final below = narrow && (trailing != null || (this.onTap != null && actionLabel != null));
    final action = actionLabel == null
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: Text(actionLabel!.toUpperCase(), style: AppType.label.copyWith(color: color))),
              if (below) Icon(Icons.chevron_right, size: 18, color: color),
            ],
          );
    final body = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: Sizes.tap + 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        child: Row(
          children: [
            Icon(icon ?? tone.icon, color: color, size: 26),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: AppType.body.copyWith(fontSize: 15, height: 1.25, fontWeight: FontWeight.w700)),
                  if (message != null) ...[
                    const SizedBox(height: Space.xxs),
                    Text(message!, style: AppType.caption.copyWith(color: AppColors.text.withValues(alpha: 0.82))),
                  ],
                  if (below) ...[
                    const SizedBox(height: Space.sm),
                    trailing ?? action!,
                  ],
                ],
              ),
            ),
            if (below)
              const SizedBox.shrink()
            else if (trailing != null) ...[
              const SizedBox(width: Space.sm),
              trailing!,
            ] else if (this.onTap != null) ...[
              const SizedBox(width: Space.sm),
              action ?? const Icon(Icons.chevron_right, color: AppColors.textDim),
            ],
          ],
        ),
      ),
    );
    final onTap = this.onTap;
    return Semantics(
      container: true,
      liveRegion: tone == BannerTone.warning || tone == BannerTone.error,
      button: onTap != null,
      child: Material(
        color: Color.alphaBlend(color.withValues(alpha: 0.12), AppColors.background),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.md),
          side: BorderSide(color: color.withValues(alpha: 0.9), width: 1.2),
        ),
        clipBehavior: Clip.antiAlias,
        child: onTap == null
            ? body
            : InkWell(
                onTap: () {
                  Haptics.tick();
                  onTap();
                },
                child: body,
              ),
      ),
    );
  }
}

/// What a screen or section shows when it has nothing yet: an icon, a short
/// [title], one or two sentences on how to fill it, and optionally the button
/// that does so. Zeros and blank lists are not an empty state.
///
/// [compact] is the in-section form (icon beside the text, no button gap) for
/// an empty part of a screen that has other content.
class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;
  final bool compact;
  final Color color;

  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
    this.compact = false,
    this.color = AppColors.accent,
  });

  @override
  Widget build(BuildContext context) {
    final disc = Container(
      width: compact ? 44 : 88,
      height: compact ? 44 : 88,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppColors.tintFill(color),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Icon(icon, size: compact ? 24 : 44, color: color),
    );
    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.xs),
        child: Row(
          children: [
            disc,
            const SizedBox(width: Space.md + 2),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: AppType.heading.copyWith(fontSize: 17)),
                  if (message != null) ...[
                    const SizedBox(height: Space.xxs),
                    Text(message!, style: AppType.caption),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Space.xxl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              disc,
              const SizedBox(height: Space.lg + 4),
              Text(title, textAlign: TextAlign.center, style: AppType.title),
              if (message != null) ...[
                const SizedBox(height: Space.sm),
                Text(message!, textAlign: TextAlign.center, style: AppType.body.copyWith(color: AppColors.textDim)),
              ],
              if (actionLabel != null) ...[
                const SizedBox(height: Space.xl),
                PrimaryButton(label: actionLabel!, icon: actionIcon, onPressed: onAction, size: ButtonSize.glove),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

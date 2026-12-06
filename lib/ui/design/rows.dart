import 'package:material_ui/material_ui.dart';

import 'fit.dart';
import 'haptics.dart';
import 'panel.dart';
import 'tokens.dart';

/// "TODAY": a section label with the accent tick and a hairline rule running
/// to the edge. [trailing] is a short read-out at the right ("08:12–15:40").
/// Write [title] in capitals.
class SectionHeader extends StatelessWidget {
  final String title;
  final String? trailing;
  final EdgeInsetsGeometry padding;

  const SectionHeader(this.title,
      {super.key, this.trailing, this.padding = const EdgeInsets.only(left: Space.xs, bottom: Space.sm + 2)});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: Padding(
        padding: padding,
        child: ReadoutScale(
          // The title takes what it needs, the rule whatever is left. When
          // title and trailing read-out do not fit on one line, the read-out
          // moves under the title rather than either being cut.
          child: LayoutBuilder(builder: (context, outer) {
            final trailing = this.trailing;
            final trailingStyle = AppType.monoLabel.copyWith(letterSpacing: 1);
            const tick = 3 + Space.sm;
            if (outer.maxWidth.isFinite) {
              double width(String text, TextStyle style) {
                final painter = TextPainter(
                  text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
                  maxLines: 1,
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                )..layout();
                final w = painter.width;
                painter.dispose();
                return w;
              }

              final needed = tick + width(title, AppType.overline) + (trailing == null ? 0 : Space.md + width(trailing, trailingStyle));
              if (needed > outer.maxWidth) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Level with the first line of the title.
                    SizedBox(
                      height: MediaQuery.textScalerOf(context).scale(AppType.overline.fontSize!) *
                          (AppType.overline.height ?? 1.2),
                      child: Center(child: Container(width: 3, height: 14, color: AppColors.accent)),
                    ),
                    const SizedBox(width: Space.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.overline),
                          if (trailing != null) ...[
                            const SizedBox(height: Space.xxs),
                            ShrinkToFit(
                              child: Text(trailing,
                                  maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: trailingStyle),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                );
              }
            }
            return Row(
              children: [
                Container(width: 3, height: 14, color: AppColors.accent),
                const SizedBox(width: Space.sm),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) => Row(
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: (box.maxWidth - Space.md).clamp(0.0, double.infinity)),
                          child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.overline),
                        ),
                        const SizedBox(width: Space.md),
                        const Expanded(child: Hairline()),
                      ],
                    ),
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: Space.md),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: outer.maxWidth * 0.5),
                    child: Text(trailing, maxLines: 1, overflow: TextOverflow.ellipsis, style: trailingStyle),
                  ),
                ],
              ],
            );
          }),
        ),
      ),
    );
  }
}

/// One line item: leading icon or disc, title, optional subtitle, optional
/// trailing widget or [value]. At least [Sizes.glove] tall. With [onTap] it
/// has ink, focus and button semantics, and shows a chevron unless
/// [chevron] is false.
///
/// It has no surface of its own: put rows in a [RowGroup] (settings-style
/// list in one card) or pass `card: true` for a stand-alone card per row
/// (friends, runs).
class ListRow extends StatelessWidget {
  final Widget? leading;
  final String title;
  final String? subtitle;

  /// Short right-aligned read-out in mono ("51 m", "09:42").
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool chevron;
  final bool card;
  final bool enabled;

  /// Lines the subtitle may take before it is cut with an ellipsis.
  final int subtitleLines;

  const ListRow({
    super.key,
    this.leading,
    required this.title,
    this.subtitle,
    this.value,
    this.trailing,
    this.onTap,
    this.chevron = true,
    this.card = false,
    this.enabled = true,
    this.subtitleLines = 3,
  });

  @override
  Widget build(BuildContext context) {
    final onTap = enabled ? this.onTap : null;
    final content = Opacity(
      opacity: enabled ? 1 : 0.45,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Sizes.glove),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
          child: Row(
            children: [
              if (leading != null) ...[
                IconTheme.merge(data: const IconThemeData(color: AppColors.textDim, size: 24), child: leading!),
                const SizedBox(width: Space.md + 2),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.heading.copyWith(fontSize: 17)),
                    if (subtitle != null) ...[
                      const SizedBox(height: Space.xxs),
                      Text(subtitle!, maxLines: subtitleLines, overflow: TextOverflow.ellipsis, style: AppType.caption),
                    ],
                  ],
                ),
              ),
              if (value != null) ...[
                const SizedBox(width: Space.md),
                Text(value!, style: AppType.mono.copyWith(fontSize: 15, color: AppColors.text)),
              ],
              if (trailing != null) ...[
                const SizedBox(width: Space.sm),
                trailing!,
              ],
              if (onTap != null && chevron && trailing == null) ...[
                const SizedBox(width: Space.xs),
                const Icon(Icons.chevron_right, color: AppColors.textFaint, size: 24),
              ],
            ],
          ),
        ),
      ),
    );
    if (card) return SurfaceCard(padding: EdgeInsets.zero, onTap: onTap, child: content);
    if (onTap == null) return content;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () {
              Haptics.tick();
              onTap();
            },
            child: content,
          ),
        ),
      ),
    );
  }
}

/// Several [ListRow]s in one card, separated by hairlines that start at the
/// text (past the leading icon). The settings-list building block.
class RowGroup extends StatelessWidget {
  final List<Widget> children;

  /// Left inset of the separators: 52 lines up with text after a 24 px icon;
  /// use 14 for rows without a leading widget.
  final double dividerIndent;
  const RowGroup({super.key, required this.children, this.dividerIndent = 52});

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < children.length; i++) ...[
            if (i > 0) Hairline(indent: dividerIndent),
            children[i],
          ],
        ],
      ),
    );
  }
}

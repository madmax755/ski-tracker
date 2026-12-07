import 'package:material_ui/material_ui.dart';

import '../../core/device_guidance.dart';
import '../theme.dart';
import '../widgets.dart';
import 'checklist.dart';

/// One line of the background checklist as a card: the state at the left,
/// what it is, what it protects against, and (when something is left to do)
/// the one button that fixes it.
///
/// By-hand steps the app cannot check also get an "I've done this" button;
/// once ticked off they can be un-ticked again.
class CheckCard extends StatelessWidget {
  final CheckItem item;

  /// Runs the item's fix. Null while another fix is running.
  final VoidCallback? onFix;

  /// Ticks a by-hand step off (true) or un-ticks it (false).
  final ValueChanged<bool>? onConfirm;

  /// This item's fix is running: its button waits.
  final bool busy;

  /// For the introduction, where nothing has gone wrong yet: something to do
  /// is shown as a plain request in the accent colour, not as a warning.
  final bool calm;

  const CheckCard({super.key, required this.item, this.onFix, this.onConfirm, this.busy = false, this.calm = false});

  @override
  Widget build(BuildContext context) {
    final c = item;
    final done = c.state == CheckState.done;
    final (IconData icon, Color color, String stateLabel) = switch (c.state) {
      CheckState.done => (Icons.check_circle, AppColors.start, 'Done'),
      CheckState.needsAction when calm => (Icons.radio_button_unchecked, AppColors.accent, 'Not allowed yet'),
      CheckState.needsAction => (Icons.error, AppColors.warning, 'Needs fixing'),
      CheckState.recommended => (Icons.radio_button_unchecked, AppColors.textDim, 'Recommended'),
      CheckState.cantTell => (Icons.radio_button_unchecked, AppColors.textDim, 'The app cannot check this'),
    };
    final base = DefaultTextStyle.of(context).style;
    final String? tag = switch (c.state) {
      CheckState.recommended => 'RECOMMENDED',
      CheckState.cantTell => 'BY HAND',
      _ => null,
    };
    return SurfaceCard(
      tint: c.state == CheckState.needsAction && !calm ? AppColors.warning : null,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Semantics(label: stateLabel, child: Icon(icon, color: color, size: 26)),
          ),
          const SizedBox(width: Space.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // The title first, level with the state icon; the tag under it.
                Text(c.title, style: base.merge(AppType.heading).copyWith(fontSize: 17)),
                if (tag != null) ...[
                  const SizedBox(height: Space.xxs),
                  Text(tag, style: base.merge(AppType.monoLabel).copyWith(letterSpacing: 1.4)),
                  const SizedBox(height: Space.xxs),
                ],
                const SizedBox(height: Space.xxs),
                Text(
                  c.manual && done ? 'Ticked off by you. ${c.protects}' : c.protects,
                  style: base.merge(AppType.caption),
                ),
                if (!done) ...[
                  if (c.path.isNotEmpty) ...[
                    const SizedBox(height: Space.sm + 2),
                    _PathBox(path: c.path),
                  ],
                  if (c.detail != null) ...[
                    const SizedBox(height: Space.sm),
                    Text(c.detail!, style: base.merge(AppType.caption).copyWith(color: AppColors.text)),
                  ],
                  // The fallback for when the system's prompt does not come
                  // up is for the checklist, not for a first introduction.
                  if (c.note != null && !calm) ...[
                    const SizedBox(height: Space.xs),
                    Text(c.note!, style: base.merge(AppType.caption).copyWith(fontSize: 13)),
                  ],
                  if (c.fix != null || c.manual) ...[
                    const SizedBox(height: Space.md),
                    if (c.manual) ...[
                      // By hand: a way there (when the app can offer one) and
                      // the tick, as two equal buttons.
                      if (c.fix != null) ...[
                        SecondaryButton(label: c.fixLabel!, icon: Icons.open_in_new, onPressed: onFix),
                        const SizedBox(height: Space.sm),
                      ],
                      SecondaryButton(
                        label: "I've done this",
                        icon: Icons.check,
                        semanticLabel: 'Mark as done: ${c.title}',
                        onPressed: onConfirm == null ? null : () => onConfirm!(true),
                      ),
                    ] else
                      Align(
                        alignment: Alignment.centerLeft,
                        child: _FixButton(
                          label: c.fixLabel!,
                          primary: c.state == CheckState.needsAction,
                          color: calm ? AppColors.accent : AppColors.warning,
                          busy: busy,
                          onPressed: onFix,
                        ),
                      ),
                  ],
                ],
              ],
            ),
          ),
          if (c.manual && done && onConfirm != null) UndoTickButton(onPressed: () => onConfirm!(false)),
        ],
      ),
    );
  }
}

/// Takes back an "I've done this": a word, not a bare arrow.
class UndoTickButton extends StatelessWidget {
  final VoidCallback onPressed;
  const UndoTickButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) => Tooltip(
        message: 'Mark as not done',
        child: TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(Sizes.tap, Sizes.tap), foregroundColor: AppColors.textDim),
          onPressed: onPressed,
          child: const Text('Undo'),
        ),
      );
}

/// The button that fixes a check: solid when the check needs fixing, outlined
/// when it is only recommended.
class _FixButton extends StatelessWidget {
  final String label;
  final bool primary;
  final Color color;
  final bool busy;
  final VoidCallback? onPressed;
  const _FixButton(
      {required this.label, required this.primary, required this.color, required this.busy, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return primary
        ? PrimaryButton(label: label, expand: false, color: color, busy: busy, onPressed: onPressed)
        : SecondaryButton(label: label, expand: false, busy: busy, onPressed: onPressed);
  }
}

/// A menu path as an instrument read-out: "Settings › Apps › Fall Line".
class _PathBox extends StatelessWidget {
  final List<String> path;
  const _PathBox({required this.path});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Where: ${path.join(', then ')}',
      excludeSemantics: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        decoration: BoxDecoration(
          color: AppColors.background,
          borderRadius: BorderRadius.circular(Radii.sm),
          border: Border.all(color: AppColors.hairline),
        ),
        child: Text(
          formatGuidancePath(path),
          style: DefaultTextStyle.of(context).style.merge(AppType.mono).copyWith(height: 1.45, color: AppColors.text),
        ),
      ),
    );
  }
}


import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/motion_classifier.dart';
import '../../services/permissions.dart';
import '../setup/checklist.dart';
import '../theme.dart';
import '../widgets.dart';

enum CheckLevel { ok, note, warn, block }

class ReadinessCheck {
  final CheckLevel level;
  final String text;
  final bool fixable;
  const ReadinessCheck(this.level, this.text, {this.fixable = false});
}

/// What the ready panel says: is everything set for a day in the pocket?
/// A reading of the background checklist ([RecordingChecklist]), in its
/// words: open items are listed by the titles they have there.
class Readiness {
  final List<ReadinessCheck> checks;

  /// The checklist's count of what is left; null while still asking.
  final ChecklistSummary? summary;
  const Readiness(this.checks, this.summary);

  /// Still asking the system.
  bool get pending => summary == null;

  /// Recording cannot work at all until this is fixed.
  bool get blocked => checks.any((c) => c.level == CheckLevel.block);

  /// Something the app can see is wrong.
  bool get warned => (summary?.toFix ?? 0) > 0;

  /// Nothing is wrong and nothing is asked of the user.
  bool get clear =>
      !pending && !blocked && !warned && checks.every((c) => c.level == CheckLevel.ok || (c.level == CheckLevel.note && !c.fixable));

  static Readiness of(RecordingChecklist? list, String? sharing) {
    final share = [if (sharing != null) ReadinessCheck(CheckLevel.note, sharing)];
    if (list == null) {
      return Readiness([const ReadinessCheck(CheckLevel.note, 'Checking location and permissions…'), ...share], null);
    }
    final summary = list.summary;
    bool open(CheckItem c) => c.state == CheckState.needsAction && !c.optional;
    final lines = <ReadinessCheck>[
      for (final c in list.checks)
        if (open(c))
          switch (c.id) {
            'location-on' => ReadinessCheck(CheckLevel.block, c.title, fixable: true),
            // START asks for it: not yet a fault.
            'location-permission' when c.fix == FixAction.requestLocation =>
              ReadinessCheck(CheckLevel.warn, '${c.title} (asked at START)', fixable: true),
            _ => ReadinessCheck(CheckLevel.warn, c.title, fixable: true),
          },
    ];
    // What is in order, in two lines rather than one per check.
    const location = {'location-on', 'location-permission'};
    if (!list.checks.any((c) => location.contains(c.id) && open(c))) {
      lines.add(const ReadinessCheck(CheckLevel.ok, 'Location on, precise'));
    }
    if (!list.checks.any((c) => !location.contains(c.id) && open(c))) {
      lines.add(const ReadinessCheck(CheckLevel.ok, 'Keeps recording with the screen off'));
    }
    if (summary.toCheck > 0) lines.add(ReadinessCheck(CheckLevel.note, summary.toCheckLine, fixable: true));
    return Readiness([...lines, ...share], summary);
  }
}

class ReadyPanel extends StatelessWidget {
  final Readiness readiness;
  final DayStats today;

  /// On a short screen: only the lines that ask for something.
  final bool compact;
  final VoidCallback onFix;
  const ReadyPanel({super.key, required this.readiness, required this.today, required this.compact, required this.onFix});

  @override
  Widget build(BuildContext context) {
    final r = readiness;
    final String headline;
    final String detail;
    final summary = r.summary;
    if (r.blocked) {
      headline = 'Turn location on to record';
      detail = 'Location is switched off on this phone. Nothing can be recorded without GPS.';
    } else if (summary != null && summary.toFix > 0) {
      // The checklist's own words.
      headline = summary.headline;
      detail = summary.detail;
    } else if (!today.isEmpty) {
      headline = 'Ready for more';
      detail = 'START adds to today\'s numbers below.';
    } else {
      // The pill says ready: the headline says what to do.
      headline = 'Start, then put it away';
      detail = 'Lifts and runs log themselves.';
    }
    // The green ticks are reassurance; where room is short the pill says it.
    final lines = [
      for (final c in r.checks)
        if (!compact || c.level != CheckLevel.ok) c,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: r.blocked
                    ? const Pill(
                        label: 'LOCATION OFF', icon: Icons.location_off, color: AppColors.warning, size: PillSize.large)
                    : Pill(
                        // The checklist's verdict, word for word.
                        label: summary?.verdict ?? 'READY',
                        icon: r.warned
                            ? Icons.error
                            : (summary?.complete ?? false)
                                ? Icons.check_circle_outline
                                : Icons.radio_button_unchecked,
                        color: r.warned
                            ? AppColors.warning
                            : (summary?.complete ?? false)
                                ? AppColors.start
                                : AppColors.idle,
                        size: PillSize.large,
                      ),
              ),
            ),
            const SizedBox(width: Space.sm),
            ReadoutScale(
              child: Text(DateFormat('EEE d MMM').format(DateTime.now()).toUpperCase(), style: AppType.monoLabel),
            ),
          ],
        ),
        const SizedBox(height: Space.lg),
        Text(headline, style: AppType.title),
        const SizedBox(height: Space.xs),
        Text(detail, style: AppType.body.copyWith(color: AppColors.textDim)),
        if (lines.isNotEmpty) ...[
          const SizedBox(height: Space.md + 2),
          const Hairline(),
          const SizedBox(height: Space.sm),
          for (final c in lines) CheckRow(check: c, onTap: c.fixable ? onFix : null),
        ] else
          const SizedBox(height: Space.xs),
      ],
    );
  }
}

class CheckRow extends StatelessWidget {
  final ReadinessCheck check;
  final VoidCallback? onTap;
  const CheckRow({super.key, required this.check, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final (IconData icon, Color color) = switch (check.level) {
      CheckLevel.ok => (Icons.check_circle, AppColors.start),
      CheckLevel.note => (Icons.info_outline, AppColors.textDim),
      CheckLevel.warn => (Icons.error, AppColors.warning),
      CheckLevel.block => (Icons.error, AppColors.warning),
    };
    final attention = check.level == CheckLevel.warn || check.level == CheckLevel.block;
    final onTap = this.onTap;
    final row = ConstrainedBox(
      // Rows that lead somewhere are full touch targets; the rest sit closer.
      constraints: BoxConstraints(minHeight: onTap == null ? 36 : Sizes.tap),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Icon(icon, size: 22, color: color),
            const SizedBox(width: Space.md),
            Expanded(
              child: Text(
                check.text,
                style: AppType.body.copyWith(
                  fontSize: 15,
                  height: 1.25,
                  fontWeight: attention ? FontWeight.w700 : FontWeight.w600,
                  color: attention ? AppColors.text : AppColors.textDim,
                ),
              ),
            ),
            if (onTap != null)
              Icon(Icons.chevron_right, size: 22, color: attention ? AppColors.warning : AppColors.textFaint),
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    return MergeSemantics(
      child: Semantics(
        button: true,
        hint: 'Opens the background recording checklist',
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(borderRadius: BorderRadius.circular(Radii.sm), onTap: onTap, child: row),
        ),
      ),
    );
  }
}

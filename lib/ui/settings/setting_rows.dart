import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../widgets.dart';

/// A settings group: its label, then its rows in one card.
class SettingsGroup extends StatelessWidget {
  /// In capitals: "RECORDING".
  final String title;
  final List<Widget> children;

  /// A sentence under the card, for what the rows cannot say themselves.
  final String? footnote;

  const SettingsGroup({super.key, required this.title, required this.children, this.footnote});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          SectionHeader(title),
          RowGroup(children: children),
          if (footnote != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.xs, Space.sm, Space.xs, 0),
              child: Text(footnote!, style: DefaultTextStyle.of(context).style.merge(AppType.caption)),
            ),
        ],
      ),
    );
  }
}

/// An on/off setting: the whole row toggles, and reads as one switch to a
/// screen reader.
class SwitchRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;

  /// Null disables the row.
  final ValueChanged<bool>? onChanged;

  const SwitchRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    return MergeSemantics(
      child: ListRow(
        subtitleLines: 6,
        leading: Icon(icon),
        title: title,
        subtitle: subtitle,
        enabled: onChanged != null,
        chevron: false,
        onTap: onChanged == null ? null : () => onChanged(!value),
        // The row is the control; the switch only shows the state.
        trailing: ExcludeFocus(child: Switch(value: value, onChanged: onChanged)),
      ),
    );
  }
}

/// A row that is busy doing something shows this where its icon was.
class RowSpinner extends StatelessWidget {
  const RowSpinner({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Working',
        child: const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3)),
      );
}

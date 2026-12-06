import 'package:material_ui/material_ui.dart';

import '../../core/friends/models.dart';
import '../theme.dart';
import '../widgets.dart';
import 'friend_view.dart';
import 'kit.dart';
import 'member_row.dart';

/// A status that takes one tap, and how long it stays up.
class StatusPreset {
  final String text;
  final IconData icon;
  final Duration ttl;
  const StatusPreset(this.text, this.icon, this.ttl);
}

/// Lunch is long, "at the top" is over in minutes: each lasts about as long
/// as it stays true.
const List<StatusPreset> statusPresets = [
  StatusPreset('Lunch', Icons.restaurant, Duration(minutes: 60)),
  StatusPreset('Heading down', Icons.south_east, Duration(minutes: 30)),
  StatusPreset('At the top', Icons.terrain, Duration(minutes: 20)),
  StatusPreset('Last run', Icons.sports_score, Duration(minutes: 45)),
];

/// Me, pinned above the friends: whether the group sees me (with the switch
/// for it) and my quick status. Kept low so the friends start on the first
/// screen.
class MePanel extends StatelessWidget {
  final String name;
  final String initials;

  /// What I am doing, for screen readers ("Skiing Jerusalem (red)").
  final String activityLine;
  final Color color;

  final bool sharing;
  final String sharingDetail;

  /// Null when there is nothing to switch (no longer in the group).
  final ValueChanged<bool>? onSharingChanged;

  /// False for a server without quick statuses: that part is left out.
  final bool statusSupported;
  final MemberStatus? status;
  final int? serverNowMs;

  /// The status being sent right now, shown as chosen until the answer is in.
  final String? pendingStatus;
  final ValueChanged<StatusPreset> onPreset;
  final VoidCallback onCustomStatus;
  final VoidCallback onClearStatus;
  final VoidCallback? onDetails;

  const MePanel({
    super.key,
    required this.name,
    required this.initials,
    required this.activityLine,
    required this.color,
    required this.sharing,
    required this.sharingDetail,
    required this.onSharingChanged,
    required this.statusSupported,
    required this.onPreset,
    required this.onCustomStatus,
    required this.onClearStatus,
    this.status,
    this.serverNowMs,
    this.pendingStatus,
    this.onDetails,
  });

  @override
  Widget build(BuildContext context) {
    final s = status;
    final now = serverNowMs;
    final current = pendingStatus ?? s?.text;
    final busy = pendingStatus != null;
    return GlassPanel(
      tint: AppColors.accent,
      padding: EdgeInsets.zero,
      // Ink for the rows inside needs a Material above the panel's gradient.
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    container: true,
                    button: onDetails != null,
                    label: '$name, you. $activityLine. $sharingDetail',
                    excludeSemantics: true,
                    onTap: onDetails,
                    child: InkWell(
                      onTap: onDetails,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.xs, Space.md),
                        child: Row(
                          children: [
                            FriendAvatar(initials: initials, color: color, solid: true),
                            const SizedBox(width: Space.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('$name (you)',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppType.heading.copyWith(height: 1.2, fontWeight: FontWeight.w800)),
                                  const SizedBox(height: Space.xxs),
                                  Text(sharingDetail,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppType.caption.copyWith(height: 1.25)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (onSharingChanged != null)
                  Semantics(
                    label: 'Share my position',
                    child: Padding(
                      padding: const EdgeInsets.only(right: Space.sm),
                      child: Switch(value: sharing, onChanged: onSharingChanged),
                    ),
                  ),
              ],
            ),
            if (statusSupported) ...[
              const Hairline(),
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 10, 0, Space.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(left: 14, bottom: Space.sm),
                      child: Text('TELL THE GROUP', style: AppType.monoLabel),
                    ),
                    SwapFade(
                      alignment: Alignment.topLeft,
                      child: s == null
                          ? const SizedBox(key: ValueKey('none'), width: double.infinity)
                          : Padding(
                              key: ValueKey('status ${s.text} ${s.setAt}'),
                              padding: const EdgeInsets.fromLTRB(Space.md, 0, Space.xs, Space.sm),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: StatusBubble(
                                        text: s.text,
                                        detail: now == null ? null : formatTimeLeft(s.expiresAt - now),
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Clear my status',
                                    constraints: const BoxConstraints(minWidth: Sizes.tap, minHeight: Sizes.tap),
                                    icon: const Icon(Icons.close, color: AppColors.textDim),
                                    onPressed: busy ? null : onClearStatus,
                                  ),
                                ],
                              ),
                            ),
                    ),
                    // One row that scrolls sideways: the friends below stay
                    // on the first screen.
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: Space.md),
                      child: Row(
                        children: [
                          for (final p in statusPresets)
                            Padding(
                              padding: const EdgeInsets.only(right: Space.sm),
                              child: ChoiceTile(
                                label: p.text,
                                icon: p.icon,
                                selected: current == p.text,
                                onTap: busy ? null : () => onPreset(p),
                                semanticsHint: 'Tells the group for ${p.ttl.inMinutes} minutes',
                              ),
                            ),
                          ChoiceTile(
                            label: 'Custom',
                            icon: Icons.edit,
                            selected: current != null && !statusPresets.any((p) => p.text == current),
                            onTap: busy ? null : onCustomStatus,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

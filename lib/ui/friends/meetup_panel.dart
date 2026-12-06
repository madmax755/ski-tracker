import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/friends/models.dart';
import '../../core/friends/whereabouts.dart';
import '../theme.dart';
import '../widgets.dart';
import 'friend_view.dart';

/// The group's meet-up point, large enough to be the first thing read: where,
/// when, how far from me, who set it.
class MeetupPanel extends StatelessWidget {
  final MeetPoint meetup;

  /// Where it is seen from me; null when my position is not known.
  final RelativePosition? relative;

  /// The lift or piste it is on, used as its name when it was set without one.
  final Whereabouts? where;
  final int? serverNowMs;
  final bool setByMe;
  final bool busy;
  final VoidCallback onShowOnMap;
  final VoidCallback onChange;
  final VoidCallback onClear;

  const MeetupPanel({
    super.key,
    required this.meetup,
    required this.onShowOnMap,
    required this.onChange,
    required this.onClear,
    this.relative,
    this.where,
    this.serverNowMs,
    this.setByMe = false,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final m = meetup;
    final time = m.timeLocal;
    final title = m.label ?? (where == null ? 'Meet-up point' : 'At ${where!.text}');
    final now = serverNowMs;
    final setAgo = now == null || m.setAt == 0 ? null : formatAgo(now - m.setAt);
    final by = 'Set by ${setByMe ? 'you' : m.setByName}${setAgo == null ? '' : ' · $setAgo'}';
    final timeText = time == null ? null : '${formatTimeOfDay(time)} · ${formatUntil(time, DateTime.now())}';
    final spoken = [
      'Meet-up point: $title',
      if (time != null) 'at ${formatTimeOfDay(time)}, ${formatUntil(time, DateTime.now())}',
      if (relative != null) relative!.summary,
      by,
    ].join('. ');
    return GlassPanel(
      tint: meetupColor,
      glow: true,
      padding: const EdgeInsets.fromLTRB(14, 14, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            container: true,
            label: spoken,
            excludeSemantics: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const IconDisc(icon: Icons.flag_rounded, color: meetupColor, size: 46),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('MEET-UP', style: AppType.monoLabel.copyWith(color: meetupColor)),
                      const SizedBox(height: Space.xxs),
                      Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.title.copyWith(fontSize: 22)),
                      if (timeText != null)
                        Padding(
                          padding: const EdgeInsets.only(top: Space.xxs),
                          child: Text(timeText, style: AppType.mono.copyWith(fontSize: 16, fontWeight: FontWeight.w700, color: meetupColor)),
                        ),
                      if (relative != null)
                        Padding(
                          padding: const EdgeInsets.only(top: Space.xs),
                          child: Text(relative!.summary, style: AppType.body.copyWith(fontSize: 15, fontWeight: FontWeight.w600)),
                        ),
                      Padding(
                        padding: const EdgeInsets.only(top: Space.xxs),
                        child: Text(by, style: AppType.caption.copyWith(fontSize: 13)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: Space.md),
          Row(
            children: [
              Expanded(
                child: PrimaryButton(label: 'Show on map', icon: Icons.map_outlined, color: meetupColor, onPressed: onShowOnMap),
              ),
              const SizedBox(width: Space.xs),
              IconButton(
                tooltip: 'Change the meet-up point',
                constraints: const BoxConstraints(minWidth: Sizes.tap, minHeight: Sizes.tap),
                icon: Icon(Icons.edit_outlined, color: busy ? AppColors.textFaint : AppColors.text),
                onPressed: busy ? null : onChange,
              ),
              IconButton(
                tooltip: 'Clear the meet-up point',
                constraints: const BoxConstraints(minWidth: Sizes.tap, minHeight: Sizes.tap),
                icon: Icon(Icons.delete_outline, color: busy ? AppColors.textFaint : AppColors.textDim),
                onPressed: busy ? null : onClear,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

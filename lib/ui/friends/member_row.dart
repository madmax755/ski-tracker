import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/friends/whereabouts.dart';
import '../theme.dart';
import '../widgets.dart';
import 'friend_view.dart';
import 'kit.dart';

/// A piste's difficulty as a coloured dot, a lift as the amber lift icon.
class WhereGlyph extends StatelessWidget {
  final Whereabouts where;
  final bool dim;
  const WhereGlyph(this.where, {super.key, this.dim = false});

  @override
  Widget build(BuildContext context) {
    if (!where.isPiste) {
      return Icon(Icons.cable, size: 15, color: dim ? AppColors.textDim : AppColors.lift);
    }
    final c = difficultyColor(where.difficulty);
    return Container(
      width: 11,
      height: 11,
      decoration: BoxDecoration(
        color: dim ? c.withValues(alpha: 0.6) : c,
        shape: BoxShape.circle,
        // A black piste would vanish on the panel without an edge.
        border: Border.all(color: Colors.white.withValues(alpha: 0.5), width: 0.8),
      ),
    );
  }
}

/// "Lunch at Chalet 2000" as a small speech bubble.
class StatusBubble extends StatelessWidget {
  final String text;
  final String? detail;
  const StatusBubble({super.key, required this.text, this.detail});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
      decoration: BoxDecoration(
        color: AppColors.accent.withValues(alpha: 0.10),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(3),
          topRight: Radius.circular(11),
          bottomLeft: Radius.circular(11),
          bottomRight: Radius.circular(11),
        ),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.chat_bubble_rounded, size: 13, color: AppColors.accent),
          const SizedBox(width: 6),
          Flexible(
            child: Text.rich(
              TextSpan(
                text: text,
                children: [
                  if (detail != null)
                    TextSpan(
                      text: '  $detail',
                      style: AppType.caption.copyWith(fontSize: 13),
                    ),
                ],
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppType.body.copyWith(fontSize: 14, height: 1.25, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

/// One friend in the list: who, what they are doing where, how far and which
/// way, how fresh. Tap shows them on the map; the trailing button (or a long
/// press) opens the details.
class FriendRow extends StatelessWidget {
  final FriendView friend;
  final VoidCallback? onShowOnMap;
  final VoidCallback onDetails;

  const FriendRow({super.key, required this.friend, required this.onShowOnMap, required this.onDetails});

  @override
  Widget build(BuildContext context) {
    final f = friend;
    final live = f.isLive;
    final rel = f.relative;
    final age = f.ageMs;

    final IconData? badge = switch (f.freshness) {
      Freshness.live => f.activity == null ? null : activityIcon(f.activity!),
      Freshness.stale => Icons.schedule,
      Freshness.never => null,
    };

    return LayoutBuilder(builder: (context, box) {
      // A read-out column for the distance needs room; on a narrow phone or
      // with large text the distance joins the small line instead.
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final wide = box.maxWidth >= 340 * scale && rel != null;

      final Widget headline;
      switch (f.freshness) {
        case Freshness.live:
          headline = Row(
            children: [
              if (f.where != null) ...[WhereGlyph(f.where!), const SizedBox(width: 6)],
              Flexible(
                child: Text(
                  f.activityPhrase,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.body.copyWith(
                      fontSize: 15, height: 1.25, fontWeight: FontWeight.w700, color: f.where == null ? f.color : AppColors.text),
                ),
              ),
            ],
          );
        case Freshness.stale:
          headline = Text(
            'Last seen ${formatAgo(age ?? 0)}',
            style: AppType.caption.copyWith(fontSize: 15, height: 1.25, fontWeight: FontWeight.w600),
          );
        case Freshness.never:
          headline = Text('No position shared yet', style: AppType.caption.copyWith(fontSize: 15, height: 1.25));
      }

      final alt = f.member.position?.alt;
      final meta = <String>[
        if (!live && f.where != null) 'near ${f.where!.text}',
        if (!wide && rel != null) rel.distanceM < 15 ? 'right here' : '${rel.distanceText} ${rel.compass}',
        if (live && age != null) formatAgo(age),
        if (live && f.where == null && alt != null) '${formatMetres(alt)} m',
      ];

      return Opacity(
        opacity: f.freshness == Freshness.never ? 0.72 : 1,
        child: Semantics(
          hint: f.hasPosition ? 'Shows ${f.name} on the map. Long press for details' : 'Opens details',
          child: SurfaceCard(
            padding: const EdgeInsets.fromLTRB(Space.md, 10, Space.xs, 10),
            semanticLabel: f.spoken,
            onTap: f.hasPosition ? onShowOnMap : onDetails,
            onLongPress: onDetails,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Row(
                children: [
                  FriendAvatar(initials: f.initials, color: f.color, dim: !live, badge: badge),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                f.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppType.heading.copyWith(
                                    height: 1.2, fontWeight: FontWeight.w800, color: live ? AppColors.text : AppColors.textDim),
                              ),
                            ),
                            if (f.lowBattery) ...[const SizedBox(width: 8), _LowBattery(f.member.battery!)],
                          ],
                        ),
                        const SizedBox(height: 2),
                        headline,
                        if (meta.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(meta.join(' · '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: monoValue(size: 12.5, color: AppColors.textDim, weight: FontWeight.w600)),
                          ),
                        if (f.status != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: StatusBubble(text: f.status!.text),
                          ),
                      ],
                    ),
                  ),
                  if (wide) ...[const SizedBox(width: 8), _DistanceReadout(rel, dim: !live)],
                  IconButton(
                    tooltip: 'Details',
                    constraints: const BoxConstraints(minWidth: 44, minHeight: Sizes.tap),
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.more_vert, color: AppColors.textDim),
                    onPressed: onDetails,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    });
  }
}

class _LowBattery extends StatelessWidget {
  final int percent;
  const _LowBattery(this.percent);

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.battery_alert, size: 16, color: AppColors.stop),
        Text('$percent%', style: monoValue(size: 12.5, color: AppColors.stop)),
      ],
    );
  }
}

/// "350 m" over "NE" and the height difference: where to look and how far.
class _DistanceReadout extends StatelessWidget {
  final RelativePosition rel;
  final bool dim;
  const _DistanceReadout(this.rel, {this.dim = false});

  @override
  Widget build(BuildContext context) {
    final here = rel.distanceM < 15;
    final dz = rel.altitudeDiffM;
    final showDz = dz != null && dz.abs() >= 10;
    final main = dim ? AppColors.textDim : AppColors.text;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(here ? 'here' : rel.distanceText, style: monoValue(size: 17, color: main, weight: FontWeight.w800)),
        if (!here) Text(rel.compass, style: monoValue(size: 12.5, color: dim ? AppColors.textDim : AppColors.accent)),
        if (showDz)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(dz > 0 ? Icons.arrow_upward : Icons.arrow_downward, size: 12, color: AppColors.textDim),
              Text('${(dz.abs() / 10).round() * 10} m',
                  style: monoValue(size: 12.5, color: AppColors.textDim, weight: FontWeight.w600)),
            ],
          ),
      ],
    );
  }
}

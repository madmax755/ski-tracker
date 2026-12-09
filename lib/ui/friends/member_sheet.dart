import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'distance.dart';
import 'friend_view.dart';
import 'kit.dart';
import 'member_row.dart';

/// Everything known about one member: where they are in words, how far and
/// which way, how fresh that is, their day so far. [view] is asked again on
/// every sync so the sheet stays live while it is open.
Future<void> showMemberSheet(
  BuildContext context, {
  required FriendView? Function() view,
  VoidCallback? onShowOnMap,
  VoidCallback? onMeetHere,
  VoidCallback? onDirections,
}) {
  final first = view();
  if (first == null) return Future.value();
  final navigator = Navigator.of(context);
  // The sheet is the top route while its buttons can be pressed.
  VoidCallback closeThen(VoidCallback action) => () {
        navigator.pop();
        action();
      };
  Widget live(Widget Function(FriendView? v) build) =>
      ListenableBuilder(listenable: AppScope.of(context).friends, builder: (context, _) => build(view()));
  return showAppSheet<void>(
    context,
    title: first.isMe ? '${first.name} (you)' : first.name,
    builder: (_) => live(
      (v) => v == null ? const Text('No longer in the group.', style: AppType.caption) : _MemberDetails(friend: v),
    ),
    // Below the scrolling part, so they are in reach however long the facts
    // are; they follow the syncs like the rest of the sheet.
    actions: [
      if (onDirections != null)
        live((v) => PrimaryButton(
              label: 'Directions to ${_firstName(first.name)}',
              icon: Icons.directions_rounded,
              size: ButtonSize.glove,
              onPressed: v != null && v.hasPosition ? closeThen(onDirections) : null,
            )),
      if (onShowOnMap != null)
        live((v) => onDirections == null
            ? PrimaryButton(
                label: 'Show on map',
                icon: Icons.map_outlined,
                size: ButtonSize.glove,
                onPressed: v != null && v.hasPosition ? closeThen(onShowOnMap) : null,
              )
            : SecondaryButton(
                label: 'Show on map',
                icon: Icons.map_outlined,
                onPressed: v != null && v.hasPosition ? closeThen(onShowOnMap) : null,
              )),
      if (onMeetHere != null)
        live((v) => SecondaryButton(
              label: 'Meet where ${_firstName(first.name)} is',
              icon: Icons.flag_outlined,
              onPressed: v != null && v.isLive ? closeThen(onMeetHere) : null,
            )),
    ],
  );
}

class _MemberDetails extends StatelessWidget {
  final FriendView friend;
  const _MemberDetails({required this.friend});

  @override
  Widget build(BuildContext context) {
    final f = friend;
    final engine = AppScope.of(context).friends.engine;
    final now = engine.serverNowMs;
    final pos = f.member.position;
    final rel = f.relative;
    final dz = rel?.altitudeDiffM;
    final stats = f.member.stats;
    final today = dayKey(DateTime.now());
    final status = f.status;

    final String headline = switch (f.freshness) {
      Freshness.live => f.activityPhrase,
      Freshness.stale => f.where == null ? 'Last seen ${formatAgo(f.ageMs ?? 0)}' : 'Last seen near ${f.where!.text}',
      Freshness.never => f.isMe
          ? 'Start recording to share your position'
          // The server forgets a position two hours after the last one.
          : f.ageMs == null
              ? 'Has not shared a position yet'
              : 'Not sharing now · last here ${formatAgo(f.ageMs!)}',
    };

    final facts = <(IconData, String, String)>[
      if (rel != null) (Icons.near_me_outlined, 'From you', rel.awayWord),
      if (dz != null)
        dz.abs() < 10
            ? (Icons.height, 'Height', 'Same as yours')
            : (Icons.height, dz > 0 ? 'Above you' : 'Below you', '${formatMetres((dz.abs() / 10).round() * 10.0)} m'),
      if (f.ageMs != null && pos != null) (Icons.schedule, 'Updated', formatAgo(f.ageMs!)),
      if (pos?.alt != null) (Icons.terrain, 'Altitude', '${formatMetres(pos!.alt!)} m'),
      if (f.isLive && (pos?.speed ?? 0) > 1) (Icons.speed, 'Speed', '${formatSpeed(pos!.speed!)} $speedUnit'),
      if (f.member.battery != null && pos != null)
        (f.lowBattery ? Icons.battery_alert : Icons.battery_std, 'Phone battery', '${f.member.battery}%'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            FriendAvatar(
              initials: f.initials,
              color: f.isMe ? AppColors.accent : f.color,
              size: 54,
              solid: f.isMe,
              dim: !f.isLive && !f.isMe,
              badge: f.isLive && f.activity != null ? activityIcon(f.activity!) : null,
            ),
            const SizedBox(width: Space.md),
            Expanded(
              child: Row(
                children: [
                  if (f.isLive && f.where != null) ...[WhereGlyph(f.where!), const SizedBox(width: 6)],
                  Flexible(
                    child: Text(
                      headline,
                      style: AppType.heading.copyWith(color: f.isLive ? AppColors.text : AppColors.textDim),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (status != null) ...[
          const SizedBox(height: Space.md),
          Align(
            alignment: Alignment.centerLeft,
            child: StatusBubble(
              text: status.text,
              detail: now == null ? null : formatTimeLeft(status.expiresAt - now),
            ),
          ),
        ],
        if (facts.isNotEmpty) ...[
          const SizedBox(height: Space.lg),
          FactCard(rows: [
            for (final (icon, label, value) in facts)
              FactRow(icon: icon, label: label, value: value, warn: icon == Icons.battery_alert),
          ]),
        ],
        const SizedBox(height: Space.lg),
        const SectionHeader('TODAY'),
        if (stats != null && stats.day == today)
          StatGrid(
            size: StatSize.compact,
            tiles: [
              StatTile(label: 'Runs', value: '${stats.runs ?? 0}', icon: Icons.downhill_skiing, size: StatSize.compact),
              StatTile(label: 'Vertical', value: formatMetres(stats.verticalM ?? 0), unit: 'm', icon: Icons.south_east, size: StatSize.compact),
              StatTile(label: 'Distance', value: formatDistance(stats.distanceM ?? 0), unit: distanceUnit, icon: Icons.straighten, size: StatSize.compact),
              StatTile(label: 'Top speed', value: formatSpeed(stats.topSpeed ?? 0), unit: speedUnit, icon: Icons.speed, size: StatSize.compact),
            ],
          )
        else
          Text(
            f.isMe ? 'Nothing recorded yet today.' : '${f.name} has not recorded today, or their app does not share the numbers.',
            style: AppType.caption,
          ),
      ],
    );
  }
}

String _firstName(String name) {
  final first = name.trim().split(RegExp(r'\s+')).first;
  return first.length > 14 ? '${first.substring(0, 13)}…' : first;
}

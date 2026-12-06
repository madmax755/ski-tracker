import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../services/app.dart';
import '../theme.dart';
import '../widgets.dart';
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
      ListenableBuilder(listenable: App.instance.friends, builder: (context, _) => build(view()));
  return showAppSheet<void>(
    context,
    title: first.isMe ? '${first.name} (you)' : first.name,
    builder: (_) => live(
      (v) => v == null ? const Text('No longer in the group.', style: AppType.caption) : _MemberDetails(friend: v),
    ),
    // Below the scrolling part, so they are in reach however long the facts
    // are; they follow the syncs like the rest of the sheet.
    actions: [
      if (onShowOnMap != null)
        live((v) => PrimaryButton(
              label: 'Show on map',
              icon: Icons.map_outlined,
              size: ButtonSize.glove,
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
    final engine = App.instance.friends.engine;
    final now = engine.serverNowMs;
    final pos = f.member.position;
    final rel = f.relative;
    final stats = f.member.stats;
    final today = dayKey(DateTime.now());
    final status = f.status;

    final String headline = switch (f.freshness) {
      Freshness.live => f.activityPhrase,
      Freshness.stale => f.where == null ? 'Last seen ${formatAgo(f.ageMs ?? 0)}' : 'Last seen near ${f.where!.text}',
      Freshness.never => f.isMe ? 'Start recording to share your position' : 'Has not shared a position yet',
    };

    final facts = <(IconData, String, String)>[
      if (rel != null) (Icons.near_me_outlined, 'From you', rel.distanceM < 15 ? 'Right here' : '${rel.distanceText} ${rel.compassWord}'),
      if (rel?.altitudeText != null) (Icons.height, 'Height', _capital(rel!.altitudeText!)),
      if (f.ageMs != null && pos != null) (Icons.schedule, 'Position from', formatAgo(f.ageMs!)),
      if (pos?.alt != null) (Icons.terrain, 'Altitude', '${formatMetres(pos!.alt!)} m'),
      if (f.isLive && (pos?.speed ?? 0) > 1) (Icons.speed, 'Speed', '${formatKmh(pos!.speed!)} km/h'),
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
          SurfaceCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: Space.xs),
            child: Column(
              children: [
                for (var i = 0; i < facts.length; i++) ...[
                  if (i > 0) const Hairline(),
                  _Fact(icon: facts[i].$1, label: facts[i].$2, value: facts[i].$3, warn: facts[i].$1 == Icons.battery_alert),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: Space.lg),
        const SectionHeader('TODAY'),
        if (stats != null && stats.day == today)
          StatGrid(
            size: StatSize.compact,
            tiles: [
              StatTile(label: 'Runs', value: '${stats.runs ?? 0}', icon: Icons.downhill_skiing, color: AppColors.skiing, size: StatSize.compact),
              StatTile(label: 'Vertical', value: formatMetres(stats.verticalM ?? 0), unit: 'm', icon: Icons.south_east, size: StatSize.compact),
              StatTile(label: 'Distance', value: formatKm(stats.distanceM ?? 0), unit: 'km', icon: Icons.straighten, size: StatSize.compact),
              StatTile(label: 'Top speed', value: formatKmh(stats.topSpeed ?? 0), unit: 'km/h', icon: Icons.speed, size: StatSize.compact),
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

String _capital(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

String _firstName(String name) {
  final first = name.trim().split(RegExp(r'\s+')).first;
  return first.length > 14 ? '${first.substring(0, 13)}…' : first;
}

/// One fact: what it is on the left, its value as a read-out on the right.
class _Fact extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final bool warn;
  const _Fact({required this.icon, required this.label, required this.value, this.warn = false});

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Icon(icon, size: 20, color: warn ? AppColors.stop : AppColors.textDim),
              const SizedBox(width: Space.md),
              Text(label, style: AppType.caption.copyWith(fontSize: 15)),
              const SizedBox(width: Space.md),
              Expanded(
                child: Text(value,
                    textAlign: TextAlign.right,
                    style: monoValue(size: 15, color: warn ? AppColors.stop : AppColors.text)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

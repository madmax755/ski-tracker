import 'package:material_ui/material_ui.dart';

import '../../core/friends/models.dart';
import '../../core/friends/whereabouts.dart';
import '../theme.dart';
import 'distance.dart';
import 'friend_view.dart';
import 'kit.dart';

/// One person's way to the meet-up point.
class Arrival {
  final String name;
  final String initials;
  final Color color;
  final bool isMe;

  /// From a position older than [staleAfterMs]: where they were, not are.
  final bool stale;
  final double distanceM;
  const Arrival({
    required this.name,
    required this.initials,
    required this.color,
    required this.distanceM,
    this.isMe = false,
    this.stale = false,
  });

  bool get there => distanceM <= arrivedWithinM;
}

/// How far each of us is from [meetup], nearest first: me from [myPosition],
/// friends from the positions they last shared. Nobody without a position.
List<Arrival> arrivalsAt(MeetPoint meetup, Iterable<FriendView> views, {MyPosition? myPosition}) {
  double from(double lat, double lon) =>
      relativePosition(fromLat: lat, fromLon: lon, toLat: meetup.lat, toLon: meetup.lon).distanceM;
  final out = <Arrival>[];
  for (final v in views) {
    if (v.isMe) {
      final p = myPosition;
      if (p == null) continue;
      out.add(Arrival(name: 'You', initials: v.initials, color: AppColors.accent, isMe: true, distanceM: from(p.lat, p.lon)));
      continue;
    }
    final p = v.member.position;
    if (p == null || v.freshness == Freshness.never) continue;
    out.add(Arrival(
      name: v.name,
      initials: v.initials,
      color: v.color,
      stale: !v.isLive,
      distanceM: from(p.lat, p.lon),
    ));
  }
  // The live before the stale at the same spot; otherwise nearest first.
  out.sort((a, b) {
    final c = a.distanceM.compareTo(b.distanceM);
    return c != 0 ? c : (a.stale ? 1 : 0) - (b.stale ? 1 : 0);
  });
  return out;
}

/// The group on its way to the meet-up point: who is there and how far the
/// others still have to go, each by the disc they have in the list and on
/// the map.
class MeetupArrivals extends StatelessWidget {
  final List<Arrival> arrivals;
  const MeetupArrivals({super.key, required this.arrivals});

  @override
  Widget build(BuildContext context) {
    final there = arrivals.where((a) => a.there).length;
    final spoken = [
      there == 0 ? 'Nobody is there yet' : '$there there',
      for (final a in arrivals)
        '${a.name}${a.stale ? ' (old position)' : ''}: ${a.there ? 'there' : friendDistance(a.distanceM)}',
    ].join('. ');
    return Semantics(
      container: true,
      label: spoken,
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('THE GROUP', style: AppType.monoLabel.copyWith(fontSize: 11))),
              Text(
                there == 0 ? 'NOBODY THERE YET' : '$there THERE',
                style: AppType.monoLabel.copyWith(fontSize: 11, color: there == 0 ? AppColors.textDim : meetupColor),
              ),
            ],
          ),
          const SizedBox(height: Space.sm),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final a in arrivals) _ArrivalChip(a)],
          ),
        ],
      ),
    );
  }
}

class _ArrivalChip extends StatelessWidget {
  final Arrival a;
  const _ArrivalChip(this.a);

  @override
  Widget build(BuildContext context) {
    final there = a.there;
    final fg = a.stale ? AppColors.textDim : AppColors.text;
    return Container(
      padding: const EdgeInsets.fromLTRB(3, 3, 10, 3),
      decoration: BoxDecoration(
        color: there ? meetupColor.withValues(alpha: 0.16) : AppColors.surfaceLow.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(Radii.pill),
        border: Border.all(color: there ? meetupColor.withValues(alpha: 0.7) : AppColors.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FriendAvatar(initials: a.initials, color: a.color, size: 26, solid: a.isMe, dim: a.stale),
          const SizedBox(width: 6),
          if (there) ...[
            const Icon(Icons.check_rounded, size: 15, color: meetupColor),
            const SizedBox(width: 2),
            Text('there', style: monoValue(size: 13, color: meetupColor)),
          ] else
            Text(keepTogether(friendDistance(a.distanceM)), style: monoValue(size: 13, color: fg)),
        ],
      ),
    );
  }
}

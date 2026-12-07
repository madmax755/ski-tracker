import 'package:material_ui/material_ui.dart';

import '../../core/friends/models.dart';
import '../../core/friends/whereabouts.dart';
import '../../core/motion_classifier.dart' show Activity;
import '../theme.dart';
import 'distance.dart';
import 'friend_view.dart';
import 'kit.dart';
import 'meetup_eta.dart';

/// One person's way to the meet-up point.
class Arrival {
  final String name;
  final String initials;
  final Color color;
  final bool isMe;

  /// From a position older than [staleAfterMs]: where they were, not are.
  final bool stale;
  final double distanceM;

  /// How long by piste and lift if they set off now; null when not known
  /// (no piste map, no way found, or an old position).
  final MeetupEta? eta;
  const Arrival({
    required this.name,
    required this.initials,
    required this.color,
    required this.distanceM,
    this.isMe = false,
    this.stale = false,
    this.eta,
  });

  bool get there => distanceM <= arrivedWithinM;
}

/// Asked for each person on the way: their time to the meet-up point from
/// ([lat], [lon]), or null.
typedef EtaOf = MeetupEta? Function(double lat, double lon, {required bool isMe, required bool onLift});

/// How far each of us is from [meetup], nearest first: me from [myPosition],
/// friends from the positions they last shared. Nobody without a position.
/// With [etaOf], how long each live one would take, from where they are.
List<Arrival> arrivalsAt(MeetPoint meetup, Iterable<FriendView> views,
    {MyPosition? myPosition, EtaOf? etaOf, bool meOnLift = false}) {
  double from(double lat, double lon) =>
      relativePosition(fromLat: lat, fromLon: lon, toLat: meetup.lat, toLon: meetup.lon).distanceM;
  MeetupEta? eta(double lat, double lon, double d, {required bool isMe, required bool onLift}) =>
      etaOf == null || d <= arrivedWithinM ? null : etaOf(lat, lon, isMe: isMe, onLift: onLift);
  final out = <Arrival>[];
  for (final v in views) {
    if (v.isMe) {
      final p = myPosition;
      if (p == null) continue;
      final d = from(p.lat, p.lon);
      out.add(Arrival(
        name: 'You',
        initials: v.initials,
        color: AppColors.accent,
        isMe: true,
        distanceM: d,
        eta: eta(p.lat, p.lon, d, isMe: true, onLift: meOnLift),
      ));
      continue;
    }
    final p = v.member.position;
    if (p == null || v.freshness == Freshness.never) continue;
    final d = from(p.lat, p.lon);
    out.add(Arrival(
      name: v.name,
      initials: v.initials,
      color: v.color,
      stale: !v.isLive,
      distanceM: d,
      // From an old position "if they left now" means nothing.
      eta: v.isLive ? eta(p.lat, p.lon, d, isMe: false, onLift: v.activity == Activity.lift) : null,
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
/// the map. My own way is said by the read-outs above it, so I am counted
/// among those there but get no chip.
class MeetupArrivals extends StatelessWidget {
  final List<Arrival> arrivals;
  const MeetupArrivals({super.key, required this.arrivals});

  @override
  Widget build(BuildContext context) {
    final there = arrivals.where((a) => a.there).length;
    final others = [
      for (final a in arrivals)
        if (!a.isMe) a,
    ];
    final spoken = [
      there == 0 ? 'Nobody is there yet' : '$there there',
      for (final a in others)
        '${a.name}${a.stale ? ' (old position)' : ''}: ${a.there ? 'there' : friendDistance(a.distanceM)}'
            '${a.eta == null ? '' : ', about ${a.eta!.minutes} minutes${_late(a.eta!)}'}',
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
            children: [for (final a in others) _ArrivalChip(a)],
          ),
        ],
      ),
    );
  }
}

String _late(MeetupEta e) => switch (e.tone) {
      EtaTone.late => ', late',
      EtaTone.tight => ', tight',
      _ => '',
    };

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
            // Distance and time as one text, so a narrow phone wraps it.
            Flexible(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: keepTogether(friendDistance(a.distanceM))),
                  if (a.eta != null) ...[
                    TextSpan(text: ' · ', style: monoValue(size: 13, color: AppColors.textFaint)),
                    TextSpan(
                      text: etaChipText(a.eta!),
                      style: monoValue(size: 13, color: a.eta!.tone == null ? AppColors.textDim : etaColor(a.eta!.tone)),
                    ),
                  ],
                ]),
                style: monoValue(size: 13, color: fg),
              ),
            ),
        ],
      ),
    );
  }
}

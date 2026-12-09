import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/friends/models.dart';
import '../../core/friends/whereabouts.dart';
import '../../core/motion_classifier.dart' show Activity;
import '../../services/friends_service.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'distance.dart';
import 'friend_view.dart';
import 'kit.dart';
import 'meetup_arrivals.dart';
import 'meetup_editor.dart';
import 'meetup_eta.dart';

/// Open the editor for the group's meet-up point: the current one, or a new
/// one starting [at] a place.
Future<void> editMeetup(BuildContext context, {MeetupPlace? at}) async {
  final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
    builder: (_) => MeetupEditorScreen(current: at == null ? AppScope.of(context).friends.engine.meetup : null, initialPlace: at),
  ));
  if (ok == true && context.mounted) showSnack(context, 'Meet-up point set. Everyone in the group can see it.');
}

/// Ask, then clear the meet-up point for the whole group. True when cleared.
Future<bool> clearMeetup(BuildContext context) async {
  final friends = AppScope.of(context).friends;
  final ok = await confirm(context,
      title: 'Clear the meet-up point?',
      message: 'It disappears for everyone in the group.',
      action: 'Clear',
      destructive: true);
  if (!ok) return false;
  try {
    await friends.clearMeetup();
    Haptics.confirm();
    if (context.mounted) showSnack(context, 'Meet-up point cleared.');
    return true;
  } catch (e) {
    Haptics.reject();
    if (context.mounted) showSnack(context, friendlyFriendsError(e));
    return false;
  }
}

/// Whether this phone may set or clear the meet-up point right now.
bool canChangeMeetup(FriendsService friends) {
  final engine = friends.engine;
  return engine.supports(ServerFeature.meetup) && !engine.membershipLost;
}

/// The meet-up point as a skier on the map wants it: when, how far and which
/// way from here, who set it, and the two things to do about it. [me] is
/// asked on every sync so the distance keeps up while the sheet is open.
Future<void> showMeetupSheet(BuildContext context, {required MyPosition? Function() me, VoidCallback? onDirections}) {
  final app = AppScope.of(context);
  final first = app.friends.engine.meetup;
  if (first == null) return Future.value();
  final navigator = Navigator.of(context);
  final change = canChangeMeetup(app.friends);
  return showAppSheet<void>(
    context,
    title: first.label ?? 'Meet-up point',
    builder: (_) => ListenableBuilder(
      listenable: Listenable.merge([app.friends, app.tracking, app.slopeStatus, SkiRoutes.instance]),
      builder: (context, _) {
        final m = app.friends.engine.meetup;
        if (m == null) return const Text('The meet-up point has been cleared.', style: AppType.caption);
        return _MeetupDetails(meetup: m, me: me());
      },
    ),
    actions: [
      if (onDirections != null)
        PrimaryButton(
          label: 'Directions',
          icon: Icons.directions_rounded,
          size: ButtonSize.glove,
          color: meetupColor,
          semanticLabel: 'Directions to the meet-up point',
          onPressed: () {
            navigator.pop();
            onDirections();
          },
        ),
      if (change)
        Row(
          children: [
            Expanded(
              child: SecondaryButton(
                label: 'Change',
                icon: Icons.edit_outlined,
                onPressed: () {
                  navigator.pop();
                  editMeetup(navigator.context);
                },
              ),
            ),
            const SizedBox(width: Space.sm + 2),
            Expanded(
              child: SecondaryButton(
                label: 'Clear',
                icon: Icons.delete_outline,
                color: AppColors.stop,
                onPressed: () {
                  navigator.pop();
                  clearMeetup(navigator.context);
                },
              ),
            ),
          ],
        ),
    ],
  );
}

class _MeetupDetails extends StatelessWidget {
  final MeetPoint meetup;
  final MyPosition? me;
  const _MeetupDetails({required this.meetup, this.me});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final engine = app.friends.engine;
    final m = meetup;
    final index = app.pistes.index;
    final where =
        index == null ? null : describeWhereabouts(index, lat: m.lat, lon: m.lon, activity: Activity.idle, pisteRangeM: 80);
    final time = m.timeLocal;
    final now = engine.serverNowMs;
    final rel = me == null ? null : relativeToMeetup(myLat: me!.lat, myLon: me!.lon, meetup: m);
    final byMe = m.setById == engine.credentials?.memberId;
    final setAgo = now == null || m.setAt == 0 ? null : formatAgo(now - m.setAt);
    final views = buildFriendViews(
      members: engine.members,
      ageOf: engine.lastSeenAgeMs,
      myId: engine.credentials?.memberId,
    );
    final arrivals = arrivalsAt(
      m,
      views,
      myPosition: me,
      meOnLift: app.tracking.isRecording && app.tracking.activity == Activity.lift,
      etaOf: (lat, lon, {required isMe, required onLift}) =>
          meetupEta(app, m, lat: lat, lon: lon, onLift: onLift, me: isMe),
    );
    final eta = arrivals.where((a) => a.isMe).firstOrNull?.eta;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MergeSemantics(
          child: Row(
            children: [
              const IconDisc(icon: Icons.flag_rounded, color: meetupColor, size: 54),
              const SizedBox(width: Space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('MEET-UP', style: AppType.monoLabel.copyWith(color: meetupColor)),
                    const SizedBox(height: Space.xxs),
                    // The time as a read-out, how far off it is in words.
                    if (time == null)
                      Text('No time set', style: AppType.heading.copyWith(color: AppColors.textDim))
                    else
                      Text.rich(
                        TextSpan(
                          text: formatTimeOfDay(time),
                          style: AppType.readoutSm.copyWith(fontSize: 26, color: AppColors.text),
                          children: [
                            TextSpan(
                              text: '  ${keepTogether(formatUntil(time, DateTime.now()))}',
                              style: factText(size: 16, color: meetupColor, weight: FontWeight.w700),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (eta != null) ...[
          const SizedBox(height: Space.lg),
          MeetupVerdict(eta: eta),
        ],
        const SizedBox(height: Space.lg),
        FactCard(rows: [
          if (rel != null)
            FactRow(
              icon: Icons.near_me_outlined,
              label: 'From you',
              value: rel.awayWord,
            ),
          if (where != null)
            FactRow(
              icon: where.kind == WhereKind.piste ? Icons.downhill_skiing : AppIcons.lift,
              label: where.kind == WhereKind.piste ? 'On' : 'At',
              value: where.text,
            ),
          FactRow(
            icon: Icons.person_outline,
            label: 'Set by',
            value: '${byMe ? 'you' : m.setByName}${setAgo == null ? '' : ' · $setAgo'}',
          ),
        ]),
        if (rel == null)
          Padding(
            padding: const EdgeInsets.only(top: Space.sm),
            child: Text('Start recording to see how far away it is.', style: AppType.caption.copyWith(fontSize: 13)),
          ),
        if (arrivals.any((a) => !a.isMe)) ...[
          const SizedBox(height: Space.lg),
          MeetupArrivals(arrivals: arrivals),
        ],
      ],
    );
  }
}

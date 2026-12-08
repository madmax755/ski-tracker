import 'dart:async';

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/friends/leaderboard.dart';
import '../core/friends/models.dart';
import '../core/friends/whereabouts.dart';
import '../core/motion_classifier.dart' show Activity;
import '../services/app.dart';
import 'friends/friend_map_layers.dart' show meetupCaption;
import 'friends/friend_view.dart';
import 'friends/group_sheets.dart';
import 'friends/invite_sheet.dart';
import 'friends/kit.dart';
import 'friends/leaderboard_panel.dart';
import 'friends/map_point_picker.dart';
import 'friends/me_panel.dart';
import 'friends/meetup_arrivals.dart';
import 'friends/meetup_editor.dart';
import 'friends/meetup_eta.dart';
import 'friends/meetup_panel.dart';
import 'friends/meetup_sheet.dart';
import 'friends/member_row.dart';
import 'friends/member_sheet.dart';
import 'friends/welcome.dart';
import 'map/directions.dart';
import 'theme.dart';
import 'widgets.dart';

/// The group: where everyone is and what they are doing, the meet-up point,
/// my quick status, today's numbers side by side, and inviting people.
class FriendsScreen extends StatefulWidget {
  final void Function(String memberId) onShowOnMap;

  /// Show the group's meet-up point on the Map tab. When null the screen
  /// opens a map view of its own instead.
  final VoidCallback? onShowMeetupOnMap;

  /// Directions to a friend or the meet-up point go here, then [onDirections]
  /// shows them (on the Map tab). Without them no directions are offered.
  final DirectionsController? directions;
  final VoidCallback? onDirections;

  const FriendsScreen({super.key, required this.onShowOnMap, this.onShowMeetupOnMap, this.directions, this.onDirections});

  @override
  State<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends State<FriendsScreen> {
  bool _busy = false;
  LeaderboardMetric _metric = LeaderboardMetric.vertical;

  /// The status on its way to the server, shown as chosen meanwhile.
  String? _pendingStatus;

  /// "40 s ago" has to keep counting between syncs.
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 15), (_) {
      // Nothing to redraw while another tab is in front.
      if (mounted && Visibility.of(context)) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  // ---- what the screen is built from ----

  /// My position for "how far and which way": the recorder's last fix while
  /// it is fresh, else what the group last saw of me.
  MyPosition? _myPosition() {
    final app = App.instance;
    final fix = app.tracking.lastFix;
    final at = app.tracking.lastFixAt;
    if (fix != null && (app.tracking.isRecording || (at != null && DateTime.now().difference(at).inMinutes < 15))) {
      return MyPosition(fix.lat, fix.lon, fix.alt);
    }
    final engine = app.friends.engine;
    final me = engine.me;
    final p = me?.position;
    final age = me == null ? null : engine.lastSeenAgeMs(me);
    if (p != null && age != null && age <= staleAfterMs) return MyPosition(p.lat, p.lon, p.alt);
    return null;
  }

  List<FriendView> _views() {
    final app = App.instance;
    final engine = app.friends.engine;
    return buildFriendViews(
      members: engine.members,
      ageOf: engine.lastSeenAgeMs,
      statusOf: engine.statusOf,
      myId: engine.credentials?.memberId,
      pistes: app.pistes.index,
      me: _myPosition(),
    );
  }

  FriendView? _viewOf(String id) {
    for (final v in _views()) {
      if (v.id == id) return v;
    }
    return null;
  }

  /// Everyone's distance to the meet-up point, and how long by piste and
  /// lift where the piste map knows a way.
  List<Arrival> _arrivals(MeetPoint meetup, List<FriendView> views, MyPosition? me) {
    final tracking = App.instance.tracking;
    return arrivalsAt(
      meetup,
      views,
      myPosition: me,
      meOnLift: tracking.isRecording && tracking.activity == Activity.lift,
      etaOf: (lat, lon, {required isMe, required onLift}) =>
          meetupEta(meetup, lat: lat, lon: lon, onLift: onLift, me: isMe),
    );
  }

  // ---- actions ----

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      Haptics.confirm();
      if (mounted && done != null) showSnack(context, done);
    } catch (e) {
      Haptics.reject();
      if (mounted) showSnack(context, friendlyFriendsError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _create() async {
    if (await showCreateGroupSheet(context) && mounted) {
      showSnack(context, 'Group created. Invite your friends.');
    }
  }

  Future<void> _join() async {
    if (await showJoinGroupSheet(context) && mounted) showSnack(context, 'You are in. Welcome to the group.');
  }

  Future<void> _leave() async {
    final ok = await confirm(context,
        title: 'Leave group?',
        message: 'Your friends will no longer see you, and you will not see them.',
        action: 'Leave',
        destructive: true);
    if (!ok) return;
    await _run(App.instance.friends.leaveGroup, done: 'You left the group.');
  }

  /// The server forgot us (idle for 3 days): join the same group again.
  Future<void> _rejoin(String code) => _run(() => App.instance.friends.joinGroup(code), done: 'You are back in the group.');

  Future<void> _setStatus(String text, Duration ttl) async {
    if (_pendingStatus != null) return;
    setState(() => _pendingStatus = text);
    try {
      await App.instance.friends.setStatus(text, ttl: ttl);
      Haptics.confirm();
    } catch (e) {
      Haptics.reject();
      if (mounted) showSnack(context, friendlyFriendsError(e));
    } finally {
      if (mounted) setState(() => _pendingStatus = null);
    }
  }

  Future<void> _clearStatus() async {
    try {
      await App.instance.friends.clearStatus();
      Haptics.tick();
    } catch (e) {
      if (mounted) showSnack(context, friendlyFriendsError(e));
    }
  }

  Future<void> _customStatus() async {
    final me = App.instance.friends.engine.me;
    final current = me == null ? null : App.instance.friends.engine.statusOf(me)?.text;
    final isPreset = statusPresets.any((p) => p.text == current);
    await showCustomStatusSheet(context, initial: isPreset ? null : current);
  }

  Future<void> _editMeetup({MeetupPlace? at}) => editMeetup(context, at: at);

  Future<void> _clearMeetup() => clearMeetup(context);

  void _showMeetupOnMap(MeetPoint m) {
    final onMap = widget.onShowMeetupOnMap;
    if (onMap != null) {
      onMap();
      return;
    }
    Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => MapPointPickerScreen.show(
        initial: LatLng(m.lat, m.lon),
        title: 'Meet-up point',
        caption: meetupCaption(m),
      ),
    ));
  }

  /// The way to a friend, on the map.
  void _directionsTo(String id) {
    final v = _viewOf(id);
    final dir = widget.directions;
    if (v == null || dir == null || !dir.directionsToFriend(v.member)) return;
    widget.onDirections?.call();
  }

  void _directionsToMeetup() {
    final dir = widget.directions;
    if (dir == null || !dir.directionsToMeetup()) return;
    widget.onDirections?.call();
  }

  void _details(String id) {
    final app = App.instance;
    final first = _viewOf(id);
    if (first == null) return;
    showMemberSheet(
      context,
      view: () => _viewOf(id),
      onShowOnMap: first.isMe ? null : () => widget.onShowOnMap(id),
      onDirections: first.isMe || widget.directions == null ? null : () => _directionsTo(id),
      onMeetHere: first.isMe || !app.friends.engine.supports(ServerFeature.meetup)
          ? null
          : () {
              final v = _viewOf(id);
              final p = v?.member.position;
              if (v == null || p == null) return;
              _editMeetup(
                at: MeetupPlace(lat: p.lat, lon: p.lon, name: v.where?.name, how: 'Where ${v.name} is now'),
              );
            },
    );
  }

  // ---- build ----

  @override
  Widget build(BuildContext context) {
    final app = App.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([app.friends, app.settings, app.tracking, app.pistes, app.slopeStatus, SkiRoutes.instance]),
      builder: (context, _) {
        final creds = app.friends.engine.credentials;
        return SafeArea(
          child: creds == null
              ? FriendsWelcome(onCreate: _busy ? null : _create, onJoin: _busy ? null : _join)
              : _group(creds),
        );
      },
    );
  }

  Widget _group(GroupCredentials creds) {
    final app = App.instance;
    final engine = app.friends.engine;
    final tracking = app.tracking;
    final views = _views();
    final me = views.where((v) => v.isMe).firstOrNull;
    final friends = orderFriends(views);
    final liveCount = friends.where((f) => f.isLive).length;
    final synced = engine.lastSyncAt != null;
    final myPos = _myPosition();
    final meetup = engine.meetup;
    final canMeet = engine.supports(ServerFeature.meetup) && !engine.membershipLost;
    final today = dayKey(DateTime.now());
    final arrivals = meetup == null ? const <Arrival>[] : _arrivals(meetup, views, myPos);

    // My own row of the board comes from this phone: it is ahead of what the
    // server last heard, and there even when sharing is paused.
    final boardOffered = engine.supports(ServerFeature.stats) || engine.members.any((m) => m.stats != null);
    final myStats = tracking.todayAnalysis.stats;
    final boardMembers = [
      for (final m in engine.members)
        if (m.id == creds.memberId && !myStats.isEmpty)
          GroupMember(
            id: m.id,
            name: m.name,
            lastSeen: m.lastSeen,
            state: m.state,
            position: m.position,
            stats: SharedDayStats.fromDayStats(myStats, day: today),
          )
        else
          m,
    ];

    // What I am doing, from the recorder rather than from the server's echo.
    final recording = tracking.isRecording;
    final fix = tracking.lastFix;
    final index = app.pistes.index;
    final myState = activityToWire(tracking.activity);
    final myWhere = recording && fix != null && index != null
        ? describeWhereabouts(index, lat: fix.lat, lon: fix.lon, state: myState)
        : null;
    final myLine = !recording ? 'Not recording' : (myWhere?.phrase(myState) ?? activityText(tracking.activity));
    final sharingDetail = engine.membershipLost
        ? 'Not in the group right now'
        : !app.settings.sharingEnabled
            ? 'Sharing paused: friends see where you last were'
            : !recording
                ? 'Not recording: sharing starts when you record'
                : engine.consecutiveFailures > 0
                    ? 'No signal: your positions go out when it returns'
                    : 'Friends see you live, every ${engine.currentShareInterval.inSeconds} s';

    final oldServer = synced &&
        !engine.supports(ServerFeature.meetup) &&
        !engine.supports(ServerFeature.status) &&
        !engine.supports(ServerFeature.invite);

    return RefreshIndicator(
      onRefresh: app.friends.refresh,
      child: ListView(
        padding: Space.screen,
        children: [
          _header(creds, friends.length + 1),
          ..._connectionBanner(creds),
          const SizedBox(height: Space.md),
          if (meetup != null) ...[
            MeetupPanel(
              meetup: meetup,
              relative: myPos == null ? null : relativeToMeetup(myLat: myPos.lat, myLon: myPos.lon, meetup: meetup),
              where: index == null
                  ? null
                  : describeWhereabouts(index, lat: meetup.lat, lon: meetup.lon, state: 'idle', pisteRangeM: 80),
              arrivals: arrivals,
              eta: arrivals.where((a) => a.isMe).firstOrNull?.eta,
              serverNowMs: engine.serverNowMs,
              setByMe: meetup.setById == creds.memberId,
              busy: _busy || !canMeet,
              onShowOnMap: () => _showMeetupOnMap(meetup),
              onDirections: widget.directions == null ? null : _directionsToMeetup,
              onChange: _editMeetup,
              onClear: _clearMeetup,
            ),
            const SizedBox(height: Space.md),
          ],
          MePanel(
            name: me?.name ?? app.settings.displayName,
            initials: me?.initials ?? initialsFor([GroupMember(id: 'me', name: app.settings.displayName)])['me']!,
            activityLine: myLine,
            color: recording ? activityColor(tracking.activity) : AppColors.accent,
            sharing: app.settings.sharingEnabled,
            sharingDetail: sharingDetail,
            onSharingChanged: engine.membershipLost
                ? null
                : (v) {
                    Haptics.tick();
                    app.friends.setSharing(v);
                  },
            statusSupported: engine.supports(ServerFeature.status) && !engine.membershipLost,
            status: me?.status,
            serverNowMs: engine.serverNowMs,
            pendingStatus: _pendingStatus,
            onPreset: (p) => _setStatus(p.text, p.ttl),
            onCustomStatus: _customStatus,
            onClearStatus: _clearStatus,
            onDetails: me == null ? null : () => _details(me.id),
          ),
          if (meetup == null && canMeet) ...[
            const SizedBox(height: Space.sm + 2),
            ListRow(
              card: true,
              leading: const Icon(Icons.flag_outlined, color: meetupColor),
              title: 'Set a meet-up point',
              subtitle: 'A place and a time the whole group sees',
              onTap: _editMeetup,
            ),
          ],
          const SizedBox(height: Space.xl),
          SectionHeader('FRIENDS', trailing: friends.isEmpty ? null : '$liveCount OF ${friends.length} LIVE'),
          if (!synced && friends.isEmpty)
            const SurfaceCard(
              child: Row(
                children: [
                  SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4)),
                  SizedBox(width: Space.md + 2),
                  Expanded(child: Text('Looking for your group…', style: AppType.caption)),
                ],
              ),
            )
          else if (friends.isEmpty)
            _alone()
          else
            for (final f in friends)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.sm),
                child: FriendRow(
                  key: ValueKey(f.id),
                  friend: f,
                  onShowOnMap: () => widget.onShowOnMap(f.id),
                  onDetails: () => _details(f.id),
                ),
              ),
          // A board of one ranks me against nobody.
          if (boardOffered && friends.isNotEmpty) ...[
            const SizedBox(height: Space.lg),
            const SectionHeader('TODAY'),
            LeaderboardPanel(
              members: boardMembers,
              day: today,
              myId: creds.memberId,
              initials: {for (final v in views) v.id: v.initials},
              metric: _metric,
              onMetric: (m) => setState(() => _metric = m),
            ),
          ],
          const SizedBox(height: Space.xl),
          const SectionHeader('GROUP'),
          _renameRow(),
          const SizedBox(height: Space.sm),
          // On a narrow phone the code keeps its place and the hint goes:
          // squeezed beside it, the words stack a few letters wide.
          LayoutBuilder(
            builder: (context, box) => ListRow(
              card: true,
              leading: const Icon(Icons.person_add_alt_1, color: AppColors.accent),
              title: 'Invite friends',
              subtitle: box.maxWidth < 340 * MediaQuery.textScalerOf(context).scale(1)
                  ? null
                  : app.friends.canShareInviteLink
                      ? 'Share a link, show a QR code'
                      : 'Share the join code',
              value: creds.code,
              chevron: false,
              onTap: () => showInviteSheet(context),
            ),
          ),
          const SizedBox(height: Space.md),
          // Used once a trip: in reach, but not the loudest thing on the page.
          Center(
            child: SecondaryButton(
              label: 'Leave group',
              icon: Icons.logout,
              color: AppColors.stop,
              size: ButtonSize.compact,
              expand: false,
              onPressed: _busy ? null : _leave,
            ),
          ),
          if (oldServer) ...[
            const SizedBox(height: Space.lg),
            Text(
              'This group\'s server runs an older version, so meet-up points, quick statuses and invite links are not offered here.',
              style: AppType.caption.copyWith(fontSize: 13),
            ),
          ],
        ],
      ),
    );
  }

  /// The group's name, and the way to change it for everyone.
  Widget _renameRow() {
    final friends = App.instance.friends;
    final note = renameGroupNote(friends);
    return ListRow(
      card: true,
      subtitleLines: 3,
      leading: const Icon(Icons.edit_outlined, color: AppColors.accent),
      title: 'Rename group',
      subtitle: note ?? 'A new name for everyone in the group',
      enabled: note == null,
      onTap: () => showRenameGroupSheet(context),
    );
  }

  /// Group name, how fresh the picture is, and the way to invite.
  Widget _header(GroupCredentials creds, int people) {
    final engine = App.instance.friends.engine;
    final last = engine.lastSyncAt;
    final ago = last == null ? null : formatAgo(DateTime.now().difference(last).inMilliseconds);
    final String line;
    final Color dot;
    if (engine.membershipLost) {
      line = 'Not in the group';
      dot = AppColors.warning;
    } else if (engine.online) {
      line = 'Live · updated $ago';
      dot = AppColors.start;
    } else if (last == null && engine.consecutiveFailures == 0) {
      line = 'Connecting…';
      dot = AppColors.textDim;
    } else {
      line = ago == null ? 'No connection yet' : 'Last update $ago';
      dot = AppColors.warning;
    }
    final name = (engine.groupName ?? creds.groupName).trim();
    return Padding(
      padding: const EdgeInsets.only(left: Space.xs, top: Space.xs),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(name.isEmpty ? 'Your group' : name,
                      maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.title),
                ),
                const SizedBox(height: Space.xs),
                MergeSemantics(
                  child: Row(
                    children: [
                      StatusDot(color: dot, pulse: engine.online),
                      const SizedBox(width: Space.sm),
                      Flexible(
                        child: Text(
                          engine.lastSyncAt == null || engine.membershipLost
                              ? line
                              : '$line · $people ${people == 1 ? 'person' : 'people'}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: factText(size: 14),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Invite friends',
            constraints: const BoxConstraints(minWidth: Sizes.tap + 4, minHeight: Sizes.tap + 4),
            icon: const Icon(Icons.person_add_alt_1, size: 26, color: AppColors.accent),
            onPressed: () => showInviteSheet(context),
          ),
        ],
      ),
    );
  }

  /// Said only when there is something to say: offline, or dropped from the
  /// group. Online and connecting are covered by the header's one line.
  List<Widget> _connectionBanner(GroupCredentials creds) {
    final app = App.instance;
    final engine = app.friends.engine;
    // The button sits beside the words where there is room, and under them
    // on a narrow phone or with large text, where it would squeeze them into
    // a column a few letters wide.
    Widget banner(IconData icon, String title, String message, String label, VoidCallback? onPressed) =>
        LayoutBuilder(builder: (context, box) {
          final beside = box.maxWidth >= 340 * MediaQuery.textScalerOf(context).scale(1);
          final button =
              SecondaryButton(label: label, size: ButtonSize.compact, expand: !beside, onPressed: onPressed);
          final words = InlineBanner(
            tone: BannerTone.warning,
            icon: icon,
            title: title,
            message: message,
            trailing: beside ? button : null,
          );
          if (beside) return words;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [words, const SizedBox(height: Space.sm), button],
          );
        });
    if (engine.membershipLost) {
      return [
        const SizedBox(height: Space.md),
        banner(
          Icons.group_off_outlined,
          'You are no longer in this group',
          'A group lets go of members it has not heard from in 3 days. Join again to see everyone.',
          'Join again',
          _busy ? null : () => _rejoin(creds.code),
        ),
      ];
    }
    final offline = engine.consecutiveFailures > 0;
    if (!offline) return const [];
    final last = engine.lastSyncAt;
    final pending = app.friends.pendingCount;
    final message = [
      last == null
          ? 'The group could not be reached yet. It keeps trying by itself.'
          : 'What you see is from the last update, ${formatAgo(DateTime.now().difference(last).inMilliseconds)}.',
      if (pending > 0)
        'Your last ${pending == 1 ? 'position' : '$pending positions'} will go out when you are back in signal.',
    ].join(' ');
    return [
      const SizedBox(height: Space.md),
      banner(Icons.cloud_off_outlined, 'Offline', message, 'Retry', app.friends.refresh),
    ];
  }

  /// The group has only me in it: the next thing to do is invite.
  Widget _alone() {
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const EmptyState(
            compact: true,
            icon: Icons.group_add_outlined,
            title: 'Just you so far',
            message: 'Send the invitation. Friends appear here and on the map as soon as they join.',
          ),
          const SizedBox(height: Space.md),
          PrimaryButton(
            label: 'Invite friends',
            icon: Icons.person_add_alt_1,
            size: ButtonSize.glove,
            onPressed: () => showInviteSheet(context),
          ),
        ],
      ),
    );
  }
}

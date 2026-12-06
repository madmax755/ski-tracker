import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/friends/models.dart';
import '../core/motion_classifier.dart';
import '../services/app.dart';
import '../services/offline_regions.dart';
import 'friends/friend_map_layers.dart';
import 'friends/friend_view.dart';
import 'friends/map_bar.dart';
import 'friends/meetup_sheet.dart';
import 'map/camera.dart';
import 'map/chrome.dart';
import 'map/map_style.dart';
import 'offline_maps_screen.dart';
import 'ski_map.dart';
import 'theme.dart';
import 'widgets.dart';

/// Live piste map: today's track, my position and friends.
class MapScreen extends StatefulWidget {
  /// Set to a member id to centre on that friend (from the friends list), or
  /// to [meetupFocus] to centre on the group's meet-up point.
  final ValueNotifier<String?> focusMember;

  /// The value of [focusMember] that asks for the meet-up point.
  static const meetupFocus = '\u0000meetup';
  const MapScreen({super.key, required this.focusMember});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> with SingleTickerProviderStateMixin {
  final MapController _controller = MapController();
  late final MapAnimator _animator = MapAnimator(_controller, this);
  bool _ready = false;
  bool _followMe = true;

  /// The user has moved the map by hand at least once.
  bool _touched = false;

  /// A run or lift of today the user tapped.
  Segment? _selected;

  /// The friend last picked (from the list, a pill or the map): drawn on top
  /// with a full label.
  String? _selectedFriend;

  /// The meet-up point was the last thing picked.
  bool _meetupSelected = false;

  /// A friend (or the meet-up point) asked for before the map could move:
  /// shown as soon as it can.
  String? _pendingFocus;

  /// Piste data covers the middle of the view (true until told otherwise).
  final ValueNotifier<bool> _covered = ValueNotifier(true);

  @override
  void initState() {
    super.initState();
    widget.focusMember.addListener(_onFocus);
    App.instance.tracking.addListener(_onTracking);
    // With nothing else to go on, open on the newest downloaded region.
    final regions = OfflineRegions.of();
    regions.load().then((_) {
      final prefs = MapPrefs.instance;
      if (!mounted || !_ready || _touched || _me != null || prefs.lastFix != null || prefs.lastCenter != null) return;
      if (regions.regions.isEmpty) return;
      final b = regions.regions.first.bounds;
      _animator.fit(
        CameraFit.bounds(bounds: LatLngBounds(LatLng(b.south, b.west), LatLng(b.north, b.east))),
        duration: Duration.zero,
      );
    });
  }

  @override
  void dispose() {
    widget.focusMember.removeListener(_onFocus);
    App.instance.tracking.removeListener(_onTracking);
    _animator.dispose();
    _controller.dispose();
    _covered.dispose();
    super.dispose();
  }

  LatLng? get _me {
    final fix = App.instance.tracking.lastFix;
    return fix == null ? null : LatLng(fix.lat, fix.lon);
  }

  void _onTracking() {
    final me = _me;
    if (me == null || !App.instance.tracking.isRecording) return;
    MapPrefs.instance.rememberFix(me);
    if (!_ready || !_followMe || !mounted) return;
    // On a hidden tab nobody sees the glide: jump, and spare the frames.
    if (!_visible || Motion.reduced(context)) {
      _animator.stop();
      _controller.move(me, _controller.camera.zoom);
      return;
    }
    // Glide for about as long as it takes the next fix to arrive: the map
    // moves steadily under a still marker instead of hopping once a second.
    _animator.moveTo(me, duration: const Duration(milliseconds: 950), curve: Curves.linear);
  }

  /// False while another tab of the shell is showing.
  bool _visible = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = Visibility.of(context);
  }

  void _onFocus() {
    final id = widget.focusMember.value;
    if (id == null) return;
    widget.focusMember.value = null;
    _focus(id);
  }

  void _focus(String id) {
    if (!_ready) {
      _pendingFocus = id;
      return;
    }
    if (id == MapScreen.meetupFocus) {
      _centreOnMeetup();
      return;
    }
    for (final m in App.instance.friends.engine.members) {
      if (m.id == id) {
        _centreOn(m);
        return;
      }
    }
  }

  void _centreOn(GroupMember m) {
    final p = m.position;
    if (p == null) {
      showSnack(context, '${m.name} has not shared a position yet');
      return;
    }
    if (!_ready) {
      _pendingFocus = m.id;
      return;
    }
    setState(() {
      _followMe = false;
      _selectedFriend = m.id;
      _meetupSelected = false;
      // One thing at a time: a selected run dims everything else.
      _selected = null;
    });
    final zoom = _controller.camera.zoom < 15 ? 15.0 : _controller.camera.zoom;
    // A little above the middle: their label (or, in a crowd, the row of
    // discs and the label under it) needs the room below, clear of the legend.
    final degreesPerPixel = 360 / (256 * math.pow(2, zoom)) * math.cos(p.lat * math.pi / 180);
    _animator.moveTo(LatLng(p.lat - 36 * degreesPerPixel, p.lon), zoom: zoom);
  }

  void _centreOnMeetup() {
    final m = App.instance.friends.engine.meetup;
    if (m == null) return;
    if (!_ready) {
      _pendingFocus = MapScreen.meetupFocus;
      return;
    }
    setState(() {
      _followMe = false;
      _selectedFriend = null;
      _meetupSelected = true;
      _selected = null;
    });
    final zoom = _controller.camera.zoom;
    _animator.moveTo(LatLng(m.lat, m.lon), zoom: zoom < 15 ? 15 : zoom);
  }

  /// The pin itself was tapped: what there is to know and do about it.
  void _openMeetup() {
    if (App.instance.friends.engine.meetup == null) return;
    setState(() {
      _selectedFriend = null;
      _meetupSelected = true;
    });
    showMeetupSheet(context, me: () => _myPosition);
  }

  /// Where I am for "how far and which way": the recorder's fix while it is
  /// current.
  MyPosition? get _myPosition {
    final tracking = App.instance.tracking;
    final fix = tracking.lastFix;
    final at = tracking.lastFixAt;
    if (fix == null) return null;
    if (!tracking.isRecording && (at == null || DateTime.now().difference(at).inMinutes >= 15)) return null;
    return MyPosition(fix.lat, fix.lon, fix.alt);
  }

  /// What the group's connection has to say, when it is not simply live.
  MapGroupState? get _groupState {
    final engine = App.instance.friends.engine;
    if (!engine.inGroup) return null;
    if (engine.membershipLost) return MapGroupState.removed;
    if (engine.online) return null;
    return engine.lastSyncAt == null && engine.consecutiveFailures == 0 ? MapGroupState.connecting : MapGroupState.offline;
  }

  /// Markers too close together to tell apart were tapped: spread them out.
  void _fitMembers(List<GroupMember> members) {
    final points = [
      for (final m in members)
        if (m.position != null) LatLng(m.position!.lat, m.position!.lon),
    ];
    if (points.isEmpty || !_ready) return;
    setState(() => _followMe = false);
    if (points.length == 1) {
      _animator.moveTo(points.single, zoom: 16);
      return;
    }
    _animator.fit(CameraFit.coordinates(
      coordinates: points,
      padding: EdgeInsets.fromLTRB(90, MediaQuery.paddingOf(context).top + 150, 90, 180),
      maxZoom: 17,
    ));
  }

  void _centreOnMe() {
    final me = _me ?? MapPrefs.instance.lastFix;
    if (me == null) {
      showSnack(context, 'No GPS position yet. Start recording to see yourself on the map.');
      return;
    }
    if (_me == null || !App.instance.tracking.isRecording) {
      showSnack(context, 'Showing your last known position. Start recording to follow yourself.');
    }
    setState(() {
      _followMe = true;
      _selected = null;
    });
    if (!_ready) return;
    final zoom = _controller.camera.zoom;
    _animator.moveTo(me, zoom: zoom < 14.5 ? 15 : zoom);
  }

  /// Everyone in view: me, every friend who has shared a position, and the
  /// place we are meeting.
  void _fitEveryone(List<FriendMarkerData> others) {
    final meetup = App.instance.friends.engine.meetup;
    final points = <LatLng>[
      if (App.instance.tracking.isRecording && _me != null) _me!,
      for (final f in others)
        if (f.member.position != null) LatLng(f.member.position!.lat, f.member.position!.lon),
      if (meetup != null) LatLng(meetup.lat, meetup.lon),
    ];
    if (points.isEmpty || !_ready) return;
    setState(() => _followMe = false);
    if (points.length == 1) {
      _animator.moveTo(points.single, zoom: 15);
      return;
    }
    final top = MediaQuery.paddingOf(context).top;
    _animator.fit(CameraFit.coordinates(
      coordinates: points,
      // Friend labels sit above their dots: leave them room, and keep clear
      // of the legend (taller when open).
      padding: EdgeInsets.fromLTRB(70, top + 130, 70, MapPrefs.instance.legendOpen ? 230 : 120),
      maxZoom: 16,
    ));
  }

  void _openOfflineMaps() {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const OfflineMapsScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final app = App.instance;
    return ListenableBuilder(
      // The pistes too: friends' labels name the run or lift they are on.
      listenable: Listenable.merge([app.tracking, app.friends, app.settings, app.pistes]),
      builder: (context, _) {
        final engine = app.friends.engine;
        final myId = engine.credentials?.memberId;
        final others = [
          for (final m in engine.members)
            if (m.id != myId) FriendMarkerData(m, engine.lastSeenAgeMs(m)),
        ];
        final sessions = app.tracking.todayAnalysis.sessions;
        final recording = app.tracking.isRecording;
        final fix = app.tracking.lastFix;
        // A selection from an earlier analysis may no longer be part of today.
        final selected = _selected != null && sessions.any((a) => a.segments.any((s) => identical(s, _selected)))
            ? _selected
            : null;
        final safe = MediaQuery.paddingOf(context);
        // The same views, in the same order, as the Friends tab.
        final friends = orderFriends(buildFriendViews(
          members: engine.members,
          ageOf: engine.lastSeenAgeMs,
          statusOf: engine.statusOf,
          myId: myId,
          pistes: app.pistes.index,
          me: _myPosition,
        ));
        final groupState = _groupState;
        final meetup = engine.meetup;
        final hasTopBar = MapFriendsBar.hasContent(friends: friends.length, meetup: meetup, state: groupState);
        final topBarHeight = hasTopBar ? MapFriendsBar.height : 0.0;
        final anyoneToFit = others.any((f) => f.member.position != null);
        final lastSync = engine.lastSyncAt;
        return Stack(
          children: [
            SkiMap(
              controller: _controller,
              analyses: sessions,
              layers: friendMapLayers(
                members: engine.members,
                ages: friendAges(engine.members, engine.lastSeenAgeMs),
                myId: myId,
                pistes: app.pistes.index,
                selectedId: _selectedFriend,
                meetup: meetup,
                myPosition: _me,
                myAltitude: fix?.alt,
                statusOf: engine.statusOf,
                onTap: _centreOn,
                onGroupTap: _fitMembers,
                onMeetupTap: _openMeetup,
                keepClear: EdgeInsets.only(
                  top: safe.top + topBarHeight + Space.xs,
                  right: MapButton.size + 2 * Space.sm,
                ),
              ),
              myPosition: recording ? _me : null,
              // A course is only meaningful while actually moving.
              myHeading: fix != null && fix.heading >= 0 && app.tracking.currentSpeed > 1.0 ? fix.heading : null,
              myAccuracyM: app.tracking.lastFixAccuracy,
              initialCenter: _me,
              showLegend: true,
              live: recording,
              rememberCamera: true,
              highlight: selected,
              overlayPadding: EdgeInsets.only(top: safe.top + topBarHeight),
              onSegmentTap: (seg) => setState(() {
                _selected = identical(seg, _selected) ? null : seg;
                if (_selected != null) {
                  _followMe = false;
                  _selectedFriend = null;
                  _meetupSelected = false;
                }
              }),
              onMapTap: () {
                if (_selected != null || _selectedFriend != null || _meetupSelected) {
                  setState(() {
                    _selected = null;
                    _selectedFriend = null;
                    _meetupSelected = false;
                  });
                }
              },
              onUserGesture: () {
                _animator.stop();
                _touched = true;
                if (_followMe) setState(() => _followMe = false);
              },
              onMapReady: () {
                _ready = true;
                final pending = _pendingFocus;
                _pendingFocus = null;
                // Asked for from the Friends tab before the map could move.
                if (pending != null) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _focus(pending);
                  });
                }
              },
              onCoverageChanged: (c) => _covered.value = c,
            ),
            if (hasTopBar)
              Positioned(
                top: safe.top,
                left: 0,
                right: 0,
                child: MapFriendsBar(
                  friends: friends,
                  selectedId: _selectedFriend,
                  meetup: meetup,
                  meetupSelected: _meetupSelected && meetup != null,
                  state: groupState,
                  sinceSyncMs: lastSync == null ? null : DateTime.now().difference(lastSync).inMilliseconds,
                  onFriend: (f) => _centreOn(f.member),
                  onMeetup: _centreOnMeetup,
                ),
              ),
            if (selected != null)
              Positioned(
                top: safe.top + topBarHeight + Space.xs,
                left: Space.sm,
                right: Space.sm,
                child: _segmentCard(selected),
              ),
            Positioned(
              right: Space.sm,
              bottom: MapAttribution.height + 6,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  ValueListenableBuilder<bool>(
                    valueListenable: _covered,
                    builder: (context, covered, _) => covered || !app.settings.showPisteOverlay
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.only(bottom: Space.xs),
                            child: MapPill(
                              icon: Icons.download_for_offline_outlined,
                              iconColor: AppColors.accent,
                              label: 'Get piste map',
                              onTap: _openOfflineMaps,
                            ),
                          ),
                  ),
                  MapButtonColumn(
                    children: [
                      MapButton(
                        icon: Icons.layers_outlined,
                        tooltip: 'Map style and layers',
                        onPressed: () => showMapLayersSheet(
                          context,
                          pistesShown: app.settings.showPisteOverlay,
                          onPistesChanged: app.settings.setShowPisteOverlay,
                          onOfflineMaps: _openOfflineMaps,
                        ),
                      ),
                      if (anyoneToFit)
                        MapButton(
                          icon: Icons.zoom_out_map,
                          tooltip: 'Show everyone',
                          onPressed: () => _fitEveryone(others),
                        ),
                      MapButton(
                        icon: _followMe && recording ? Icons.navigation : Icons.my_location,
                        tooltip: _followMe && recording ? 'Following you' : 'Centre on me',
                        active: _followMe && recording,
                        onPressed: _centreOnMe,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _segmentCard(Segment seg) {
    final run = seg.type == SegmentType.run;
    final parts = run
        ? [
            '↓${formatMetres(seg.verticalDropM)} m',
            '${formatKm(seg.distanceM)} km',
            'max ${msToKmh(seg.maxSpeed).round()}',
            formatDuration(seg.endTime - seg.startTime),
          ]
        : [
            '${seg.verticalGainM < 0 ? '↓' : '↑'}${formatMetres(seg.verticalGainM.abs())} m',
            formatDuration(seg.endTime - seg.startTime),
          ];
    return MapInfoCard(
      color: run ? (seg.difficulty == null ? AppColors.skiing : difficultyColor(seg.difficulty)) : AppColors.lift,
      icon: run ? Icons.downhill_skiing : Icons.cable,
      title: seg.name ?? (run ? 'Run' : 'Lift'),
      detail: parts.join(' · '),
      onClose: () => setState(() => _selected = null),
    );
  }
}

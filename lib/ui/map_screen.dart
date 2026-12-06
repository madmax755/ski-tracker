import 'package:flutter/scheduler.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/friends/models.dart';
import '../core/motion_classifier.dart';
import '../services/app.dart';
import '../services/offline_regions.dart';
import 'friends/friend_map_layers.dart';
import 'map/camera.dart';
import 'map/chrome.dart';
import 'map/map_style.dart';
import 'map/track_layer.dart';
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

class _MapScreenState extends State<MapScreen> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final MapController _controller = MapController();
  late final MapAnimator _animator = MapAnimator(_controller, this);
  bool _ready = false;
  bool _followMe = true;

  /// The user has moved the map by hand at least once.
  bool _touched = false;

  /// A run or lift of today the user tapped. Kept as what identifies it, not
  /// as the object: the analysis hands out new objects every few seconds.
  SegmentKey? _selectedKey;

  /// The friend last picked (from the list, a pill or the map): drawn on top
  /// with a full label.
  String? _selectedFriend;

  /// Piste data covers the middle of the view (true until told otherwise).
  bool _covered = true;

  /// What the screen is rebuilt on, passed on only while it is showing.
  late final _WhileShown _changes =
      _WhileShown(Listenable.merge([App.instance.tracking, App.instance.friends, App.instance.settings]));

  /// The opening view has been settled (see [_openOnRegion]).
  bool _opened = false;

  /// The map had a position or an earlier view to open on.
  bool _hadMemory = false;

  /// My position changed while nobody was looking: one jump on return.
  bool _catchUp = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.focusMember.addListener(_onFocus);
    App.instance.tracking.addListener(_onTracking);
    final prefs = MapPrefs.instance;
    void noteMemory() => _hadMemory = prefs.lastFix != null || prefs.lastCenter != null;
    prefs.loaded ? noteMemory() : prefs.load().then((_) => noteMemory());
    OfflineRegions.of().load().then((_) => _openOnRegion());
  }

  /// With nothing else to go on, open on the newest downloaded region. Called
  /// when the list of regions has been read and when the map can be moved,
  /// whichever comes last (usually the map).
  void _openOnRegion() {
    if (_opened || !_ready || !mounted) return;
    final regions = OfflineRegions.of().regions;
    if (regions.isEmpty) return;
    _opened = true;
    if (_touched || _me != null || _hadMemory) return;
    final b = regions.first.bounds;
    _animator.fit(
      CameraFit.bounds(bounds: LatLngBounds(LatLng(b.south, b.west), LatLng(b.north, b.east))),
      duration: Duration.zero,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.focusMember.removeListener(_onFocus);
    App.instance.tracking.removeListener(_onTracking);
    _changes.dispose();
    _animator.dispose();
    _controller.dispose();
    super.dispose();
  }

  LatLng? get _me {
    final fix = App.instance.tracking.lastFix;
    return fix == null ? null : LatLng(fix.lat, fix.lon);
  }

  void _onTracking() {
    final me = _me;
    if (me == null || !App.instance.tracking.isRecording) return;
    MapPrefs.instance.rememberFix(me, background: !_shown);
    if (!_ready || !_followMe || !mounted) return;
    // Nobody is looking (another tab, or the screen is off): the camera stays
    // put. Every move would load map tiles for a view that is never seen.
    if (!_shown) {
      _animator.stop();
      _catchUp = true;
      return;
    }
    _follow(me);
  }

  void _follow(LatLng me, {bool jump = false}) {
    // Opened on a whole country (first start, nothing remembered): the first
    // position brings the map down to the resort.
    final zoom = _animator.targetZoom < 11 ? 14.0 : null;
    if (jump || Motion.reduced(context)) {
      _animator.stop();
      _controller.move(me, zoom ?? _controller.camera.zoom);
      return;
    }
    // Glide for about as long as it takes the next fix to arrive: the map
    // moves steadily under a still marker instead of hopping once a second.
    _animator.moveTo(me, zoom: zoom, duration: const Duration(milliseconds: 950), curve: Curves.linear);
  }

  /// False while another tab of the shell is showing.
  bool _visible = true;

  /// False with the app in the background or the screen off.
  bool _foreground = true;

  bool get _shown => _visible && _foreground;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = Visibility.of(context);
    if (visible == _visible) return;
    _visible = visible;
    // Not in the middle of this build.
    WidgetsBinding.instance.addPostFrameCallback((_) => _shownChanged());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // (Inactive is still on screen: split screen, a system dialog on top.)
    final foreground = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    if (foreground == _foreground) return;
    _foreground = foreground;
    _shownChanged();
    if (mounted && foreground) setState(() {});
  }

  void _shownChanged() {
    if (!mounted) return;
    _changes.open = _shown;
    if (!_shown) {
      _animator.stop();
      MapPrefs.instance.persist();
      return;
    }
    final me = _me;
    if (_catchUp && _ready && _followMe && me != null && App.instance.tracking.isRecording) {
      _follow(me, jump: true);
    }
    _catchUp = false;
  }

  void _setCovered(bool covered) {
    if (covered == _covered || !mounted) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _setCovered(covered));
      return;
    }
    setState(() => _covered = covered);
  }

  void _onFocus() {
    final id = widget.focusMember.value;
    if (id == null) return;
    widget.focusMember.value = null;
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
    if (!_ready) return;
    setState(() {
      _followMe = false;
      _selectedFriend = m.id;
    });
    final zoom = _controller.camera.zoom;
    _animator.moveTo(LatLng(p.lat, p.lon), zoom: zoom < 15 ? 15 : zoom);
  }

  void _centreOnMeetup() {
    final m = App.instance.friends.engine.meetup;
    if (m == null || !_ready) return;
    setState(() {
      _followMe = false;
      _selectedFriend = null;
    });
    final zoom = _controller.camera.zoom;
    _animator.moveTo(LatLng(m.lat, m.lon), zoom: zoom < 15 ? 15 : zoom);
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
      _selectedKey = null;
    });
    if (!_ready) return;
    final zoom = _controller.camera.zoom;
    _animator.moveTo(me, zoom: zoom < 14.5 ? 15 : zoom);
  }

  /// Everyone in view: me and every friend who has shared a position.
  void _fitEveryone(List<FriendMarkerData> others) {
    final points = <LatLng>[
      if (App.instance.tracking.isRecording && _me != null) _me!,
      for (final f in others)
        if (f.member.position != null) LatLng(f.member.position!.lat, f.member.position!.lon),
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
      listenable: _changes,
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
        // The selected run or lift as this analysis has it (a run in progress
        // comes back longer each time).
        final selected = _selectedKey == null ? null : resolveSegment(sessions, _selectedKey!);
        if (selected != null) _selectedKey = segmentKey(selected);
        // Outside the piste data: offer to fetch it, where the card of a
        // selected run would otherwise be.
        final offerPistes = !_covered && app.settings.showPisteOverlay && selected == null;
        final safe = MediaQuery.paddingOf(context);
        final hasTopBar = engine.inGroup || others.isNotEmpty;
        final topBarHeight = hasTopBar ? MapPill.height : 0.0;
        final anyoneToFit = others.any((f) => f.member.position != null);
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
                meetup: engine.meetup,
                myPosition: _me,
                myAltitude: fix?.alt,
                statusOf: engine.statusOf,
                onTap: _centreOn,
                onGroupTap: _fitMembers,
                onMeetupTap: _centreOnMeetup,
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
              overlayPadding: EdgeInsets.only(top: safe.top + topBarHeight + (offerPistes ? MapPill.height : 0)),
              onSegmentTap: (seg) => setState(() {
                _selectedKey = selected != null && sameSegment(seg, selected) ? null : segmentKey(seg);
                if (_selectedKey != null) {
                  // The map fits the run with its own animator; ours lets go.
                  _animator.stop();
                  _followMe = false;
                }
              }),
              onMapTap: () {
                if (_selectedKey != null || _selectedFriend != null) {
                  setState(() {
                    _selectedKey = null;
                    _selectedFriend = null;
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
                _openOnRegion();
              },
              onCoverageChanged: _setCovered,
            ),
            if (hasTopBar)
              Positioned(
                top: safe.top,
                left: 0,
                right: 0,
                height: MapPill.height,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: Space.sm),
                  children: [
                    if (engine.inGroup) _syncPill(),
                    for (final f in others)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: _friendPill(f),
                      ),
                  ],
                ),
              ),
            if (selected != null)
              Positioned(
                top: safe.top + topBarHeight + Space.xs,
                left: Space.sm,
                right: Space.sm,
                child: _segmentCard(selected),
              ),
            if (offerPistes)
              Positioned(
                top: safe.top + topBarHeight,
                left: Space.sm,
                child: MapPill(
                  icon: Icons.download_for_offline_outlined,
                  iconColor: AppColors.accent,
                  label: 'Get piste map',
                  onTap: _openOfflineMaps,
                ),
              ),
            Positioned(
              right: Space.sm,
              bottom: MapAttribution.height + 6,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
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

  Widget _friendPill(FriendMarkerData f) {
    final activity = activityFromWire(f.member.state);
    final age = f.ageMs;
    final stale = age == null || age > 5 * 60 * 1000;
    return MapPill(
      icon: activity == null ? Icons.person : activityIcon(activity),
      iconColor: stale || activity == null ? AppColors.idle : activityColor(activity),
      label: f.member.name,
      detail: age == null ? '–' : _shortAgo(age),
      onTap: () => _centreOn(f.member),
    );
  }

  /// "now", "40s", "7m", "3h": the pill has no room for "7 min ago".
  static String _shortAgo(int ms) {
    final s = ms ~/ 1000;
    if (s < 10) return 'now';
    if (s < 60) return '${s}s';
    if (s < 3600) return '${s ~/ 60}m';
    if (s < 86400) return '${s ~/ 3600}h';
    return '${s ~/ 86400}d';
  }

  Widget _syncPill() {
    final engine = App.instance.friends.engine;
    final online = engine.online;
    final last = engine.lastSyncAt;
    if (engine.membershipLost) {
      return const MapPill(icon: Icons.error_outline, iconColor: AppColors.warning, label: 'Removed from group');
    }
    return MapPill(
      icon: online ? Icons.cloud_done_outlined : Icons.cloud_off,
      iconColor: online ? AppColors.start : AppColors.warning,
      label: online ? 'Live' : 'Offline',
      // How stale the friends are, once it is worth saying.
      detail: online || last == null || DateTime.now().difference(last).inSeconds < 60
          ? null
          : _shortAgo(DateTime.now().difference(last).inMilliseconds),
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
      onClose: () => setState(() => _selectedKey = null),
    );
  }
}

/// Passes on the notifications of [source] only while [open]: a map on a
/// hidden tab, or behind a dark screen, is not rebuilt for every position.
class _WhileShown extends ChangeNotifier {
  _WhileShown(this.source) {
    source.addListener(_forward);
  }

  final Listenable source;
  bool _open = true;

  set open(bool value) {
    if (value == _open) return;
    _open = value;
    // Whatever changed meanwhile.
    if (value) notifyListeners();
  }

  void _forward() {
    if (_open) notifyListeners();
  }

  @override
  void dispose() {
    source.removeListener(_forward);
    super.dispose();
  }
}

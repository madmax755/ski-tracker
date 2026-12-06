import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/friends/models.dart';
import '../core/motion_classifier.dart';
import '../core/slope_status.dart';
import '../services/app.dart';
import '../services/auto_region.dart';
import '../services/offline_regions.dart';
import '../services/ratings.dart';
import 'run_rating.dart';
import 'friends/friend_map_layers.dart';
import 'friends/friend_view.dart';
import 'friends/map_bar.dart';
import 'friends/meetup_sheet.dart';
import 'map/camera.dart';
import 'map/chrome.dart';
import 'map/map_style.dart';
import 'map/slope_view.dart';
import 'map/track_layer.dart';
import 'map/valley_status.dart';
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

  /// The meet-up point was the last thing picked.
  bool _meetupSelected = false;

  /// A friend (or the meet-up point) asked for before the map could move:
  /// shown as soon as it can.
  String? _pendingFocus;

  /// Piste data covers the middle of the view (true until told otherwise).
  bool _covered = true;

  /// The valley of the Three Valleys the middle of the view is in, if any.
  String? _valley;
  StreamSubscription<MapEvent>? _cameraMoves;

  /// What the screen is rebuilt on, passed on only while it is showing.
  late final _WhileShown _changes =
      _WhileShown(Listenable.merge(
          [App.instance.tracking, App.instance.friends, App.instance.settings, App.instance.pistes, App.instance.slopeStatus]));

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
    _cameraMoves?.cancel();
    _auto.removeListener(_onAuto);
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
    _autoArea();
  }

  void _watchValley() {
    _cameraMoves ??= _controller.mapEventStream.listen((e) {
      _setValley(e.camera.center);
      _autoArea();
    });
    _setValley(_controller.camera.center);
    _auto.addListener(_onAuto);
    _autoArea();
  }

  late final AutoRegion _auto = AutoRegion.of();
  DateTime? _autoAsked;

  void _onAuto() {
    if (mounted) setState(() {});
  }

  /// No pistes for what the map shows: save the ski area there by itself.
  /// Where I am when that is what is missing, else the middle of a map
  /// zoomed in far enough to mean a place rather than a country.
  void _autoArea() {
    if (_covered || !_shown || !_ready || !App.instance.settings.autoPisteMaps) return;
    final now = DateTime.now();
    if (_autoAsked != null && now.difference(_autoAsked!) < const Duration(seconds: 5)) return;
    final pistes = App.instance.pistes;
    final fix = App.instance.tracking.lastFix;
    final camera = _controller.camera;
    final LatLng at;
    if (fix != null && !pistes.covers(fix.lat, fix.lon)) {
      at = LatLng(fix.lat, fix.lon);
    } else if (camera.zoom >= 12) {
      at = camera.center;
    } else {
      return;
    }
    _autoAsked = now;
    unawaited(_auto.consider(at.latitude, at.longitude));
  }

  void _setValley(LatLng at) {
    final id = valleyAt(at.latitude, at.longitude)?.id;
    if (id == _valley || !mounted) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _setValley(at));
      return;
    }
    setState(() => _valley = id);
  }

  void _openValley(String areaId) {
    showValleySheet(context, areaId: areaId, onShow: _showStatus, onShowRated: _showRated);
  }

  /// A lift or piste picked from the valley's list: brought into view.
  void _showStatus(SlopeStatus s) {
    final index = App.instance.pistes.index;
    final way = index == null ? null : wayFor(index, App.instance.slopeStatus.board, s);
    if (way == null) {
      showSnack(context, '${slopeDisplayName(s.name)} is not on the piste map saved on this phone.');
      return;
    }
    final points = [for (int i = 0; i + 1 < way.coords.length; i += 2) LatLng(way.coords[i], way.coords[i + 1])];
    if (!_ready || points.isEmpty) return;
    setState(() {
      _followMe = false;
      _selectedKey = null;
    });
    _animator.fit(CameraFit.coordinates(
      coordinates: points,
      padding: EdgeInsets.fromLTRB(60, MediaQuery.paddingOf(context).top + 140, 80, 160),
      maxZoom: 16,
    ));
  }

  void _showRated(PisteRating r) {
    if (!_ready) return;
    setState(() {
      _followMe = false;
      _selectedKey = null;
    });
    final zoom = _controller.camera.zoom;
    _animator.moveTo(LatLng(r.lat, r.lon), zoom: zoom < 15 ? 15 : zoom);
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
      _selectedKey = null;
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
      _selectedKey = null;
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
      _selectedKey = null;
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
        // How much of the valley in view is open, where the card of a
        // selected run is not.
        final valley = _valley;
        final showValley = valley != null &&
            selected == null &&
            !ValleyBoard.of(app.slopeStatus.board, valley, SlopeClock.minutes()).isEmpty;
        final topChrome = (offerPistes ? MapPill.height : 0) + (showValley ? ValleyStatusChip.height : 0);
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
              rotatable: true,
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
              overlayPadding: EdgeInsets.only(top: safe.top + topBarHeight + topChrome),
              onSegmentTap: (seg) => setState(() {
                _selectedKey = selected != null && sameSegment(seg, selected) ? null : segmentKey(seg);
                if (_selectedKey != null) {
                  // The map fits the run with its own animator; ours lets go.
                  _animator.stop();
                  _followMe = false;
                  // A run, a friend and the meet-up are never selected together.
                  _selectedFriend = null;
                  _meetupSelected = false;
                }
              }),
              onMapTap: () {
                if (_selectedKey != null || _selectedFriend != null || _meetupSelected) {
                  setState(() {
                    _selectedKey = null;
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
                _watchValley();
                final pending = _pendingFocus;
                _pendingFocus = null;
                // Asked for from the Friends tab before the map could move.
                if (pending != null) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _focus(pending);
                  });
                } else {
                  _openOnRegion();
                }
              },
              onCoverageChanged: _setCovered,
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
                child: _segmentCard(selected, sessions),
              ),
            if (offerPistes || showValley)
              Positioned(
                top: safe.top + topBarHeight,
                left: Space.sm,
                right: MapButton.size + 2 * Space.sm,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (offerPistes)
                      MapPill(
                        icon: Icons.download_for_offline_outlined,
                        iconColor: AppColors.accent,
                        label: _auto.busy || OfflineRegions.of().isDownloading ? 'Getting piste map…' : 'Get piste map',
                        onTap: _openOfflineMaps,
                      ),
                    if (showValley) ValleyStatusChip(areaId: valley, onTap: () => _openValley(valley)),
                  ],
                ),
              ),
            Positioned(
              right: Space.sm,
              bottom: MapAttribution.height + 6,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  MapCompass(controller: _controller),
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

  Widget _segmentCard(Segment seg, List<TrackAnalysis> sessions) {
    // Somewhere on the run, to tell its pistes from namesakes elsewhere.
    final at = sessions.where((a) => a.segments.contains(seg) && seg.startIndex < a.points.length).firstOrNull?.points[seg.startIndex];
    final run = seg.type == SegmentType.run;
    final time = formatDuration(seg.endTime - seg.startTime);
    final facts = run
        ? [
            MapFact('Drop', formatMetres(seg.verticalDropM), 'm'),
            MapFact('Distance', formatDistance(seg.distanceM), distanceUnit),
            MapFact('Max', '${toSpeedUnit(seg.maxSpeed).round()}', speedUnit),
            MapFact('Time', time),
          ]
        : [
            MapFact(seg.verticalGainM < 0 ? 'Descent' : 'Climb', formatMetres(seg.verticalGainM.abs()), 'm'),
            MapFact('Time', time),
          ];
    // "Blue run · 10:42": what it was and when it started.
    final start = DateTime.fromMillisecondsSinceEpoch(seg.startTime);
    final clock = '${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')}';
    final colour = run ? difficultyName(seg.difficulty) : '';
    return MapInfoCard(
      color: run ? (seg.difficulty == null ? AppColors.skiing : difficultyColor(seg.difficulty)) : AppColors.lift,
      icon: run ? Icons.downhill_skiing : Icons.cable,
      title: seg.name ?? (run ? 'Run' : 'Lift'),
      kind: seg.name == null ? 'At $clock' : '${!run ? 'Lift' : colour.isEmpty ? 'Run' : '$colour run'} · $clock',
      facts: facts,
      factColumns: 4,
      // My stars for the piste I just skied.
      rating: run && seg.name != null && at != null ? RunRating(name: seg.name, lat: at.lat, lon: at.lon) : null,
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

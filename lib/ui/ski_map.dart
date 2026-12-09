import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/motion_classifier.dart';
import '../core/piste_chain.dart';
import '../core/pistes.dart';
import '../core/slope_status.dart';
import '../core/tile_math.dart';
import '../data/settings.dart';
import '../services/app.dart';
import '../services/terrain_heights.dart';
import '../services/tile_cache.dart';
import 'map/camera.dart';
import 'map/chrome.dart';
import 'map/directions.dart';
import 'map/map_style.dart';
import 'map/me_layer.dart';
import 'map/piste_layer.dart';
import 'map/piste_scene.dart';
import 'map/route_action.dart';
import 'map/route_panel.dart' show MeasureSize;
import 'map/slope_view.dart';
import 'map/track_layer.dart';
import 'theme.dart';
import 'widgets.dart';

export 'friend_markers.dart' show FriendMarkerData;

/// Where the map opens when nothing is known yet (no position, no earlier
/// view, no downloaded region): the Alps as a whole.
const fallbackMapCenter = LatLng(46.3, 9.2);
const fallbackMapZoom = 6.0;

/// Bounds of the recordings, padded so a single point still has a size.
LatLngBounds? boundsOf(List<TrackAnalysis> analyses) => boundsOfAnalyses(analyses);

/// The ski map: a quiet base with relief, pistes and lifts drawn from vector
/// data, my track coloured by speed, friends and my position.
class SkiMap extends StatefulWidget {
  final MapController controller;
  final List<TrackAnalysis> analyses;
  final LatLng? myPosition;

  /// Course over ground in degrees (null: no direction shown) and accuracy in
  /// metres of [myPosition].
  final double? myHeading;
  final double? myAccuracyM;
  final LatLngBounds? initialBounds;
  final LatLng? initialCenter;
  final double? initialZoom;
  final bool showLegend;

  /// The host already says "Offline" on the map (the friends' bar): the
  /// map's own "Map offline" would only say it twice. "Saved maps only",
  /// which is not about the signal, is still shown.
  final bool offlineShownByHost;

  /// Map layers of the host screen (friends, a meet-up pin), drawn above the
  /// track and under my own position.
  final List<Widget> layers;
  final VoidCallback? onUserGesture;

  /// A run or lift (one of the [analyses]' segments) to emphasise: it is drawn
  /// on top, the rest of the track is dimmed, and the camera fits it when it
  /// changes. Null: the whole track is drawn normally.
  final Segment? highlight;

  /// The user tapped a run or lift of the track.
  final void Function(Segment segment)? onSegmentTap;

  /// The user tapped the map somewhere that is not a run or lift of the track.
  final VoidCallback? onMapTap;

  /// Recording: the run (or lift) in progress is drawn bold, earlier ones as
  /// usual, and the track has no finish marker.
  final bool live;

  /// Keep this map's camera as "where the map was last looking" (the main
  /// map; not a map showing some other day).
  final bool rememberCamera;

  /// Space at the edges taken by the host screen's own controls: the map's
  /// legend, attribution and info card keep clear of it.
  final EdgeInsets overlayPadding;

  /// A point of the track to mark (the moment under the finger on a chart):
  /// a small ringed dot above the track and under my own position.
  final LatLng? marker;

  /// Whether two fingers can turn the map. Names, badges and friends stay
  /// upright; [MapCompass] puts north back up.
  final bool rotatable;

  /// A still, small picture of the track (a card in a page): the relief and
  /// the names of pistes and lifts are left out, which saves their tiles and
  /// text layout where nobody can zoom in to read them.
  final bool preview;

  /// Called once the camera can be moved through [controller].
  final VoidCallback? onMapReady;

  /// Draw today's closed lifts and pistes as closed. Off for a map of
  /// another day, where today's closures would only confuse.
  final bool liveStatus;

  /// Whether piste and lift data covers the middle of the view; called when
  /// that changes (and once at the start).
  final ValueChanged<bool>? onCoverageChanged;

  /// A press and hold on the map, where it was.
  final ValueChanged<LatLng>? onLongPress;

  /// Set to a piste or lift to open its card (picked from a list); the map
  /// sets it back to null.
  final ValueNotifier<MapWay?>? showWay;

  /// The height of the card of a tapped piste or lift as laid out (0 with
  /// none), for a host whose own controls must keep clear of it.
  final ValueChanged<double>? onCardHeight;

  /// The height of the legend in the bottom corner (with any notice on it),
  /// as laid out, for a host whose labels must keep clear of it.
  final ValueChanged<double>? onLegendHeight;

  const SkiMap({
    super.key,
    required this.controller,
    this.analyses = const [],
    this.myPosition,
    this.myHeading,
    this.myAccuracyM,
    this.initialBounds,
    this.initialCenter,
    this.initialZoom,
    this.showLegend = false,
    this.offlineShownByHost = false,
    this.layers = const [],
    this.onUserGesture,
    this.highlight,
    this.onSegmentTap,
    this.onMapTap,
    this.live = false,
    this.rememberCamera = false,
    this.overlayPadding = EdgeInsets.zero,
    this.marker,
    this.rotatable = false,
    this.preview = false,
    this.onMapReady,
    this.onCoverageChanged,
    this.liveStatus = true,
    this.onLongPress,
    this.showWay,
    this.onCardHeight,
    this.onLegendHeight,
  });

  @override
  State<SkiMap> createState() => _SkiMapState();
}

/// What the map says about itself when parts of it cannot be fetched.
enum _MapNotice { offline, savedOnly }

class _SkiMapState extends State<SkiMap> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final MapAnimator _animator = MapAnimator(widget.controller, this);
  late final TileStore _store = App.instance.tiles;
  late final CachedTileProvider _baseTiles = CachedTileProvider(_store, baseLayerName);
  // Lazy: a preview never asks for relief.
  late final CachedTileProvider _reliefTiles = CachedTileProvider(_store, terrainLayerName, hillshade: true);
  late final CachedTileProvider _pisteTiles = CachedTileProvider(_store, pisteLayerName);
  bool _ready = false;
  bool? _covered;

  /// A piste or lift of the map the user tapped.
  MapWay? _tapped;

  /// The host has been told of a card that has since closed.
  bool _cardReported = false;

  // flutter_map asks for a tile once. When tiles were refused for want of a
  // connection, the layers are told to load again once there is one: here,
  // not straight from the store, so that a map nobody is looking at waits.
  final StreamController<void> _reload = StreamController<void>.broadcast();
  StreamSubscription<void>? _recovered;
  bool _reloadDue = false;
  Timer? _probeTimer;
  Timer? _statusTimer;

  /// False on a tab that is not showing, or with the app in the background.
  bool _visible = true, _foreground = true;

  /// The camera when tiles were last refused: the view has holes.
  ({LatLng center, double zoom})? _holesAt;
  int _refusalsSeen = 0;
  final ValueNotifier<_MapNotice?> _notice = ValueNotifier(null);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    MapPrefs.instance.addListener(_applyPrefs);
    MapPrefs.instance.load();
    // Before the first tile is asked for, but not in the middle of a build.
    scheduleMicrotask(() {
      if (mounted) _applyPrefs();
    });
    _refusalsSeen = _store.refusals;
    if (!widget.preview) _statusTimer = Timer.periodic(const Duration(minutes: 1), (_) => _refreshStatus());
    _store.status.addListener(_onStore);
    widget.showWay?.addListener(_onShowWay);
    _recovered = _store.networkRecovered.listen((_) {
      _reloadDue = true;
      _sync();
      _askForPistes();
    });
    App.instance.pistes.addListener(_onPistes);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = Visibility.of(context);
    if (visible == _visible) return;
    _visible = visible;
    scheduleMicrotask(_sync);
    _askForPistes();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    if (foreground == _foreground) return;
    _foreground = foreground;
    if (!foreground && widget.rememberCamera) MapPrefs.instance.persist();
    _sync();
    _askForPistes();
  }

  /// "Use saved maps only" lives in the map's preferences; the tile store
  /// enforces it.
  void _applyPrefs() {
    final prefs = MapPrefs.instance;
    if (prefs.loaded) _store.allowNetwork = !prefs.savedMapsOnly;
  }

  void _onStore() {
    if (_store.refusals != _refusalsSeen) {
      _refusalsSeen = _store.refusals;
      if (_ready) {
        final camera = widget.controller.camera;
        _holesAt = (center: camera.center, zoom: camera.zoom);
      }
    }
    _sync();
  }

  /// Bring the notice, the reload and the retry timer in line with the tile
  /// store and with whether anybody is looking.
  void _sync() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
      return;
    }
    _notice.value = !_store.allowNetwork
        ? (_holesAt == null ? null : _MapNotice.savedOnly)
        : (_store.offline ? _MapNotice.offline : null);
    final shown = _visible && _foreground;
    if (shown && _reloadDue) {
      _reloadDue = false;
      _reload.add(null);
    }
    // After a spell without signal one tile is asked for when the pause
    // ends; if it comes, everything that was refused is loaded again.
    _probeTimer?.cancel();
    _probeTimer = null;
    if (shown && _store.allowNetwork && _store.offline) {
      final until = _store.pausedUntil;
      final wait = until == null ? Duration.zero : until.difference(DateTime.now()) + const Duration(milliseconds: 200);
      _probeTimer = Timer(wait, _store.probe);
    }
  }

  /// The view has moved on from where tiles were refused.
  void _forgetHoles(MapCamera camera) {
    final h = _holesAt;
    if (h == null) return;
    final moved = (camera.projectAtZoom(h.center) - camera.projectAtZoom(camera.center)).distance;
    if ((camera.zoom - h.zoom).abs() < 1 && moved < camera.size.longestSide) return;
    _holesAt = null;
    _sync();
  }

  /// A way picked elsewhere: its card, as if it had been tapped.
  void _onShowWay() {
    final way = widget.showWay?.value;
    if (way == null || !mounted) return;
    widget.showWay!.value = null;
    setState(() => _tapped = way);
    _lookUpVertical(way);
  }

  @override
  void didUpdateWidget(SkiMap old) {
    super.didUpdateWidget(old);
    if (!identical(old.showWay, widget.showWay)) {
      old.showWay?.removeListener(_onShowWay);
      widget.showWay?.addListener(_onShowWay);
    }
    final h = widget.highlight;
    // The same run handed in again as a new object (every analysis while
    // recording) is not a new highlight: the camera stays where it is.
    if (h != null && (old.highlight == null || !sameSegment(old.highlight!, h))) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _fitSegment(h));
    }
  }

  void _fitSegment(Segment seg) {
    if (!mounted || !_ready) return;
    final g = geometryOf(widget.analyses, seg);
    if (g == null || g.pointCount < 2) return;
    final pad = widget.overlayPadding;
    // Clear of what floats over the map: an info card at the top, the legend
    // (taller when open) at the bottom.
    final legend = !widget.showLegend ? 44.0 : (MapPrefs.instance.legendOpen ? 200.0 : 76.0);
    _animator.fit(CameraFit.bounds(
      bounds: g.bounds,
      padding: EdgeInsets.fromLTRB(36 + pad.left, 84 + pad.top, 36 + pad.right, legend + pad.bottom),
      maxZoom: 16.5,
    ));
  }

  @override
  void dispose() {
    if (widget.rememberCamera) MapPrefs.instance.persist();
    WidgetsBinding.instance.removeObserver(this);
    MapPrefs.instance.removeListener(_applyPrefs);
    _store.status.removeListener(_onStore);
    widget.showWay?.removeListener(_onShowWay);
    _recovered?.cancel();
    App.instance.pistes.removeListener(_onPistes);
    _pistesTimer?.cancel();
    _probeTimer?.cancel();
    _statusTimer?.cancel();
    _reload.close();
    _notice.dispose();
    _animator.dispose();
    super.dispose();
  }

  void _onTap(TapPosition position, LatLng at) {
    final camera = widget.controller.camera;
    final where = position.relative;
    if (where != null && widget.onSegmentTap != null) {
      // From the place, not the screen point: right however the map is turned.
      final seg = hitTestTrack(widget.analyses, camera.zoom, camera.pixelOrigin, camera.getOffsetFromOrigin(at));
      if (seg != null) {
        if (_tapped != null) setState(() => _tapped = null);
        widget.onSegmentTap!(seg);
        return;
      }
    }
    // Not my track: maybe a piste or lift of the map.
    MapWay? way;
    final index = App.instance.pistes.index;
    if (index != null && App.instance.settings.showPisteOverlay && camera.zoom >= 12) {
      final metresPerPixel = 40075016.686 * math.cos(at.latitude * math.pi / 180) / (256 * math.pow(2, camera.zoom));
      final reach = (22 * metresPerPixel).clamp(12.0, 150.0);
      // Unnamed ways too: what is under the finger is what the card is about.
      way = index.nearest(at.latitude, at.longitude, MapWayKind.lift, maxDistanceM: reach * 0.8, namedOnly: false) ??
          index.nearest(at.latitude, at.longitude, MapWayKind.piste, maxDistanceM: reach, namedOnly: false);
    }
    if (!identical(way, _tapped)) setState(() => _tapped = way);
    if (way != null) _lookUpVertical(way);
    widget.onMapTap?.call();
  }

  /// The whole piste [way] is a piece of (a lift is one piece).
  PisteChain? _chainOf(MapWay way) {
    final index = App.instance.pistes.index;
    return index == null || way.isArea ? null : PisteChains.of(index).chainFor(way);
  }

  /// The drop of a tapped piste (or climb of a lift) from the elevation
  /// tiles stored on the phone; the card shows it once it is known.
  void _lookUpVertical(MapWay way) {
    final chain = _chainOf(way);
    if (chain == null) return;
    final heights = TerrainHeights.of(_store);
    if (heights.knownVertical(chain) != null) return;
    heights.verticalOf(chain).then((v) async {
      if (v == null) return;
      // Its profile with it, so that the card changes once.
      await heights.profileOf(chain).catchError((Object _) => null);
      if (mounted && identical(_tapped, way)) setState(() {});
    }, onError: (Object _) {
      // Without heights the card keeps to the length.
    });
  }

  Timer? _pistesTimer;

  /// Once the camera has settled, ask the friend server for the piste tiles
  /// of what the map shows (it fetches only what is missing or old, and only
  /// zoomed in far enough for pistes to be drawn).
  void _askForPistes() {
    if (widget.preview) return;
    _pistesTimer?.cancel();
    _pistesTimer = Timer(const Duration(milliseconds: 600), () {
      if (!mounted || !_ready || !_visible || !_foreground) return;
      final settings = App.instance.settings;
      if (!settings.showPisteOverlay || !settings.autoPisteMaps || MapPrefs.instance.savedMapsOnly) return;
      final camera = widget.controller.camera;
      final b = camera.visibleBounds;
      unawaited(App.instance.pistes
          .coverView(GeoBounds(south: b.south, west: b.west, north: b.north, east: b.east), zoom: camera.zoom));
    });
  }

  /// New piste data may cover the middle of the view now.
  void _onPistes() {
    if (!mounted || !_ready) return;
    _reportCoverage(widget.controller.camera);
  }

  void _reportCoverage(MapCamera camera) {
    final covered = App.instance.pistes.covers(camera.center.latitude, camera.center.longitude);
    if (covered == _covered) return;
    _covered = covered;
    widget.onCoverageChanged?.call(covered);
  }

  ({LatLng center, double zoom}) _openingCamera() {
    final prefs = MapPrefs.instance;
    final given = widget.initialCenter ?? widget.myPosition;
    if (given != null) return (center: given, zoom: widget.initialZoom ?? 14);
    final fix = prefs.lastFix, seen = prefs.lastCenter;
    if (widget.rememberCamera || widget.initialZoom == null) {
      // The map as it was left, if that was around where I last was (or I
      // have never been anywhere); otherwise my last known position.
      if (seen != null &&
          (fix == null || const Distance().as(LengthUnit.Kilometer, fix, seen) < 30)) {
        return (center: seen, zoom: (prefs.lastZoom ?? 13).clamp(4.0, 18.0));
      }
      if (fix != null) return (center: fix, zoom: 14);
    }
    return (center: fallbackMapCenter, zoom: widget.initialZoom ?? fallbackMapZoom);
  }

  /// How far the pistes step back: behind a highlighted run, and further
  /// when looking back on a day, where the track is the subject and the
  /// pistes are only there to say where it went.
  double get _pisteDim => (!widget.liveStatus || widget.preview) && widget.analyses.isNotEmpty ? 1.3 : (widget.highlight == null ? 0 : 1);

  @override
  Widget build(BuildContext context) {
    final app = App.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([MapPrefs.instance, app.pistes, app.settings, app.slopeStatus, app.ratings]),
      builder: (context, _) {
        final prefs = MapPrefs.instance;
        final palette = prefs.style.palette;
        if (_tapped == null && _cardReported) {
          _cardReported = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _tapped == null) widget.onCardHeight?.call(0);
          });
        } else if (_tapped != null) {
          _cardReported = true;
        }
        // The opening camera depends on what the map remembers.
        if (!prefs.loaded) return ColoredBox(color: palette.background, child: const SizedBox.expand());
        final settings = app.settings;
        final index = settings.showPisteOverlay ? app.pistes.index : null;
        final scene = index == null || index.isEmpty ? null : PisteScene.of(index);
        final closed =
            widget.preview || !widget.liveStatus || index == null ? const <int>{} : _closedWays(index, app.slopeStatus.board);
        final opening = _openingCamera();
        final pad = widget.overlayPadding;
        final hasRuns = widget.analyses.any((a) => a.segments.any((s) => s.type == SegmentType.run));
        final marks = TrackMarks.of(widget.analyses, highlight: widget.highlight, live: widget.live);
        final baseUrl = settings.baseTileUrl;

        Widget base = TileLayer(
          urlTemplate: baseUrl,
          userAgentPackageName: 'com.maxkendall.skitracker',
          tileProvider: _baseTiles,
          reset: _reload.stream,
          maxNativeZoom: 16,
          // Sharper tiles only from servers that offer them ({r} in the URL):
          // faking it would quadruple the load on the free OSM servers.
          retinaMode: baseUrl.contains('{r}') && RetinaMode.isHighDensity(context),
          // A stand-in tile enlarged from a lower zoom is swapped for the
          // real one without a flash.
          tileDisplay: const TileDisplay.fadeIn(duration: Duration(milliseconds: 120), reloadStartOpacity: 1),
        );
        final filter = palette.baseFilter;
        if (filter != null) base = ColorFiltered(colorFilter: ColorFilter.matrix(filter), child: base);

        Widget? relief;
        if (!widget.preview) {
          relief = TileLayer(
            urlTemplate: terrainTileUrl,
            userAgentPackageName: 'com.maxkendall.skitracker',
            tileProvider: _reliefTiles,
            reset: _reload.stream,
            maxNativeZoom: terrainMaxZoom,
            tileDisplay: const TileDisplay.fadeIn(duration: Duration(milliseconds: 200), reloadStartOpacity: 1),
          );
          if (palette.reliefOpacity < 1) relief = Opacity(opacity: palette.reliefOpacity, child: relief);
        }

        return Stack(
          children: [
            FlutterMap(
              mapController: widget.controller,
              options: MapOptions(
                initialCenter: opening.center,
                initialZoom: opening.zoom,
                initialCameraFit: widget.initialBounds == null
                    ? null
                    : CameraFit.bounds(
                        bounds: widget.initialBounds!,
                        padding: EdgeInsets.fromLTRB(32 + pad.left, 32 + pad.top, 32 + pad.right, 64 + pad.bottom),
                        maxZoom: 16,
                      ),
                minZoom: 3,
                maxZoom: 18,
                backgroundColor: palette.background,
                // Where no tile is stored the relief and the pistes carry the map;
                // flutter_map's placeholder grid would only look like a fault.
                backgroundGridOptions: null,
                interactionOptions: InteractionOptions(
                  flags: widget.rotatable ? InteractiveFlag.all : InteractiveFlag.all & ~InteractiveFlag.rotate,
                ),
                onMapReady: () {
                  _ready = true;
                  _reportCoverage(widget.controller.camera);
                  _askForPistes();
                  _refreshStatus();
                  widget.onMapReady?.call();
                },
                onTap: _onTap,
                onLongPress: widget.onLongPress == null
                    ? null
                    : (_, at) {
                        if (_tapped != null) setState(() => _tapped = null);
                        widget.onLongPress!(at);
                      },
                onPositionChanged: (camera, hasGesture) {
                  if (widget.rememberCamera) prefs.rememberCamera(camera.center, camera.zoom);
                  _reportCoverage(camera);
                  _askForPistes();
                  _forgetHoles(camera);
                  if (hasGesture) {
                    _animator.stop();
                    widget.onUserGesture?.call();
                  }
                },
                onMapEvent: (event) {
                  // The end of a pan or pinch: a good moment to write the camera down.
                  if (widget.rememberCamera &&
                      (event is MapEventMoveEnd || event is MapEventFlingAnimationEnd || event is MapEventDoubleTapZoomEnd)) {
                    prefs.persist();
                  }
                },
              ),
              children: [
                base,
                ?relief,
                if (settings.showPisteOverlay) _RasterPisteFallback(provider: _pisteTiles, reset: _reload.stream),
                if (scene != null) PisteLayer(scene: scene, palette: palette, dim: _pisteDim, closed: closed),
                TrackLayer(
                  analyses: widget.analyses,
                  palette: palette,
                  highlight: widget.highlight,
                  current: widget.live ? currentSegment(widget.analyses) : null,
                ),
                if (scene != null && !widget.preview)
                  Opacity(
                    // Names step back with their pistes.
                    opacity: _pisteDim > 1 ? 0.5 : 1,
                    child: PisteLabelLayer(
                        scene: scene, palette: palette, closed: closed, stars: index == null ? const {} : _starredWays(index)),
                  ),
                MarkerLayer(
                  markers: [
                    if (marks.start != null)
                      Marker(
                        point: marks.start!,
                        width: 22,
                        height: 22,
                        rotate: true,
                        child: const TrackBadge(icon: Icons.play_arrow, color: AppColors.start),
                      ),
                    if (marks.end != null)
                      Marker(
                        point: marks.end!,
                        width: 22,
                        height: 22,
                        rotate: true,
                        child: const TrackBadge(icon: Icons.sports_score, color: AppColors.text),
                      ),
                    if (marks.fastest != null)
                      Marker(
                        point: marks.fastest!,
                        width: 70,
                        height: 30,
                        rotate: true,
                        alignment: Alignment.topCenter,
                        child: IgnorePointer(child: TopSpeedBadge(kmh: toSpeedUnit(marks.topSpeed).round().toString())),
                      ),
                  ],
                ),
                ...widget.layers,
                if (widget.marker != null)
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: widget.marker!,
                        width: TrackMarker.size,
                        height: TrackMarker.size,
                        rotate: true,
                        child: const IgnorePointer(child: TrackMarker()),
                      ),
                    ],
                  ),
                if (widget.myPosition != null)
                  MeLayer(
                    position: widget.myPosition!,
                    heading: widget.myHeading,
                    accuracyM: widget.myAccuracyM,
                    darkMap: palette.dark,
                  ),
                Positioned(
                  left: Space.sm + pad.left,
                  right: 6 + pad.right,
                  bottom: 1 + pad.bottom,
                  child: _Attribution(darkMap: palette.dark, pistesShown: settings.showPisteOverlay, relief: !widget.preview),
                ),
              ],
            ),
            // The notice sits on the legend, in the corner the map keeps for
            // itself; a host without the legend has its own things there.
            if (widget.showLegend)
              Positioned(
                left: Space.sm + pad.left,
                bottom: MapAttribution.height + Space.xs + pad.bottom,
                child: MeasureSize(
                  onSize: (s) => widget.onLegendHeight?.call(s.height),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ValueListenableBuilder<_MapNotice?>(
                        valueListenable: _notice,
                        builder: (context, notice, _) =>
                            notice == null || (notice == _MapNotice.offline && widget.offlineShownByHost)
                                ? const SizedBox.shrink()
                                : _noticePill(notice),
                      ),
                      MapLegend(
                        palette: palette,
                        showSpeed: hasRuns,
                        showPistes: scene != null,
                        showClosed: closed.isNotEmpty,
                        showRated: index != null && !widget.preview && _starredWays(index).isNotEmpty,
                        open: prefs.legendOpen,
                        onToggle: () => prefs.setLegendOpen(!prefs.legendOpen),
                      ),
                    ],
                  ),
                ),
              ),
            if (_tapped != null)
              Positioned(
                left: Space.sm + pad.left,
                right: Space.sm + pad.right,
                top: Space.xs + pad.top,
                child: MeasureSize(
                  onSize: (s) {
                    if (mounted && _tapped != null) widget.onCardHeight?.call(s.height);
                  },
                  child: _wayCard(_tapped!, palette),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _noticePill(_MapNotice notice) {
    final offline = notice == _MapNotice.offline;
    // "Map offline": the map's own state, not the friends' sync, which says
    // "Offline" in its own bar.
    return MapPill(
      icon: offline ? Icons.cloud_off_outlined : Icons.offline_pin_outlined,
      iconColor: AppColors.textDim,
      label: offline ? 'Map offline' : 'Saved maps only',
      maxLabelWidth: 150,
      onTap: () => showSnack(
        context,
        offline
            ? 'No connection to the map servers. You are seeing what is saved on this phone; the rest fills in '
                'when the signal is back.'
            : 'Parts of this view are not saved on this phone, and "Use saved maps only" is on. Switch it off '
                'under Map style and layers to download them.',
      ),
    );
  }

  // The ways not open right now, worked out once per status board and map.
  SlopeBoard? _closedBoard;
  PisteIndex? _closedIndex;
  Set<int> _closed = const {};

  Set<int> _closedWays(PisteIndex index, SlopeBoard board) {
    if (identical(board, _closedBoard) && identical(index, _closedIndex)) return _closed;
    _closedBoard = board;
    _closedIndex = index;
    if (board.isEmpty) return _closed = const {};
    final out = <int>{};
    for (final w in index.ways) {
      final s = board.forWay(w);
      if (s != null && !s.isOpen) out.add(w.id);
    }
    return _closed = out;
  }

  // My ratings by way id, worked out once per edit and map.
  PisteIndex? _starIndex;
  int _starRevision = -1;
  Map<int, int> _stars = const {};

  Map<int, int> _starredWays(PisteIndex index) {
    final ratings = App.instance.ratings;
    if (identical(index, _starIndex) && ratings.revision == _starRevision) return _stars;
    _starIndex = index;
    _starRevision = ratings.revision;
    if (ratings.isEmpty) return _stars = const {};
    final out = <int, int>{};
    for (final w in index.ways) {
      if (w.kind != MapWayKind.piste || w.name.isEmpty) continue;
      final mid = (w.pointCount ~/ 2) * 2;
      final s = ratings.starsFor(w.name, w.coords[mid], w.coords[mid + 1]);
      if (s != null) out[w.id] = s;
    }
    return _stars = out;
  }

  /// Ask for fresh lift and piste status while someone is looking at a map of
  /// the area it covers. The service itself decides whether it is due.
  void _refreshStatus() {
    if (!mounted || widget.preview || !_ready) return;
    if (!_visible || !_foreground) return;
    final c = widget.controller.camera.center;
    if (!slopeStatusCovers(c.latitude, c.longitude)) return;
    unawaited(App.instance.slopeStatus.refresh());
  }

  Widget _wayCard(MapWay way, MapPalette palette) {
    final lift = way is Lift;
    final service = App.instance.slopeStatus;
    final status = service.board.forWay(way);
    final ratings = App.instance.ratings;
    final mid = (way.pointCount ~/ 2) * 2;
    final lat = way.coords[mid], lon = way.coords[mid + 1];
    // "Red piste", "Chairlift": the title of a way without a name, under
    // the name of one with; then the length of the whole piste (all its
    // pieces) or lift, and the drop or climb where the stored relief knows it.
    final kind = switch (way) {
      Lift(:final type) => type.label,
      Piste(difficulty: Difficulty.freeride) => 'Ski route (not groomed)',
      Piste(difficulty: null) => 'Piste',
      Piste(:final difficulty) => '${difficultyName(difficulty)} piste',
    };
    final chain = _chainOf(way);
    final now = SlopeClock.minutes();
    final words = status == null ? null : slopeWording(status, now);
    // Old news is said to be old.
    final age = status == null ? 0 : SlopeClock.now().millisecondsSinceEpoch - status.checkedAt;
    return MapInfoCard(
      color: switch (way) { Lift() => AppColors.lift, Piste(:final difficulty) => difficultyColor(difficulty) },
      icon: lift ? AppIcons.lift : Icons.downhill_skiing,
      title: way.name.isEmpty ? kind : way.name,
      kind: way.name.isEmpty ? null : kind,
      // A lift has two numbers at most: no empty third column.
      factColumns: lift ? 2 : 3,
      facts: wayFacts(
        lift: lift,
        lengthM: chain?.lengthM,
        verticalM: chain == null ? null : TerrainHeights.of(_store).knownVertical(chain),
      ),
      profile: chain == null ? null : TerrainHeights.of(_store).knownProfile(chain),
      badge: words?.badge,
      status: words?.detail,
      statusColor: words?.color,
      closingIn: words?.closingIn,
      meta: age > 30 * 60000 ? 'Checked ${formatAgo(age)}' : null,
      // My own stars, for a piste with a name to remember it by.
      rating: lift || way.name.isEmpty
          ? null
          : RatingRow(
              label: 'My rating',
              stars: ratings.starsFor(way.name, lat, lon),
              onRate: (s) => ratings.rate(way.name, lat, lon, s),
            ),
      footer: DirectionsScope.maybeOf(context) == null || destinationOf(way) == null
          ? null
          : RouteHereAction(way: way, onStart: () => setState(() => _tapped = null)),
      onClose: () => setState(() => _tapped = null),
    );
  }
}

/// The OpenSnowMap raster overlay, only where the map has no piste and lift
/// data of its own to draw.
class _RasterPisteFallback extends StatelessWidget {
  final CachedTileProvider provider;
  final Stream<void> reset;
  const _RasterPisteFallback({required this.provider, required this.reset});

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    if (camera.zoom < 9 || App.instance.pistes.covers(camera.center.latitude, camera.center.longitude)) {
      return const SizedBox.shrink();
    }
    return TileLayer(
      urlTemplate: pisteTileUrl,
      userAgentPackageName: 'com.maxkendall.skitracker',
      tileProvider: provider,
      reset: reset,
      maxNativeZoom: 16,
      tileDisplay: const TileDisplay.fadeIn(duration: Duration(milliseconds: 120), reloadStartOpacity: 1),
    );
  }
}

class _Attribution extends StatelessWidget {
  final bool darkMap;
  final bool pistesShown;
  final bool relief;
  const _Attribution({required this.darkMap, required this.pistesShown, required this.relief});

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final raster = pistesShown &&
        camera.zoom >= 9 &&
        !App.instance.pistes.covers(camera.center.latitude, camera.center.longitude);
    return IgnorePointer(
      child: MapAttribution(
        darkMap: darkMap,
        text: '© OpenStreetMap contributors${raster ? ' · OpenSnowMap.org' : ''}${relief ? ' · relief: Mapzen terrain' : ''}',
      ),
    );
  }
}

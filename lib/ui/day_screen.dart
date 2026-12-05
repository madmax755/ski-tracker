import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/day_profile.dart';
import '../core/format.dart';
import '../core/gpx.dart';
import '../core/motion_classifier.dart';
import '../services/app.dart';
import '../services/tracking_service.dart';
import 'day/day_chart.dart';
import 'day/day_hero.dart';
import 'day/day_map_screen.dart';
import 'day/day_style.dart';
import 'day/segment_cards.dart';
import 'day/share_card.dart';
import 'ski_map.dart';
import 'theme.dart';
import 'widgets.dart';

/// One day relived: the headline numbers, the track on the map, the day on a
/// timeline with its altitude profile, and every run and lift. Selecting a
/// run anywhere (map, timeline, list) highlights it everywhere.
class DayScreen extends StatefulWidget {
  final int day;
  const DayScreen({super.key, required this.day});

  @override
  State<DayScreen> createState() => _DayScreenState();
}

enum _Menu { shareGpx, saveGpx, delete }

class _DayScreenState extends State<DayScreen> {
  final MapController _map = MapController();
  final ScrollController _scroll = ScrollController();
  final GlobalKey _mapKey = GlobalKey();
  final GlobalKey _menuKey = GlobalKey();

  /// One key per run card so a selection made on the map can scroll to it.
  final Expando<GlobalKey> _cardKeys = Expando();

  /// Index into the day's points of the fix being scrubbed in a chart.
  final ValueNotifier<int?> _scrub = ValueNotifier(null);

  /// Where the map's marker is. Follows [_scrub] at a limited rate: the map
  /// rebuilds its layers for each move, which is too much to do per frame.
  final ValueNotifier<LatLng?> _marker = ValueNotifier(null);
  Timer? _markerTimer;

  /// Bumped whenever the day or the selection changes (the full-screen map
  /// is another route and rebuilds from this).
  final ValueNotifier<int> _revision = ValueNotifier(0);

  DayAnalysis? _analysis;
  DayProfile _profile = DayProfile.empty;
  Segment? _selected;
  bool _live = false;
  bool _exporting = false;

  TrackingService get _tracking => App.instance.tracking;

  @override
  void initState() {
    super.initState();
    _scrub.addListener(_onScrub);
    _tracking.addListener(_onTracking);
    _live = _isLive;
    _load();
  }

  @override
  void dispose() {
    _tracking.removeListener(_onTracking);
    _markerTimer?.cancel();
    _scrub.dispose();
    _marker.dispose();
    _revision.dispose();
    _scroll.dispose();
    _map.dispose();
    super.dispose();
  }

  bool get _isLive => _tracking.isRecording && widget.day == _tracking.today;

  Future<void> _load() async {
    final a = await _tracking.analyseDay(widget.day);
    if (mounted) _apply(a);
  }

  /// While today is being recorded the day grows under the reader's eyes.
  /// The service notifies on every fix; only a new classification (every few
  /// seconds) is worth rebuilding for.
  void _onTracking() {
    if (!mounted) return;
    final live = _isLive;
    if (live) {
      final a = _tracking.todayAnalysis;
      if (!_sameSessions(a.sessions, _analysis?.sessions) || !_live) {
        _live = true;
        _apply(a);
      } else if (_scrub.value == null) {
        _placeMarker();
      }
    } else if (_live) {
      // Recording just stopped: show the final numbers from the stored day.
      _live = false;
      _load();
    }
  }

  static bool _sameSessions(List<TrackAnalysis> a, List<TrackAnalysis>? b) {
    if (b == null || a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  void _apply(DayAnalysis a) {
    final profile = DayProfile.of(a.sessions);
    final selected = _selected;
    setState(() {
      _analysis = a;
      _profile = profile;
      // A run still being skied is re-created on every live update.
      if (selected != null && profile.rangeOf(selected) == null) _selected = null;
    });
    final i = _scrub.value;
    if (i != null && i >= profile.points.length) _scrub.value = null;
    _placeMarker();
    _revision.value++;
  }

  void _onScrub() {
    if (_markerTimer?.isActive ?? false) return;
    _placeMarker();
    _markerTimer = Timer(const Duration(milliseconds: 70), _placeMarker);
  }

  void _placeMarker() {
    if (!mounted) return;
    final i = _scrub.value;
    final pts = _profile.points;
    if (i != null && i >= 0 && i < pts.length) {
      _marker.value = LatLng(pts[i].lat, pts[i].lon);
    } else {
      // Not scrubbing: while recording, show where the skier is now.
      final fix = _live ? _tracking.lastFix : null;
      _marker.value = fix == null ? null : LatLng(fix.lat, fix.lon);
    }
  }

  /// Select [seg]; selecting what is already selected clears it.
  void _select(Segment? seg, {bool toggle = true}) {
    HapticFeedback.selectionClick();
    _scrub.value = null;
    setState(() => _selected = toggle && identical(seg, _selected) ? null : seg);
    _revision.value++;
  }

  /// A run opened from its card grows downwards: once it has (see
  /// [_onRunOpened]), all of it is brought into view. Not when it was
  /// selected on the map or timeline: the page should not jump then.
  void _openRun(Segment seg) {
    _select(seg);
    _revealWhenOpen = identical(_selected, seg) ? seg : null;
  }

  Segment? _revealWhenOpen;

  void _onRunOpened(Segment seg) {
    if (!mounted || !identical(_revealWhenOpen, seg)) return;
    _revealWhenOpen = null;
    // The animation reports its end before the last frame is laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _cardKey(seg).currentContext;
      if (!mounted || target == null) return;
      Scrollable.ensureVisible(target,
          duration: motion(context, 260),
          curve: Curves.easeOutCubic,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    });
  }

  void _reveal(BuildContext? target, {double alignment = 0.05}) {
    if (target == null) return;
    Scrollable.ensureVisible(target, duration: motion(context, 320), curve: Curves.easeOutCubic, alignment: alignment);
  }

  GlobalKey _cardKey(Segment seg) => _cardKeys[seg] ??= GlobalKey();

  DateTime get _date => dayFromKey(widget.day);
  String get _title => DateFormat('EEE d MMM yyyy').format(_date);
  String get _fileName => 'ski-${DateFormat('yyyy-MM-dd').format(_date)}.gpx';

  Future<String> _buildGpx() async {
    // Export the raw stored points (not the cleaned ones) so nothing is lost.
    final tracks = await App.instance.db.tracksForDay(widget.day);
    return buildGpx(
      [for (int i = 0; i < tracks.length; i++) GpxTrack('$_title – recording ${i + 1}', tracks[i].points)],
      name: 'Ski day $_title',
    );
  }

  Future<void> _shareGpx() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final gpx = await _buildGpx();
      final dir = await getTemporaryDirectory();
      final file = File(p.join(dir.path, _fileName));
      await file.writeAsString(gpx, flush: true);
      if (!mounted) return;
      final box = _menuKey.currentContext?.findRenderObject() as RenderBox?;
      await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path, mimeType: 'application/gpx+xml', name: _fileName)],
        subject: 'Ski day $_title',
        // iPad needs an anchor for the share popover.
        sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
      ));
    } catch (e) {
      if (mounted) showSnack(context, 'Could not share: $e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _saveGpx() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final gpx = await _buildGpx();
      final uri = await FilePicker.saveFile(
        dialogTitle: 'Save GPX',
        fileName: _fileName,
        mimeType: 'application/gpx+xml',
        bytes: utf8.encode(gpx),
      );
      if (mounted && uri != null) showSnack(context, 'Saved $_fileName');
    } catch (e) {
      if (mounted) showSnack(context, 'Could not save: $e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _delete() async {
    final app = App.instance;
    if (_isLive) {
      showSnack(context, 'Stop recording before deleting today.');
      return;
    }
    final ok = await confirm(context,
        title: 'Delete this day?', message: 'All GPS points of $_title will be removed from this phone.', action: 'Delete', destructive: true);
    if (!ok) return;
    await app.db.deleteDay(widget.day);
    await app.tracking.reloadToday();
    if (mounted) Navigator.of(context).pop();
  }

  void _shareCard() {
    final a = _analysis;
    if (a == null || a.isEmpty) return;
    showShareCardSheet(context, profile: _profile, stats: a.stats, date: _date);
  }

  @override
  Widget build(BuildContext context) {
    final a = _analysis;
    final ready = a != null && !a.isEmpty;
    return Scaffold(
      appBar: AppBar(
        // The date is the hero's headline; the bar stays quiet.
        title: const SizedBox.shrink(),
        actions: [
          IconButton(
            tooltip: 'Share a picture of this day',
            icon: const Icon(Icons.ios_share),
            onPressed: ready ? _shareCard : null,
          ),
          PopupMenuButton<_Menu>(
            key: _menuKey,
            tooltip: 'More',
            enabled: a != null,
            onSelected: (v) => switch (v) {
              _Menu.shareGpx => _shareGpx(),
              _Menu.saveGpx => _saveGpx(),
              _Menu.delete => _delete(),
            },
            itemBuilder: (_) => [
              if (ready) ...[
                _menuItem(_Menu.shareGpx, Icons.route_outlined, 'Share GPX file'),
                _menuItem(_Menu.saveGpx, Icons.save_alt, 'Save GPX to a file…'),
                const PopupMenuDivider(),
              ],
              _menuItem(_Menu.delete, Icons.delete_outline, 'Delete day', color: AppColors.stop),
            ],
          ),
        ],
      ),
      body: a == null
          ? const Center(child: CircularProgressIndicator())
          : a.isEmpty
              ? const _NoData()
              : _body(a),
    );
  }

  PopupMenuItem<_Menu> _menuItem(_Menu value, IconData icon, String text, {Color? color}) => PopupMenuItem(
        value: value,
        enabled: !_exporting || value == _Menu.delete,
        child: Row(
          children: [
            Icon(icon, size: 20, color: color ?? AppColors.textDim),
            const SizedBox(width: 12),
            Flexible(child: Text(text, style: TextStyle(color: color))),
          ],
        ),
      );

  Widget _body(DayAnalysis a) {
    final profile = _profile;
    final selected = _selected;
    final size = MediaQuery.sizeOf(context);
    final mapHeight = (size.height * 0.36).clamp(220.0, 340.0);
    return SingleChildScrollView(
      controller: _scroll,
      padding: EdgeInsets.fromLTRB(14, 0, 14, 24 + MediaQuery.paddingOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DayHero(date: _date, stats: a.stats, live: _live),
          const SizedBox(height: 12),
          _mapPanel(a, mapHeight),
          const SizedBox(height: 20),
          const SectionLabel('THE DAY'),
          DayChart(profile: profile, selected: selected, onSelect: _select, scrub: _scrub),
          const SizedBox(height: 12),
          DayNumbers(stats: a.stats, longestRunM: profile.bests.longest?.distanceM),
          const SizedBox(height: 20),
          const SectionLabel('RUNS AND LIFTS'),
          ..._segmentList(profile),
          const SizedBox(height: 12),
          SizedBox(
            height: 56,
            child: OutlinedButton.icon(
              onPressed: _shareCard,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.accent,
                side: BorderSide(color: AppColors.accent.withValues(alpha: 0.7), width: 1.2),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
              icon: const Icon(Icons.ios_share),
              label: const Text('Share this day', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _mapPanel(DayAnalysis a, double height) {
    final selected = _selected;
    return Container(
      key: _mapKey,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.hairline),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(19),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: height,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // A still preview: a map that pans under the thumb would
                  // swallow the drags meant to scroll this page. Tapping it
                  // opens the map full screen, where it can be explored.
                  IgnorePointer(
                    child: ExcludeSemantics(
                      child: ValueListenableBuilder<LatLng?>(
                        valueListenable: _marker,
                        builder: (context, marker, _) => SkiMap(
                          controller: _map,
                          analyses: a.sessions,
                          initialBounds: boundsOf(a.sessions),
                          highlight: selected,
                          myPosition: marker,
                        ),
                      ),
                    ),
                  ),
                  Semantics(
                    button: true,
                    label: 'Map of the day',
                    hint: 'Double tap to open the full map',
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(onTap: _openMap),
                    ),
                  ),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: IgnorePointer(
                      child: ExcludeSemantics(
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: AppColors.hairline),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.open_in_full, size: 15, color: AppColors.text),
                              SizedBox(width: 6),
                              Text('Open map', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.text)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            AnimatedSize(
              duration: motion(context),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: selected == null ? const SizedBox(width: double.infinity) : _selectionBar(selected),
            ),
          ],
        ),
      ),
    );
  }

  void _openMap() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      // Rebuilt from this screen's state, so a selection made there shows
      // here too and a live day keeps growing on the big map.
      builder: (_) => ValueListenableBuilder<int>(
        valueListenable: _revision,
        builder: (context, _, _) => DayMapScreen(
          sessions: _analysis?.sessions ?? const [],
          profile: _profile,
          selected: _selected,
          onSelect: (seg) => _select(seg, toggle: false),
        ),
      ),
    ));
  }

  /// What is highlighted on the map, with a way to its card and a way out.
  Widget _selectionBar(Segment seg) {
    final isRun = seg.type == SegmentType.run;
    final color = isRun ? AppColors.skiing : AppColors.lift;
    final text = describeSegment(_profile, seg);
    return Semantics(
      container: true,
      liveRegion: true,
      label: 'Highlighted on the map: ${text.title}, ${text.detail}',
      child: Container(
        decoration: BoxDecoration(color: color.withValues(alpha: 0.10), border: Border(top: BorderSide(color: color.withValues(alpha: 0.6)))),
        padding: const EdgeInsets.fromLTRB(14, 4, 2, 4),
        child: Row(
          children: [
            Icon(isRun ? Icons.downhill_skiing : Icons.cable, size: 20, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: ExcludeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(text.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(text.detail, maxLines: 1, style: monoStyle(size: 12)),
                    ),
                  ],
                ),
              ),
            ),
            if (isRun)
              TextButton(
                onPressed: () => _reveal(_cardKey(seg).currentContext),
                style: TextButton.styleFrom(foregroundColor: color, minimumSize: const Size(48, 48)),
                child: const Text('Details', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
              ),
            IconButton(
              tooltip: 'Clear selection',
              icon: const Icon(Icons.close),
              color: AppColors.textDim,
              onPressed: () => _select(null),
            ),
          ],
        ),
      ),
    );
  }

  /// Runs, lifts and the long stops between them, in the order they happened.
  List<Widget> _segmentList(DayProfile profile) {
    final out = <Widget>[];
    final seen = <Segment>{};
    final stops = profile.longStops().toSet();
    for (final span in profile.spans) {
      final seg = span.segment;
      if (span.kind == SpanKind.stop && stops.contains(span)) {
        out.add(StopRow(stop: span));
      } else if (seg != null && seen.add(seg)) {
        if (seg.type == SegmentType.run) {
          final range = profile.rangeOf(seg)!;
          out.add(RunCard(
            key: _cardKey(seg),
            number: profile.runNumber(seg),
            run: seg,
            bests: profile.bests,
            selected: identical(seg, _selected),
            onTap: () => _openRun(seg),
            onOpened: () => _onRunOpened(seg),
            profile: () => _segmentProfile(seg),
            scrub: _scrub,
            flatStart: range.start,
            onShowOnMap: () => _reveal(_mapKey.currentContext, alignment: 0),
          ));
        } else {
          out.add(LiftRow(lift: seg, selected: identical(seg, _selected), onTap: () => _select(seg)));
        }
      }
    }
    if (out.isEmpty) {
      out.add(const Padding(
        padding: EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        child: Text('No runs or lifts detected on this day.', style: TextStyle(fontSize: 15, color: AppColors.textDim)),
      ));
    }
    return out;
  }

  final Expando<SegmentProfile> _segmentProfiles = Expando();

  SegmentProfile _segmentProfile(Segment seg) =>
      _segmentProfiles[seg] ??= SegmentProfile.of(_profile.analysisOf(seg)!, seg);
}

class _NoData extends StatelessWidget {
  const _NoData();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.landscape_outlined, size: 56, color: AppColors.textDim),
            SizedBox(height: 12),
            Text('Nothing recorded on this day', textAlign: TextAlign.center, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }
}

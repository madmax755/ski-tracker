import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/format.dart';
import '../core/gpx.dart';
import '../core/motion_classifier.dart';
import '../services/app.dart';
import '../services/tracking_service.dart';
import 'ski_map.dart';
import 'theme.dart';
import 'widgets.dart';

/// One day: stats, map of the track, list of runs and lifts, GPX export.
class DayScreen extends StatefulWidget {
  final int day;
  const DayScreen({super.key, required this.day});

  @override
  State<DayScreen> createState() => _DayScreenState();
}

class _DayScreenState extends State<DayScreen> {
  final MapController _map = MapController();
  DayAnalysis? _analysis;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final a = await App.instance.tracking.analyseDay(widget.day);
    if (mounted) setState(() => _analysis = a);
  }

  String get _title => DateFormat('EEE d MMM yyyy').format(dayFromKey(widget.day));
  String get _fileName => 'ski-${DateFormat('yyyy-MM-dd').format(dayFromKey(widget.day))}.gpx';

  Future<String> _buildGpx() async {
    // Export the raw stored points (not the cleaned ones) so nothing is lost.
    final tracks = await App.instance.db.tracksForDay(widget.day);
    return buildGpx(
      [for (int i = 0; i < tracks.length; i++) GpxTrack('$_title – recording ${i + 1}', tracks[i].points)],
      name: 'Ski day $_title',
    );
  }

  Future<void> _share() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final gpx = await _buildGpx();
      final dir = await getTemporaryDirectory();
      final file = File(p.join(dir.path, _fileName));
      await file.writeAsString(gpx, flush: true);
      if (!mounted) return;
      final box = context.findRenderObject() as RenderBox?;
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

  Future<void> _save() async {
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
    if (app.tracking.isRecording && widget.day == app.tracking.today) {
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

  @override
  Widget build(BuildContext context) {
    final a = _analysis;
    return Scaffold(
      appBar: AppBar(
        title: Text(_title),
        actions: [
          IconButton(
            tooltip: 'Share GPX',
            icon: const Icon(Icons.ios_share),
            onPressed: a == null || a.isEmpty || _exporting ? null : _share,
          ),
          PopupMenuButton<String>(
            onSelected: (v) => v == 'save' ? _save() : _delete(),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'save', child: Text('Save GPX to a file…')),
              PopupMenuItem(value: 'delete', child: Text('Delete day')),
            ],
          ),
        ],
      ),
      body: a == null
          ? const Center(child: CircularProgressIndicator())
          : a.isEmpty
              ? const Center(child: Text('No data for this day', style: TextStyle(fontSize: 18)))
              : _body(a),
    );
  }

  Widget _body(DayAnalysis a) {
    final s = a.stats;
    final timeFmt = DateFormat('HH:mm');
    String hm(int ms) => timeFmt.format(DateTime.fromMillisecondsSinceEpoch(ms));
    // Runs and lifts in the order they happened, numbered separately.
    final rows = <Widget>[];
    int runNo = 0;
    for (final session in a.sessions) {
      for (final seg in session.segments) {
        if (seg.type == SegmentType.idle) continue;
        if (seg.type == SegmentType.run) runNo++;
        rows.add(_segmentRow(seg, runNo, hm));
      }
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            height: 340,
            child: SkiMap(
              controller: _map,
              analyses: a.sessions,
              initialBounds: boundsOf(a.sessions),
              showLegend: true,
            ),
          ),
        ),
        const SizedBox(height: 12),
        StatGrid(tiles: [
          StatTile(label: 'Runs', value: '${s.runCount}', icon: Icons.downhill_skiing, color: AppColors.skiing),
          StatTile(label: 'Top speed', value: formatKmh(s.topSpeed), unit: 'km/h', icon: Icons.speed),
          StatTile(label: 'Vertical', value: formatMetres(s.verticalDescentM), unit: 'm', icon: Icons.south_east),
          StatTile(label: 'Ski distance', value: formatKm(s.skiDistanceM), unit: 'km', icon: Icons.straighten),
          StatTile(label: 'Lifts', value: '${s.liftCount}', icon: Icons.cable, color: AppColors.lift),
          StatTile(label: 'Max altitude', value: formatMetres(s.maxAltitudeM), unit: 'm', icon: Icons.terrain),
          StatTile(label: 'Skiing', value: formatDuration(s.skiMs), icon: Icons.timer_outlined, color: AppColors.skiing),
          StatTile(label: 'On lifts', value: formatDuration(s.liftMs), icon: Icons.timer_outlined, color: AppColors.lift),
          StatTile(label: 'Idle', value: formatDuration(s.idleMs), icon: Icons.timer_outlined),
          StatTile(label: 'Lift vertical', value: formatMetres(s.liftVerticalM), unit: 'm', icon: Icons.north_east),
        ]),
        const SizedBox(height: 16),
        Text('RUNS AND LIFTS  ·  ${hm(s.firstTime)}–${hm(s.lastTime)}',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, letterSpacing: 1.0, color: AppColors.textDim)),
        const SizedBox(height: 8),
        if (rows.isEmpty)
          const Text('No runs or lifts detected.', style: TextStyle(fontSize: 16, color: AppColors.textDim))
        else
          ...rows,
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _exporting ? null : _share,
                icon: const Icon(Icons.ios_share),
                label: const Text('Share GPX'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _exporting ? null : _save,
                icon: const Icon(Icons.save_alt),
                label: const Text('Save GPX'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _segmentRow(Segment seg, int runNo, String Function(int) hm) {
    final isRun = seg.type == SegmentType.run;
    final color = isRun ? AppColors.skiing : AppColors.lift;
    final title = isRun ? (seg.name ?? 'Run $runNo') : (seg.name ?? 'Lift');
    final diff = isRun ? difficultyName(seg.difficulty) : '';
    final detail = isRun
        ? '${formatMetres(seg.verticalDropM)} m ↓ · ${formatKm(seg.distanceM)} km · '
            'max ${formatKmh(seg.maxSpeed)} · avg ${formatKmh(seg.avgSpeed)} km/h'
        : '${formatMetres(seg.verticalGainM.abs())} m ${seg.verticalGainM < 0 ? '↓' : '↑'} · ${formatKm(seg.distanceM)} km';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: color.withValues(alpha: 0.18), shape: BoxShape.circle),
            child: isRun
                ? Text('$runNo', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: color))
                : Icon(Icons.cable, color: color, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (diff.isNotEmpty)
                      Container(
                        width: 12,
                        height: 12,
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(color: difficultyColor(seg.difficulty), shape: BoxShape.circle),
                      ),
                    Expanded(
                      child: Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(detail, style: const TextStyle(fontSize: 14, color: AppColors.textDim)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(hm(seg.startTime), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              Text(formatDuration(isRun ? seg.movingMs : seg.durationMs),
                  style: const TextStyle(fontSize: 13, color: AppColors.textDim)),
            ],
          ),
        ],
      ),
    );
  }
}

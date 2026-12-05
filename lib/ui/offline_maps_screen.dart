import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../core/pistes.dart';
import '../core/tile_math.dart';
import '../services/app.dart';
import '../services/offline_regions.dart';
import '../services/piste_service.dart';
import 'map/camera.dart';
import 'map/chrome.dart';
import 'ski_map.dart';
import 'theme.dart';
import 'widgets.dart';

/// Offline regions: frame an area on the map, download it, manage what is
/// stored. Works for any resort.
class OfflineMapsScreen extends StatefulWidget {
  const OfflineMapsScreen({super.key});

  @override
  State<OfflineMapsScreen> createState() => _OfflineMapsScreenState();
}

class _OfflineMapsScreenState extends State<OfflineMapsScreen> with SingleTickerProviderStateMixin {
  final MapController _map = MapController();
  late final MapAnimator _animator = MapAnimator(_map, this);
  late final OfflineRegions _regions = OfflineRegions.of();
  StreamSubscription<MapEvent>? _events;
  bool _ready = false;

  /// The area in the frame.
  final ValueNotifier<GeoBounds?> _view = ValueNotifier(null);
  RegionDetail _detail = RegionDetail.standard;

  final Map<String, int> _sizes = {};
  int? _totalBytes;

  List<ResortArea>? _resorts;
  bool _searching = false;
  String? _suggestedName;

  @override
  void initState() {
    super.initState();
    _regions.load().then((_) => _refreshSizes());
  }

  @override
  void dispose() {
    _events?.cancel();
    _animator.dispose();
    _map.dispose();
    _view.dispose();
    super.dispose();
  }

  void _onMapReady() {
    _ready = true;
    _events = _map.mapEventStream.listen((_) => _readView());
    _readView();
  }

  void _readView() {
    final b = _map.camera.visibleBounds;
    _view.value = GeoBounds(south: b.south, west: b.west, north: b.north, east: b.east);
  }

  Future<void> _refreshSizes() async {
    for (final r in _regions.regions) {
      final bytes = await _regions.sizeOf(r);
      if (!mounted) return;
      setState(() => _sizes[r.id] = bytes);
    }
    final total = await App.instance.tiles.usage();
    if (mounted) setState(() => _totalBytes = total.bytes);
  }

  void _show(GeoBounds b) {
    if (!_ready) return;
    _animator.fit(CameraFit.bounds(
      bounds: LatLngBounds(LatLng(b.south, b.west), LatLng(b.north, b.east)),
      padding: const EdgeInsets.all(18),
    ));
  }

  Future<void> _download() async {
    final bounds = _view.value;
    if (bounds == null) return;
    final plan = await _regions.planCounted(bounds, _detail);
    if (!mounted) return;
    if (plan.tooLarge) {
      showSnack(context, 'That area is too large. Zoom in on the resort you want.');
      return;
    }
    final name = await promptText(
      context,
      title: 'Name this area',
      initial: _suggestedName ?? '',
      hint: 'e.g. Val Thorens',
      action: 'Download',
      maxLength: 40,
    );
    if (name == null || !mounted) return;
    final region = await _regions.download(name, bounds, _detail);
    if (!mounted) return;
    if (region == null) {
      showSnack(context, 'Another download is running. Wait for it to finish.');
      return;
    }
    await _refreshSizes();
    if (!mounted) return;
    showSnack(context, region.complete ? '${region.name} is ready for offline use' : (_regions.lastError ?? 'Download stopped'));
  }

  Future<void> _resume(OfflineRegion r) async {
    final done = await _regions.resume(r);
    if (!mounted) return;
    if (done == null) {
      showSnack(context, 'Another download is running. Wait for it to finish.');
      return;
    }
    await _refreshSizes();
    if (!mounted) return;
    showSnack(context, done.complete ? '${done.name} is ready for offline use' : (_regions.lastError ?? 'Download stopped'));
  }

  Future<void> _delete(OfflineRegion r) async {
    final ok = await confirm(
      context,
      title: 'Delete ${r.name}?',
      message: 'Its map tiles and piste data are removed from this phone. '
          'Tiles another saved area also needs are kept.',
      action: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    await _regions.delete(r);
    _sizes.remove(r.id);
    await _refreshSizes();
  }

  Future<void> _rename(OfflineRegion r) async {
    final name = await promptText(context, title: 'Rename', initial: r.name, maxLength: 40);
    if (name != null && name.isNotEmpty) await _regions.rename(r, name);
  }

  Future<void> _findResorts() async {
    final b = _view.value;
    if (b == null || _searching) return;
    setState(() => _searching = true);
    try {
      final found = await App.instance.pistes.findResorts(b.centerLat, b.centerLon);
      if (!mounted) return;
      setState(() => _resorts = found);
      if (found.isEmpty) showSnack(context, 'No named ski area within 40 km of the middle of the map.');
    } catch (_) {
      if (mounted) showSnack(context, 'Could not look up ski areas (no connection or server busy).');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mapHeight = (MediaQuery.sizeOf(context).height * 0.36).clamp(200.0, 340.0);
    return Scaffold(
      appBar: AppBar(title: const Text('Offline maps')),
      body: ListenableBuilder(
        listenable: _regions,
        builder: (context, _) {
          final regions = _regions.regions;
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 28),
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SizedBox(
                  height: mapHeight,
                  child: Stack(
                    children: [
                      SkiMap(controller: _map, onMapReady: _onMapReady),
                      // The frame: what you see is what is saved.
                      Positioned.fill(
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: AppColors.accent.withValues(alpha: 0.9), width: 2),
                            ),
                          ),
                        ),
                      ),
                      const Positioned(
                        top: 8,
                        left: 8,
                        child: IgnorePointer(
                          child: MapPanel(
                            radius: 999,
                            padding: EdgeInsets.fromLTRB(9, 5, 11, 5),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.crop_free, size: 15, color: AppColors.accent),
                                SizedBox(width: 6),
                                Text('Frame the area to save',
                                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.text)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (_regions.isDownloading) _progressPanel() else _planPanel(),
              const SizedBox(height: 10),
              _resortFinder(),
              const SizedBox(height: 18),
              _header('SAVED AREAS'),
              const SizedBox(height: 6),
              if (regions.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    'Nothing saved yet. Frame a resort above while you have Wi-Fi: the map, the pistes and the '
                    'lifts then work with no signal on the mountain.',
                    style: TextStyle(fontSize: 14.5, color: AppColors.textDim, height: 1.35),
                  ),
                )
              else
                for (final r in regions) _regionTile(r),
              const SizedBox(height: 14),
              Text(
                'Map tiles are also kept as you browse'
                '${_totalBytes == null ? '' : ' (${formatBytes(_totalBytes!)} of tiles on this phone in total)'}. '
                'Base map © OpenStreetMap contributors (ODbL), served by ${_host(App.instance.settings.baseTileUrl)}. '
                'Pistes and lifts: OpenStreetMap via ${PisteService.overpassHost}. '
                'Relief: Mapzen Terrain Tiles on AWS Open Data (SRTM, EU-DEM and others).',
                style: const TextStyle(fontSize: 12.5, color: AppColors.textDim, height: 1.4),
              ),
            ],
          );
        },
      ),
    );
  }

  static String _host(String urlTemplate) {
    final host = Uri.tryParse(urlTemplate.replaceAll(RegExp(r'[{}]'), ''))?.host ?? '';
    return host.isEmpty ? 'the tile server' : host;
  }

  Widget _header(String text) => Text(text,
      style: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.3,
          fontFamily: monoFamily,
          fontFamilyFallback: monoFallback,
          color: AppColors.textDim));

  BoxDecoration get _panel => BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.hairline),
      );

  static const _mono = TextStyle(fontFamily: monoFamily, fontFamilyFallback: monoFallback);

  Widget _planPanel() {
    return Container(
      decoration: _panel,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: ValueListenableBuilder<GeoBounds?>(
        valueListenable: _view,
        builder: (context, bounds, _) {
          final plan = bounds == null ? null : _regions.plan(bounds, _detail);
          final tooLarge = plan?.tooLarge ?? false;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _header('THIS VIEW'),
                        const SizedBox(height: 2),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            plan == null
                                ? '–'
                                : tooLarge
                                    ? 'Too large'
                                    : '≈ ${formatBytes(plan.estimatedBytes)}',
                            style: TextStyle(
                              fontSize: 30,
                              height: 1.15,
                              fontWeight: FontWeight.w800,
                              color: tooLarge ? AppColors.warning : AppColors.text,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (bounds != null)
                    Text('${_km(bounds.widthKm)} × ${_km(bounds.heightKm)} km',
                        style: _mono.copyWith(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textDim)),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                plan == null
                    ? 'Move the map to the resort you want.'
                    : tooLarge
                        ? 'Zoom in on one resort or valley. A download is limited to ${RegionPlan.maxTiles} map '
                            'tiles to stay light on the free map servers.'
                        : '${plan.baseTiles} base map tiles (zoom ${OfflineRegions.baseMinZoom}–${_detail.maxZoom}), '
                            '${plan.terrainTiles} relief tiles, and every piste and lift in the frame. '
                            'Pistes and lifts stay sharp at any zoom; ${_detail == RegionDetail.standard ? 'the base map gets soft when zoomed right in' : 'the base map is stored down to street level'}.',
                style: const TextStyle(fontSize: 13.5, color: AppColors.textDim, height: 1.35),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: SegmentedButton<RegionDetail>(
                      showSelectedIcon: false,
                      style: const ButtonStyle(visualDensity: VisualDensity.compact),
                      segments: [
                        for (final d in RegionDetail.values) ButtonSegment(value: d, label: Text(d.label)),
                      ],
                      selected: {_detail},
                      onSelectionChanged: (s) => setState(() => _detail = s.first),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: plan == null || tooLarge ? null : _download,
                    icon: const Icon(Icons.download, size: 20),
                    label: const Text('Download'),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  static String _km(double km) => km >= 20 ? km.round().toString() : km.toStringAsFixed(1);

  Widget _progressPanel() {
    final p = _regions.downloader.progress;
    final tiles = _regions.phase == 'Map tiles';
    OfflineRegion? region;
    for (final r in _regions.regions) {
      if (r.id == _regions.activeId) region = r;
    }
    return Container(
      decoration: _panel,
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _header('DOWNLOADING'),
                    const SizedBox(height: 2),
                    Text(region?.name ?? 'Offline area',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  ],
                ),
              ),
              TextButton(onPressed: _regions.cancel, child: const Text('Stop')),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: tiles ? p.fraction : null, minHeight: 6),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            tiles
                ? '${p.done} / ${p.total} tiles · ${p.downloaded} new (${formatBytes(p.bytes)}) · ${p.skipped} already stored'
                    '${p.failed > 0 ? ' · ${p.failed} failed' : ''}'
                : 'Pistes and lifts from OpenStreetMap (one request; it can take a minute)…',
            style: _mono.copyWith(fontSize: 12, color: AppColors.textDim, height: 1.3),
          ),
          const Padding(
            padding: EdgeInsets.only(top: 4, right: 8),
            child: Text(
              'Two connections with a pause between requests. Stop any time: tiles already fetched are kept and '
              'Resume carries on.',
              style: TextStyle(fontSize: 12.5, color: AppColors.textDim, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }

  Widget _resortFinder() {
    final resorts = _resorts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _searching ? null : _findResorts,
            icon: _searching
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4))
                : const Icon(Icons.travel_explore, size: 20),
            label: Text(_searching ? 'Looking up ski areas…' : 'Find ski areas near this view'),
          ),
        ),
        if (resorts != null && resorts.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final r in resorts.take(12))
                ActionChip(
                  label: Text(r.name),
                  avatar: const Icon(Icons.terrain, size: 16),
                  onPressed: () {
                    _suggestedName = r.name;
                    _show(GeoBounds(south: r.south, west: r.west, north: r.north, east: r.east).expanded(0.06));
                  },
                ),
            ],
          ),
      ],
    );
  }

  Widget _regionTile(OfflineRegion r) {
    final counts = App.instance.pistes.countsOf(r.id);
    final size = _sizes[r.id];
    final active = _regions.activeId == r.id;
    final facts = [
      if (size != null) formatBytes(size),
      if (counts.pistes + counts.lifts > 0) '${counts.pistes} pistes · ${counts.lifts} lifts',
      'zoom ≤${r.maxZoom}',
      if (r.createdAt > 0) DateFormat('d MMM').format(DateTime.fromMillisecondsSinceEpoch(r.createdAt)),
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: _panel,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _show(r.bounds),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
          child: Row(
            children: [
              Icon(r.complete ? Icons.offline_pin_outlined : Icons.downloading,
                  color: r.complete ? AppColors.start : AppColors.warning, size: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(r.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(
                      active
                          ? 'Downloading…'
                          : r.complete
                              ? facts.join(' · ')
                              : 'Incomplete · ${facts.join(' · ')}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: _mono.copyWith(fontSize: 11.5, color: AppColors.textDim, height: 1.35),
                    ),
                  ],
                ),
              ),
              if (!r.complete && !active && !_regions.isDownloading)
                TextButton(onPressed: () => _resume(r), child: const Text('Resume')),
              PopupMenuButton<String>(
                enabled: !active,
                tooltip: 'More',
                onSelected: (v) => switch (v) {
                  'show' => _show(r.bounds),
                  'rename' => _rename(r),
                  _ => _delete(r),
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'show', child: Text('Show on the map above')),
                  if (!r.isLegacy) const PopupMenuItem(value: 'rename', child: Text('Rename')),
                  const PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

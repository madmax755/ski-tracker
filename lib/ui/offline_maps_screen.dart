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
    // The tile cache may have been cleared since the list was read.
    _regions.load().then((_) => _regions.verify()).then((_) => _refreshSizes());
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
          final error = _regions.isDownloading ? null : _regions.lastError;
          return ListView(
            padding: Space.screen,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(Radii.lg),
                child: SizedBox(
                  height: mapHeight,
                  child: Stack(
                    children: [
                      // The credit kept inside the frame and clear of its corners.
                      SkiMap(controller: _map, onMapReady: _onMapReady, overlayPadding: const EdgeInsets.fromLTRB(6, 0, 10, 4)),
                      // The frame: what you see is what is saved.
                      Positioned.fill(
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(Radii.lg),
                              border: Border.all(color: AppColors.tintEdge(AppColors.accent), width: 2),
                            ),
                          ),
                        ),
                      ),
                      const Positioned(
                        top: Space.sm,
                        left: Space.sm,
                        child: IgnorePointer(
                          child: MapPill(
                            icon: Icons.crop_free,
                            iconColor: AppColors.accent,
                            label: 'Frame the area to save',
                            maxLabelWidth: 220,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: Space.md),
              SwapFade(child: _regions.isDownloading ? _progressPanel() : _planPanel()),
              if (error != null) ...[
                const SizedBox(height: Space.md),
                InlineBanner(tone: BannerTone.warning, title: 'The last download did not finish', message: error),
              ],
              const SizedBox(height: Space.md),
              _resortFinder(),
              const SizedBox(height: Space.xl),
              SectionHeader('SAVED AREAS', trailing: _totalBytes == null ? null : '${formatBytes(_totalBytes!)} OF TILES'),
              if (regions.isEmpty)
                const SurfaceCard(
                  child: EmptyState(
                    compact: true,
                    icon: Icons.download_for_offline_outlined,
                    title: 'Nothing saved yet',
                    message: 'Frame a resort above while you have Wi-Fi. The map, the pistes and the lifts then work '
                        'with no signal on the mountain.',
                  ),
                )
              else
                for (final r in regions)
                  Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: _regionTile(r)),
              const SizedBox(height: Space.lg),
              const SavedMapsOnlyRow(card: true),
              const SizedBox(height: Space.lg),
              Text(
                'Map tiles are also kept as you browse; the total above counts those too. '
                'Base map © OpenStreetMap contributors (ODbL), served by ${_host(App.instance.settings.baseTileUrl)}. '
                'Pistes and lifts: OpenStreetMap, from ${_host(App.instance.settings.serverUrl)} where it has them, '
                'else via ${PisteService.overpassHost}. '
                'Relief: Mapzen Terrain Tiles on AWS Open Data (SRTM, EU-DEM and others).',
                style: AppType.caption.copyWith(fontSize: 13),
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

  Widget _planPanel() {
    return GlassPanel(
      key: const ValueKey('plan'),
      padding: const EdgeInsets.all(Space.lg - 2),
      child: ValueListenableBuilder<GeoBounds?>(
        valueListenable: _view,
        builder: (context, bounds, _) {
          final plan = bounds == null ? null : _regions.plan(bounds, _detail);
          final tooLarge = plan?.tooLarge ?? false;
          final noBase = plan?.baseLeftOut ?? false;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: ReadoutScale(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('THIS VIEW', style: AppType.label),
                          const SizedBox(height: Space.xxs),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              plan == null
                                  ? '–'
                                  : tooLarge
                                      ? 'Too large'
                                      : '≈ ${formatBytes(plan.estimatedBytes)}',
                              style: AppType.readoutMd.copyWith(color: tooLarge ? AppColors.warning : AppColors.text),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (bounds != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.xs),
                      child: Text('${_km(bounds.widthKm)} × ${_km(bounds.heightKm)} km', style: AppType.mono),
                    ),
                ],
              ),
              const SizedBox(height: Space.sm),
              Text(
                plan == null
                    ? 'Move the map to the resort you want.'
                    : tooLarge
                        ? 'Zoom in on one resort or valley. A download is limited to ${RegionPlan.maxTiles} map '
                            'tiles to stay light on the free map servers.'
                        : noBase
                            ? 'Every piste and lift in the frame, and the relief. '
                                'The street map underneath is not part of the download: the usage policy of '
                                '${_host(App.instance.settings.baseTileUrl)} does not allow saving areas. '
                                'The parts of it you look at while online are kept.'
                            // What a skier decides on: how much, and how sharp.
                            : 'The map, the relief, and every piste and lift in the frame. Pistes and lifts stay sharp '
                                'at any zoom; ${_detail == RegionDetail.standard ? 'the map gets soft when zoomed right in' : 'the map is kept down to street level'}.',
                style: AppType.caption,
              ),
              const SizedBox(height: Space.md),
              // How deep the base map goes: nothing to choose without one.
              // (The design system has no segmented control; Material's is
              // themed by the app theme.)
              if (!noBase) ...[
                SegmentedButton<RegionDetail>(
                  showSelectedIcon: false,
                  // The chosen one lit, the other quiet: the theme's own
                  // reads the other way round over this panel.
                  style: ButtonStyle(
                    backgroundColor: WidgetStateProperty.resolveWith(
                        (s) => s.contains(WidgetState.selected) ? AppColors.accent.withValues(alpha: 0.18) : Colors.transparent),
                    foregroundColor: WidgetStateProperty.resolveWith(
                        (s) => s.contains(WidgetState.selected) ? AppColors.accent : AppColors.textDim),
                    side: WidgetStateProperty.resolveWith((s) => BorderSide(
                        color: s.contains(WidgetState.selected) ? AppColors.accent.withValues(alpha: 0.6) : AppColors.textFaint)),
                  ),
                  segments: [
                    for (final d in RegionDetail.values) ButtonSegment(value: d, label: Text(d.label)),
                  ],
                  selected: {_detail},
                  onSelectionChanged: (s) => setState(() => _detail = s.first),
                ),
                const SizedBox(height: Space.sm + 2),
              ],
              PrimaryButton(
                label: 'Download',
                icon: Icons.download,
                onPressed: plan == null || tooLarge ? null : _download,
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
    return GlassPanel(
      key: const ValueKey('progress'),
      tint: AppColors.accent,
      glow: true,
      padding: const EdgeInsets.all(Space.lg - 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('DOWNLOADING', style: AppType.label),
          const SizedBox(height: Space.xxs),
          Text(region?.name ?? 'Offline area', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.heading),
          const SizedBox(height: Space.md),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(value: tiles ? p.fraction : null, minHeight: 6),
          ),
          const SizedBox(height: Space.sm),
          Text(
            tiles
                ? '${p.done} / ${p.total} tiles · ${p.downloaded} new (${formatBytes(p.bytes)}) · ${p.skipped} already stored'
                    '${p.failed > 0 ? ' · ${p.failed} failed' : ''}'
                : 'Pistes and lifts from OpenStreetMap (one request; it can take a minute)…',
            style: AppType.mono.copyWith(fontSize: 13, height: 1.3),
          ),
          const SizedBox(height: Space.xs),
          const Text(
            'Two connections with a pause between requests, and at most two requests a second to the '
            'OpenStreetMap servers. Stop any time: tiles already fetched are kept and Resume carries on.',
            style: AppType.caption,
          ),
          const SizedBox(height: Space.md),
          SecondaryButton(label: 'Stop', icon: Icons.stop, onPressed: _regions.cancel, size: ButtonSize.compact),
        ],
      ),
    );
  }

  Widget _resortFinder() {
    final resorts = _resorts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SecondaryButton(
          label: _searching ? 'Looking up ski areas…' : 'Find ski areas near this view',
          icon: _searching ? Icons.hourglass_top : Icons.travel_explore,
          onPressed: _searching ? null : _findResorts,
          size: ButtonSize.compact,
        ),
        if (resorts != null && resorts.isNotEmpty) ...[
          const SizedBox(height: Space.sm + 2),
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              for (final r in resorts.take(12))
                _ResortChip(
                  name: r.name,
                  onTap: () {
                    _suggestedName = r.name;
                    _show(GeoBounds(south: r.south, west: r.west, north: r.north, east: r.east).expanded(0.06));
                  },
                ),
            ],
          ),
        ],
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
      r.base ? 'zoom ≤${r.maxZoom}' : 'no base map',
      if (r.createdAt > 0) DateFormat('d MMM').format(DateTime.fromMillisecondsSinceEpoch(r.createdAt)),
    ];
    final canResume = !r.complete && !active && !_regions.isDownloading;
    final row = ListRow(
      card: !canResume,
      leading: Icon(r.complete ? Icons.offline_pin_outlined : Icons.downloading,
          color: r.complete ? AppColors.start : AppColors.warning),
      title: r.name,
      subtitle: active
          ? 'Downloading…'
          : r.complete
              ? facts.join(' · ')
              : 'Incomplete · ${facts.join(' · ')}',
      onTap: () => _show(r.bounds),
      trailing: PopupMenuButton<String>(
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
    );
    if (!canResume) return row;
    // An unfinished download says so and offers to carry on.
    return SurfaceCard(
      padding: EdgeInsets.zero,
      tint: AppColors.warning,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          row,
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.md + 2, 0, Space.md + 2, Space.md + 2),
            child: SecondaryButton(
              label: 'Resume download',
              icon: Icons.download,
              size: ButtonSize.compact,
              onPressed: () => _resume(r),
            ),
          ),
        ],
      ),
    );
  }
}

/// A ski area found near the view: tap to frame it. (The design system has no
/// chip; this is its card, pill-shaped.)
class _ResortChip extends StatelessWidget {
  final String name;
  final VoidCallback onTap;
  const _ResortChip({required this.name, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      radius: Radii.pill,
      padding: const EdgeInsets.fromLTRB(Space.md, 0, Space.lg, 0),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Sizes.tap - 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.terrain, size: Sizes.iconSm + 2, color: AppColors.accent),
            const SizedBox(width: Space.sm),
            Flexible(
              child: Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.caption.copyWith(color: AppColors.text, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }
}

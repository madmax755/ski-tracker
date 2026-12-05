import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/friends/models.dart';
import '../core/motion_classifier.dart';
import '../core/pistes.dart';
import '../data/settings.dart';
import '../services/app.dart';
import '../services/tile_cache.dart';
import 'theme.dart';
import 'widgets.dart';

/// Les Menuires (La Croisette).
const defaultMapCenter = LatLng(45.3245, 6.5385);

/// A friend to draw on the map.
class FriendMarkerData {
  final GroupMember member;
  final int? ageMs;
  const FriendMarkerData(this.member, this.ageMs);
}

/// Build the polylines for classified recordings: runs coloured by speed,
/// lifts dashed grey.
List<Polyline> trackPolylines(List<TrackAnalysis> analyses) => [
  for (final a in analyses) ..._polylinesFor(a),
];

/// A segment never changes once built (and the incremental live analysis keeps
/// the finished ones), so each segment's polylines are built once and reused
/// across the frequent rebuilds while recording.
final Expando<List<Polyline>> _polylineCache = Expando();

List<Polyline> _polylinesFor(TrackAnalysis a) => [
  for (final seg in a.segments) ...(_polylineCache[seg] ??= _segmentPolylines(a, seg)),
];

List<Polyline> _segmentPolylines(TrackAnalysis a, Segment seg) {
  final out = <Polyline>[];
  const buckets = 16;
  {
    {
      if (seg.endIndex <= seg.startIndex) return out;
      if (seg.type == SegmentType.lift) {
        out.add(
          Polyline(
            points: [for (int i = seg.startIndex; i <= seg.endIndex; i++) LatLng(a.points[i].lat, a.points[i].lon)],
            strokeWidth: 3.5,
            color: AppColors.liftLine,
            pattern: StrokePattern.dashed(segments: const [10, 8]),
          ),
        );
      } else if (seg.type == SegmentType.run) {
        // Consecutive points in the same speed bucket share one polyline.
        int bucketOf(int i) => ((a.speed[i] / speedScaleMax).clamp(0.0, 1.0) * (buckets - 1)).round();
        int start = seg.startIndex;
        int bucket = bucketOf(start);
        for (int i = seg.startIndex + 1; i <= seg.endIndex; i++) {
          final b = bucketOf(i);
          if (b != bucket || i == seg.endIndex) {
            out.add(
              Polyline(
                points: [for (int k = start; k <= i; k++) LatLng(a.points[k].lat, a.points[k].lon)],
                strokeWidth: 4.5,
                color: speedColor(bucket / (buckets - 1) * speedScaleMax),
                borderStrokeWidth: 1,
                borderColor: Colors.black.withValues(alpha: 0.55),
              ),
            );
            start = i;
            bucket = b;
          }
        }
      }
    }
  }
  return out;
}

LatLngBounds? boundsOf(List<TrackAnalysis> analyses) {
  double? s, w, n, e;
  for (final a in analyses) {
    for (final p in a.points) {
      s = s == null || p.lat < s ? p.lat : s;
      n = n == null || p.lat > n ? p.lat : n;
      w = w == null || p.lon < w ? p.lon : w;
      e = e == null || p.lon > e ? p.lon : e;
    }
  }
  if (s == null) return null;
  // Avoid a zero-size box for a single point.
  const pad = 0.0015;
  return LatLngBounds(LatLng(s - pad, w! - pad), LatLng(n! + pad, e! + pad));
}

/// The piste map: OSM base, OpenSnowMap overlay, tracks, friends.
class SkiMap extends StatelessWidget {
  final MapController controller;
  final List<TrackAnalysis> analyses;
  final List<FriendMarkerData> friends;
  final LatLng? myPosition;
  final LatLngBounds? initialBounds;
  final LatLng? initialCenter;
  final bool showLegend;
  final void Function(GroupMember member)? onFriendTap;
  final VoidCallback? onUserGesture;

  /// A run or lift (one of the [analyses]' segments) to emphasise: it is drawn
  /// on top, the rest of the track is dimmed, and the camera fits it when it
  /// changes. Null: the whole track is drawn normally.
  final Segment? highlight;

  /// The user tapped a run or lift of the track.
  final void Function(Segment segment)? onSegmentTap;

  const SkiMap({
    super.key,
    required this.controller,
    this.analyses = const [],
    this.friends = const [],
    this.myPosition,
    this.initialBounds,
    this.initialCenter,
    this.showLegend = false,
    this.onFriendTap,
    this.onUserGesture,
    this.highlight,
    this.onSegmentTap,
  });

  @override
  Widget build(BuildContext context) {
    final app = App.instance;
    final settings = app.settings;
    final index = app.pistes.index;
    return Stack(
      children: [
        FlutterMap(
          mapController: controller,
          options: MapOptions(
            initialCenter: initialCenter ?? myPosition ?? defaultMapCenter,
            initialZoom: 14,
            initialCameraFit: initialBounds == null
                ? null
                : CameraFit.bounds(bounds: initialBounds!, padding: const EdgeInsets.all(36), maxZoom: 16),
            minZoom: 3,
            maxZoom: 18,
            backgroundColor: const Color(0xFF1B2026),
            interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
            onPositionChanged: (camera, hasGesture) {
              if (hasGesture) onUserGesture?.call();
            },
          ),
          children: [
            TileLayer(
              urlTemplate: settings.baseTileUrl,
              userAgentPackageName: 'com.maxkendall.skitracker',
              tileProvider: CachedTileProvider(app.tiles, 'base'),
              maxNativeZoom: 16,
            ),
            if (settings.showPisteOverlay)
              TileLayer(
                urlTemplate: pisteTileUrl,
                userAgentPackageName: 'com.maxkendall.skitracker',
                tileProvider: CachedTileProvider(app.tiles, 'pistes'),
                maxNativeZoom: 16,
              ),
            PolylineLayer(polylines: trackPolylines(analyses)),
            if (index != null) _WayLabels(index: index),
            MarkerLayer(
              markers: [
                if (myPosition != null)
                  Marker(
                    point: myPosition!,
                    width: 26,
                    height: 26,
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppColors.accent,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3),
                        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 4)],
                      ),
                    ),
                  ),
                for (final f in friends)
                  if (f.member.position != null)
                    Marker(
                      point: LatLng(f.member.position!.lat, f.member.position!.lon),
                      width: 150,
                      height: 74,
                      alignment: Alignment.topCenter,
                      child: GestureDetector(
                        onTap: () => onFriendTap?.call(f.member),
                        child: _FriendMarker(data: f),
                      ),
                    ),
              ],
            ),
          ],
        ),
        Positioned(
          right: 4,
          bottom: 2,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            color: Colors.black.withValues(alpha: 0.6),
            child: const Text(
              '© OpenStreetMap contributors · OpenSnowMap.org',
              style: TextStyle(fontSize: 10, color: Colors.white),
            ),
          ),
        ),
        if (showLegend) const Positioned(left: 10, bottom: 10, child: SpeedLegend()),
      ],
    );
  }
}

class _FriendMarker extends StatelessWidget {
  final FriendMarkerData data;
  const _FriendMarker({required this.data});

  @override
  Widget build(BuildContext context) {
    final activity = activityFromWire(data.member.state);
    final age = data.ageMs;
    final stale = age == null || age > 5 * 60 * 1000;
    final color = stale ? AppColors.idle : (activity == null ? AppColors.accent : activityColor(activity));
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: color, width: 2),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (activity != null) ...[
                    Icon(activityIcon(activity), size: 15, color: color),
                    const SizedBox(width: 4),
                  ],
                  Flexible(
                    child: Text(
                      data.member.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                ],
              ),
              Text(
                age == null ? 'no signal yet' : formatAgo(age),
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textDim),
              ),
            ],
          ),
        ),
        Container(width: 3, height: 8, color: color),
        Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
          ),
        ),
      ],
    );
  }
}

/// Names of lifts and pistes near the centre of the view, at high zoom only.
class _WayLabels extends StatelessWidget {
  final PisteIndex index;
  const _WayLabels({required this.index});

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    if (camera.zoom < 14.5) return const SizedBox.shrink();
    final bounds = camera.visibleBounds;
    final seen = <String>{};
    final markers = <Marker>[];
    for (final w in index.ways) {
      if (w.name.isEmpty) continue;
      final mid = (w.pointCount ~/ 2) * 2;
      final lat = w.coords[mid], lon = w.coords[mid + 1];
      if (lat < bounds.south || lat > bounds.north || lon < bounds.west || lon > bounds.east) continue;
      if (!seen.add('${w.kind.index}:${w.name}')) continue;
      final isLift = w.kind == MapWayKind.lift;
      markers.add(
        Marker(
          point: LatLng(lat, lon),
          width: 130,
          height: 20,
          child: IgnorePointer(
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  w.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isLift ? AppColors.lift : difficultyColor(w.detail),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      if (markers.length >= 40) break;
    }
    return MarkerLayer(markers: markers);
  }
}

import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day_profile.dart';
import '../../core/format.dart';
import '../../core/motion_classifier.dart';
import '../map/chrome.dart';
import '../ski_map.dart';
import '../theme.dart';
import '../widgets.dart';
import 'day_style.dart';
import 'segment_cards.dart';

/// Title and one-line summary of a run or lift, as shown wherever one is
/// highlighted.
({String title, String detail}) describeSegment(DayProfile profile, Segment seg) {
  if (seg.type == SegmentType.run) {
    final n = profile.runNumber(seg);
    return (
      title: seg.name == null ? 'Run $n' : 'Run $n · ${seg.name}',
      detail: '${formatMetres(seg.verticalDropM)} m · ${formatDistance(seg.distanceM)} $distanceUnit · max ${formatSpeed(seg.maxSpeed)} $speedUnit',
    );
  }
  return (
    title: seg.name ?? 'Lift',
    detail: '${formatMetres(seg.verticalGainM.abs())} m ${seg.verticalGainM < 0 ? 'down' : 'up'} · ${formatShortDuration(seg.durationMs)}',
  );
}

/// The day's map, full screen: pan and zoom freely, tap a run or lift to
/// highlight it, or step through the day with the arrows.
///
/// The map inside the Day screen is a still preview (a map that pans under
/// the thumb makes a page impossible to scroll); this is where it is explored.
class DayMapScreen extends StatefulWidget {
  final List<TrackAnalysis> sessions;
  final DayProfile profile;
  final Segment? selected;
  final ValueChanged<Segment?> onSelect;

  const DayMapScreen({super.key, required this.sessions, required this.profile, required this.selected, required this.onSelect});

  @override
  State<DayMapScreen> createState() => _DayMapScreenState();
}

class _DayMapScreenState extends State<DayMapScreen> {
  final MapController _map = MapController();
  final GlobalKey _barKey = GlobalKey();

  /// Height of the bar at the bottom, so the map keeps its legend, its
  /// credits and a highlighted run clear of it.
  double _barHeight = 76;

  void _measureBar() {
    final h = _barKey.currentContext?.size?.height;
    if (mounted && h != null && (h - _barHeight).abs() > 0.5) setState(() => _barHeight = h);
  }

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  /// Runs and lifts in the order they happened.
  List<Segment> get _order {
    final out = <Segment>[];
    for (final s in widget.profile.spans) {
      final seg = s.segment;
      if (seg != null && (s.kind == SpanKind.run || s.kind == SpanKind.lift) && !out.contains(seg)) out.add(seg);
    }
    return out;
  }

  void _step(int by) {
    final order = _order;
    if (order.isEmpty) return;
    Haptics.tick();
    final at = widget.selected == null ? -1 : order.indexWhere((s) => identical(s, widget.selected));
    final next = at < 0 ? (by > 0 ? 0 : order.length - 1) : at + by;
    if (next < 0 || next >= order.length) return;
    widget.onSelect(order[next]);
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    final selected = widget.selected;
    final order = _order;
    final at = selected == null ? -1 : order.indexWhere((s) => identical(s, selected));
    final color = selected == null ? AppColors.textDim : (selected.type == SegmentType.run ? AppColors.skiing : AppColors.lift);
    final text = selected == null
        ? (
            title: 'Whole day',
            detail: order.isEmpty ? 'No runs or lifts' : 'Tap a run or lift, or step through with the arrows',
          )
        : describeSegment(profile, selected);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureBar());
    final safe = MediaQuery.paddingOf(context);
    const margin = 10.0;
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: SkiMap(
              controller: _map,
              rotatable: true,
              analyses: widget.sessions,
              initialBounds: boundsOf(widget.sessions),
              highlight: selected,
              showLegend: true,
              // A day gone by: today's closures are not its story.
              liveStatus: false,
              // The back button at the top, the bar at the bottom.
              overlayPadding: EdgeInsets.only(
                top: safe.top + margin + Sizes.tap + Space.xs,
                bottom: safe.bottom + margin + _barHeight + Space.xs,
              ),
              onSegmentTap: (seg) {
                Haptics.tick();
                widget.onSelect(identical(seg, selected) ? null : seg);
              },
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(margin),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _RoundButton(icon: Icons.arrow_back, tooltip: 'Back', onPressed: () => Navigator.of(context).maybePop()),
                      const Spacer(),
                      MapCompass(controller: _map),
                    ],
                  ),
                  const Spacer(),
                  DecoratedBox(
                    key: _barKey,
                    decoration: const BoxDecoration(
                      borderRadius: BorderRadius.all(Radius.circular(Radii.lg)),
                      boxShadow: Glow.overlay,
                    ),
                    child: SurfaceCard(
                      tint: selected == null ? null : color,
                      padding: const EdgeInsets.symmetric(horizontal: Space.xxs, vertical: Space.xs),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: 'Previous run or lift',
                            icon: const Icon(Icons.chevron_left, size: 30),
                            onPressed: order.isEmpty || at == 0 ? null : () => _step(-1),
                          ),
                          Expanded(
                            child: Semantics(
                              liveRegion: true,
                              label: '${text.title}. ${text.detail}',
                              excludeSemantics: true,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      if (selected != null && difficultyName(selected.difficulty).isNotEmpty) ...[
                                        DifficultyDot(selected.difficulty),
                                        const SizedBox(width: 7),
                                      ],
                                      Flexible(
                                        child: Text(
                                          text.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppType.heading.copyWith(fontSize: 17),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  selected == null
                                      ? Text(text.detail, textAlign: TextAlign.center, style: AppType.caption)
                                      : FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(text.detail,
                                              maxLines: 1, style: AppType.caption.copyWith(fontFeatures: AppType.tabular)),
                                        ),
                                ],
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Next run or lift',
                            icon: const Icon(Icons.chevron_right, size: 30),
                            onPressed: order.isEmpty || at == order.length - 1 ? null : () => _step(1),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  const _RoundButton({required this.icon, required this.tooltip, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surface,
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.hairline),
        boxShadow: Glow.overlay,
      ),
      child: IconButton(tooltip: tooltip, icon: Icon(icon), onPressed: onPressed),
    );
  }
}

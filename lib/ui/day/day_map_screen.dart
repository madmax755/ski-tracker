import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day_profile.dart';
import '../../core/format.dart';
import '../../core/motion_classifier.dart';
import '../ski_map.dart';
import '../theme.dart';
import 'day_style.dart';
import 'segment_cards.dart';

/// Title and one-line summary of a run or lift, as shown wherever one is
/// highlighted.
({String title, String detail}) describeSegment(DayProfile profile, Segment seg) {
  if (seg.type == SegmentType.run) {
    final n = profile.runNumber(seg);
    return (
      title: seg.name == null ? 'Run $n' : 'Run $n · ${seg.name}',
      detail: '${formatMetres(seg.verticalDropM)} m · ${formatKm(seg.distanceM)} km · max ${formatKmh(seg.maxSpeed)} km/h',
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
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: SkiMap(
              controller: _map,
              analyses: widget.sessions,
              initialBounds: boundsOf(widget.sessions),
              highlight: selected,
              onSegmentTap: (seg) => widget.onSelect(identical(seg, selected) ? null : seg),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _RoundButton(icon: Icons.arrow_back, tooltip: 'Back', onPressed: () => Navigator.of(context).maybePop()),
                  const Spacer(),
                  const Align(alignment: Alignment.centerLeft, child: SpeedLegendCompact()),
                  const SizedBox(height: 8),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppColors.surface.withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: selected == null ? AppColors.hairline : color.withValues(alpha: 0.75)),
                      boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 12)],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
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
                                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  selected == null
                                      ? Text(text.detail,
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textDim))
                                      : FittedBox(fit: BoxFit.scaleDown, child: Text(text.detail, maxLines: 1, style: monoStyle(size: 12.5))),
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
                  // Keep clear of the map's attribution line.
                  const SizedBox(height: 14),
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
        color: AppColors.surface.withValues(alpha: 0.92),
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.hairline),
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 8)],
      ),
      child: IconButton(tooltip: tooltip, icon: Icon(icon), onPressed: onPressed),
    );
  }
}

/// The map's speed colours in one slim line.
class SpeedLegendCompact extends StatelessWidget {
  const SpeedLegendCompact({super.key});

  @override
  Widget build(BuildContext context) {
    final style = monoStyle(size: 11, weight: FontWeight.w700, color: AppColors.text);
    return Semantics(
      label: 'Runs are coloured by speed, blue for slow to red for 80 kilometres per hour and more. Lifts are dashed.',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.75), borderRadius: BorderRadius.circular(10)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('0', style: style),
            const SizedBox(width: 6),
            Container(
              width: 90,
              height: 6,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(3), gradient: LinearGradient(colors: speedGradientColors)),
            ),
            const SizedBox(width: 6),
            Text('80+ km/h', style: style),
          ],
        ),
      ),
    );
  }
}

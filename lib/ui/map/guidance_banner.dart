import 'package:flutter/rendering.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../friends/distance.dart';
import '../theme.dart';
import 'chrome.dart';
import 'directions.dart';
import 'route_layer.dart';
import 'route_parts.dart';
import 'route_words.dart';

/// While guiding, at the top: what to do now and next, and how long is left.
class GuidanceBanner extends StatelessWidget {
  final DirectionsController controller;

  /// Tapped: show the current step on the map.
  final VoidCallback? onTap;
  const GuidanceBanner({super.key, required this.controller, this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final r = c.route;
    final p = c.progress;
    if (r == null || p == null || r.steps.isEmpty) return const SizedBox.shrink();
    final dest = c.destination?.name ?? 'the end';
    final words = guidanceWords(r, p, dest);
    final step = words.step;
    final left = p.remainingS;
    final arrive = c.arriveAt;
    final hm = DateFormat('HH:mm');
    final toGo = friendDistance((r.lengthM - p.alongM).clamp(0, double.infinity));
    final status = guidanceStatus(c);
    const color = routeInk;
    final rerouted = c.reroutedAt != null;
    final friendAge = c.destinationAgeMs;
    final friend = friendAge == null ? null : friendNote(c.destination!.name, friendAge, stale: c.destinationStale);
    final leave = c.spareAhead();
    final leaveSoon = leave != null && leave.at.difference(c.clock()).inMinutes <= 30 ? spareNote(leave, c.clock()) : null;
    return Semantics(
      container: true,
      liveRegion: true,
      label:
          '${words.now}, ${words.then}. ${aboutTime(left)} left${arrive == null ? '' : ', arriving about ${hm.format(arrive)}'}'
          '${rerouted ? '. Re-routed${c.rerouteReason == null ? '' : ': ${c.rerouteReason}'}' : ''}',
      child: MapPanel(
        radius: Radii.xl,
        tint: color,
        onTap: onTap,
        padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.xs, Space.sm),
        child: ExcludeSemantics(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(color: stepColor(step), shape: BoxShape.circle),
                    child: Icon(stepIcon(step), size: 28, color: _onColor(stepColor(step))),
                  ),
                  const SizedBox(width: Space.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Read at arm's length: big; a long one a little smaller, never cut short.
                        Text(
                          words.now,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.title.copyWith(fontSize: words.now.length > 22 ? 20 : 23, height: 1.12),
                        ),
                        const SizedBox(height: 2),
                        Text.rich(
                          TextSpan(
                            children: [
                              // The next piste's colour, early, as it comes up.
                              if (words.nextSoon && words.next != null)
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: Container(
                                      width: 14,
                                      height: 14,
                                      decoration: BoxDecoration(
                                        color: stepColor(words.next!),
                                        shape: BoxShape.circle,
                                        border: Border.all(color: Colors.white.withValues(alpha: 0.7), width: 1),
                                      ),
                                    ),
                                  ),
                                ),
                              TextSpan(text: words.then),
                            ],
                          ),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.body.copyWith(
                            fontSize: 16,
                            height: 1.3,
                            color: words.nextSoon ? AppColors.text : AppColors.textDim,
                            fontWeight: words.nextSoon ? FontWeight.w700 : FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  RouteCloseButton(onPressed: c.endGuidance, tooltip: 'End guidance'),
                ],
              ),
              const SizedBox(height: Space.sm),
              Padding(
                padding: const EdgeInsets.only(right: Space.sm),
                child: Text(
                  joinParts([aboutTime(left), if (arrive != null) 'arrive ${hm.format(arrive)}', toGo]),
                  style: routeValueText,
                ),
              ),
              // Said once, in words: a closed lift is a warning, a new way
              // from where I am only news.
              if (rerouted)
                _BannerLine(
                  c.rerouteReason == null ? 'Re-routed from where you are' : 'Re-routed: ${c.rerouteReason}',
                  c.rerouteReason == null ? color : AppColors.warning,
                ),
              if (leaveSoon != null) _BannerLine(leaveSoon.$2, leaveSoon.$3),
              if (friend != null) _BannerLine(friend.$2, friend.$3),
              if (status != null) _BannerLine(status, AppColors.warning),
            ],
          ),
        ),
      ),
    );
  }
}

/// What is wrong with following the position, if anything: "Waiting for
/// your position…".
String? guidanceStatus(DirectionsController c) {
  final at = c.fixAt;
  final stale = at == null || c.clock().difference(at) > const Duration(seconds: 60);
  if (!stale) return null;
  if (c.app.tracking.isRecording || c.findingPosition) return 'Waiting for your position…';
  if (c.watchingPosition) return 'No position from the phone: check that location is on';
  return 'Location is off for the app: allow it, or start recording';
}

class _BannerLine extends StatelessWidget {
  final String text;
  final Color color;
  const _BannerLine(this.text, this.color);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Space.xxs, right: Space.sm),
    child: Text(text, style: AppType.body.copyWith(fontSize: 13.5, fontWeight: FontWeight.w600, height: 1.25, color: color)),
  );
}

Color _onColor(Color c) => c.computeLuminance() > 0.45 ? AppColors.onBright : AppColors.text;

/// Reports its child's size after layout, when it changes.
class MeasureSize extends SingleChildRenderObjectWidget {
  final ValueChanged<Size> onSize;
  const MeasureSize({super.key, required this.onSize, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => RenderMeasure(onSize);

  @override
  void updateRenderObject(BuildContext context, RenderMeasure renderObject) => renderObject.onSize = onSize;
}

class RenderMeasure extends RenderProxyBox {
  ValueChanged<Size> onSize;
  Size? _last;
  RenderMeasure(this.onSize);

  @override
  void performLayout() {
    super.performLayout();
    final s = size;
    if (s == _last) return;
    _last = s;
    WidgetsBinding.instance.addPostFrameCallback((_) => onSize(s));
  }
}

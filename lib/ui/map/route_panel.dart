import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/piste_chain.dart' show groundDistanceM;
import '../../core/route_guide.dart';
import '../../services/app.dart';
import '../friends/distance.dart';
import '../friends/friend_view.dart' show formatTimeOfDay;
import '../friends/meetup_eta.dart' show etaText;
import '../theme.dart';
import '../widgets.dart';
import 'chrome.dart';
import 'directions.dart';
import 'map_style.dart';
import 'route_layer.dart';
import 'route_words.dart';

/// What directions put over the map: a panel at the bottom (a dropped pin,
/// the ways there, why there is none, arrival) and a banner at the top while
/// guiding. Big targets, few words, times said as estimates.

/// The bottom panel for the controller's phase; nothing while guiding (the
/// banner says it all) or with nothing asked.
class DirectionsPanel extends StatelessWidget {
  final DirectionsController controller;

  /// The user tapped a step: show it on the map.
  final ValueChanged<int> onStep;
  const DirectionsPanel({super.key, required this.controller, required this.onStep});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final Widget? body = switch (c.phase) {
      DirectionsPhase.pinned => _PinPanel(controller: c),
      DirectionsPhase.overview =>
        c.problem != null || c.route == null
            ? _ProblemPanel(controller: c)
            : _OverviewPanel(controller: c, onStep: onStep),
      DirectionsPhase.arrived => _ArrivedPanel(controller: c),
      _ => null,
    };
    if (body == null) return const SizedBox.shrink();
    return MapPanel(
      radius: Radii.xl,
      padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.xs, Space.md),
      child: body,
    );
  }
}

/// A round close button that is easy to hit with a glove.
class _Close extends StatelessWidget {
  final String tooltip;
  final VoidCallback onPressed;
  const _Close({required this.onPressed, this.tooltip = 'Close directions'});

  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: onPressed,
    tooltip: tooltip,
    constraints: const BoxConstraints(minWidth: Sizes.tap, minHeight: Sizes.tap),
    icon: const Icon(Icons.close, size: Sizes.icon + 2, color: AppColors.textDim),
  );
}

TextStyle get _small => AppType.mono.copyWith(fontSize: 13, height: 1.3);

class _PinPanel extends StatelessWidget {
  final DirectionsController controller;
  const _PinPanel({required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final d = c.destination!;
    final me = c.myFix();
    final estimate = c.estimateToPoint(d.lat, d.lon);
    final away = me == null ? null : groundDistanceM(me.lat, me.lon, d.lat, d.lon);
    final color = routeColor(MapPrefs.instance.style.palette);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: IconDisc(icon: Icons.place_rounded, color: color, size: 40),
            ),
            const SizedBox(width: Space.md),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      d.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.heading.copyWith(fontSize: 17),
                    ),
                    Text(
                      away == null ? 'Where you are is not known' : '${friendDistance(away)} from you',
                      style: _small,
                    ),
                  ],
                ),
              ),
            ),
            _Close(onPressed: c.clear, tooltip: 'Remove the pin'),
          ],
        ),
        const SizedBox(height: Space.md),
        Padding(
          padding: const EdgeInsets.only(right: Space.md - Space.xs),
          child: PrimaryButton(
            label: estimate == null ? 'Directions to here' : 'Directions · ${aboutTime(estimate.seconds)}',
            icon: Icons.directions_rounded,
            size: ButtonSize.glove,
            color: color,
            onPressed: c.routeToPin,
          ),
        ),
      ],
    );
  }
}

class _OverviewPanel extends StatefulWidget {
  final DirectionsController controller;
  final ValueChanged<int> onStep;
  const _OverviewPanel({required this.controller, required this.onStep});

  @override
  State<_OverviewPanel> createState() => _OverviewPanelState();
}

class _OverviewPanelState extends State<_OverviewPanel> {
  bool _steps = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final r = c.route!;
    final color = routeColor(MapPrefs.instance.style.palette);
    final arrive = c.arriveAt!;
    final hardest = hardestWord(r);
    final warnings = routeWarnings(r, blackUnavoidable: c.blackUnavoidable);
    final why = c.cannotStart;
    final easiest = c.easiest;
    final screen = MediaQuery.sizeOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Semantics(
                container: true,
                label:
                    '${aboutTime(r.seconds)} to ${c.destination!.name}, arriving about ${formatTimeOfDay(arrive)}, '
                    '${routeDistance(r)}${hardest.isEmpty ? '' : ', hardest piste $hardest'}',
                excludeSemantics: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ReadoutScale(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: 'about ',
                              style: AppType.body.copyWith(fontSize: 17, color: AppColors.textDim),
                            ),
                            TextSpan(
                              text: etaWords(r.seconds),
                              style: AppType.readoutMd.copyWith(color: color),
                            ),
                          ],
                        ),
                        maxLines: 1,
                      ),
                    ),
                    const SizedBox(height: 2),
                    // Breaks between the two halves, never inside one.
                    Text(
                      '${keepTogether('arrive about ${formatTimeOfDay(arrive)}')} · ${keepTogether(routeDistance(r))}',
                      style: AppType.mono.copyWith(fontSize: 14, color: AppColors.text),
                    ),
                    if (!_steps) ...[
                      const SizedBox(height: 2),
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: 'To ${c.destination!.name}'),
                            if (hardest.isNotEmpty) ...[
                              const TextSpan(text: ' · hardest '),
                              WidgetSpan(
                                alignment: PlaceholderAlignment.middle,
                                child: Container(
                                  width: 10,
                                  height: 10,
                                  margin: const EdgeInsets.only(right: 4),
                                  decoration: BoxDecoration(
                                    color: difficultyColor(r.hardest),
                                    shape: BoxShape.circle,
                                    border: Border.all(color: AppColors.text.withValues(alpha: 0.5), width: 0.8),
                                  ),
                                ),
                              ),
                              TextSpan(text: hardest),
                            ],
                          ],
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.caption,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            _Close(onPressed: c.clear),
          ],
        ),
        if (!_steps) ...[
          const SizedBox(height: Space.sm),
          if (easiest != null)
            Padding(
              padding: const EdgeInsets.only(right: Space.md - Space.xs),
              child: Row(
                children: [
                  Expanded(
                    child: _RouteOption(
                      label: 'Fastest',
                      time: etaWords(c.fastest!.seconds),
                      icon: Icons.bolt_rounded,
                      color: color,
                      selected: c.choice == RouteChoice.fastest,
                      onTap: () => c.choose(RouteChoice.fastest),
                    ),
                  ),
                  const SizedBox(width: Space.sm),
                  Expanded(
                    child: _RouteOption(
                      label: 'Easiest',
                      time: etaWords(easiest.seconds),
                      icon: Icons.spa_outlined,
                      color: color,
                      selected: c.choice == RouteChoice.easiest,
                      onTap: () => c.choose(RouteChoice.easiest),
                    ),
                  ),
                ],
              ),
            ),
          if (c.avoidBlack || r.hasBlack || c.fastest!.hasBlack)
            Padding(
              padding: EdgeInsets.only(top: easiest == null ? 0 : Space.sm, right: Space.md - Space.xs),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ChoicePill(
                  label: 'Avoid blacks',
                  icon: c.avoidBlack ? Icons.check_rounded : Icons.block_rounded,
                  round: true,
                  color: AppColors.text,
                  selected: c.avoidBlack,
                  onTap: () => c.setAvoidBlack(!c.avoidBlack),
                ),
              ),
            ),
        ],
        for (final w in warnings)
          Padding(
            padding: const EdgeInsets.only(top: Space.sm, right: Space.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 1),
                  child: Icon(Icons.warning_amber_rounded, size: 18, color: AppColors.warning),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    w,
                    style: AppType.body.copyWith(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.warning),
                  ),
                ),
              ],
            ),
          ),
        if (_steps)
          Padding(
            padding: const EdgeInsets.only(top: Space.sm, right: Space.sm),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: (screen.height * 0.3).clamp(150.0, 320.0)),
              child: StepList(route: r, focus: c.focusStep, onTap: widget.onStep, destination: c.destination!.name),
            ),
          ),
        const SizedBox(height: Space.md),
        Padding(
          padding: const EdgeInsets.only(right: Space.md - Space.xs),
          child: Row(
            children: [
              SecondaryButton(
                label: 'Steps',
                icon: _steps ? Icons.expand_more_rounded : Icons.format_list_numbered_rounded,
                size: ButtonSize.glove,
                expand: false,
                semanticLabel: _steps ? 'Hide the steps' : 'Show the ${r.steps.length} steps',
                onPressed: () {
                  setState(() => _steps = !_steps);
                  if (!_steps) c.focus(null);
                },
              ),
              const SizedBox(width: Space.sm),
              Expanded(
                child: PrimaryButton(
                  label: 'Start',
                  icon: Icons.navigation_rounded,
                  size: ButtonSize.glove,
                  color: color,
                  semanticLabel: 'Start guidance',
                  onPressed: () {
                    final no = c.start();
                    if (no != null) showSnack(context, no);
                  },
                ),
              ),
            ],
          ),
        ),
        if (!_steps)
          Padding(
            padding: const EdgeInsets.only(top: Space.sm, right: Space.md),
            child: Text(
              why != null && c.myFix() == null
                  ? 'No recent position: start recording to be guided.'
                  : 'Estimates only · lift status unofficial',
              style: AppType.caption.copyWith(fontSize: 12.5, color: AppColors.textFaint),
            ),
          ),
      ],
    );
  }
}

/// Fastest or easiest: a tile that reads at a glance, with its time.
class _RouteOption extends StatelessWidget {
  final String label;
  final String time;
  final IconData icon;
  final Color color;
  final bool selected;
  final VoidCallback onTap;
  const _RouteOption({
    required this.label,
    required this.time,
    required this.icon,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = selected ? AppColors.onBright : AppColors.text;
    return Semantics(
      button: true,
      selected: selected,
      label: '$label, about $time',
      excludeSemantics: true,
      child: Material(
        color: selected ? color : AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.md),
          side: BorderSide(color: selected ? color : AppColors.hairline, width: 1.2),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            Haptics.tick();
            onTap();
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: Sizes.tap + 4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: selected ? AppColors.onBright : color),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.body.copyWith(
                            fontSize: 15,
                            height: 1.2,
                            fontWeight: FontWeight.w800,
                            color: fg,
                          ),
                        ),
                        Text(
                          time,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.mono.copyWith(fontSize: 13, height: 1.2, color: fg),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "25 min", "1 h 05".
String etaWords(double seconds) => etaText(seconds);

/// The steps of [route] in order; [focus] highlighted.
class StepList extends StatelessWidget {
  final PlannedRoute route;
  final int? focus;
  final ValueChanged<int> onTap;
  final String destination;
  const StepList({super.key, required this.route, required this.onTap, required this.destination, this.focus});

  @override
  Widget build(BuildContext context) {
    final steps = route.steps;
    return ListView.builder(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      itemCount: steps.length + 1,
      itemBuilder: (context, i) {
        if (i == steps.length) {
          return _StepRow(
            icon: Icons.flag_rounded,
            color: routeColor(MapPrefs.instance.style.palette),
            title: destination,
            meta: 'arrive',
            last: true,
          );
        }
        final s = steps[i];
        return _StepRow(
          icon: stepIcon(s),
          color: stepColor(s),
          title: stepTitle(s),
          meta: stepMeta(s),
          selected: focus == i,
          onTap: () => onTap(i),
        );
      },
    );
  }
}

class _StepRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String meta;
  final bool selected;
  final bool last;
  final VoidCallback? onTap;
  const _StepRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.meta,
    this.selected = false,
    this.last = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      selected: selected,
      label: '$title, $meta',
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.sm),
          onTap: onTap == null
              ? null
              : () {
                  Haptics.tick();
                  onTap!();
                },
          child: AnimatedContainer(
            duration: Motion.of(context, Motion.fast),
            constraints: const BoxConstraints(minHeight: 54),
            padding: const EdgeInsets.symmetric(horizontal: Space.xs, vertical: Space.xs),
            decoration: BoxDecoration(
              color: selected ? AppColors.surfaceHigh : Colors.transparent,
              borderRadius: BorderRadius.circular(Radii.sm),
            ),
            child: Row(
              children: [
                IconDisc(icon: icon, color: color, size: 36),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.body.copyWith(fontSize: 16, fontWeight: FontWeight.w700, height: 1.2),
                      ),
                      if (!last) Text(meta, style: _small),
                    ],
                  ),
                ),
                if (onTap != null)
                  Icon(
                    Icons.center_focus_strong_outlined,
                    size: 20,
                    color: selected ? AppColors.text : AppColors.textFaint,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProblemPanel extends StatelessWidget {
  final DirectionsController controller;
  const _ProblemPanel({required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final to = c.destination?.phrase ?? 'there';
    final (IconData icon, Color color, String title, String message) = switch (c.problem) {
      RouteProblem.noPosition => (
        Icons.location_disabled_rounded,
        AppColors.textDim,
        'Where you are is not known',
        'Start recording on the Track tab, then ask for directions to $to again.',
      ),
      RouteProblem.noMap => (
        Icons.map_outlined,
        AppColors.textDim,
        'No piste map for here',
        'Directions need the piste map of this area saved on the phone (Map style and layers, Offline maps).',
      ),
      RouteProblem.building => (
        Icons.hourglass_top_rounded,
        AppColors.accent,
        'Reading the piste map…',
        'The way to $to shows in a moment.',
      ),
      RouteProblem.here => (
        Icons.check_circle_rounded,
        AppColors.start,
        'You are already there',
        'You are within about ${friendDistance(arrivedM)} of $to.',
      ),
      _ => (
        Icons.do_not_disturb_on_outlined,
        AppColors.warning,
        'No way found by piste and lift from here',
        'The piste map has no way from where you are to $to'
            '${App.instance.slopeStatus.board.isEmpty ? '' : ' with the lifts open today'}. '
            'Pistes mapped only as an outline are left out.',
      ),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: IconDisc(icon: icon, color: color, size: 40),
        ),
        const SizedBox(width: Space.md),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 2, bottom: Space.xs),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppType.heading.copyWith(fontSize: 17)),
                const SizedBox(height: 2),
                Text(message, style: AppType.caption),
              ],
            ),
          ),
        ),
        _Close(onPressed: c.clear),
      ],
    );
  }
}

class _ArrivedPanel extends StatelessWidget {
  final DirectionsController controller;
  const _ArrivedPanel({required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Row(
      children: [
        const IconDisc(icon: Icons.check_rounded, color: AppColors.start, size: 40),
        const SizedBox(width: Space.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('You are there', style: AppType.heading.copyWith(fontSize: 17)),
              Text(c.destination?.name ?? '', maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.caption),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: Space.sm),
          child: SecondaryButton(label: 'Done', size: ButtonSize.compact, expand: false, onPressed: c.clear),
        ),
      ],
    );
  }
}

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
    final i = p.step.clamp(0, r.steps.length - 1);
    final step = r.steps[i];
    final next = i + 1 < r.steps.length ? r.steps[i + 1] : null;
    final dest = c.destination?.name ?? 'the end';
    final len = r.stepEndM(i) - r.stepStartM[i];
    final riding = step.isLift && len > 0 && (p.alongM - r.stepStartM[i]) / len > 0.05;
    final now = instruction(step, riding: riding);
    final then = thenText(next, dest);
    final left = p.remainingS;
    final arrive = c.arriveAt;
    final toGo = friendDistance((r.lengthM - p.alongM).clamp(0, double.infinity));
    final tracking = App.instance.tracking;
    final at = tracking.lastFixAt;
    final stale = at == null || c.clock().difference(at) > const Duration(seconds: 60);
    final color = routeColor(MapPrefs.instance.style.palette);
    final rerouted = c.reroutedAt != null;
    return Semantics(
      container: true,
      liveRegion: true,
      label:
          '$now, $then. ${aboutTime(left)} left${arrive == null ? '' : ', arriving about ${formatTimeOfDay(arrive)}'}'
          '${rerouted ? '. Re-routed' : ''}',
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
                        Text(
                          now,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.title.copyWith(fontSize: 21, height: 1.15),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          then,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.body.copyWith(
                            fontSize: 15,
                            color: AppColors.textDim,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _Close(onPressed: c.endGuidance, tooltip: 'End guidance'),
                ],
              ),
              const SizedBox(height: Space.sm),
              Padding(
                padding: const EdgeInsets.only(right: Space.sm),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: Space.sm,
                  runSpacing: Space.xxs,
                  children: [
                    Text(
                      [
                        keepTogether(aboutTime(left)),
                        if (arrive != null) keepTogether('arrive ${formatTimeOfDay(arrive)}'),
                        keepTogether(toGo),
                      ].join(' · '),
                      style: AppType.mono.copyWith(fontSize: 14, color: AppColors.text),
                    ),
                    if (rerouted) StatusTag(label: 'RE-ROUTED', color: color),
                  ],
                ),
              ),
              if (stale)
                Padding(
                  padding: const EdgeInsets.only(top: Space.xxs, right: Space.sm),
                  child: Text(
                    tracking.isRecording ? 'Waiting for your position…' : 'Your position moves on only while recording',
                    style: AppType.mono.copyWith(fontSize: 12.5, color: AppColors.warning),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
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

import 'package:flutter/rendering.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart' show formatAgo;
import '../../core/piste_chain.dart' show groundDistanceM;
import '../../core/route_guide.dart';
import '../../services/app.dart';
import '../friends/distance.dart';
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
    // Never taller than most of the screen: the map stays in sight above.
    final maxH = MediaQuery.sizeOf(context).height * 0.68;
    return MapPanel(
      radius: Radii.xl,
      padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.xs, Space.md),
      child: ConstrainedBox(constraints: BoxConstraints(maxHeight: maxH), child: body),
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
    final home = App.instance.settings.home;
    final isHome = home != null && groundDistanceM(home.lat, home.lon, d.lat, d.lon) < 30;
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
        const SizedBox(height: Space.sm),
        Align(
          alignment: Alignment.centerLeft,
          child: ChoicePill(
            label: isHome ? 'Saved as home' : 'Save as home',
            icon: isHome ? Icons.check_rounded : Icons.home_outlined,
            round: true,
            color: AppColors.text,
            selected: isHome,
            onTap: isHome
                ? () {}
                : () async {
                    await c.saveAsHome();
                    if (context.mounted) showSnack(context, 'Saved as home. "Home" is now one tap away in Where to?');
                  },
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
    final d = c.destination!;
    final color = routeColor(MapPrefs.instance.style.palette);
    final arrive = c.arriveAt!;
    final hardest = hardestWord(r);
    final warnings = routeWarnings(r, blackUnavoidable: c.blackUnavoidable);
    final why = c.cannotStart;
    final easiest = c.easiest;
    final screen = MediaQuery.sizeOf(context);
    final leave = c.leaveByOf(r);
    final heights = c.heightsOf(r);
    final effort = routeEffort(r, climbM: heights?.climbM, descentM: heights?.descentM);
    final unknownHours = r.route.lifts.isEmpty ? 0 : c.liftsWithoutHoursOn(r);
    final friendAge = c.destinationAgeMs;
    final hm = DateFormat('HH:mm');
    // A short screen (a small phone, or large text): fewer lines, the map
    // still in sight above the panel.
    final short = screen.height / ReadoutScale.of(context) < 640;
    final notes = <(IconData, String, Color)>[
      if (leave != null) leaveNote(leave, c.clock(), unofficial: short),
      if (friendAge != null)
        (
          Icons.person_pin_circle_outlined,
          '${d.name}\'s position from ${formatAgo(friendAge)}${c.destinationStale ? ': where they were then' : ''}',
          c.destinationStale ? AppColors.warning : AppColors.textDim,
        ),
      if (unknownHours > 0 && !App.instance.slopeStatus.board.isEmpty && !short)
        (
          Icons.help_outline_rounded,
          unknownHours == 1
              ? 'Closing time not known for 1 lift on the way'
              : 'Closing times not known for $unknownHours lifts on the way',
          AppColors.textDim,
        ),
    ];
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
                    '${aboutTime(r.seconds)} to ${d.name}, arriving about ${hm.format(arrive)}, '
                    '${routeDistance(r)}, $effort${hardest.isEmpty ? '' : ', hardest piste $hardest'}',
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
                    // Breaks between the parts, never inside one.
                    Text(
                      [
                        keepTogether('arrive about ${hm.format(arrive)}'),
                        keepTogether(routeDistance(r)),
                        if (short) keepTogether(effort.split(' · ').first),
                      ].join(' · '),
                      style: AppType.mono.copyWith(fontSize: 14, color: AppColors.text),
                    ),
                    if (!_steps && !short) ...[
                      const SizedBox(height: 2),
                      Text(
                        [for (final part in effort.split(' · ')) keepTogether(part)].join(' · '),
                        style: AppType.mono.copyWith(fontSize: 13, color: AppColors.textDim),
                      ),
                    ],
                    if (!_steps) ...[
                      const SizedBox(height: 2),
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: 'To ${d.name}'),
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
        // What to choose and know: scrolls when it does not fit (a small
        // phone, large text, many notes), so Start stays in reach.
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
              for (final w in warnings) RouteNote(Icons.warning_amber_rounded, w, AppColors.warning),
              if (!_steps)
                for (final (icon, text, tone) in notes) RouteNote(icon, text, tone),
              ],
            ),
          ),
        ),
        if (_steps)
          Padding(
            padding: const EdgeInsets.only(top: Space.sm, right: Space.sm),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: (screen.height * 0.3).clamp(150.0, 320.0)),
              child: StepList(route: r, focus: c.focusStep, onTap: widget.onStep, destination: d.name, controller: c),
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
        // On a short screen the leave-by note already says "unofficial".
        if (!_steps && !(short && leave != null))
          Padding(
            padding: const EdgeInsets.only(top: Space.sm, right: Space.md),
            child: Text(
              why != null && c.myFix() == null
                  ? (c.findingPosition
                      ? 'Waiting for your position…'
                      : 'No recent position: turn location on, or start recording.')
                  : [
                      'Estimates only',
                      if (c.pace.personal) 'based on your pace',
                      if (r.route.lifts.isNotEmpty) 'lift status unofficial',
                    ].join(' · '),
              style: AppType.caption.copyWith(fontSize: 12.5, color: AppColors.textFaint),
            ),
          ),
      ],
    );
  }
}

/// "Leave by 15:55 to make Plein Sud (closes 16:30)", toned by how soon.
(IconData, String, Color) leaveNote(LeaveBy leave, DateTime now, {bool unofficial = false}) {
  final mins = leave.at.difference(now).inMinutes;
  final what = 'to make ${leave.liftName} (closes ${leave.closes}${unofficial ? ', unofficial' : ''})';
  if (mins < 2) return (Icons.directions_run_rounded, 'Leave now $what', AppColors.stop);
  return (
    Icons.schedule_rounded,
    'Leave by ${DateFormat('HH:mm').format(leave.at)} $what',
    mins <= 10 ? AppColors.stop : (mins <= 30 ? AppColors.warning : AppColors.textDim),
  );
}

/// While on the way: how much slack is left before the last lift closes.
(IconData, String, Color) spareNote(LeaveBy leave, DateTime now) {
  final mins = leave.at.difference(now).inMinutes;
  final closes = '${leave.liftName} ${keepTogether('closes ${leave.closes}')}';
  if (mins < 2) return (Icons.directions_run_rounded, 'Hurry: $closes', AppColors.stop);
  return (Icons.schedule_rounded, '$closes · ${keepTogether('$mins min to spare')}', mins <= 10 ? AppColors.stop : AppColors.warning);
}

/// One line of what to know about a route, with its icon: bold in [color]
/// unless it is only dim information.
class RouteNote extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color color;
  const RouteNote(this.icon, this.text, this.color, {super.key});

  @override
  Widget build(BuildContext context) {
    final strong = color != AppColors.textDim;
    return Padding(
      padding: const EdgeInsets.only(top: Space.sm, right: Space.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 18, color: color)),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: AppType.body.copyWith(
                fontSize: 14,
                fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
                color: strong ? color : AppColors.textDim,
              ),
            ),
          ),
        ],
      ),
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

/// The steps of [route] in order; [focus] highlighted. With [controller],
/// lifts that close within the hour of reaching them say when.
class StepList extends StatelessWidget {
  final PlannedRoute route;
  final int? focus;
  final ValueChanged<int> onTap;
  final String destination;
  final DirectionsController? controller;
  const StepList({
    super.key,
    required this.route,
    required this.onTap,
    required this.destination,
    this.focus,
    this.controller,
  });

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
        final colour = colourOf(s);
        final closes = controller?.closesSoon(route, i);
        return _StepRow(
          icon: stepIcon(s),
          color: stepColor(s),
          title: stepTitle(s),
          meta: s.kind == StepKind.ski ? '↓ ${etaText(s.seconds)}' : stepMeta(s),
          chip: s.kind == StepKind.ski && colour.isNotEmpty ? colour.toUpperCase() : null,
          chipColor: stepColor(s),
          note: closes == null ? null : 'closes $closes',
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

  /// A piste's colour, as a small tag before [meta].
  final String? chip;
  final Color? chipColor;

  /// Said after [meta] in the warning colour ("closes 16:30").
  final String? note;
  final bool selected;
  final bool last;
  final VoidCallback? onTap;
  const _StepRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.meta,
    this.chip,
    this.chipColor,
    this.note,
    this.selected = false,
    this.last = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      selected: selected,
      label: [title, ?chip?.toLowerCase(), meta, ?note].join(', '),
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
                      if (!last)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 2,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (chip != null) ColourChip(label: chip!, color: chipColor ?? color),
                              Text(meta, style: _small),
                              if (note != null)
                                Text(
                                  note!,
                                  style: _small.copyWith(color: AppColors.warning, fontWeight: FontWeight.w700),
                                ),
                            ],
                          ),
                        ),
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

/// A piste's colour as a small solid tag: "RED".
class ColourChip extends StatelessWidget {
  final String label;
  final Color color;
  const ColourChip({super.key, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    final fg = color.computeLuminance() > 0.45 ? AppColors.onBright : Colors.white;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(Radii.pill),
        border: Border.all(color: Colors.white.withValues(alpha: 0.35), width: 0.8),
      ),
      child: Text(label, style: AppType.monoLabel.copyWith(fontSize: 10.5, color: fg, height: 1.25)),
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
      RouteProblem.noPosition when c.findingPosition => (
        Icons.my_location_rounded,
        AppColors.accent,
        'Finding where you are…',
        'The way to $to shows as soon as the phone knows.',
      ),
      RouteProblem.noPosition when c.watchingPosition => (
        Icons.location_searching_rounded,
        AppColors.warning,
        'No position yet',
        'The phone has not found where you are. Under open sky it usually takes less than a minute; '
            'check that location is on for the app, or start recording on the Track tab.',
      ),
      RouteProblem.noPosition => (
        Icons.location_disabled_rounded,
        AppColors.textDim,
        'Where you are is not known',
        'Allow location for the app, or start recording on the Track tab: the way to $to shows then.',
      ),
      RouteProblem.unreadable => (
        Icons.error_outline_rounded,
        AppColors.warning,
        'The piste map could not be read',
        'Download this area again in Offline maps (Map style and layers) to get directions here.',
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
    final dest = c.destination?.name ?? 'the end';
    final words = guidanceWords(r, p, dest);
    final step = words.step;
    final left = p.remainingS;
    final arrive = c.arriveAt;
    final hm = DateFormat('HH:mm');
    final toGo = friendDistance((r.lengthM - p.alongM).clamp(0, double.infinity));
    final status = guidanceStatus(c);
    final color = routeColor(MapPrefs.instance.style.palette);
    final rerouted = c.reroutedAt != null;
    final friendAge = c.destinationAgeMs;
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
                        Text(
                          words.now,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.title.copyWith(fontSize: 21, height: 1.15),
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
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.body.copyWith(
                            fontSize: 15,
                            color: words.nextSoon ? AppColors.text : AppColors.textDim,
                            fontWeight: words.nextSoon ? FontWeight.w700 : FontWeight.w600,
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
                        if (arrive != null) keepTogether('arrive ${hm.format(arrive)}'),
                        keepTogether(toGo),
                      ].join(' · '),
                      style: AppType.mono.copyWith(fontSize: 14, color: AppColors.text),
                    ),
                    if (rerouted) StatusTag(label: 'RE-ROUTED', color: color),
                  ],
                ),
              ),
              if (rerouted && c.rerouteReason != null)
                _BannerLine(c.rerouteReason!, AppColors.warning),
              if (leaveSoon != null) _BannerLine(leaveSoon.$2, leaveSoon.$3),
              if (friendAge != null)
                _BannerLine(
                  '${c.destination!.name}\'s position from ${formatAgo(friendAge)}',
                  c.destinationStale ? AppColors.warning : AppColors.textDim,
                ),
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
  if (App.instance.tracking.isRecording || c.findingPosition) return 'Waiting for your position…';
  if (c.watchingPosition) return 'No position from the phone: check that location is on';
  return 'Location is off for the app: allow it, or record, to be followed';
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

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../friends/distance.dart';
import '../theme.dart';
import '../widgets.dart';
import 'directions.dart';
import 'map_style.dart';
import 'route_layer.dart';
import 'route_panel.dart';
import 'route_words.dart';

/// Directions away from the map: the next thing to do on the Track tab while
/// guided, the offer to carry on after the app was closed, and the time to
/// head home by. Small, calm, one tap from the map.

/// While guided: the step now, in one line, and the time left. Tapped: the
/// map.
class GuidanceStrip extends StatelessWidget {
  final DirectionsController controller;
  final VoidCallback onTap;
  const GuidanceStrip({super.key, required this.controller, required this.onTap});

  /// Whether there is a step to show: a page can leave out the gap too.
  static bool shows(DirectionsController c) =>
      c.guiding && c.route != null && c.progress != null && c.route!.steps.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final r = c.route, p = c.progress;
    if (!shows(c) || r == null || p == null) return const SizedBox.shrink();
    final words = guidanceWords(r, p, c.destination?.name ?? 'the end');
    final color = stepColor(words.step);
    final arrive = c.arriveAt;
    final route = routeColor(MapPrefs.instance.style.palette);
    final status = c.reroutedAt != null ? 'Re-routed' : null;
    // The last lift on the way closing soon: how much time there is to spare.
    final leave = c.spareAhead();
    final spare =
        leave != null && leave.at.difference(c.clock()) <= HomeLeaveByBanner.warnFrom ? spareNote(leave, c.clock()) : null;
    final line = [
      keepTogether(aboutTime(p.remainingS)),
      if (arrive != null) keepTogether('arrive ${DateFormat('HH:mm').format(arrive)}'),
      ?status,
    ].join(' · ');
    return Semantics(
      button: true,
      label: 'Directions to ${c.destination?.name}: ${words.now}. $line. Opens the map.',
      excludeSemantics: true,
      child: GlassPanel(
        tint: route,
        radius: Radii.lg,
        padding: const EdgeInsets.fromLTRB(Space.md, Space.sm + 2, Space.sm, Space.sm + 2),
        onTap: onTap,
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: Icon(
                stepIcon(words.step),
                size: 23,
                color: color.computeLuminance() > 0.45 ? AppColors.onBright : AppColors.text,
              ),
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
                    style: AppType.body.copyWith(fontSize: 17, fontWeight: FontWeight.w800, height: 1.2),
                  ),
                  const SizedBox(height: 2),
                  Text(line, style: AppType.mono.copyWith(fontSize: 13, color: AppColors.textDim)),
                  if (spare != null) ...[
                    const SizedBox(height: 2),
                    Text(spare.$2, style: AppType.body.copyWith(fontSize: 14, fontWeight: FontWeight.w700, color: spare.$3)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: Space.xs),
            Icon(Icons.map_outlined, size: 22, color: route),
            const SizedBox(width: Space.xs),
          ],
        ),
      ),
    );
  }
}

/// "Resume directions to Home?": guidance that was going on when the app
/// last stopped, offered once, quietly.
class ResumeDirections extends StatelessWidget {
  final DirectionsController controller;

  /// After the way is asked for again (to show the map).
  final VoidCallback? onResumed;
  const ResumeDirections({super.key, required this.controller, this.onResumed});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final d = c.resumeOffer;
    if (d == null) return const SizedBox.shrink();
    final color = routeColor(MapPrefs.instance.style.palette);
    final question = Text(
      'Resume directions to ${d.phrase}?',
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: AppType.body.copyWith(fontSize: 15, fontWeight: FontWeight.w700),
    );
    final yes = TextButton(
      style: TextButton.styleFrom(minimumSize: const Size(Sizes.tap, Sizes.tap), foregroundColor: color),
      onPressed: () {
        c.resume();
        onResumed?.call();
      },
      child: const Text('Resume', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
    );
    final no = IconButton(
      tooltip: 'No thanks',
      constraints: const BoxConstraints(minWidth: Sizes.tap, minHeight: Sizes.tap),
      onPressed: c.dismissResume,
      icon: const Icon(Icons.close, size: 20, color: AppColors.textDim),
    );
    final icon = Icon(Icons.directions_rounded, color: color, size: 22);
    return GlassPanel(
      radius: Radii.lg,
      padding: const EdgeInsets.fromLTRB(Space.md, Space.xs, Space.xxs, Space.xs),
      child: LayoutBuilder(
        builder: (context, box) {
          // Narrow (a small phone, large text): the question on its own line.
          if (box.maxWidth / ReadoutScale.of(context) < 300) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: Space.xs, right: Space.sm),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [icon, const SizedBox(width: Space.sm), Expanded(child: question)],
                  ),
                ),
                Row(mainAxisAlignment: MainAxisAlignment.end, children: [yes, no]),
              ],
            );
          }
          return Row(
            children: [icon, const SizedBox(width: Space.sm), Expanded(child: question), yes, no],
          );
        },
      ),
    );
  }
}

/// While recording with a home saved, once the last lift home closes within
/// about half an hour: when to head back. Quiet first, firmer within ten
/// minutes. Lift hours are unofficial and it says so.
class HomeLeaveByBanner extends StatelessWidget {
  final DirectionsController controller;

  /// Tapped: the way home on the map.
  final VoidCallback onTap;
  const HomeLeaveByBanner({super.key, required this.controller, required this.onTap});

  /// Said from this long before the time to leave.
  static const Duration warnFrom = Duration(minutes: 30);
  static const Duration urgentFrom = Duration(minutes: 10);

  /// Whether it is time to say so: a page can leave out the gap too.
  static bool shows(DirectionsController c) {
    final leave = c.homeLeaveBy;
    if (leave == null || leave.at.difference(c.clock()) > warnFrom) return false;
    // On the way home already: the guidance says how much time is left.
    return !(c.destination?.kind == DestinationKind.home && c.guiding);
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final leave = c.homeLeaveBy;
    if (leave == null || !shows(c)) return const SizedBox.shrink();
    final left = leave.at.difference(c.clock());
    final urgent = left <= urgentFrom;
    final hm = DateFormat('HH:mm');
    return InlineBanner(
      tone: left.inMinutes < 2 ? BannerTone.error : (urgent ? BannerTone.warning : BannerTone.info),
      icon: urgent ? Icons.directions_run_rounded : Icons.schedule_rounded,
      title: left.inMinutes < 2 ? 'Head home now' : 'Head home by ${hm.format(leave.at)}',
      message: 'Last lift: ${leave.liftName}, closes ${leave.closes} (unofficial hours).',
      actionLabel: 'Route',
      onTap: onTap,
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../../core/route_guide.dart';
import '../friends/meetup_eta.dart' show etaText;
import '../theme.dart';
import '../widgets.dart';
import 'directions.dart';
import 'route_layer.dart';
import 'route_parts.dart';
import 'route_words.dart';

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
          return _StepRow(icon: Icons.flag_rounded, color: routeInk, title: destination, meta: 'arrive', last: true);
        }
        final s = steps[i];
        final colour = colourOf(s);
        final closes = controller?.closesSoon(route, i);
        return _StepRow(
          icon: stepIcon(s),
          color: stepColor(s),
          title: stepTitle(s),
          meta: s.kind == LegKind.piste ? '↓ ${etaText(s.seconds)}' : stepMeta(s),
          chip: s.kind == LegKind.piste && colour.isNotEmpty ? colour.toUpperCase() : null,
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
                              Text(meta, style: routeSmallText),
                              if (note != null)
                                Text(
                                  note!,
                                  style: routeSmallText.copyWith(color: AppColors.warning, fontWeight: FontWeight.w700),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                // Tap: shown on the map.
                if (onTap != null) Icon(Icons.map_outlined, size: 20, color: selected ? routeInk : AppColors.textFaint),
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

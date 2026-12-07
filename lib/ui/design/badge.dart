import 'package:material_ui/material_ui.dart';

import '../../core/motion_classifier.dart';
import 'activity.dart';
import 'motion.dart';
import 'tokens.dart';

enum PillSize {
  /// Inline tag in a row or header: 12 px text.
  small,

  /// The state badge of a panel: 20 px text, readable at arm's length.
  large,
}

/// A rounded tag with a tinted fill and edge: a state or a category, never an
/// action (for actions use a button). Write [label] in capitals, units
/// excepted ("+1,200 m", "3 h ago").
class Pill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Color color;
  final PillSize size;

  const Pill({super.key, required this.label, this.icon, this.color = AppColors.textDim, this.size = PillSize.small});

  @override
  Widget build(BuildContext context) {
    final large = size == PillSize.large;
    return ReadoutScale(
      child: Container(
        padding: large ? const EdgeInsets.fromLTRB(10, 6, 14, 6) : const EdgeInsets.fromLTRB(8, 3, 9, 3),
        decoration: BoxDecoration(
          color: AppColors.tintFill(color),
          borderRadius: BorderRadius.circular(Radii.pill),
          border: Border.all(color: AppColors.tintEdge(color), width: large ? 1.2 : 1),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, color: color, size: large ? 22 : 14),
                SizedBox(width: large ? 8 : 5),
              ],
              Text(
                label,
                maxLines: 1,
                style: large
                    ? TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: 2, color: color)
                    : TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The badge for what someone is doing: SKIING / ON A LIFT / STOPPED, in the
/// activity's colour. Cross-fades when the activity changes.
class ActivityBadge extends StatelessWidget {
  final Activity activity;
  final PillSize size;
  const ActivityBadge(this.activity, {super.key, this.size = PillSize.large});

  @override
  Widget build(BuildContext context) {
    return SwapFade(
      alignment: Alignment.centerLeft,
      child: Pill(
        key: ValueKey(activity),
        label: activityLabel(activity),
        icon: activityIcon(activity),
        color: activityColor(activity),
        size: size,
      ),
    );
  }
}

/// A small status light. With [pulse] its glow breathes (recording, live), unless
/// animations are disabled or the widget is on a hidden tab.
class StatusDot extends StatefulWidget {
  final Color color;
  final double size;
  final bool pulse;
  const StatusDot({super.key, required this.color, this.size = 10, this.pulse = false});

  @override
  State<StatusDot> createState() => _StatusDotState();
}

class _StatusDotState extends State<StatusDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: Motion.pulse);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(StatusDot old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final run = widget.pulse && !Motion.reduced(context) && Visibility.of(context);
    if (run && !_c.isAnimating) {
      _c.repeat(reverse: true);
    } else if (!run && _c.isAnimating) {
      _c
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = Curves.easeInOut.transform(_c.value);
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            // The dot itself stays at full strength (a faded red reads as brown);
            // only its glow breathes.
            color: widget.color,
            boxShadow: widget.pulse
                ? [BoxShadow(color: widget.color.withValues(alpha: 0.6 * (1 - t)), blurRadius: 8, spreadRadius: 1)]
                : null,
          ),
        );
      },
    );
  }
}

/// A round tinted disc holding an icon or a short text (a run number, an
/// initial): the leading element of rows.
class IconDisc extends StatelessWidget {
  final IconData? icon;
  final String? text;
  final Color color;
  final double size;

  const IconDisc({super.key, this.icon, this.text, this.color = AppColors.accent, this.size = 44})
      : assert(icon != null || text != null);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: BoxDecoration(color: color.withValues(alpha: 0.18), shape: BoxShape.circle),
        child: Center(
          child: icon != null
              ? Icon(icon, color: color, size: size * 0.55)
              : MediaQuery.withNoTextScaling(
                  child: Text(text!,
                      maxLines: 1, style: TextStyle(fontSize: size * 0.42, fontWeight: FontWeight.w900, color: color)),
                ),
        ),
      ),
    );
  }
}

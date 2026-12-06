import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// Eases its size to the child's, as [AnimatedSize] does, and steps aside when
/// animations are off: with a zero duration the animation would finish inside
/// its own layout, which asserts in debug builds. [onEnd] is only called when
/// there was an animation.
class EaseSize extends StatelessWidget {
  final Widget child;
  final AlignmentGeometry alignment;
  final Duration duration;
  final VoidCallback? onEnd;
  const EaseSize({
    super.key,
    required this.child,
    this.alignment = Alignment.topCenter,
    this.duration = Motion.base,
    this.onEnd,
  });

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context)) return child;
    return AnimatedSize(duration: duration, curve: Motion.standard, alignment: alignment, onEnd: onEnd, child: child);
  }
}

/// Cross-fades (with a small rise) from the previous [child] to the new one
/// whenever the child's key changes, and eases the size change. The standard
/// way to swap one piece of content for another in place: give each variant a
/// distinct [Key].
class SwapFade extends StatelessWidget {
  final Widget child;
  final AlignmentGeometry alignment;
  final Duration duration;
  const SwapFade({super.key, required this.child, this.alignment = Alignment.topCenter, this.duration = Motion.base});

  @override
  Widget build(BuildContext context) {
    final d = Motion.of(context, duration);
    return EaseSize(
      duration: duration,
      alignment: alignment,
      child: AnimatedSwitcher(
        duration: d,
        switchInCurve: Motion.standard,
        switchOutCurve: Curves.easeIn,
        layoutBuilder: (current, previous) => Stack(alignment: alignment, children: [...previous, ?current]),
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(begin: const Offset(0, 0.06), end: Offset.zero).animate(animation),
            child: child,
          ),
        ),
        child: child,
      ),
    );
  }
}

/// A ring with a glow around [child] that breathes while [active]: "this is
/// live". Still (a steady ring) when inactive, when animations are disabled,
/// and when the widget sits on a hidden tab.
class PulseRing extends StatefulWidget {
  final Widget child;
  final Color color;
  final bool active;

  /// Corner radius of the ring (the child's radius plus the 4 dp gap).
  final double radius;

  const PulseRing({super.key, required this.child, required this.color, this.active = true, this.radius = 28});

  @override
  State<PulseRing> createState() => _PulseRingState();
}

class _PulseRingState extends State<PulseRing> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: Motion.pulse);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(PulseRing old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final run = widget.active && !Motion.reduced(context) && Visibility.of(context);
    if (run && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!run && _pulse.isAnimating) {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color;
    final active = widget.active;
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, child) {
        final t = Curves.easeInOut.transform(_pulse.value);
        return Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.radius),
            border: Border.all(color: color.withValues(alpha: active ? 0.35 + 0.55 * t : 0.35), width: 2),
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: active ? 0.18 + 0.32 * t : 0.14),
                blurRadius: active ? 14 + 18 * t : 18,
                spreadRadius: active ? 1 + 3 * t : 0,
              ),
            ],
          ),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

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

/// A steady ring with a soft glow around [child]: the one big action of a
/// screen (START). It does not breathe: a live state is told by a pulsing
/// [StatusDot], not by a button.
class GlowRing extends StatelessWidget {
  final Widget child;
  final Color color;

  /// Corner radius of the ring (the child's radius plus the 4 dp gap).
  final double radius;

  const GlowRing({super.key, required this.child, required this.color, this.radius = 28});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 2),
        boxShadow: [BoxShadow(color: color.withValues(alpha: 0.14), blurRadius: 18)],
      ),
      child: child,
    );
  }
}

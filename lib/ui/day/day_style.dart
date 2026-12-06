import 'package:material_ui/material_ui.dart';

import '../../core/day_profile.dart';
import '../theme.dart';

/// The few things the Day and History screens need on top of the design
/// system: chart text in sizes the type scale has no step for, the colour of
/// a span of the day, and the piste difficulty dot.

/// Monospace read-out text (times, axis labels) at a chart's own size.
TextStyle monoStyle({double size = 12, FontWeight weight = FontWeight.w600, Color color = AppColors.textDim}) =>
    AppType.mono.copyWith(fontSize: size, fontWeight: weight, color: color);

/// Heavy tabular figures, as the read-outs, at any size.
TextStyle figureStyle({double size = 20, Color color = AppColors.text, FontWeight weight = FontWeight.w800}) =>
    AppType.readoutSm.copyWith(fontSize: size, fontWeight: weight, color: color);

Color spanColor(SpanKind kind) => switch (kind) {
      SpanKind.run => AppColors.skiing,
      SpanKind.lift => AppColors.lift,
      SpanKind.stop => AppColors.idle,
      SpanKind.gap => AppColors.hairline,
    };

/// Piste difficulty dot in the European colour.
class DifficultyDot extends StatelessWidget {
  final String? difficulty;
  final double size;
  const DifficultyDot(this.difficulty, {super.key, this.size = 12});

  @override
  Widget build(BuildContext context) {
    final black = difficulty == 'advanced';
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        // A black piste would vanish on a black screen: draw it as a black
        // dot with a light ring.
        color: black ? Colors.black : difficultyColor(difficulty),
        shape: BoxShape.circle,
        border: black ? Border.all(color: const Color(0xFFE8E8E8), width: 1.5) : null,
      ),
    );
  }
}

/// Eases its height to the child's, as [AnimatedSize] does, and steps aside
/// when animations are off: with a zero duration the animation would finish
/// inside its own layout, which asserts in debug builds. [onEnd] is only
/// called when there was an animation.
class EaseSize extends StatelessWidget {
  final Widget child;
  final VoidCallback? onEnd;
  const EaseSize({super.key, required this.child, this.onEnd});

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context)) return child;
    return AnimatedSize(duration: Motion.base, curve: Motion.standard, alignment: Alignment.topCenter, onEnd: onEnd, child: child);
  }
}

/// A single line that is as wide as the space it is given and shrinks as a
/// whole when its content needs more: a read-out that never wraps or clips,
/// whatever the font and text size. [child] is a [Row]; it may hold a Spacer.
class FitLine extends StatelessWidget {
  final Widget child;
  const FitLine({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: box.maxWidth),
          child: IntrinsicWidth(child: child),
        ),
      ),
    );
  }
}

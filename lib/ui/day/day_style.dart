import 'package:material_ui/material_ui.dart';

import '../../core/day_profile.dart';
import '../theme.dart';

export '../theme.dart' show DifficultyDot;

/// The few things the Day and History screens need on top of the design
/// system: chart text in sizes the type scale has no step for, the colour of
/// a span of the day. (The piste difficulty dot is [DifficultyDot], in theme.dart.)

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

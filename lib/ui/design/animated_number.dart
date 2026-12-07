import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// A number that eases to its new value instead of jumping.
///
/// [format] turns the in-between value into text, so the same formatter that
/// prints the final number prints every frame:
/// `AnimatedNumber(value: speed, format: formatSpeed, style: AppType.readoutHero)`.
/// Screen readers get the final value only. Does not animate on first build
/// or when animations are disabled.
class AnimatedNumber extends StatelessWidget {
  final double value;
  final String Function(double value) format;
  final TextStyle? style;
  final Duration duration;
  final TextAlign? textAlign;

  const AnimatedNumber({
    super.key,
    required this.value,
    required this.format,
    this.style,
    this.duration = Motion.number,
    this.textAlign,
  });

  @override
  Widget build(BuildContext context) {
    final target = format(value);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: value),
      duration: Motion.of(context, duration),
      curve: Motion.standard,
      builder: (context, v, _) => Text(
        format(v),
        semanticsLabel: target,
        style: style,
        textAlign: textAlign,
        maxLines: 1,
        softWrap: false,
      ),
    );
  }
}

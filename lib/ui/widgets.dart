/// Shared widgets, and the entry point for the design-system components in
/// `design/`: panels, stats, badges, buttons, rows, banners, empty states,
/// sheets, motion helpers, animated numbers, haptics, the navigation bar.
/// Tokens and the theme come from `theme.dart`.
library;

import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import 'design/haptics.dart';
import 'theme.dart';

export 'design/animated_number.dart';
export 'design/badge.dart';
export 'design/buttons.dart';
export 'design/controls.dart';
export 'design/feedback.dart';
export 'design/fit.dart';
export 'design/haptics.dart';
export 'design/motion.dart';
export 'design/nav_bar.dart';
export 'design/panel.dart';
export 'design/rows.dart';
export 'design/sheet.dart';
export 'design/stat.dart';

/// Horizontal legend for the speed colour scale.
class SpeedLegend extends StatelessWidget {
  const SpeedLegend({super.key});

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.text);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.75), borderRadius: BorderRadius.circular(10)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 170,
            height: 10,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(5),
              gradient: LinearGradient(colors: speedGradientColors),
            ),
          ),
          const SizedBox(height: 3),
          SizedBox(
            width: 170,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('0', style: style),
                Text(speedScaleLabels.mid, style: style),
                Text('${speedScaleLabels.top} $speedUnit', style: style),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (int i = 0; i < 4; i++)
                Container(width: 9, height: 3, margin: const EdgeInsets.only(right: 4), color: AppColors.liftLine),
              const SizedBox(width: 4),
              const Text('lift', style: style),
            ],
          ),
        ],
      ),
    );
  }
}

/// Show [message] at the bottom of the screen. With [action] (e.g. "Undo")
/// it stays a little longer and runs [onAction] when tapped.
void showSnack(BuildContext context, String message, {String? action, VoidCallback? onAction}) {
  final m = ScaffoldMessenger.maybeOf(context);
  m?.hideCurrentSnackBar();
  m?.showSnackBar(SnackBar(
    content: Text(message),
    duration: action == null ? const Duration(milliseconds: 4000) : const Duration(seconds: 8),
    action: action == null || onAction == null ? null : SnackBarAction(label: action, onPressed: onAction),
    // With an action it would otherwise stay until dismissed.
    persist: false,
  ));
}

Future<bool> confirm(BuildContext context,
    {required String title, required String message, required String action, bool destructive = false}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message, style: const TextStyle(fontSize: 16)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: destructive ? FilledButton.styleFrom(backgroundColor: AppColors.stop, foregroundColor: Colors.white) : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok ?? false;
}

Future<String?> promptText(BuildContext context,
    {required String title,
    String? initial,
    String? hint,
    String action = 'OK',
    int maxLength = 40,
    bool capitals = false,
    TextInputType? keyboardType}) {
  final controller = TextEditingController(text: initial ?? '');
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        maxLength: maxLength,
        keyboardType: keyboardType,
        textCapitalization: capitals ? TextCapitalization.characters : TextCapitalization.words,
        autocorrect: false,
        style: const TextStyle(fontSize: 20),
        decoration: InputDecoration(hintText: hint),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: Text(action)),
      ],
    ),
  );
}

/// Five stars to tap: the skier's own rating of a piste. A tap on the star
/// already given takes the rating away.
class StarRating extends StatelessWidget {
  final int? stars;
  final ValueChanged<int> onRate;
  final double size;

  /// The area each star answers taps in, when it should be larger than the
  /// star (about [Sizes.tap], for gloves) without drawing the star larger.
  final Size? tapSize;
  const StarRating({super.key, required this.stars, required this.onRate, this.size = 30, this.tapSize});

  static const Color gold = Color(0xFFFFC53D);

  @override
  Widget build(BuildContext context) {
    final given = stars ?? 0;
    Widget star(bool on) => Icon(on ? Icons.star_rounded : Icons.star_outline_rounded, size: size, color: on ? gold : AppColors.textFaint);
    return Semantics(
      label: given == 0 ? 'Not rated' : 'Rated $given of 5 stars',
      container: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 1; i <= 5; i++)
            Semantics(
              button: true,
              label: i == given ? 'Remove rating' : 'Rate $i ${i == 1 ? 'star' : 'stars'}',
              excludeSemantics: true,
              child: InkResponse(
                radius: tapSize == null ? size * 0.7 : tapSize!.shortestSide / 2,
                onTap: () {
                  Haptics.tick();
                  onRate(i == given ? 0 : i);
                },
                child: tapSize == null
                    ? Padding(padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6), child: star(i <= given))
                    : SizedBox.fromSize(size: tapSize, child: Center(child: star(i <= given))),
              ),
            ),
        ],
      ),
    );
  }
}

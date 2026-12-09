import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import 'app_scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// The recording, in one line: state and speed, in the activity's colour.
/// The shell shows it above the navigation bar on every tab but Track while
/// recording, so the recording is never out of sight; a tap goes to Track.
class LiveStrip extends StatelessWidget {
  final VoidCallback onTap;
  const LiveStrip({super.key, required this.onTap});

  static const double height = 52;

  @override
  Widget build(BuildContext context) {
    final tracking = AppScope.of(context).tracking;
    return ListenableBuilder(
      listenable: tracking,
      builder: (context, _) {
        final activity = tracking.activity;
        final color = activityColor(activity);
        final speed = tracking.currentSpeed;
        return Semantics(
          container: true,
          button: true,
          label: 'Recording. ${activityText(activity)}, ${formatSpeed(speed)} $speedUnitSpoken. Back to Track',
          excludeSemantics: true,
          onTap: onTap,
          child: TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: color),
            duration: Motion.of(context),
            builder: (context, c, child) {
              final tint = c ?? color;
              return Material(
                color: Color.alphaBlend(tint.withValues(alpha: 0.13), AppColors.surfaceLow),
                shape: Border(top: BorderSide(color: tint.withValues(alpha: 0.75), width: 1.5)),
                child: child,
              );
            },
            child: InkWell(
              onTap: () {
                Haptics.tick();
                onTap();
              },
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.15,
                child: SizedBox(
                  height: height,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 16, right: 8),
                    child: Row(
                      children: [
                        const StatusDot(color: AppColors.stop, pulse: true),
                        const SizedBox(width: Space.md),
                        Icon(activityIcon(activity), color: color, size: 22),
                        const SizedBox(width: Space.sm),
                        Expanded(
                          child: Text(
                            activityLabel(activity),
                            maxLines: 1,
                            overflow: TextOverflow.fade,
                            softWrap: false,
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, letterSpacing: 1.6, color: color),
                          ),
                        ),
                        const SizedBox(width: Space.sm),
                        AnimatedNumber(value: speed, format: formatSpeed, style: AppType.readoutSm.copyWith(fontSize: 22)),
                        const SizedBox(width: 5),
                        Text(speedUnit, style: AppType.unit.copyWith(fontSize: 13)),
                        const SizedBox(width: Space.xs),
                        const Icon(Icons.chevron_right, color: AppColors.textDim, size: 24),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

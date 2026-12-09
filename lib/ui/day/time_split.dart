import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/motion_classifier.dart';
import '../design/stat.dart';
import '../design/tokens.dart';

/// Where the day's time went: skiing, on lifts and stopped, and what the
/// stopped time was: queueing for lifts, short pauses on runs, and breaks
/// (longer stops and everything else off the skis).
class TimeSplit extends StatelessWidget {
  final DayStats stats;
  const TimeSplit({super.key, required this.stats});

  @override
  Widget build(BuildContext context) {
    final s = stats;
    SplitPart part(
      String label,
      int ms,
      Color color, [
      List<SplitPart> of = const [],
    ]) => SplitPart(
      label: label,
      amount: ms.toDouble(),
      text: formatDuration(ms),
      color: color,
      of: of,
    );
    return SplitBar(
      parts: [
        part('Skiing', s.skiMs, AppColors.skiing),
        part('On lifts', s.liftMs, AppColors.lift),
        part('Stopped', s.idleMs, AppColors.textFaint, [
          part('Queues', s.queueMs, AppColors.queue),
          part('Pauses', s.pauseMs, AppColors.pause),
          part('Breaks', s.breakMs, AppColors.textFaint),
        ]),
      ],
    );
  }
}

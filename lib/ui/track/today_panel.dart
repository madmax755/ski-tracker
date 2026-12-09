
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../data/database.dart';
import '../../services/tracking_service.dart';
import '../theme.dart';
import '../widgets.dart';
import 'today_chart.dart';

/// Today's totals: the three numbers people ask each other about first, then
/// the day on a clock (every run, where the time went), then the rest.
class TodayPanel extends StatelessWidget {
  final DayAnalysis day;
  final bool recording;
  final VoidCallback onOpen;
  const TodayPanel({super.key, required this.day, required this.recording, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final s = day.stats;
    final hm = DateFormat('HH:mm');
    String at(int ms) => hm.format(DateTime.fromMillisecondsSinceEpoch(ms));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SectionHeader('TODAY', trailing: s.isEmpty ? null : '${at(s.firstTime)}–${at(s.lastTime)}'),
        if (s.isEmpty)
          SurfaceCard(
            child: EmptyState(
              compact: true,
              icon: recording ? Icons.satellite_alt : Icons.downhill_skiing,
              title: recording ? 'Nothing yet' : 'Nothing recorded yet today',
              message: recording
                  ? 'Runs, vertical and top speed build up here through the day.'
                  : 'Runs, vertical and top speed build up here once you start.',
            ),
          )
        else ...[
          StatStrip(
            flex: const [5, 7, 7],
            stats: [
              InlineStat.number(
                label: 'Runs',
                number: s.runCount.toDouble(),
                format: (v) => v.round().toString(),
                color: AppColors.skiing,
                size: StatSize.hero,
              ),
              InlineStat.number(
                  label: 'Vertical', number: s.verticalDescentM, format: formatMetres, unit: 'm', size: StatSize.hero),
              InlineStat.number(label: 'Top speed', number: s.topSpeed, format: formatSpeed, unit: speedUnit, size: StatSize.hero),
            ],
          ),
          const SizedBox(height: Space.sm),
          // The day on a clock and where the time went; opens the day in full.
          SurfaceCard(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            onTap: onOpen,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (s.runCount > 0) ...[
                  TodayChart(sessions: day.sessions, opens: true),
                  // Close under the ribbon: the bar totals what it shows.
                  const SizedBox(height: Space.sm),
                ],
                SplitBar(parts: [
                  SplitPart(label: 'Skiing', amount: s.skiMs.toDouble(), text: formatDuration(s.skiMs), color: AppColors.skiing),
                  SplitPart(label: 'On lifts', amount: s.liftMs.toDouble(), text: formatDuration(s.liftMs), color: AppColors.lift),
                  SplitPart(label: 'Stopped', amount: s.idleMs.toDouble(), text: formatDuration(s.idleMs), color: AppColors.textFaint),
                ]),
              ],
            ),
          ),
          const SizedBox(height: Space.sm),
          StatStrip(
            stats: [
              InlineStat.number(
                  label: 'Distance', number: s.skiDistanceM, format: formatDistance, unit: distanceUnit, size: StatSize.compact),
              InlineStat.number(
                  label: 'Lifts',
                  number: s.liftCount.toDouble(),
                  format: (v) => v.round().toString(),
                  color: AppColors.lift,
                  size: StatSize.compact),
              InlineStat.number(label: 'Highest', number: s.maxAltitudeM, format: formatMetres, unit: 'm', size: StatSize.compact),
            ],
          ),
        ],
      ],
    );
  }
}

/// Before the first recording of the day: how the last day out went.
class LastDayPanel extends StatelessWidget {
  final DayRow day;
  final VoidCallback onOpen;
  const LastDayPanel({super.key, required this.day, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final s = day.stats!;
    final date = dayFromKey(day.day);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SectionHeader('LAST DAY', trailing: DateFormat('EEE d MMM').format(date).toUpperCase()),
        SurfaceCard(
          onTap: onOpen,
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          semanticLabel: 'Last day, ${DateFormat('EEEE d MMMM').format(date)}: ${s.runCount} runs, '
              '${formatMetres(s.verticalDescentM)} metres vertical, top speed ${formatSpeed(s.topSpeed)} $speedUnitSpoken. '
              'Opens the day',
          child: Row(
            children: [
              Expanded(
                child: StatStrip(
                  framed: false,
                  flex: const [5, 7, 7],
                  stats: [
                    InlineStat(label: 'Runs', value: '${s.runCount}', color: AppColors.skiing),
                    InlineStat(label: 'Vertical', value: formatMetres(s.verticalDescentM), unit: 'm'),
                    InlineStat(label: 'Top speed', value: formatSpeed(s.topSpeed), unit: speedUnit),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: AppColors.textFaint),
            ],
          ),
        ),
      ],
    );
  }
}

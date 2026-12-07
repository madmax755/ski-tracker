import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/heart_zones.dart';
import '../theme.dart';
import 'day_style.dart';

/// A zone's colour: one ramp from a dusk violet (Easy) to a hot glow (Max),
/// brighter as the heart works harder. Clear of the piste colours.
Color zoneColor(HeartZone z) => switch (z) {
  HeartZone.easy => const Color(0xFF5560C8),
  HeartZone.steady => const Color(0xFF8B58D8),
  HeartZone.hard => const Color(0xFFC650C4),
  HeartZone.veryHard => const Color(0xFFFF4F8B),
  HeartZone.max => const Color(0xFFFFA48C),
};

/// Time in each heart-rate zone: one bar per zone, hardest at the top, each
/// as long as its time against the zone with the most.
class HeartZonesView extends StatelessWidget {
  final ZoneTimes zones;
  final int maxBpm;

  /// "185 bpm, estimated from age 35": where the zones come from.
  final String source;
  const HeartZonesView({super.key, required this.zones, required this.maxBpm, required this.source});

  static String _time(int ms) => ms <= 0 ? '–' : formatDuration(ms);

  @override
  Widget build(BuildContext context) {
    final longest = HeartZone.values.map(zones.of).fold(0, (a, b) => b > a ? b : a);
    final label = StringBuffer('Time in heart-rate zones: ');
    label.writeAll([
      for (final z in HeartZone.values.reversed)
        '${z.label} ${zones.of(z) <= 0 ? 'none' : formatDurationWords(zones.of(z))}',
    ], ', ');
    if (zones.restingMs > 0) label.write(', resting, below the zones, ${formatDurationWords(zones.restingMs)}');
    label.write('. From a maximum of $source.');
    final base = DefaultTextStyle.of(context).style;
    // The columns grow with the text, a little.
    final k = (MediaQuery.textScalerOf(context).scale(10) / 10).clamp(1.0, 1.3);
    final name = base.merge(AppType.caption).copyWith(fontWeight: FontWeight.w700, color: AppColors.text);
    return Semantics(
      label: label.toString(),
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('TIME IN ZONES', style: AppType.label.copyWith(fontSize: 12, letterSpacing: 1)),
          const SizedBox(height: Space.sm),
          for (final z in HeartZone.values.reversed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  SizedBox(
                    width: 84 * k,
                    child: FitLine(
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(color: zoneColor(z), shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            z.label,
                            maxLines: 1,
                            style: name.copyWith(color: zones.of(z) > 0 ? AppColors.text : AppColors.textFaint),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: Space.sm),
                  Expanded(
                    child: _Bar(share: longest == 0 ? 0 : zones.of(z) / longest, color: zoneColor(z)),
                  ),
                  const SizedBox(width: Space.sm),
                  SizedBox(
                    width: 58 * k,
                    child: FitLine(
                      child: Row(
                        children: [
                          const Spacer(),
                          Text(
                            _time(zones.of(z)),
                            style: monoStyle(
                              size: 13,
                              weight: FontWeight.w700,
                              color: zones.of(z) > 0 ? AppColors.text : AppColors.textFaint,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: Space.xs),
          // Two lines rather than one that wraps mid-phrase.
          if (zones.restingMs >= 60000)
            Text('Below the zones ${formatDuration(zones.restingMs)}',
                style: base.merge(AppType.caption).copyWith(fontSize: 12, color: AppColors.textDim)),
          Text(
            'From a maximum of $source',
            style: base.merge(AppType.caption).copyWith(fontSize: 12, color: AppColors.textFaint),
          ),
        ],
      ),
    );
  }
}

/// A rounded bar on a faint track.
class _Bar extends StatelessWidget {
  final double share;
  final Color color;
  const _Bar({required this.share, required this.color});

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 10,
    child: DecoratedBox(
      decoration: BoxDecoration(color: AppColors.surfaceHigh, borderRadius: BorderRadius.circular(5)),
      child: share <= 0
          ? null
          : Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                // A sliver at least, so a minute still shows.
                widthFactor: share.clamp(0.025, 1.0),
                heightFactor: 1,
                child: DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(5))),
              ),
            ),
    ),
  );
}

/// "1 hour 5 minutes" for a screen reader.
String formatDurationWords(int ms) {
  final min = (ms / 60000).round();
  if (min < 1) return 'under a minute';
  final h = min ~/ 60, m = min % 60;
  String unit(int n, String w) => '$n $w${n == 1 ? '' : 's'}';
  if (h == 0) return unit(m, 'minute');
  return m == 0 ? unit(h, 'hour') : '${unit(h, 'hour')} ${unit(m, 'minute')}';
}

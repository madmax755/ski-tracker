import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/lift_lines.dart';
import '../../core/lift_progress.dart';
import '../../core/motion_classifier.dart';
import '../../core/pistes.dart';
import '../theme.dart';
import '../widgets.dart';

/// Works out [LiftProgress] for the lift being ridden, once per new fix.
class LiftProgressTracker {
  PisteIndex? _index;
  LiftLines? _lines;
  TrackAnalysis? _live;
  int _count = -1, _board = -1, _boardTime = -1;

  /// How long the last known progress stands in for one that cannot be had.
  static const int holdMs = 20000;
  LiftProgress? _last;

  /// Progress up [lift], the open lift of [live], on the lift lines of
  /// [index]; [sessions] are today's recordings, for earlier rides of the
  /// same lift. Null when no mapped line is being ridden.
  LiftProgress? of(TrackAnalysis live, Segment lift, List<TrackAnalysis> sessions, PisteIndex? index) {
    if (!identical(index, _index)) {
      _index = index;
      _lines = index == null ? null : LiftLines(index.ways);
      _live = null;
    }
    final lines = _lines;
    if (lines == null || lines.isEmpty) return null;
    if (identical(live, _live) && live.points.length == _count && lift.startIndex == _board) return _last;
    final earlier = <RideFixes>[
      for (final a in sessions)
        for (final s in a.lifts)
          if (s.endTime < lift.startTime)
            (points: a.points, altitude: a.altitude, start: s.startIndex, end: s.endIndex),
    ];
    final sameRide = lift.startTime == _boardTime;
    final was = sameRide ? _last : null;
    _live = live;
    _count = live.points.length;
    _board = lift.startIndex;
    _boardTime = lift.startTime;
    LiftProgress? now;
    try {
      now = LiftProgress.of(
        lines: lines,
        pts: live.points,
        altitude: live.altitude,
        board: lift.startIndex,
        earlier: earlier,
      );
    } catch (_) {
      // The card as it is without a map.
    }
    // Lost for a moment on the same ride (a stray fix, a line the newest
    // fixes do not yet settle on): what was known stands a little longer,
    // so the card does not change its shape from one second to the next.
    final lastT = live.points.isEmpty ? 0 : live.points.last.t;
    if (now == null && was != null && lastT - was.atMs <= holdMs) return _last = was;
    return _last = now;
  }
}

/// "Top in ~3 min": how long until [at] from [nowMs]. The tilde is the
/// card's mark for an estimate, as on the vertical to climb.
String arrivalPhrase(String where, int at, int nowMs) {
  final s = (at - nowMs) / 1000;
  if (s <= 15) return 'Nearly there';
  if (s <= 50) return '$where in under a minute';
  final min = (s / 60).round();
  if (min < 60) return '$where in ~$min min';
  return '$where in ~${min ~/ 60} h ${(min % 60).toString().padLeft(2, '0')} min';
}

/// "~5 min": [arrivalPhrase] without the place, for under its name.
String arrivalShort(int at, int nowMs) {
  final s = (at - nowMs) / 1000;
  if (s <= 15) return 'Now';
  if (s <= 50) return '<1 min';
  final min = (s / 60).round();
  return min < 60 ? '~$min min' : '~${min ~/ 60} h ${(min % 60).toString().padLeft(2, '0')}';
}

/// [arrivalPhrase] as said aloud.
String _spokenArrival(String phrase) => phrase.replaceAll('~', 'about ').replaceAll(' min', ' minutes');

/// The lift being ridden, from its bottom station to its top: when the top
/// is reached, a bar along the line with the rider on it and its
/// mid-stations, then what has been climbed and what is left.
class LiftProgressView extends StatelessWidget {
  final LiftProgress progress;
  final Segment lift;

  /// The time of day the bar is drawn for (fixes may be a few seconds old).
  final int nowMs;

  /// The cabin stands and no fixes come: said as a stop, not counted down.
  final bool held;
  const LiftProgressView(
      {super.key, required this.progress, required this.lift, required this.nowMs, this.held = false});

  @override
  Widget build(BuildContext context) {
    final p = progress;
    final down = p.descends || lift.verticalGainM < -15;
    final fraction = p.fractionAt(nowMs);
    final percent = (fraction * 100).floor();
    final top = down ? 'Down' : 'Top';
    final mid = p.nextMidStationM;
    final String? headline;
    String? then;
    // With a mid-station ahead, both arrivals side by side, neither the lesser.
    (String, String)? both;
    if (p.paused || held) {
      final atStation = p.course.midStationsM.any((m) => (m - p.doneM).abs() <= 60);
      headline = atStation ? 'At the mid-station' : 'Lift stopped';
    } else if (p.midStationAt case final at?) {
      headline = arrivalPhrase('Mid-station', at, nowMs);
      if (p.arriveAt case final end?) {
        then = arrivalPhrase(top, end, nowMs);
        both = (arrivalShort(at, nowMs), arrivalShort(end, nowMs));
      }
    } else if (p.arriveAt case final end?) {
      headline = arrivalPhrase(top, end, nowMs);
    } else {
      headline = null;
    }
    final toGo = (p.lengthM - p.doneAt(nowMs)).clamp(0.0, p.lengthM);
    final vertical = p.verticalToGoM;
    final spoken = [
      '$percent percent of the way ${down ? 'down' : 'up'}',
      if (headline != null) _spokenArrival(headline),
      if (then != null) _spokenArrival(then),
    ].join(', ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          label: spoken,
          excludeSemantics: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ReadoutScale(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (both != null) ...[
                      Expanded(child: _Arrival(label: 'Mid-station', value: both.$1)),
                      const SizedBox(width: Space.md),
                      Expanded(child: _Arrival(label: top, value: both.$2)),
                    ] else
                      Expanded(
                        child: Text(
                          headline ?? '${down ? 'Down' : 'Up'} the line',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.readoutSm.copyWith(fontSize: 22, height: 1.15, letterSpacing: -0.2),
                        ),
                      ),
                    const SizedBox(width: Space.sm),
                    // The bar says it already: the figure is for reading off.
                    Text('$percent%', maxLines: 1, style: AppType.mono.copyWith(fontSize: 16)),
                  ],
                ),
              ),
              const SizedBox(height: Space.sm + 2),
              LiftBar(fraction: fraction, stations: [for (final m in p.course.midStationsM) m / p.lengthM]),
              if (both == null && (then != null || mid != null)) ...[
                const SizedBox(height: Space.xs + 2),
                Text(
                  then ?? 'Mid-station ahead',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.caption,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: Space.md),
        StatStrip(
          framed: false,
          stats: [
            InlineStat.number(
                label: down ? 'Descended' : 'Climbed', number: lift.verticalGainM.abs(), format: formatMetres, unit: 'm'),
            InlineStat.number(label: 'To go', number: toGo, format: formatDistance, unit: distanceUnit),
            if (vertical != null && (vertical < 0) == down)
              InlineStat(label: down ? 'To descend' : 'To climb', value: '~${formatMetres(vertical.abs())}', unit: 'm')
            else
              InlineStat(label: 'Time', value: formatRunTime(lift.durationMs)),
          ],
        ),
      ],
    );
  }
}

/// One arrival: where, and under it in how long.
class _Arrival extends StatelessWidget {
  final String label;
  final String value;
  const _Arrival({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(value,
              maxLines: 1, style: AppType.readoutSm.copyWith(fontSize: 22, height: 1.15, letterSpacing: -0.2)),
        ),
      ],
    );
  }
}

/// A thick bar from the bottom station to the top: done in the lift colour,
/// the rider as a dot at the front, mid-stations as notches.
class LiftBar extends StatelessWidget {
  final double fraction;

  /// Mid-stations as fractions of the line.
  final List<double> stations;
  const LiftBar({super.key, required this.fraction, this.stations = const []});

  static const double _height = 14;
  static const double _dot = 22;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _dot,
      child: LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth;
        final x = (w - _dot) * fraction.clamp(0.0, 1.0);
        return Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.centerLeft,
          children: [
            Container(
              height: _height,
              decoration: BoxDecoration(color: AppColors.surfaceHigh, borderRadius: BorderRadius.circular(_height / 2)),
            ),
            AnimatedContainer(
              duration: Motion.slow,
              curve: Motion.standard,
              width: x + _dot / 2,
              height: _height,
              decoration: BoxDecoration(color: AppColors.lift, borderRadius: BorderRadius.circular(_height / 2)),
            ),
            for (final s in stations)
              Positioned(
                left: (w - _dot) * s + _dot / 2 - 1.5,
                child: Container(
                  width: 3,
                  height: _height + 6,
                  decoration: BoxDecoration(
                    color: s <= fraction ? AppColors.surface : AppColors.textFaint,
                    borderRadius: BorderRadius.circular(1.5),
                  ),
                ),
              ),
            AnimatedPositioned(
              duration: Motion.slow,
              curve: Motion.standard,
              left: x,
              child: Container(
                width: _dot,
                height: _dot,
                decoration: BoxDecoration(
                  color: AppColors.text,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.lift, width: 4),
                ),
              ),
            ),
          ],
        );
      }),
    );
  }
}

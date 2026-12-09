
import 'package:material_ui/material_ui.dart';

import '../../core/day_profile.dart';
import '../../core/format.dart';
import '../../core/lift_progress.dart';
import '../../core/motion_classifier.dart';
import '../app_scope.dart';
import '../day/segment_cards.dart';
import '../theme.dart';
import '../widgets.dart';
import 'lift_progress_view.dart';
import 'run_vs_today.dart';

enum NowKind {
  /// Recording, but no lift or run yet.
  waiting,

  /// On a run (possibly standing still on it).
  run,

  /// Moving downhill, not yet enough for the classifier to call it a run.
  runStarting,

  /// On a confirmed lift.
  lift,

  /// Climbing like a lift, not yet confirmed.
  liftStarting,

  /// Standing still; the last thing was this run.
  lastRun,

  /// Standing still; the last thing was this lift.
  lastLift,
}

/// What the "now" card shows: the current run or lift so far, derived from
/// the live classification (its last non-idle segment) and the live activity.
class NowState {
  final NowKind kind;
  final Segment? segment;

  /// On a run but standing still.
  final bool paused;
  const NowState(this.kind, [this.segment, this.paused = false]);

  /// Standing still for longer than this, a run is "the last run".
  static const int pauseLimitMs = 5 * 60 * 1000;

  /// [nowMs] is the wall clock: standing still produces no fixes, so the
  /// length of a stop cannot be read from the track alone.
  static NowState from(TrackAnalysis live, Activity activity, int nowMs) {
    final segs = live.segments;
    Segment? last;
    for (int i = segs.length - 1; i >= 0; i--) {
      if (segs[i].type != SegmentType.idle) {
        last = segs[i];
        break;
      }
    }
    switch (activity) {
      case Activity.lift:
        // A confirmed lift reaches the newest fix; anything else is older.
        final open = last != null && last.type == SegmentType.lift && live.points.last.t - last.endTime <= live.config.liftTrailMs;
        return open ? NowState(NowKind.lift, last) : const NowState(NowKind.liftStarting);
      case Activity.skiing:
        // Everything between two lifts is one run, so a run that exists is
        // the one being skied.
        return last != null && last.type == SegmentType.run ? NowState(NowKind.run, last) : const NowState(NowKind.runStarting);
      case Activity.idle:
        if (last == null) return const NowState(NowKind.waiting);
        if (last.type == SegmentType.lift) return NowState(NowKind.lastLift, last);
        final stoppedMs = nowMs - last.endTime;
        return stoppedMs < pauseLimitMs ? NowState(NowKind.run, last, true) : NowState(NowKind.lastRun, last);
    }
  }
}

/// The run to show in full: the last one finished, once the skier is on a
/// lift or standing after it. Null while a run is being skied.
Segment? lastRunOf(TrackAnalysis live, NowState now) {
  switch (now.kind) {
    case NowKind.lift || NowKind.liftStarting || NowKind.lastLift || NowKind.lastRun:
      break;
    default:
      return null;
  }
  for (int i = live.segments.length - 1; i >= 0; i--) {
    final s = live.segments[i];
    if (s.type == SegmentType.run && s.endIndex > s.startIndex) return s;
  }
  return null;
}

/// The run just skied, as the Day screen will show it: numbers, the speed and
/// altitude along it, and the skier's own rating of the piste.
class LastRunCard extends StatefulWidget {
  final TrackAnalysis analysis;
  final Segment run;
  final int number;

  /// Today's runs, to say where this one stands.
  final List<Segment> today;
  const LastRunCard({super.key, required this.analysis, required this.run, required this.number, required this.today});

  @override
  State<LastRunCard> createState() => LastRunCardState();
}

class LastRunCardState extends State<LastRunCard> with AppState<LastRunCard> {
  final ValueNotifier<int?> _scrub = ValueNotifier(null);
  SegmentProfile? _profile;
  int _profileStart = -1, _profileEnd = -1;

  @override
  void dispose() {
    _scrub.dispose();
    super.dispose();
  }

  SegmentProfile _profileOf(Segment run) {
    final p = _profile;
    // The live analysis is redone as fixes arrive; the run itself stays put.
    if (p != null && identical(p.analysis, widget.analysis) && _profileStart == run.startIndex && _profileEnd == run.endIndex) {
      return p;
    }
    _profileStart = run.startIndex;
    _profileEnd = run.endIndex;
    _scrub.value = null;
    return _profile = SegmentProfile.of(widget.analysis, run);
  }

  @override
  Widget build(BuildContext context) {
    final run = widget.run;
    final name = run.name;
    final named = name != null && name.isNotEmpty;
    final mid = widget.analysis.points[(run.startIndex + run.endIndex) ~/ 2];
    final ratings = app.ratings;
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ReadoutScale(
            child: Row(
              children: [
                Container(width: 3, height: 14, color: AppColors.skiing),
                const SizedBox(width: Space.sm),
                Expanded(
                  child: Text('LAST RUN',
                      maxLines: 1,
                      style: AppType.overline.copyWith(fontSize: 13, letterSpacing: 1.8, color: AppColors.skiing)),
                ),
                if (widget.number > 0)
                  Text('RUN ${widget.number}', maxLines: 1, style: AppType.monoLabel.copyWith(letterSpacing: 1.5)),
              ],
            ),
          ),
          if (named) ...[
            const SizedBox(height: Space.sm),
            Row(
              children: [
                if (difficultyName(run.difficulty).isNotEmpty) ...[
                  DifficultyDot(run.difficulty),
                  const SizedBox(width: Space.sm),
                ],
                Expanded(child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.heading)),
              ],
            ),
          ],
          const SizedBox(height: Space.sm + 2),
          // The same three numbers as while it was skied, in the same place.
          RunHeadline(run),
          if (widget.today.length > 1) ...[
            const SizedBox(height: Space.md),
            const Hairline(),
            const SizedBox(height: Space.md),
            RunVsToday(run: run, runs: widget.today),
          ],
          const SizedBox(height: Space.md),
          RunDetail(
            run: run,
            profile: _profileOf(run),
            scrub: _scrub,
            flatStart: 0,
            padding: EdgeInsets.zero,
          ),
          if (named) ...[
            const SizedBox(height: Space.sm),
            const Hairline(),
            ListenableBuilder(
              listenable: ratings,
              builder: (context, _) => Row(
                children: [
                  Expanded(child: Text('How was it?', style: AppType.caption)),
                  StarRating(
                    stars: ratings.starsFor(name, mid.lat, mid.lon),
                    onRate: (s) => ratings.rate(name, mid.lat, mid.lon, s),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A run's three numbers, the same while it is skied and once it is done:
/// vertical, moving time, top speed.
class RunHeadline extends StatelessWidget {
  final Segment run;
  const RunHeadline(this.run, {super.key});

  @override
  Widget build(BuildContext context) => StatStrip(
        framed: false,
        stats: [
          InlineStat.number(label: 'Vertical', number: run.verticalDropM, format: formatMetres, unit: 'm'),
          InlineStat(label: 'Time', value: formatRunTime(run.movingMs)),
          InlineStat.number(label: 'Top speed', number: run.maxSpeed, format: formatSpeed, unit: speedUnit),
        ],
      );
}

/// The current run or lift so far.
class NowCard extends StatelessWidget {
  final NowState now;
  final DayStats today;

  /// How far up the mapped lift being ridden; null on an unmapped lift.
  final LiftProgress? progress;
  final int nowMs;

  /// Standing on the line with no fixes coming: see [_TrackScreenState._heldOnLift].
  final bool held;
  const NowCard({super.key, required this.now, required this.today, this.progress, this.nowMs = 0, this.held = false});

  @override
  Widget build(BuildContext context) {
    final seg = now.segment;
    final isLift = now.kind == NowKind.lift || now.kind == NowKind.liftStarting || now.kind == NowKind.lastLift;
    final color = now.kind == NowKind.waiting ? AppColors.idle : (isLift ? AppColors.lift : AppColors.skiing);
    final String title = switch (now.kind) {
      NowKind.waiting => 'WAITING FOR THE FIRST LIFT OR RUN',
      NowKind.run || NowKind.runStarting => 'THIS RUN',
      NowKind.lift || NowKind.liftStarting => 'THIS LIFT',
      NowKind.lastRun => 'LAST RUN',
      NowKind.lastLift => 'LAST LIFT',
    };
    final String? number = switch (now.kind) {
      NowKind.run || NowKind.lastRun when today.runCount > 0 => 'RUN ${today.runCount}',
      NowKind.lift || NowKind.lastLift when today.liftCount > 0 => 'LIFT ${today.liftCount}',
      _ => null,
    };
    final name = progress?.name ?? seg?.name;
    final Widget body;
    if (seg == null) {
      body = Text(
        switch (now.kind) {
          NowKind.runStarting => 'Just set off. Vertical, time and top speed appear after the first 30 m of descent.',
          NowKind.liftStarting => 'Looks like a lift. Its numbers appear once it is confirmed, in under a minute.',
          _ => 'Ride a lift or ski a run and it shows up here as it happens.',
        },
        style: AppType.caption,
      );
    } else if (seg.type == SegmentType.lift && progress != null) {
      body = LiftProgressView(progress: progress!, lift: seg, nowMs: nowMs, held: held);
    } else if (seg.type == SegmentType.lift) {
      final down = seg.verticalGainM < 0;
      body = StatStrip(
        framed: false,
        stats: [
          InlineStat.number(
              label: down ? 'Descent' : 'Climb', number: seg.verticalGainM.abs(), format: formatMetres, unit: 'm'),
          InlineStat(label: 'Time', value: formatRunTime(seg.durationMs)),
          InlineStat.number(label: 'Distance', number: seg.distanceM, format: formatDistance, unit: distanceUnit),
        ],
      );
    } else {
      body = RunHeadline(seg);
    }
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: SwapFade(
        alignment: Alignment.topLeft,
        child: Column(
          // One identity per run or lift, so a new one fades in.
          key: ValueKey('${now.kind.name}-${seg?.startTime}'),
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ReadoutScale(
              child: Row(
                children: [
                  Container(width: 3, height: 14, color: color),
                  const SizedBox(width: Space.sm),
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.overline.copyWith(fontSize: 13, letterSpacing: 1.8, color: color)),
                        ),
                        if (now.paused) ...[
                          const SizedBox(width: Space.sm),
                          const Pill(label: 'STOPPED', icon: Icons.pause),
                        ],
                      ],
                    ),
                  ),
                  if (number != null) ...[
                    const SizedBox(width: Space.sm),
                    Text(number, maxLines: 1, style: AppType.monoLabel.copyWith(letterSpacing: 1.5)),
                  ],
                ],
              ),
            ),
            if (seg != null && name != null && name.isNotEmpty) ...[
              const SizedBox(height: Space.sm),
              Row(
                children: [
                  if (seg.type == SegmentType.run && difficultyName(seg.difficulty).isNotEmpty) ...[
                    Semantics(
                      label: '${difficultyName(seg.difficulty)} piste',
                      child: DifficultyDot(seg.difficulty),
                    ),
                    const SizedBox(width: Space.sm),
                  ],
                  Expanded(child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.heading)),
                ],
              ),
            ],
            const SizedBox(height: Space.sm + 2),
            body,
          ],
        ),
      ),
    );
  }
}

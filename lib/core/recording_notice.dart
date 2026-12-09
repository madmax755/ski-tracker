/// What the ongoing notification says while recording (pure Dart): on top
/// what is happening now, below it the day so far.
library;

import 'format.dart';
import 'lift_progress.dart';
import 'motion_classifier.dart';

/// "~4 min" until [at]; "<1 min" when nearly there.
String _in(int at, int nowMs) {
  final s = (at - nowMs) / 1000;
  if (s <= 50) return '<1 min';
  final min = (s / 60).round();
  return min < 60 ? '~$min min' : '~${min ~/ 60} h ${(min % 60).toString().padLeft(2, '0')}';
}

/// The day in a line: "6 runs · 4,210 m · top 58.6 mph".
String _day(DayStats day) {
  final r = day.runCount == 1 ? '1 run' : '${day.runCount} runs';
  final top = day.runCount > 0 && day.topSpeed > 0 ? ' · top ${formatSpeed(day.topSpeed)} $speedUnit' : '';
  return '$r · ${formatMetres(day.verticalDescentM)} m$top';
}

/// The notification's title and text.
///
/// * On a mapped lift: its name and when the top is reached (and the next
///   mid-station before it), or that it has stopped.
/// * Skiing: which run of the day this is.
/// * Standing after a run: that run's drop, time and top speed.
///
/// [lift] is the progress up the lift being ridden as last worked out (its
/// arrival times are clock times, so it stays good between analyses);
/// [lastRun] the newest finished run of this recording; [runNumber] which
/// run of the day is being skied.
({String title, String text}) recordingNotice({
  required DayStats day,
  required Activity activity,
  required int nowMs,
  LiftProgress? lift,
  Segment? lastRun,
  int? runNumber,
  String appName = 'Fall Line',
}) {
  final text = _day(day);
  String? title;
  switch (activity) {
    case Activity.lift:
      if (lift == null) {
        title = 'On a lift';
      } else {
        final name = lift.name ?? 'Lift';
        final top = lift.arriveAt, mid = lift.midStationAt;
        if (lift.paused || top == null) {
          title = '$name · ${lift.paused ? 'stopped' : 'on the way up'}';
        } else if (top <= nowMs + 15000) {
          title = '$name · at the top';
        } else if (mid != null && mid > nowMs + 15000) {
          title = '$name · mid ${_in(mid, nowMs)} · top ${_in(top, nowMs)}';
        } else {
          title = '$name · top in ${_in(top, nowMs)}';
        }
        if (lift.descends) title = title.replaceAll('top', 'bottom').replaceAll('on the way up', 'on the way down');
      }
    case Activity.skiing:
      title = runNumber == null ? 'Skiing' : 'Skiing · run $runNumber';
    case Activity.idle:
      if (lastRun != null) {
        final name = lastRun.name == null || lastRun.name!.isEmpty ? 'Last run' : lastRun.name!;
        title = '$name · ${formatMetres(lastRun.verticalDropM)} m · ${formatRunTime(lastRun.movingMs)}'
            ' · ${formatSpeed(lastRun.maxSpeed)} $speedUnit';
      }
  }
  return title == null ? (title: appName, text: 'Recording · $text') : (title: title, text: text);
}

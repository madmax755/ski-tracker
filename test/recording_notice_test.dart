import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/format.dart' as format;
import 'package:skitracker/core/lift_lines.dart';
import 'package:skitracker/core/lift_progress.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/recording_notice.dart';

import 'support/piste_fixture.dart';

void main() {
  const day = DayStats(runCount: 6, verticalDescentM: 4210, topSpeed: 26.2);
  final lifts = LiftLines(fixtureWays()).ways;
  final way = lifts.firstWhere((w) => w.name.isNotEmpty);
  final course = LiftCourse.build(way, 1, [way]);
  const now = 1000000;

  LiftProgress up({double done = 100, double? speed = 5, bool paused = false}) =>
      LiftProgress(course: course, doneM: done, atMs: now, speed: speed, paused: paused, climbedM: 40);

  tearDown(() => format.useMiles = false);

  test('on a lift: its name and when the top is reached', () {
    final p = up();
    final n = recordingNotice(day: day, activity: Activity.lift, nowMs: now, lift: p);
    final min = ((course.lengthM - 100) / 5 / 60).round();
    expect(n.title, min < 1 ? '${way.name} · top in <1 min' : '${way.name} · top in ~$min min');
    expect(n.text, '6 runs · 4,210 m · top 94.3 km/h');
    // The same progress a little later: less time left, nothing worked out anew.
    final later = recordingNotice(day: day, activity: Activity.lift, nowMs: p.arriveAt! - 5000, lift: p);
    expect(later.title, '${way.name} · at the top');
  });

  test('a lift that stands, a lift off the map', () {
    expect(recordingNotice(day: day, activity: Activity.lift, nowMs: now, lift: up(paused: true)).title, '${way.name} · stopped');
    expect(recordingNotice(day: day, activity: Activity.lift, nowMs: now, lift: up(speed: null)).title, '${way.name} · on the way up');
    expect(recordingNotice(day: day, activity: Activity.lift, nowMs: now).title, 'On a lift');
  });

  test('skiing, and standing after a run, in the units the app is set to', () {
    expect(recordingNotice(day: day, activity: Activity.skiing, nowMs: now, runNumber: 7).title, 'Skiing · run 7');
    final run = Segment(
        type: SegmentType.run, startIndex: 0, endIndex: 9, startTime: 0, endTime: 400000, verticalDropM: 1068, movingMs: 391000, maxSpeed: 26.2);
    format.useMiles = true;
    final n = recordingNotice(day: day, activity: Activity.idle, nowMs: now, lastRun: run);
    expect(n.title, 'Last run · 1,068 m · 6:31 · 58.6 mph');
    expect(n.text, '6 runs · 4,210 m · top 58.6 mph');
  });

  test('nothing to say yet: the app\'s name and that it records', () {
    final n = recordingNotice(day: DayStats.empty, activity: Activity.idle, nowMs: now);
    expect(n.title, 'Fall Line');
    expect(n.text, 'Recording · 0 runs · 0 m');
  });
}

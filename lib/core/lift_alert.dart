import 'lift_lines.dart';
import 'lift_progress.dart';
import 'motion_classifier.dart';

/// A warning that the lift being ridden is nearly at the station ridden to:
/// time to put the gloves back on.
enum LiftAlert {
  /// About a minute to go.
  minute,

  /// About half a minute to go.
  halfMinute,
}

/// Which of the warnings the rider wants: how early to be told.
enum LiftAlertTiming {
  /// Half a minute before the top only.
  halfMinute,

  /// A minute before the top only.
  minute,

  /// Both, as they come.
  both;

  bool gives(LiftAlert alert) => switch (this) {
        LiftAlertTiming.halfMinute => alert == LiftAlert.halfMinute,
        LiftAlertTiming.minute => alert == LiftAlert.minute,
        LiftAlertTiming.both => true,
      };

  /// As stored; anything else reads as half a minute.
  static LiftAlertTiming named(String? name) =>
      LiftAlertTiming.values.firstWhere((t) => t.name == name, orElse: () => LiftAlertTiming.halfMinute);
}

/// A [LiftAlert] that has come due, and the ride it is for.
typedef LiftAlertDue = ({LiftAlert alert, LiftProgress progress});

/// Watches a recording for the top of the lift being ridden coming up. Each
/// warning is given once a ride; one whose moment has already passed when
/// the ride's arrival first becomes known is left out, not given late.
class LiftAlertWatch {
  static const int minuteMs = 60000;
  static const int halfMinuteMs = 30000;

  /// First known with this little to go, a warning has been missed.
  static const int minuteMissedMs = 45000;
  static const int halfMinuteMissedMs = 15000;

  TrackAnalysis? _seen;
  int _count = -1;
  LiftProgress? _progress;

  // The ride the warnings below were given on.
  int _boardTime = -1;
  String _course = '';
  double _doneM = 0;
  bool _minute = false, _halfMinute = false;

  /// The lift [a] is on at its newest fix, or null: a confirmed lift that
  /// reaches the newest fixes.
  static Segment? ridden(TrackAnalysis a) {
    if (a.points.isEmpty || a.segments.isEmpty) return null;
    final seg = a.segments.last;
    final open = seg.type == SegmentType.lift && a.points.last.t - seg.endTime <= a.config.liftTrailMs;
    return open ? seg : null;
  }

  /// How far up its lift the recording was at the last [check]; null off a
  /// mapped lift.
  LiftProgress? get progress => _progress;

  /// The warning that has come due at [nowMs], if any. [a] is the recording
  /// as classified with [lines]; [nowMs] is on the clock of its fixes (the
  /// newest fix's time plus how long ago it came in), so the warnings come on
  /// time between fixes and through a short hole in them.
  LiftAlertDue? check(TrackAnalysis a, LiftLines lines, int nowMs) {
    final lift = ridden(a);
    if (lift == null || lines.isEmpty) {
      _seen = a;
      _count = a.points.length;
      _progress = null;
      return null;
    }
    if (!identical(a, _seen) || a.points.length != _count) {
      _seen = a;
      _count = a.points.length;
      final was = _progress;
      LiftProgress? now;
      try {
        now = LiftProgress.of(lines: lines, pts: a.points, altitude: a.altitude, board: lift.startIndex);
      } catch (_) {
        // No warning is better than a recording disturbed.
      }
      // Lost for a moment (a stray fix): what was known stands a little.
      final lastT = a.points.last.t;
      final held = now == null && was != null && lift.startTime == _boardTime && lastT - was.atMs <= 20000;
      _progress = held ? was : now;
    }
    final p = _progress;
    if (p == null) return null;

    // Another ride: its own warnings. The classifier may move the start of
    // the ride under way a little, which is no new ride while it carries on
    // up the same line.
    final course = p.course.sections.map((w) => w.id).join('+');
    if (lift.startTime != _boardTime) {
      if (course != _course || p.doneM < _doneM - 50) _minute = _halfMinute = false;
      _boardTime = lift.startTime;
    }
    _course = course;
    _doneM = p.doneM;

    final at = p.arriveAt;
    // Stopped, speed not known yet, or no fix for too long to say.
    if (at == null || nowMs - p.atMs > LiftProgress.maxCarryMs) return null;
    final left = at - nowMs;
    if (left <= halfMinuteMs) {
      final due = !_halfMinute && left > halfMinuteMissedMs;
      _minute = _halfMinute = true;
      return due ? (alert: LiftAlert.halfMinute, progress: p) : null;
    }
    if (left <= minuteMs) {
      final due = !_minute && left > minuteMissedMs;
      _minute = true;
      return due ? (alert: LiftAlert.minute, progress: p) : null;
    }
    return null;
  }
}

/// "1 minute to the top": what a warning says. A lift ridden down arrives at
/// the bottom.
String liftAlertTitle(LiftAlert alert, {bool descends = false}) {
  final where = descends ? 'the bottom' : 'the top';
  return switch (alert) {
    LiftAlert.minute => '1 minute to $where',
    LiftAlert.halfMinute => '30 seconds to $where',
  };
}

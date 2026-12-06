/// Reads the diagnostics log for signs that the phone cut into a recent
/// recording, so the checklist can say "yesterday's recording was interrupted
/// 3 times". Read-only, bounded, and never in the recorder's way: one small
/// query from the UI side (the database is in WAL mode, so a reader does not
/// hold up the writer), with a time limit, and every failure means "nothing
/// to report".
library;

import 'dart:async';

import 'package:intl/intl.dart';

import '../../core/format.dart';
import '../../data/database.dart';
import '../../services/diagnostics.dart';

/// What the log says about the most recent day that was recorded.
class RecordingInterruptions {
  /// The day, as a yyyymmdd key in phone time.
  final int day;

  /// Times the recorder had to be started again in the middle of a recording
  /// (the phone had closed it).
  final int restarts;

  /// Long holes in the track during which the recorder was barely running
  /// (the phone had frozen it).
  final int freezes;

  const RecordingInterruptions({required this.day, required this.restarts, required this.freezes});

  int get count => restarts + freezes;

  /// "Yesterday's recording was interrupted 3 times".
  String title(DateTime now) {
    final times = count == 1 ? 'once' : '$count times';
    return '${_whose(now)} recording was interrupted $times';
  }

  /// What happened, and what to do about it.
  String message({required bool android}) {
    final what = [
      if (restarts > 0) 'closed the recorder ${_times(restarts)}',
      if (freezes > 0) 'paused it ${_times(freezes)}',
    ].join(' and ');
    final phone = android ? 'Android' : 'The phone';
    return '$phone $what while it was recording. Nothing recorded was lost, but there will be gaps in the track. '
        'The settings below are the usual cause.';
  }

  static String _times(int n) => n == 1 ? 'once' : '$n times';

  String _whose(DateTime now) {
    final today = dayKey(now);
    if (day == today) return "Today's";
    if (day == dayKey(now.subtract(const Duration(days: 1)))) return "Yesterday's";
    final date = dayFromKey(day);
    if (now.difference(date).inDays < 7) return "${DateFormat('EEEE').format(date)}'s";
    return 'Your ${DateFormat('d MMM').format(date)}';
  }
}

/// A hole in the track counts as a freeze when it is at least this long …
const Duration interruptionMinGap = Duration(minutes: 3);

/// … and the recorder ran for less than this share of it.
const double interruptionMaxRunShare = 0.5;

/// How far back the log is read.
const Duration interruptionLookback = Duration(days: 14);

final RegExp _gapPattern = RegExp(r'^No stored fix for (.+?), moved');
final RegExp _ranPattern = RegExp(r'recorder ran about (.+?) of it');

/// Milliseconds in a span written by `formatSpan` ("45 s", "4 min 12 s",
/// "1 h 03 min"); null if [text] is not one.
int? parseSpan(String text) {
  final m = RegExp(r'^(?:(\d+) h)? ?(?:(\d+) min)? ?(?:(\d+) s)?$').firstMatch(text.trim());
  if (m == null || (m.group(1) == null && m.group(2) == null && m.group(3) == null)) return null;
  int part(int i) => int.parse(m.group(i) ?? '0');
  return ((part(1) * 60 + part(2)) * 60 + part(3)) * 1000;
}

/// Whether a `gap` line of the log describes the recorder being frozen: a
/// long hole during which it ran for only a fraction of the time. A hole
/// caused by a restart is not counted here (the restart itself is), nor is
/// one where the recorder was running and simply had no usable GPS (indoors,
/// a tunnel, standing still).
bool isFreeze(String gapMessage) {
  if (gapMessage.contains('restarted in between')) return false;
  final gap = parseSpan(_gapPattern.firstMatch(gapMessage)?.group(1) ?? '');
  final ran = parseSpan(_ranPattern.firstMatch(gapMessage)?.group(1) ?? '');
  if (gap == null || ran == null) return false;
  return gap >= interruptionMinGap.inMilliseconds && ran < gap * interruptionMaxRunShare;
}

/// Interruptions on the most recent day with a recording in [events] (oldest
/// first, as `AppDatabase.events` returns them). Null when that day went
/// without any, or nothing was recorded in the period.
RecordingInterruptions? summariseInterruptions(List<EventRow> events) {
  int? lastDay;
  for (final e in events) {
    if (e.kind == DiagKind.recStart || e.kind == DiagKind.recResume) {
      lastDay = dayKey(DateTime.fromMillisecondsSinceEpoch(e.t));
    }
  }
  if (lastDay == null) return null;
  int restarts = 0, freezes = 0;
  for (final e in events) {
    if (dayKey(DateTime.fromMillisecondsSinceEpoch(e.t)) != lastDay) continue;
    // Every time a recording that was already open is started again, the
    // recorder had died in between: Android destroyed the service, or the
    // whole app was closed.
    if (e.kind == DiagKind.recResume) restarts++;
    if (e.kind == DiagKind.gap && isFreeze(e.message)) freezes++;
  }
  if (restarts + freezes == 0) return null;
  return RecordingInterruptions(day: lastDay, restarts: restarts, freezes: freezes);
}

/// Read the recent log and summarise it. Null when there is nothing to say,
/// and also when the log cannot be read in time: this is a nicety.
Future<RecordingInterruptions?> loadRecentInterruptions(AppDatabase db, {DateTime? now}) async {
  try {
    final since = (now ?? DateTime.now()).subtract(interruptionLookback).millisecondsSinceEpoch;
    final rows = await db.db.rawQuery(
      'SELECT t, src, kind, msg FROM events WHERE t >= ? AND kind IN (?, ?, ?) ORDER BY id',
      [since, DiagKind.recStart, DiagKind.recResume, DiagKind.gap],
    ).timeout(const Duration(seconds: 2));
    return summariseInterruptions([
      for (final r in rows) EventRow(r['t'] as int, r['src'] as String, r['kind'] as String, r['msg'] as String),
    ]);
  } catch (_) {
    return null;
  }
}

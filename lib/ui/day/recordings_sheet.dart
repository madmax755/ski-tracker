import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day_import.dart';
import '../../core/format.dart';
import '../../core/motion_classifier.dart';
import '../../data/database.dart';
import '../../services/app.dart';
import '../theme.dart';
import '../widgets.dart';

/// The recordings (each START to STOP) that make up [day], with a way to
/// delete one: the accidental two minutes in the car park, the drive home.
/// A deleted one stays listed with Undo while the sheet is open, and can be
/// restored from Recently deleted after that. True when anything changed.
///
/// [recordingNow]: today is being recorded, and nothing of it can be deleted
/// until that is stopped.
Future<bool> showRecordingsSheet(BuildContext context,
    {required int day, required List<TrackAnalysis> sessions, bool recordingNow = false}) async {
  bool changed = false;
  await showAppSheet<void>(
    context,
    title: 'Recordings',
    subtitle: recordingNow
        ? 'Each start to stop of this day. Stop recording to delete one.'
        : 'Each start to stop of this day. A deleted one can be restored for '
            '${AppDatabase.keepDeleted.inDays} days from Recently deleted in History.',
    builder: (_) => _Recordings(day: day, sessions: sessions, locked: recordingNow, onChanged: () => changed = true),
  );
  return changed;
}

String _clock(int ms) => DateFormat('HH:mm').format(DateTime.fromMillisecondsSinceEpoch(ms));

class _Recordings extends StatefulWidget {
  final int day;
  final List<TrackAnalysis> sessions;
  final bool locked;
  final VoidCallback onChanged;
  const _Recordings({required this.day, required this.sessions, required this.locked, required this.onChanged});

  @override
  State<_Recordings> createState() => _RecordingsState();
}

class _RecordingsState extends State<_Recordings> {
  List<StoredSpan>? _spans;

  /// Deleted while this sheet is open, by recording: what it was and the
  /// deletion that Undo restores.
  final Map<int, ({StoredSpan span, int deletion})> _deleted = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final spans = await App.instance.db.recordingSpans(widget.day);
    if (!mounted) return;
    setState(() => _spans = spans);
  }

  /// What the classifier made of [span], when the day's analysis has it.
  TrackAnalysis? _analysisOf(StoredSpan span) {
    for (final a in widget.sessions) {
      if (a.points.isEmpty) continue;
      final t = a.points.first.t;
      if (t >= span.firstTime && t <= span.lastTime) return a;
    }
    return null;
  }

  String _what(StoredSpan span) {
    final a = _analysisOf(span);
    final runs = a?.runs.length ?? 0;
    final lifts = a?.lifts.length ?? 0;
    return [
      formatDuration(span.lastTime - span.firstTime),
      if (runs > 0) '$runs ${runs == 1 ? 'run' : 'runs'}',
      if (lifts > 0) '$lifts ${lifts == 1 ? 'lift' : 'lifts'}',
      if (a != null && a.stats.skiDistanceM >= 100) '${formatDistance(a.stats.skiDistanceM)} $distanceUnit',
      if (runs == 0 && lifts == 0) 'no runs or lifts',
    ].join(' · ');
  }

  Future<void> _delete(StoredSpan span) async {
    final spans = _spans ?? const [];
    final last = spans.length == 1;
    final range = '${_clock(span.firstTime)} to ${_clock(span.lastTime)}';
    final ok = await confirm(
      context,
      title: 'Delete this recording?',
      message: 'The recording from $range and its ${span.pointCount} GPS points will be removed. '
          '${last ? 'It is the only one of this day, so the day goes with it. ' : ''}'
          'You can undo this, or restore it from Recently deleted in History for ${AppDatabase.keepDeleted.inDays} days.',
      action: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted || _busy) return;
    _busy = true;
    try {
      final deletion = await App.instance.db.deleteSession(span.sessionId);
      if (!mounted) return;
      if (deletion == null) {
        showSnack(context, 'That recording is still running. Stop it first.');
        return;
      }
      _deleted[span.sessionId] = (span: span, deletion: deletion);
      unawaited(App.instance.account.daysChanged());
      widget.onChanged();
      await _load();
    } finally {
      _busy = false;
    }
  }

  Future<void> _undo(int sessionId) async {
    final d = _deleted[sessionId];
    if (d == null || _busy) return;
    _busy = true;
    try {
      await App.instance.db.restoreDeleted(d.deletion);
      if (!mounted) return;
      _deleted.remove(sessionId);
      unawaited(App.instance.account.daysChanged());
      widget.onChanged();
      await _load();
    } finally {
      _busy = false;
    }
  }

  Widget _deletedRow(StoredSpan span) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.sm),
        child: Row(
          children: [
            const Icon(Icons.timeline, size: Sizes.icon, color: AppColors.textFaint),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_clock(span.firstTime)} – ${_clock(span.lastTime)}',
                    style: AppType.heading.copyWith(
                        fontSize: 17,
                        fontFeatures: AppType.tabular,
                        color: AppColors.textFaint,
                        decoration: TextDecoration.lineThrough),
                  ),
                  const SizedBox(height: 2),
                  const Text('Deleted', style: AppType.caption),
                ],
              ),
            ),
            TextButton.icon(
              onPressed: () => _undo(span.sessionId),
              icon: const Icon(Icons.undo),
              label: const Text('Undo'),
            ),
          ],
        ),
      );

  Widget _liveRow(StoredSpan span) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.sm),
        child: Row(
          children: [
            Icon(span.active ? Icons.fiber_manual_record : Icons.timeline,
                size: Sizes.icon, color: span.active ? AppColors.stop : AppColors.textDim),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_clock(span.firstTime)} – ${span.active ? 'now' : _clock(span.lastTime)}',
                    style: AppType.heading.copyWith(fontSize: 17, fontFeatures: AppType.tabular),
                  ),
                  const SizedBox(height: 2),
                  Text(span.active ? 'Recording now · ${_what(span)}' : _what(span), style: AppType.caption),
                ],
              ),
            ),
            IconButton(
              tooltip: span.active || widget.locked
                  ? 'Stop recording before deleting it'
                  : 'Delete the recording from ${_clock(span.firstTime)}',
              icon: const Icon(Icons.delete_outline),
              color: AppColors.stop,
              onPressed: span.active || widget.locked ? null : () => _delete(span),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final live = _spans;
    // What is stored, and what was deleted here, in the order they were recorded.
    final spans = live == null
        ? null
        : ([...live, for (final d in _deleted.values) d.span]..sort((a, b) => a.firstTime.compareTo(b.firstTime)));
    return Container(
      child: spans == null
          ? const Padding(padding: EdgeInsets.all(Space.xl), child: Center(child: CircularProgressIndicator()))
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, span) in spans.indexed) ...[
                  if (i > 0) const Hairline(),
                  _deleted.containsKey(span.sessionId) ? _deletedRow(span) : _liveRow(span),
                ],
              ],
            ),
    );
  }
}

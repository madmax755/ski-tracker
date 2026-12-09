import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../data/database.dart';
import '../../services/app.dart';
import '../theme.dart';
import '../widgets.dart';

/// Days and recordings deleted in the last [AppDatabase.keepDeleted], each
/// of which can be put back as it was.
class RecentlyDeletedScreen extends StatefulWidget {
  const RecentlyDeletedScreen({super.key});

  @override
  State<RecentlyDeletedScreen> createState() => _RecentlyDeletedScreenState();
}

class _RecentlyDeletedScreenState extends State<RecentlyDeletedScreen> {
  List<DeletedRow>? _rows;
  String? _error;
  int? _restoring;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await App.instance.db.listDeleted();
      if (mounted) setState(() => _rows = rows);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  static String _clock(int ms) => DateFormat('HH:mm').format(DateTime.fromMillisecondsSinceEpoch(ms));

  static String _title(DeletedRow r) => DateFormat('EEE d MMM yyyy').format(dayFromKey(r.day));

  static String _what(DeletedRow r) =>
      r.wholeDay ? 'Whole day' : 'Recording ${_clock(r.firstTime)} – ${_clock(r.lastTime)}';

  static String _left(DeletedRow r, int now) {
    final days = ((r.expiresAt - now) / Duration.millisecondsPerDay).ceil();
    return days <= 1 ? 'kept until tomorrow' : 'kept $days more days';
  }

  Future<void> _restore(DeletedRow r) async {
    final app = App.instance;
    final tracking = app.tracking;
    // Today's analysis is being built fix by fix; it cannot take old points
    // in the middle of that.
    final today = tracking.today;
    if (tracking.isRecording && (r.day == today || dayKey(DateTime.fromMillisecondsSinceEpoch(r.lastTime)) == today)) {
      showSnack(context, 'Stop recording to restore something from today.');
      return;
    }
    setState(() => _restoring = r.id);
    try {
      final days = await app.db.restoreDeleted(r.id);
      unawaited(app.account.daysChanged());
      await tracking.reloadToday();
      app.historyChanged.value++;
      if (!mounted) return;
      showSnack(context, days.isEmpty ? 'That was already restored.' : 'Restored ${_title(r)} to History.');
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, 'Could not restore: $e');
    } finally {
      if (mounted) setState(() => _restoring = null);
    }
  }

  Future<void> _forget(DeletedRow r) async {
    final ok = await confirm(context,
        title: 'Delete for good?',
        message: '${_what(r)} of ${_title(r)} and its ${r.pointCount} GPS points will be removed from this phone now. '
            'This cannot be undone.',
        action: 'Delete',
        destructive: true);
    if (!ok || !mounted) return;
    try {
      // A backed-up day is deleted from the account too: remembered first.
      await App.instance.account.noteDeletions();
      await App.instance.db.forgetDeleted(r.id);
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, 'Could not delete: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final now = DateTime.now().millisecondsSinceEpoch;
    return Scaffold(
      appBar: AppBar(title: const Text('Recently deleted')),
      body: rows == null
          ? (_error == null
              ? const Center(child: CircularProgressIndicator())
              : EmptyState(
                  icon: Icons.error_outline,
                  color: AppColors.stop,
                  title: 'Could not read what was deleted',
                  message: _error,
                ))
          : rows.isEmpty
              ? EmptyState(
                  icon: Icons.delete_outline,
                  title: 'Nothing deleted',
                  message: 'Days and recordings you delete are kept here for '
                      '${AppDatabase.keepDeleted.inDays} days, so they can be put back.',
                )
              : ListView(
                  padding: Space.screen,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.lg, left: Space.xs, right: Space.xs),
                      child: Text(
                        'Kept on this phone for ${AppDatabase.keepDeleted.inDays} days after they were deleted, '
                        'then removed for good.',
                        style: AppType.caption,
                      ),
                    ),
                    for (final r in rows)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Space.md),
                        child: SurfaceCard(
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(_title(r), style: AppType.heading),
                                    const SizedBox(height: 2),
                                    Text(_what(r), style: AppType.body),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${r.pointCount} GPS points · deleted ${formatAgo(now - r.deletedAt)}'
                                      ' · ${_left(r, now)}',
                                      style: AppType.caption,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: Space.sm),
                              _restoring == r.id
                                  ? const SizedBox(
                                      width: Sizes.tap,
                                      height: Sizes.tap,
                                      child: Padding(padding: EdgeInsets.all(14), child: CircularProgressIndicator(strokeWidth: 2)))
                                  : TextButton.icon(
                                      onPressed: _restoring == null ? () => _restore(r) : null,
                                      icon: const Icon(Icons.restore),
                                      label: const Text('Restore'),
                                    ),
                              IconButton(
                                tooltip: 'Delete for good',
                                icon: const Icon(Icons.delete_forever_outlined),
                                color: AppColors.stop,
                                onPressed: _restoring == null ? () => _forget(r) : null,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
    );
  }
}

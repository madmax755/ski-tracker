import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/motion_classifier.dart';
import '../core/season.dart';
import '../data/database.dart';
import '../services/app.dart';
import 'day/day_style.dart';
import 'day_screen.dart';
import 'history/history_widgets.dart';
import 'history/season_header.dart';

/// The seasons so far: totals for the current one and how it compares,
/// personal bests, then every recorded day grouped by month, newest first.
class HistoryScreen extends StatefulWidget {
  /// Bumped by the shell whenever this tab is shown.
  final ValueNotifier<int> reload;
  const HistoryScreen({super.key, required this.reload});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<DayRow>? _days;
  final Map<int, DayStats> _computed = {};
  String? _error;

  /// Today's numbers while a recording is running (the stored summary is
  /// only written when it stops).
  DayStats? _liveStats;
  int _liveDay = 0;

  @override
  void initState() {
    super.initState();
    widget.reload.addListener(_load);
    App.instance.tracking.addListener(_onTracking);
    _load();
  }

  @override
  void dispose() {
    widget.reload.removeListener(_load);
    App.instance.tracking.removeListener(_onTracking);
    super.dispose();
  }

  /// The service notifies on every fix and this tab stays alive behind the
  /// others: rebuild only when today's card would actually read differently.
  void _onTracking() {
    if (!mounted) return;
    final tracking = App.instance.tracking;
    final stats = tracking.isRecording ? tracking.todayAnalysis.stats : null;
    final old = _liveStats;
    final same = (stats == null) == (old == null) &&
        (stats == null ||
            (stats.runCount == old!.runCount &&
                stats.verticalDescentM.round() == old.verticalDescentM.round() &&
                formatKm(stats.skiDistanceM) == formatKm(old.skiDistanceM) &&
                formatKmh(stats.topSpeed) == formatKmh(old.topSpeed)));
    if (same) return;
    final stopped = stats == null;
    setState(() {
      _liveStats = stats;
      _liveDay = tracking.today;
    });
    // The final numbers of the day are in the database once it stops.
    if (stopped) _load();
  }

  Future<void> _load() async {
    final app = App.instance;
    try {
      final days = await app.db.listDays();
      if (!mounted) return;
      setState(() {
        _days = days;
        _error = null;
      });
      // Fill in summaries that are missing or out of date, one day at a time.
      for (final d in days) {
        if (d.stats != null) continue;
        final a = await app.tracking.analyseDay(d.day);
        if (!mounted) return;
        setState(() => _computed[d.day] = a.stats);
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _open(int day) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DayScreen(day: day)));
    _load();
  }

  DayStats? _statsOf(DayRow d) {
    if (_liveStats != null && d.day == _liveDay) return _liveStats;
    return d.stats ?? _computed[d.day];
  }

  @override
  Widget build(BuildContext context) {
    final days = _days;
    return SafeArea(
      child: days == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('Could not read history:\n$_error',
                          textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
                    ),
            )
          : days.isEmpty
              ? const EmptyHistory()
              : RefreshIndicator(onRefresh: _load, child: _list(days)),
    );
  }

  Widget _list(List<DayRow> days) {
    final entries = <DayEntry>[];
    final pending = <int>{};
    for (final d in days) {
      final s = _statsOf(d);
      if (s == null) {
        pending.add(d.day);
        // Listed (as "calculating") but not counted yet.
        entries.add(DayEntry(d.day, DayStats.empty));
      } else {
        entries.add(DayEntry(d.day, s));
      }
    }
    final seasons = groupSeasons(entries);
    final records = personalRecords(entries);
    final skiDays = entries.where((e) => e.isSkiDay).length;
    final best = records.where((r) => r.kind == RecordKind.vertical).firstOrNull?.value ?? 0;
    final recordsOf = <int, List<RecordKind>>{};
    // With a single day every number is a "record": say nothing until there
    // is something to beat.
    if (skiDays >= 2) {
      for (final r in records) {
        (recordsOf[r.day] ??= []).add(r.kind);
      }
    }
    final today = dayKey(DateTime.now());

    // Built lazily: a few seasons are a few hundred cards.
    final items = <Widget Function()>[];
    for (int i = 0; i < seasons.length; i++) {
      final season = seasons[i];
      final previous = i + 1 < seasons.length ? seasons[i + 1] : null;
      if (i == 0) {
        items.add(() => Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: SeasonHeader(season: season, comparison: compareSeasons(season, previous, asOfDay: today)),
            ));
        if (skiDays >= 2) {
          items.add(() => const SectionLabel('PERSONAL BESTS'));
          items.add(() => Padding(
                padding: const EdgeInsets.only(bottom: 20),
                child: RecordsGrid(records: records, onOpenDay: _open),
              ));
        }
      } else {
        items.add(() => Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 14),
              child: SeasonHeader(season: season, compact: true),
            ));
      }
      for (final month in groupMonths(season.days)) {
        items.add(() => MonthHeader(month: month, bestVerticalM: best));
        for (final e in month.days) {
          items.add(() => DayCard(
                day: e.day,
                stats: pending.contains(e.day) ? null : e.stats,
                bestVerticalM: best,
                records: recordsOf[e.day] ?? const [],
                live: _liveStats != null && e.day == _liveDay,
                onTap: () => _open(e.day),
              ));
        }
      }
    }
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
      itemCount: items.length,
      itemBuilder: (context, i) => items[i](),
    );
  }
}

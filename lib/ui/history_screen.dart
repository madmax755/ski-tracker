import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/motion_classifier.dart';
import '../core/season.dart';
import '../data/database.dart';
import '../services/app.dart';
import 'day_screen.dart';
import 'history/history_widgets.dart';
import 'history/import_sheet.dart';
import 'history/rated_pistes.dart';
import 'history/recently_deleted_screen.dart';
import 'history/season_header.dart';
import 'history/trip_panel.dart';
import 'share/recap_sheet.dart';
import 'theme.dart';
import 'widgets.dart';

/// The seasons so far: the trip under way day by day, totals for the current
/// season and how it compares, personal bests and rated pistes, then every
/// recorded day grouped by month, newest first.
/// [stacked]: one page, the trip and its days first, then the season, the
/// bests and the earlier days. [tabs]: This trip, Season and All time, one
/// at a time.
enum HistoryLayout { stacked, tabs }

enum _Scope { trip, season, all }

class HistoryScreen extends StatefulWidget {
  /// Bumped by the shell whenever this tab is shown.
  final ValueNotifier<int> reload;

  /// How files are chosen for an import (tests; the app uses the system's
  /// file browser).
  final PickImports? pickImports;

  /// How the page is ordered (two candidates, while one is being chosen).
  final HistoryLayout layout;
  const HistoryScreen({super.key, required this.reload, this.pickImports, this.layout = HistoryLayout.stacked});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<DayRow>? _days;

  /// The tab shown ([HistoryLayout.tabs]); null until chosen, then the trip
  /// while on one, else the season.
  _Scope? _scope;

  /// Summaries worked out here for days that had none stored (or one from
  /// an older analysis), with the point count they were worked out for.
  final Map<int, ({int points, DayStats stats})> _computed = {};
  String? _error;

  bool _loading = false;
  bool _loadAgain = false;

  /// How many days the running pass set out to recompute, for its progress.
  int _updating = 0;

  /// Today's numbers while a recording is running (the stored summary is
  /// only written when it stops).
  DayStats? _liveStats;
  int _liveDay = 0;

  /// How many deletions can still be restored.
  int _deletedCount = 0;

  @override
  void initState() {
    super.initState();
    widget.reload.addListener(_load);
    App.instance.historyChanged.addListener(_load);
    App.instance.tracking.addListener(_onTracking);
    _load();
  }

  @override
  void dispose() {
    widget.reload.removeListener(_load);
    App.instance.historyChanged.removeListener(_load);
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
                formatDistance(stats.skiDistanceM) == formatDistance(old.skiDistanceM) &&
                formatSpeed(stats.topSpeed) == formatSpeed(old.topSpeed)));
    if (same) return;
    final stopped = stats == null;
    setState(() {
      _liveStats = stats;
      _liveDay = tracking.today;
    });
    // The final numbers of the day are in the database once it stops.
    if (stopped) _load();
  }

  /// Reads the days and fills in the summaries that are missing. One pass at
  /// a time: recomputing a day is heavy, and after an update of the analysis
  /// every stored day needs it. A request that arrives while a pass is
  /// running (a tap on the tab, a pull to refresh) only makes that pass read
  /// the list again.
  Future<void> _load() async {
    if (_loading) {
      _loadAgain = true;
      return;
    }
    _loading = true;
    try {
      do {
        _loadAgain = false;
        await _loadOnce();
      } while (_loadAgain && mounted);
    } finally {
      _loading = false;
      if (mounted && _updating != 0) setState(() => _updating = 0);
    }
  }

  bool _needsSummary(DayRow d) => d.stats == null && _computed[d.day]?.points != d.pointCount;

  Future<void> _loadOnce() async {
    final app = App.instance;
    try {
      final days = await app.db.listDays();
      int deleted;
      try {
        deleted = await app.db.deletedCount();
      } catch (_) {
        // Only the way to Recently deleted depends on it.
        deleted = 0;
      }
      if (!mounted) return;
      final listed = {for (final d in days) d.day};
      final todo = days.where(_needsSummary).length;
      setState(() {
        _days = days;
        _deletedCount = deleted;
        _error = null;
        _computed.removeWhere((day, _) => !listed.contains(day));
        if (todo > _updating) _updating = todo;
      });
      // One day at a time, newest first; each card fills in as it finishes.
      for (final d in days) {
        if (!_needsSummary(d)) continue;
        final a = await app.tracking.analyseDay(d.day);
        if (!mounted) return;
        setState(() => _computed[d.day] = (points: d.pointCount, stats: a.stats));
        // Asked for the list again meanwhile: read it, then carry on.
        if (_loadAgain) return;
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  /// Bring in days from GPX files. They show up as soon as they are stored
  /// and are computed by the next pass, like any day without a summary.
  Future<void> _import() async {
    await showImportSheet(context, pick: widget.pickImports, onImported: _load);
    if (mounted) _load();
  }

  VoidCallback? get _recentlyDeleted => _deletedCount == 0 ? null : _openRecentlyDeleted;

  Future<void> _openRecentlyDeleted() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RecentlyDeletedScreen()));
    _load();
  }

  Future<void> _open(int day) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DayScreen(day: day)));
    _load();
  }

  DayStats? _statsOf(DayRow d) {
    if (_liveStats != null && d.day == _liveDay) return _liveStats;
    if (d.stats != null) return d.stats;
    final c = _computed[d.day];
    return c != null && c.points == d.pointCount ? c.stats : null;
  }

  @override
  Widget build(BuildContext context) {
    final days = _days;
    return SafeArea(
      child: days == null
          ? (_error == null
              ? const Center(child: CircularProgressIndicator())
              : EmptyState(
                  icon: Icons.error_outline,
                  color: AppColors.stop,
                  title: 'Could not read your history',
                  message: _error,
                  actionLabel: 'Try again',
                  actionIcon: Icons.refresh,
                  onAction: _load,
                ))
          : days.isEmpty
              ? EmptyHistory(onImport: _import, onRecentlyDeleted: _recentlyDeleted)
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
    // With one day there is no best to measure a day against.
    final best = skiDays < 2 ? 0.0 : records.where((r) => r.kind == RecordKind.vertical).firstOrNull?.value ?? 0;
    final recordsOf = <int, List<RecordKind>>{};
    // With a single day every number is a "record": say nothing until there
    // is something to beat.
    if (skiDays >= 2) {
      for (final r in records) {
        (recordsOf[r.day] ??= []).add(r.kind);
      }
    }
    final today = dayKey(DateTime.now());
    final trip = seasons.isEmpty ? null : latestTrip(seasons.first.days, today: today);
    Widget tripPanel() => Padding(
          padding: const EdgeInsets.only(bottom: Space.xl),
          child: TripPanel(
            key: ValueKey(trip!.first),
            trip: trip,
            onOpenDay: _open,
            onShare: () => showTripRecapSheet(context, trip: trip, history: [
              for (final e in entries)
                if (!pending.contains(e.day)) e,
            ]),
          ),
        );

    Widget dayCard(DayEntry e) => DayCard(
          day: e.day,
          stats: pending.contains(e.day) ? null : e.stats,
          bestVerticalM: best,
          records: recordsOf[e.day] ?? const [],
          live: _liveStats != null && e.day == _liveDay,
          onTap: () => _open(e.day),
        );
    Widget bests() => Padding(
          padding: const EdgeInsets.only(bottom: Space.lg),
          child: skiDays >= 2
              ? RecordsGrid(records: records, onOpenDay: _open)
              : const SurfaceCard(
                  child: EmptyState(
                    compact: true,
                    icon: Icons.emoji_events_outlined,
                    title: 'Nothing to beat yet',
                    message: 'Your best day, top speed and most runs show here from your second day on snow.',
                  ),
                ),
        );

    // Built lazily: a few seasons are a few hundred cards.
    final items = <Widget Function()>[
      () => HistoryHeader(
          days: days.length, seasons: seasons.length, onImport: _import, onRecentlyDeleted: _recentlyDeleted),
    ];
    if (pending.isNotEmpty) {
      items.add(() => UpdatingDays(left: pending.length, total: _updating));
    }
    void months(Iterable<DayEntry> of, {Set<int> skip = const {}}) {
      for (final month in groupMonths([
        for (final e in of)
          if (!skip.contains(e.day)) e,
      ])) {
        items.add(() => MonthHeader(month: month, bestVerticalM: best));
        for (final e in month.days) {
          items.add(() => dayCard(e));
        }
      }
    }

    void tripDays() {
      items.add(() => const SectionHeader('DAYS OF THE TRIP'));
      for (final e in trip!.days.reversed) {
        items.add(() => dayCard(e));
      }
      items.add(() => const SizedBox(height: Space.lg));
    }

    if (widget.layout == HistoryLayout.tabs) {
      final scope = _scope ?? (trip != null && trip.current ? _Scope.trip : _Scope.season);
      final shown = scope == _Scope.trip && trip == null ? _Scope.season : scope;
      items.add(() => Padding(
            padding: const EdgeInsets.only(bottom: Space.lg),
            child: SegmentedControl<_Scope>(
              options: [
                if (trip != null) SegmentOption(value: _Scope.trip, label: trip.current ? 'This trip' : 'Last trip'),
                const SegmentOption(value: _Scope.season, label: 'Season'),
                const SegmentOption(value: _Scope.all, label: 'All time'),
              ],
              value: shown,
              onChanged: (v) => setState(() => _scope = v),
            ),
          ));
      switch (shown) {
        case _Scope.trip:
          items.add(tripPanel);
          tripDays();
        case _Scope.season:
          final season = seasons.first;
          final previous = seasons.length > 1 ? seasons[1] : null;
          items.add(() => Padding(
                padding: const EdgeInsets.only(bottom: Space.xl),
                child: SeasonHeader(season: season, comparison: compareSeasons(season, previous, asOfDay: today)),
              ));
          months(season.days);
        case _Scope.all:
          if (skiDays >= 1) {
            items.add(() => const SectionHeader('PERSONAL BESTS'));
            items.add(bests);
          }
          items.add(() => RatedPistes(ratings: App.instance.ratings));
          for (final season in seasons) {
            items.add(() => Padding(
                  padding: const EdgeInsets.only(top: Space.lg, bottom: Space.md),
                  child: SeasonHeader(season: season, compact: true),
                ));
            months(season.days);
          }
      }
    } else {
      // On a trip the trip and its days are the first question; then the
      // season, the bests, and the days before the trip.
      final onTrip = trip != null && trip.current;
      final shownAbove = <int>{
        if (onTrip)
          for (final e in trip.days) e.day,
      };
      if (onTrip) {
        items.add(tripPanel);
        tripDays();
      }
      for (int i = 0; i < seasons.length; i++) {
        final season = seasons[i];
        final previous = i + 1 < seasons.length ? seasons[i + 1] : null;
        if (i == 0) {
          items.add(() => Padding(
                padding: const EdgeInsets.only(bottom: Space.xl),
                child: SeasonHeader(season: season, comparison: compareSeasons(season, previous, asOfDay: today)),
              ));
          if (trip != null && !trip.current) items.add(tripPanel);
          if (skiDays >= 1) {
            items.add(() => const SectionHeader('PERSONAL BESTS'));
            items.add(bests);
          }
          items.add(() => RatedPistes(ratings: App.instance.ratings));
        } else {
          items.add(() => Padding(
                padding: const EdgeInsets.only(top: Space.lg, bottom: Space.md),
                child: SeasonHeader(season: season, compact: true),
              ));
        }
        months(season.days, skip: shownAbove);
      }
    }
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(Space.gutter, Space.md, Space.gutter, Space.xl),
      itemCount: items.length,
      itemBuilder: (context, i) => items[i](),
    );
  }
}

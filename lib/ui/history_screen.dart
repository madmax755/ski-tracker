import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/motion_classifier.dart';
import '../data/database.dart';
import '../services/app.dart';
import 'day_screen.dart';
import 'theme.dart';

/// List of recorded days, newest first.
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

  @override
  void initState() {
    super.initState();
    widget.reload.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    widget.reload.removeListener(_load);
    super.dispose();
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
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      'No days recorded yet.\nPress START on the Track tab when you head out.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 18, color: AppColors.textDim),
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
                    itemCount: days.length,
                    itemBuilder: (context, i) => _dayCard(days[i]),
                  ),
                ),
    );
  }

  Widget _dayCard(DayRow d) {
    final stats = d.stats ?? _computed[d.day];
    final date = dayFromKey(d.day);
    return GestureDetector(
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DayScreen(day: d.day)));
        _load();
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(DateFormat('EEEE d MMMM').format(date),
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                ),
                const Icon(Icons.chevron_right, color: AppColors.textDim),
              ],
            ),
            const SizedBox(height: 8),
            if (stats == null)
              const Text('Calculating…', style: TextStyle(fontSize: 15, color: AppColors.textDim))
            else
              Row(
                children: [
                  _mini('${stats.runCount}', 'runs'),
                  _mini(formatMetres(stats.verticalDescentM), 'm vert'),
                  _mini(formatKm(stats.skiDistanceM), 'km'),
                  _mini(formatKmh(stats.topSpeed), 'km/h top'),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _mini(String value, String label) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(value, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
            ),
            Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textDim)),
          ],
        ),
      );
}

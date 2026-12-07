import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/motion_classifier.dart';
import '../../core/season.dart';
import '../theme.dart';
import '../widgets.dart';

String recordTitle(RecordKind kind) => switch (kind) {
      RecordKind.vertical => 'Most vertical',
      RecordKind.topSpeed => 'Top speed',
      RecordKind.runs => 'Most runs',
      // Not "longest day": that reads as hours on the mountain.
      RecordKind.distance => 'Most distance',
    };

IconData recordIcon(RecordKind kind) => switch (kind) {
      RecordKind.vertical => Icons.south_east,
      RecordKind.topSpeed => Icons.bolt,
      RecordKind.runs => Icons.downhill_skiing,
      RecordKind.distance => Icons.straighten,
    };

({String value, String? unit}) recordValue(PersonalRecord r) => switch (r.kind) {
      RecordKind.vertical => (value: formatMetres(r.value), unit: 'm'),
      RecordKind.topSpeed => (value: formatSpeed(r.value), unit: speedUnit),
      RecordKind.runs => (value: '${r.value.round()}', unit: null),
      RecordKind.distance => (value: formatDistance(r.value), unit: distanceUnit),
    };

/// "7 Dec", with the year when it is not this year or over half a year ago
/// (in December, "15 Feb" of last season would read as coming up).
String shortDate(int day) {
  final date = dayFromKey(day);
  final now = DateTime.now();
  final recent = date.year == now.year && now.difference(date).inDays < 183;
  return DateFormat(recent ? 'd MMM' : 'd MMM yyyy').format(date);
}

/// Personal bests as a two-column grid of small tiles; each opens its day.
class RecordsGrid extends StatelessWidget {
  final List<PersonalRecord> records;
  final ValueChanged<int> onOpenDay;
  const RecordsGrid({super.key, required this.records, required this.onOpenDay});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth / ReadoutScale.of(context) >= 280 ? 2 : 1;
        final width = (box.maxWidth - Space.sm * (columns - 1)) / columns;
        return Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            for (final r in records) SizedBox(width: width, child: _RecordTile(record: r, onTap: () => onOpenDay(r.day))),
          ],
        );
      },
    );
  }
}

/// A stat with the day it was set underneath: the stat tile has no line for
/// that, so this is a card around an [InlineStat].
class _RecordTile extends StatelessWidget {
  final PersonalRecord record;
  final VoidCallback onTap;
  const _RecordTile({required this.record, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final v = recordValue(record);
    return SurfaceCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 10, Space.md, 10),
      semanticLabel: '${recordTitle(record.kind)}: ${v.value} ${v.unit ?? ''}, on '
          '${DateFormat('d MMMM yyyy').format(dayFromKey(record.day))}. Opens that day',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InlineStat(label: recordTitle(record.kind), value: v.value, unit: v.unit, icon: recordIcon(record.kind)),
          const SizedBox(height: Space.xxs),
          Text(shortDate(record.day),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.caption.copyWith(fontFeatures: AppType.tabular)),
        ],
      ),
    );
  }
}

/// A quiet line above the list while stored days are being recomputed (after
/// an update of the analysis): how many are left and how far it has got.
/// Those days are listed but not yet in the totals below.
class UpdatingDays extends StatelessWidget {
  final int left;

  /// How many there were when the pass started.
  final int total;
  const UpdatingDays({super.key, required this.left, required this.total});

  @override
  Widget build(BuildContext context) {
    final text = 'Updating $left ${left == 1 ? 'day' : 'days'}…';
    return Semantics(
      label: '$text Totals follow as each day finishes',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.xs, 0, Space.xs, Space.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.autorenew, size: Sizes.iconSm, color: AppColors.textDim),
                const SizedBox(width: Space.sm),
                Expanded(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.caption)),
              ],
            ),
            const SizedBox(height: Space.sm),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                // The share of the days done, not a spinner: it moves when
                // a day has finished.
                value: total > 0 ? ((total - left) / total).clamp(0.0, 1.0) : 0,
                minHeight: 3,
                color: AppColors.accent,
                backgroundColor: AppColors.textFaint.withValues(alpha: 0.25),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Month heading: name (with the year when it is not this year), the
/// month's totals, and a strip with one dot per calendar day, lit on the
/// days that were skied.
class MonthHeader extends StatelessWidget {
  final MonthGroup month;

  /// Vertical of the best day ever, for the brightness of the dots.
  final double bestVerticalM;
  const MonthHeader({super.key, required this.month, required this.bestVerticalM});

  @override
  Widget build(BuildContext context) {
    final first = DateTime(month.year, month.month);
    final now = DateTime.now();
    final name = DateFormat(month.year == now.year ? 'MMMM' : 'MMMM yyyy').format(first);
    final t = month.totals;
    return Padding(
      padding: const EdgeInsets.only(top: Space.sm, bottom: Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            label: '$name, ${t.days} ${t.days == 1 ? 'day' : 'days'}, ${formatMetres(t.verticalM)} metres vertical',
            excludeSemantics: true,
            child: LayoutBuilder(
              // Both totals when there is room; the vertical alone when not.
              builder: (context, box) => SectionHeader(
                name.toUpperCase(),
                trailing: box.maxWidth / ReadoutScale.of(context) >= 330
                    // Metres in lower case: a capital M is mega.
                    ? '${t.days} ${t.days == 1 ? 'DAY' : 'DAYS'} · ${formatMetres(t.verticalM)} m'
                    : '${formatMetres(t.verticalM)} m',
                padding: const EdgeInsets.only(left: Space.xs, bottom: Space.sm),
              ),
            ),
          ),
          ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.xs),
              child: SizedBox(
                height: 8,
                child: CustomPaint(
                  painter: _MonthDotsPainter(
                    length: month.length,
                    vertical: {for (final d in month.days) d.dayOfMonth: d.stats.verticalDescentM},
                    best: bestVerticalM,
                    today: now.year == month.year && now.month == month.month ? now.day : null,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MonthDotsPainter extends CustomPainter {
  final int length;
  final Map<int, double> vertical;
  final double best;
  final int? today;
  _MonthDotsPainter({required this.length, required this.vertical, required this.best, required this.today});

  @override
  void paint(Canvas canvas, Size size) {
    final pitch = size.width / length;
    final r = (pitch * 0.32).clamp(1.5, 3.5);
    for (int d = 1; d <= length; d++) {
      final c = Offset((d - 0.5) * pitch, size.height / 2);
      final v = vertical[d];
      if (v == null) {
        canvas.drawCircle(c, r * 0.6, Paint()..color = AppColors.hairline);
      } else {
        final f = best <= 0 ? 1.0 : (v / best).clamp(0.0, 1.0);
        canvas.drawCircle(c, r + 0.5, Paint()..color = AppColors.skiing.withValues(alpha: 0.35 + 0.65 * f));
      }
      if (d == today) {
        canvas.drawCircle(
          c,
          r + 2.5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = AppColors.textDim,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_MonthDotsPainter old) => old.length != length || old.best != best || old.today != today || old.vertical != vertical;
}

/// One day in the list: the date, its headline numbers (the same three as
/// the Track tab's last day), a bar showing how big a day it was next to
/// the best one, and any personal bests set that day.
class DayCard extends StatelessWidget {
  final int day;

  /// Null while the day is still being worked out.
  final DayStats? stats;
  final double bestVerticalM;
  final List<RecordKind> records;
  final bool live;
  final VoidCallback onTap;

  const DayCard({
    super.key,
    required this.day,
    required this.stats,
    required this.bestVerticalM,
    required this.onTap,
    this.records = const [],
    this.live = false,
  });

  @override
  Widget build(BuildContext context) {
    final date = dayFromKey(day);
    final s = stats;
    final label = StringBuffer(DateFormat('EEEE d MMMM yyyy').format(date));
    if (live) label.write(', recording now');
    if (s == null) {
      label.write(', calculating');
    } else {
      label.write('. ${s.runCount} ${s.runCount == 1 ? 'run' : 'runs'}, ${formatMetres(s.verticalDescentM)} metres vertical, '
          '${formatDistance(s.skiDistanceM)} $distanceUnitSpoken, top speed ${formatSpeed(s.topSpeed)} $speedUnitSpoken');
    }
    for (final r in records) {
      label.write('. Personal best: ${recordTitle(r).toLowerCase()}');
    }
    label.write('. Opens the day');
    final weekday = Text(DateFormat('EEE').format(date).toUpperCase(),
        maxLines: 1, style: AppType.label.copyWith(color: AppColors.accent));
    const chevron = Icon(Icons.chevron_right, color: AppColors.textFaint);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.sm),
      child: SurfaceCard(
        onTap: onTap,
        tint: live ? AppColors.skiing : null,
        padding: const EdgeInsets.fromLTRB(14, Space.md, 6, Space.md),
        semanticLabel: label.toString(),
        child: LayoutBuilder(
          builder: (context, box) {
            final scale = ReadoutScale.of(context);
            // The date beside the numbers when they still have room for
            // their labels; above them on a narrow phone or with large text.
            final beside = (box.maxWidth - 82 * scale) / scale >= 250;
            final body = s == null ? Text('Calculating…', style: AppType.caption) : _body(s, divided: beside);
            if (beside) {
              return Row(
                // The date stays level with the numbers' labels when
                // records make the card taller.
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 46 * scale,
                    child: ReadoutScale(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          weekday,
                          FittedBox(fit: BoxFit.scaleDown, child: Text('${date.day}', maxLines: 1, style: AppType.readoutMd)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: Space.md),
                  Expanded(child: body),
                  const Padding(padding: EdgeInsets.only(top: Space.md), child: chevron),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                ReadoutScale(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      weekday,
                      const SizedBox(width: Space.sm),
                      Text('${date.day}', maxLines: 1, style: AppType.readoutSm),
                      const Spacer(),
                      chevron,
                    ],
                  ),
                ),
                const SizedBox(height: Space.xs),
                Padding(padding: const EdgeInsets.only(right: Space.sm), child: body),
              ],
            );
          },
        ),
      ),
    );
  }

  /// [divided]: with the strip's hairlines between the numbers. Without
  /// them the three labels still fit in full on the narrowest phone.
  Widget _body(DayStats s, {required bool divided}) {
    final fill = bestVerticalM <= 0 ? 0.0 : (s.verticalDescentM / bestVerticalM).clamp(0.0, 1.0);
    const size = StatSize.compact;
    const flex = [5, 8, 9];
    final stats = <Widget>[
      InlineStat(label: s.runCount == 1 ? 'Run' : 'Runs', value: '${s.runCount}', color: AppColors.skiing, size: size),
      InlineStat(label: 'Vertical', value: formatMetres(s.verticalDescentM), unit: 'm', size: size),
      InlineStat(label: 'Top speed', value: formatSpeed(s.topSpeed), unit: speedUnit, size: size),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (divided)
          StatStrip(framed: false, flex: flex, stats: stats)
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (int i = 0; i < stats.length; i++) ...[
                if (i > 0) const SizedBox(width: Space.sm),
                Expanded(flex: flex[i], child: stats[i]),
              ],
            ],
          ),
        // How big a day it was, next to the best one (none to compare with
        // on the first day).
        if (bestVerticalM > 0) ...[
          const SizedBox(height: Space.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: SizedBox(
              height: 4,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: AppColors.hairline),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: fill,
                    child: const ColoredBox(color: AppColors.skiing),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (live) ...[
          const SizedBox(height: Space.sm),
          const Pill(label: 'RECORDING', icon: Icons.fiber_manual_record, color: AppColors.stop),
        ],
        // The records set that day on one quiet gold line: four pills in
        // capitals were louder than the day's own numbers.
        if (records.isNotEmpty) ...[
          const SizedBox(height: Space.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(Icons.emoji_events_outlined, size: Sizes.iconSm, color: StarRating.gold),
              ),
              const SizedBox(width: 6),
              Expanded(
                // Each record whole on a line: a joined string left a dot
                // hanging at the end of the first.
                child: Wrap(
                  spacing: Space.md,
                  runSpacing: 2,
                  children: [
                    for (final r in records)
                      Text(recordTitle(r), style: AppType.caption.copyWith(fontWeight: FontWeight.w700, color: StarRating.gold)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Nothing recorded yet: say what will appear here and how to start.
class EmptyHistory extends StatelessWidget {
  /// Bring in days recorded elsewhere.
  final VoidCallback? onImport;

  /// Open Recently deleted; null when nothing is there.
  final VoidCallback? onRecentlyDeleted;
  const EmptyHistory({super.key, this.onImport, this.onRecentlyDeleted});

  @override
  Widget build(BuildContext context) {
    final empty = _empty();
    final open = onRecentlyDeleted;
    if (open == null) return empty;
    return Column(
      children: [
        Expanded(child: empty),
        Padding(
          padding: const EdgeInsets.only(bottom: Space.xl),
          child: TextButton.icon(onPressed: open, icon: const Icon(Icons.restore), label: const Text('Recently deleted')),
        ),
      ],
    );
  }

  Widget _empty() => EmptyState(
        icon: Icons.downhill_skiing,
        title: 'Your season starts here',
        message: 'Press START on the Track tab when you head out. Each day lands here with its runs, vertical and top '
            'speed, and they add up to your season and your personal bests.\n\nSkied with another app before? '
            'Bring those days in.',
        actionLabel: onImport == null ? null : 'Import GPX files',
        actionIcon: Icons.file_download_outlined,
        onAction: onImport,
      );
}

/// The top of History: its title, how much is in it, and the way to bring in
/// more (the same shape as the Friends tab's header).
class HistoryHeader extends StatelessWidget {
  final int days;
  final int seasons;
  final VoidCallback onImport;

  /// Open Recently deleted; null when nothing is there.
  final VoidCallback? onRecentlyDeleted;
  const HistoryHeader(
      {super.key, required this.days, required this.seasons, required this.onImport, this.onRecentlyDeleted});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: Space.xs, bottom: Space.md),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(header: true, child: Text('History', maxLines: 1, style: AppType.title)),
                const SizedBox(height: Space.xs),
                Text(
                  '$days ${days == 1 ? 'day' : 'days'} · $seasons ${seasons == 1 ? 'season' : 'seasons'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.mono.copyWith(fontSize: 13),
                ),
              ],
            ),
          ),
          if (onRecentlyDeleted != null)
            IconButton(
              tooltip: 'Recently deleted',
              constraints: const BoxConstraints(minWidth: Sizes.tap + 4, minHeight: Sizes.tap + 4),
              icon: const Icon(Icons.restore, size: 26, color: AppColors.textDim),
              onPressed: onRecentlyDeleted,
            ),
          IconButton(
            tooltip: 'Import GPX files',
            constraints: const BoxConstraints(minWidth: Sizes.tap + 4, minHeight: Sizes.tap + 4),
            icon: const Icon(Icons.file_download_outlined, size: 26, color: AppColors.accent),
            onPressed: onImport,
          ),
        ],
      ),
    );
  }
}

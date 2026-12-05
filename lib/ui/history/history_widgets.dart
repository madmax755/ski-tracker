import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/motion_classifier.dart';
import '../../core/season.dart';
import '../day/day_style.dart';
import '../theme.dart';

String recordTitle(RecordKind kind) => switch (kind) {
      RecordKind.vertical => 'Most vertical',
      RecordKind.topSpeed => 'Top speed',
      RecordKind.runs => 'Most runs',
      RecordKind.distance => 'Longest day',
    };

IconData recordIcon(RecordKind kind) => switch (kind) {
      RecordKind.vertical => Icons.south_east,
      RecordKind.topSpeed => Icons.bolt,
      RecordKind.runs => Icons.downhill_skiing,
      RecordKind.distance => Icons.straighten,
    };

({String value, String? unit}) recordValue(PersonalRecord r) => switch (r.kind) {
      RecordKind.vertical => (value: formatMetres(r.value), unit: 'm'),
      RecordKind.topSpeed => (value: formatKmh(r.value), unit: 'km/h'),
      RecordKind.runs => (value: '${r.value.round()}', unit: null),
      RecordKind.distance => (value: formatKm(r.value), unit: 'km'),
    };

/// "7 Dec", with the year when it is not this year.
String shortDate(int day) {
  final date = dayFromKey(day);
  return DateFormat(date.year == DateTime.now().year ? 'd MMM' : 'd MMM yyyy').format(date);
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
        final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
        final columns = box.maxWidth / scale >= 280 ? 2 : 1;
        const gap = 10.0;
        final width = (box.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final r in records) SizedBox(width: width, child: _RecordTile(record: r, onTap: () => onOpenDay(r.day))),
          ],
        );
      },
    );
  }
}

class _RecordTile extends StatelessWidget {
  final PersonalRecord record;
  final VoidCallback onTap;
  const _RecordTile({required this.record, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final v = recordValue(record);
    final date = shortDate(record.day);
    return Semantics(
      button: true,
      label: '${recordTitle(record.kind)}: ${v.value} ${v.unit ?? ''}, on ${DateFormat('d MMMM yyyy').format(dayFromKey(record.day))}',
      hint: 'Double tap to open that day',
      onTap: onTap,
      excludeSemantics: true,
      child: GlassPanel(
        radius: 16,
        padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(recordIcon(record.kind), size: 15, color: AppColors.accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(recordTitle(record.kind).toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: capsStyle()),
                ),
              ],
            ),
            const SizedBox(height: 5),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(v.value, maxLines: 1, style: figureStyle(size: 26)),
                  if (v.unit != null) Padding(padding: const EdgeInsets.only(left: 4), child: Text(v.unit!, style: monoStyle(size: 13))),
                ],
              ),
            ),
            const SizedBox(height: 3),
            Text(date, maxLines: 1, overflow: TextOverflow.ellipsis, style: figureStyle(size: 12.5, weight: FontWeight.w600, color: AppColors.textDim)),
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
    final summary = '${t.days} ${t.days == 1 ? 'day' : 'days'} · ${formatMetres(t.verticalM)} m';
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            label: '$name, ${t.days} ${t.days == 1 ? 'day' : 'days'}, ${formatMetres(t.verticalM)} metres vertical',
            excludeSemantics: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  name.toUpperCase(),
                  maxLines: 1,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, letterSpacing: 2.4, color: AppColors.text),
                ),
                const SizedBox(width: 10),
                // The month keeps its full name; the totals give way.
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(summary, maxLines: 1, style: figureStyle(size: 12.5, weight: FontWeight.w600, color: AppColors.textDim)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          ExcludeSemantics(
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

/// One day in the list: the date, its four numbers, a bar showing how big a
/// day it was next to the best one, and any personal bests set that day.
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
          '${formatKm(s.skiDistanceM)} kilometres, top speed ${formatKmh(s.topSpeed)} kilometres per hour');
    }
    for (final r in records) {
      label.write('. Personal best: ${recordTitle(r).toLowerCase()}');
    }
    final fill = s == null || bestVerticalM <= 0 ? 0.0 : (s.verticalDescentM / bestVerticalM).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        button: true,
        label: label.toString(),
        hint: 'Double tap to open the day',
        onTap: onTap,
        excludeSemantics: true,
        child: GlassPanel(
          radius: 18,
          tint: live ? AppColors.skiing : null,
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          onTap: onTap,
          child: Row(
            children: [
              SizedBox(
                width: 44 * (MediaQuery.textScalerOf(context).scale(10) / 10).clamp(1.0, 1.3),
                child: Column(
                  children: [
                    Text(DateFormat('EEE').format(date).toUpperCase(), maxLines: 1, style: capsStyle(size: 11, color: AppColors.accent)),
                    const SizedBox(height: 1),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('${date.day}', maxLines: 1, style: figureStyle(size: 28)),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: s == null
                    ? const Text('Calculating…', style: TextStyle(fontSize: 15, color: AppColors.textDim))
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _minis(context, s),
                          const SizedBox(height: 8),
                          // How big a day it was, next to the best one.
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
                          if (records.isNotEmpty || live) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                if (live) const Tag('Recording', icon: Icons.fiber_manual_record, color: AppColors.stop),
                                for (final r in records) Tag(recordTitle(r), icon: Icons.emoji_events_outlined),
                              ],
                            ),
                          ],
                        ],
                      ),
              ),
              const Icon(Icons.chevron_right, color: AppColors.textDim),
            ],
          ),
        ),
      ),
    );
  }

  /// The day's four numbers in a row, or two by two when the card is narrow
  /// or the text large.
  Widget _minis(BuildContext context, DayStats s) {
    final cells = [
      _Mini(value: '${s.runCount}', label: s.runCount == 1 ? 'run' : 'runs'),
      _Mini(value: formatMetres(s.verticalDescentM), label: 'm vert'),
      _Mini(value: formatKm(s.skiDistanceM), label: 'km'),
      _Mini(value: formatKmh(s.topSpeed), label: 'km/h top'),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
        if (box.maxWidth / scale >= 230) {
          const flex = [3, 5, 4, 4];
          return Row(children: [for (int i = 0; i < 4; i++) Expanded(flex: flex[i], child: cells[i])]);
        }
        return Column(
          children: [
            Row(children: [Expanded(child: cells[0]), Expanded(child: cells[1])]),
            const SizedBox(height: 6),
            Row(children: [Expanded(child: cells[2]), Expanded(child: cells[3])]),
          ],
        );
      },
    );
  }
}

class _Mini extends StatelessWidget {
  final String value;
  final String label;
  const _Mini({required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, maxLines: 1, style: figureStyle(size: 19)),
          ),
          const SizedBox(height: 1),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(label, maxLines: 1, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textDim)),
          ),
        ],
      ),
    );
  }
}

/// Nothing recorded yet: say what will appear here and how to start.
class EmptyHistory extends StatelessWidget {
  const EmptyHistory({super.key});

  @override
  Widget build(BuildContext context) {
    const points = [
      (icon: Icons.timeline, text: 'Every run and lift of the day, on the map and on a timeline'),
      (icon: Icons.calendar_month_outlined, text: 'Your season adding up: days, vertical, distance'),
      (icon: Icons.emoji_events_outlined, text: 'Personal bests, and a picture of the day to send to friends'),
    ];
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: 220, height: 120, child: CustomPaint(painter: _FirstTracksPainter())),
            const SizedBox(height: 22),
            const Text(
              'Your season starts here',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -0.3),
            ),
            const SizedBox(height: 8),
            const Text(
              'Press START on the Track tab when you head out. The day lands here when you stop.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, height: 1.35, color: AppColors.textDim),
            ),
            const SizedBox(height: 22),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Column(
                children: [
                  for (final p in points)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(p.icon, size: 20, color: AppColors.accent),
                          const SizedBox(width: 12),
                          Expanded(child: Text(p.text, style: const TextStyle(fontSize: 14.5, height: 1.3, color: AppColors.text))),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A mountain in outline with one fresh track down it.
class _FirstTracksPainter extends CustomPainter {
  const _FirstTracksPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final ridge = Path()
      ..moveTo(0, h)
      ..lineTo(w * 0.22, h * 0.52)
      ..lineTo(w * 0.33, h * 0.66)
      ..lineTo(w * 0.56, h * 0.08)
      ..lineTo(w * 0.74, h * 0.50)
      ..lineTo(w * 0.83, h * 0.40)
      ..lineTo(w, h);
    canvas.drawPath(
      Path.from(ridge)..close(),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.surfaceHigh, AppColors.surfaceHigh.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      ridge,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round
        ..color = AppColors.hairline,
    );
    // The track: a few linked turns from the summit.
    final track = Path()..moveTo(w * 0.56, h * 0.10);
    const turns = 5;
    for (int i = 0; i < turns; i++) {
      final y0 = h * (0.10 + 0.84 * i / turns), y1 = h * (0.10 + 0.84 * (i + 1) / turns);
      final side = i.isEven ? 1 : -1;
      final x1 = w * (0.56 - 0.035 * (i + 1));
      track.quadraticBezierTo(w * (0.56 - 0.035 * i) + side * w * 0.07, (y0 + y1) / 2, x1, y1);
    }
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      track,
      stroke
        ..strokeWidth = 8
        ..color = AppColors.skiing.withValues(alpha: 0.28)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    canvas.drawPath(
      track,
      stroke
        ..strokeWidth = 2.4
        ..color = AppColors.skiing
        ..maskFilter = null,
    );
    canvas.drawCircle(Offset(w * 0.56, h * 0.10), 3.5, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_FirstTracksPainter old) => false;
}

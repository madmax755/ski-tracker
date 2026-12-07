import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/season.dart';
import '../theme.dart';
import '../widgets.dart';

/// A run of ski days close together: a holiday, or a few weekends in a row.
class Trip {
  /// Ski days, oldest first.
  final List<DayEntry> days;

  /// Whether the last of them was today or a day or two ago.
  final bool current;
  final SeasonTotals totals;
  Trip(this.days, {required this.current}) : totals = SeasonTotals.of(days);

  int get first => days.first.day;
  int get last => days.last.day;

  /// Calendar days from the first to the last, rest days included.
  int get span => _daysBetween(first, last) + 1;
}

DateTime _utc(int key) => DateTime.utc(key ~/ 10000, (key ~/ 100) % 100, key % 100);

/// Calendar days from [a] to [b] (UTC, so a clock change does not count).
int _daysBetween(int a, int b) => _utc(b).difference(_utc(a)).inDays;

/// The newest trip of [entries]: ski days with at most [maxRest] days off
/// between them, the most recent [maxSpan] calendar days of it at most. Null
/// with fewer than two ski days, as one day is no trip to compare within.
Trip? latestTrip(Iterable<DayEntry> entries, {required int today, int maxRest = 1, int maxSpan = 14}) {
  final ski = entries.where((e) => e.isSkiDay).toList()..sort((a, b) => b.day.compareTo(a.day));
  if (ski.length < 2) return null;
  final out = [ski.first];
  for (final e in ski.skip(1)) {
    if (_daysBetween(e.day, out.last.day) > maxRest + 1) break;
    if (_daysBetween(e.day, ski.first.day) >= maxSpan) break;
    out.add(e);
  }
  if (out.length < 2) return null;
  final sinceLast = _daysBetween(ski.first.day, today);
  return Trip(out.reversed.toList(), current: sinceLast >= 0 && sinceLast <= 2);
}

/// What the bars of a [TripPanel] show.
enum TripMetric { vertical, distance, topSpeed }

double _value(TripMetric m, DayEntry e) => switch (m) {
  TripMetric.vertical => e.stats.verticalDescentM,
  TripMetric.distance => e.stats.skiDistanceM,
  TripMetric.topSpeed => e.stats.topSpeed,
};

String _format(TripMetric m, double v) => switch (m) {
  TripMetric.vertical => formatMetres(v),
  TripMetric.distance => formatDistance(v),
  TripMetric.topSpeed => formatSpeed(v),
};

String _unit(TripMetric m) => switch (m) {
  TripMetric.vertical => 'm',
  TripMetric.distance => distanceUnit,
  TripMetric.topSpeed => speedUnit,
};

String _spokenUnit(TripMetric m) => switch (m) {
  TripMetric.vertical => 'metres',
  TripMetric.distance => distanceUnitSpoken,
  TripMetric.topSpeed => speedUnitSpoken,
};

/// "3–5 DEC", "29 NOV – 5 DEC".
String tripRange(Trip t) {
  final a = dayFromKey(t.first), b = dayFromKey(t.last);
  final text = a.month == b.month
      ? '${a.day}–${DateFormat('d MMM').format(b)}'
      : '${DateFormat('d MMM').format(a)} – ${DateFormat('d MMM').format(b)}';
  return text.toUpperCase();
}

/// The trip day by day: its totals, a bar per day for vertical, distance or
/// top speed, and how the last day did against the one before. Tapping a
/// bar opens that day.
class TripPanel extends StatefulWidget {
  final Trip trip;
  final ValueChanged<int> onOpenDay;

  /// Make and offer the trip's picture; no button without it.
  final Future<void> Function()? onShare;
  const TripPanel({super.key, required this.trip, required this.onOpenDay, this.onShare});

  @override
  State<TripPanel> createState() => _TripPanelState();
}

class _TripPanelState extends State<TripPanel> {
  TripMetric _metric = TripMetric.vertical;
  bool _sharing = false;

  /// Reading the trip's days takes a moment: the button says so meanwhile.
  Future<void> _share() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      await widget.onShare!();
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final trip = widget.trip;
    final title = trip.current ? 'THIS TRIP' : 'LAST TRIP';
    final days = trip.totals.days;
    final values = [for (final e in trip.days) _value(_metric, e)];
    final total = values.fold<double>(0, (a, v) => a + v);
    final unit = _unit(_metric);
    const size = StatSize.compact;
    // The numbers follow the bars: the trip's total and a day's share of it,
    // or for speed the fastest moment and the days' tops averaged ("Per day"
    // too: "Average" would read as an average speed).
    final stats = <Widget>[
      switch (_metric) {
        TripMetric.vertical => InlineStat(label: 'Vertical', value: formatMetres(total), unit: unit, size: size),
        TripMetric.distance => InlineStat(label: 'Distance', value: formatDistance(total), unit: unit, size: size),
        TripMetric.topSpeed => InlineStat(
          label: 'Fastest',
          value: formatSpeed(trip.totals.topSpeed),
          unit: unit,
          size: size,
        ),
      },
      InlineStat(
        label: 'Per day',
        value: _format(_metric, total / values.length),
        unit: unit,
        color: AppColors.skiing,
        size: size,
      ),
    ];
    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(18, Space.lg, 18, Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            label:
                '${trip.current ? 'This trip' : 'Last trip'}, $days ${days == 1 ? 'day' : 'days'}, '
                '${DateFormat('d MMMM').format(dayFromKey(trip.first))} to ${DateFormat('d MMMM').format(dayFromKey(trip.last))}',
            container: true,
            excludeSemantics: true,
            child: ReadoutScale(
              child: Row(
                children: [
                  Text(title, maxLines: 1, style: AppType.label.copyWith(color: AppColors.accent)),
                  const SizedBox(width: Space.md),
                  // The rule gives way first, then the read-out shrinks.
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final style = AppType.monoLabel.copyWith(letterSpacing: 1);
                        final room = math.max(0.0, box.maxWidth - Space.md - Space.xs);
                        // The number of days only when it fits: the bars
                        // show them too.
                        final full = '${days == 1 ? '1 DAY' : '$days DAYS'} · ${tripRange(trip)}';
                        var painter = _text(full, style, MediaQuery.textScalerOf(context));
                        final text = painter.width <= room ? full : tripRange(trip);
                        if (text != full) {
                          painter.dispose();
                          painter = _text(text, style, MediaQuery.textScalerOf(context));
                        }
                        // A rule squeezed to a stub reads as a stray hyphen.
                        final rule = box.maxWidth - painter.width - Space.md >= 24;
                        painter.dispose();
                        return Row(
                          children: [
                            if (rule) ...[
                              const Expanded(child: Hairline()),
                              const SizedBox(width: Space.md),
                            ] else
                              const Spacer(),
                            ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: room),
                              child: ShrinkToFit(
                                alignment: Alignment.centerRight,
                                child: Text(
                                  text,
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.ellipsis,
                                  style: style,
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: Space.md),
          StatStrip(framed: false, stats: stats),
          const SizedBox(height: Space.lg),
          SegmentedControl<TripMetric>(
            options: const [
              SegmentOption(value: TripMetric.vertical, label: 'Vertical'),
              SegmentOption(value: TripMetric.distance, label: 'Distance'),
              SegmentOption(value: TripMetric.topSpeed, label: 'Top speed'),
            ],
            value: _metric,
            onChanged: (m) => setState(() => _metric = m),
          ),
          const SizedBox(height: Space.md),
          TripBars(trip: trip, metric: _metric, onOpenDay: widget.onOpenDay),
          _LastVsBefore(trip: trip, metric: _metric),
          if (widget.onShare != null) ...[
            const SizedBox(height: Space.md),
            SecondaryButton(
              label: 'Share this trip',
              icon: Icons.ios_share,
              color: AppColors.accent,
              busy: _sharing,
              onPressed: _share,
            ),
          ],
        ],
      ),
    );
  }
}

/// "SAT 5 VS FRI 4  ↗ +2,050 m": the newest day against the ski day before.
class _LastVsBefore extends StatelessWidget {
  final Trip trip;
  final TripMetric metric;
  const _LastVsBefore({required this.trip, required this.metric});

  @override
  Widget build(BuildContext context) {
    final days = trip.days;
    final last = days[days.length - 1], before = days[days.length - 2];
    final a = _value(metric, last), b = _value(metric, before);
    final diff = a - b;
    // Compared as shown: 77.4 against 77.4 is level, whatever the decimals.
    final shown = _format(metric, diff.abs());
    final level = double.tryParse(shown.replaceAll(',', '')) == 0;
    String name(int day) => DateFormat('EEE d').format(dayFromKey(day));
    final up = diff > 0;
    final text = level ? 'SAME' : '${formatSigned(diff, (v) => _format(metric, v))} ${_unit(metric)}';
    return Semantics(
      label:
          '${DateFormat('EEEE').format(dayFromKey(last.day))} against ${DateFormat('EEEE').format(dayFromKey(before.day))}: '
          '${level ? 'the same' : '$shown ${_spokenUnit(metric)} ${up ? 'more' : 'less'}'}',
      container: true,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(top: Space.md),
        child: Wrap(
          spacing: Space.sm,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('${name(last.day)} vs ${name(before.day)}', style: AppType.caption.copyWith(fontWeight: FontWeight.w600)),
            Pill(
              label: text,
              icon: level
                  ? Icons.trending_flat
                  : up
                  ? Icons.trending_up
                  : Icons.trending_down,
              color: up && !level ? AppColors.start : AppColors.textDim,
            ),
          ],
        ),
      ),
    );
  }
}

/// One bar per calendar day of the trip (rest days a dot on the floor), the
/// value over each bar when there is room, the best day in gold.
class TripBars extends StatelessWidget {
  final Trip trip;
  final TripMetric metric;
  final ValueChanged<int> onOpenDay;
  const TripBars({super.key, required this.trip, required this.metric, required this.onOpenDay});

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: Sizes.maxReadoutScale);
    final byDay = {for (final e in trip.days) e.day: e};
    final start = _utc(trip.first);
    final slots = [for (int i = 0; i < trip.span; i++) dayKey(start.add(Duration(days: i)))];
    final values = [for (final d in slots) byDay[d] == null ? null : _value(metric, byDay[d]!)];
    double best = 0;
    int? bestDay;
    for (int i = 0; i < slots.length; i++) {
      final v = values[i];
      if (v != null && v > best) {
        best = v;
        bestDay = slots[i];
      }
    }
    final spoken = [
      for (final e in trip.days)
        '${DateFormat('EEEE d').format(dayFromKey(e.day))}: ${_format(metric, _value(metric, e))} ${_spokenUnit(metric)}',
    ].join(', ');
    final height = 150 * ReadoutScale.of(context);
    return Semantics(
      label:
          'Bar chart of ${switch (metric) {
            TripMetric.vertical => 'vertical',
            TripMetric.distance => 'distance',
            TripMetric.topSpeed => 'top speed',
          }} by day. $spoken',
      container: true,
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, box) {
          final pitch = box.maxWidth / slots.length;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) {
              final i = (d.localPosition.dx / pitch).floor().clamp(0, slots.length - 1);
              if (byDay.containsKey(slots[i])) onOpenDay(slots[i]);
            },
            child: TweenAnimationBuilder<double>(
              // Bars rise again whenever the measure changes.
              key: ValueKey(metric),
              tween: Tween(begin: 0, end: 1),
              duration: Motion.of(context, Motion.slow),
              curve: Motion.standard,
              builder: (context, grow, _) => SizedBox(
                height: height,
                width: double.infinity,
                child: CustomPaint(
                  painter: _BarsPainter(
                    days: slots,
                    values: values,
                    labels: [for (final v in values) v == null ? null : _format(metric, v)],
                    best: bestDay,
                    latest: trip.last,
                    grow: grow,
                    scaler: scaler,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

TextPainter _text(String text, TextStyle style, TextScaler scaler) => TextPainter(
  text: TextSpan(text: text, style: style),
  textDirection: ui.TextDirection.ltr,
  textScaler: scaler,
  maxLines: 1,
)..layout();

class _BarsPainter extends CustomPainter {
  final List<int> days;
  final List<double?> values;
  final List<String?> labels;
  final int? best;
  final int latest;
  final double grow;
  final TextScaler scaler;

  _BarsPainter({
    required this.days,
    required this.values,
    required this.labels,
    required this.best,
    required this.latest,
    required this.grow,
    required this.scaler,
  });

  static const _gold = StarRating.gold;

  @override
  void paint(Canvas canvas, Size size) {
    final n = days.length;
    final pitch = size.width / n;
    final valueStyle = AppType.mono.copyWith(fontSize: 12, color: AppColors.text, fontWeight: FontWeight.w700);
    final dayStyle = AppType.monoLabel.copyWith(letterSpacing: 0.5);
    final numStyle = AppType.mono.copyWith(fontSize: 12, color: AppColors.textDim);
    // Weekday in three letters when they fit, else one.
    final wide = _text('WED', dayStyle, scaler).width + 4 <= pitch;
    final dayH = _text('W', dayStyle, scaler).height;
    final numH = _text('0', numStyle, scaler).height;
    final valueH = _text('0', valueStyle, scaler).height;
    final floor = size.height - dayH - numH - 8;
    final top = valueH + 6;
    final maxV = values.fold<double>(0, (a, v) => math.max(a, v ?? 0));
    final barW = math.min(pitch * 0.62, 34.0);

    final grid = Paint()
      ..color = AppColors.hairline
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, floor), Offset(size.width, floor), grid);

    final tops = List<double?>.filled(n, null);
    for (int i = 0; i < n; i++) {
      final cx = (i + 0.5) * pitch;
      final day = days[i];
      final date = dayFromKey(day);
      final v = values[i];
      final isBest = day == best && v != null && v > 0;
      final isLatest = day == latest;

      // Day name and number under the floor.
      final rest = v == null;
      final wd = DateFormat('EEE').format(date).toUpperCase();
      final dayTp = _text(
        wide ? wd : wd.substring(0, 1),
        dayStyle.copyWith(
          color: isLatest
              ? AppColors.text
              : rest
              ? AppColors.textFaint
              : null,
        ),
        scaler,
      );
      dayTp.paint(canvas, Offset(cx - dayTp.width / 2, floor + 5));
      final numTp = _text('${date.day}', numStyle.copyWith(color: rest ? AppColors.textFaint : null), scaler);
      numTp.paint(canvas, Offset(cx - numTp.width / 2, floor + 5 + dayH));

      if (rest) {
        canvas.drawCircle(Offset(cx, floor - 4), 2, Paint()..color = AppColors.textFaint);
        continue;
      }
      final h = maxV <= 0 ? 0.0 : (floor - top) * (v / maxV) * grow;
      final rect = RRect.fromRectAndCorners(
        Rect.fromLTWH(cx - barW / 2, floor - math.max(h, 2), barW, math.max(h, 2)),
        topLeft: const Radius.circular(5),
        topRight: const Radius.circular(5),
      );
      final color = isBest ? _gold : AppColors.skiing;
      canvas.drawRRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: isLatest || isBest
                ? [color, color.withValues(alpha: 0.55)]
                : [color.withValues(alpha: 0.55), color.withValues(alpha: 0.18)],
          ).createShader(rect.outerRect),
      );
      tops[i] = floor - math.max(h, 2);
    }

    // Values over the bars: every one when each fits its slot, else the
    // best and the latest day, the best first if they would collide.
    if (grow < 0.6) return;
    final allFit = labels.every((l) => l == null || _text(l, valueStyle, scaler).width + 4 <= pitch);
    final order = [days.indexOf(best ?? -1), days.indexOf(latest), if (allFit) ...List.generate(n, (i) => i)];
    final placed = <Rect>[];
    for (final i in order) {
      final label = i < 0 ? null : labels[i];
      if (label == null || tops[i] == null) continue;
      final color = days[i] == best
          ? _gold
          : days[i] == latest
          ? AppColors.text
          : AppColors.textDim;
      final tp = _text(label, valueStyle.copyWith(color: color), scaler);
      final x = ((i + 0.5) * pitch - tp.width / 2).clamp(0.0, math.max(0.0, size.width - tp.width)).toDouble();
      final r = Rect.fromLTWH(x, tops[i]! - tp.height - 3, tp.width, tp.height);
      if (placed.any((p) => p.inflate(2).overlaps(r))) continue;
      placed.add(r);
      tp.paint(canvas, r.topLeft);
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.grow != grow ||
      old.best != best ||
      old.latest != latest ||
      old.scaler != scaler ||
      !_same(old.values, values) ||
      !_same(old.days, days);

  static bool _same<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

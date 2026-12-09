import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/map_way.dart';
import '../../core/season.dart';
import '../day/pistes_card.dart';
import '../theme.dart';
import 'recap_model.dart';
import 'recap_paint.dart';

/// The picture of a ski day that gets sent to friends: where and when, the
/// track's shape, one big number, four small ones (a record marked on the
/// number it beat), the pistes and their colours. Laid out at its
/// [RecapFormat.size] so it looks the same on every phone, exported at
/// [RecapCard.pixelRatio] times that.
class DayRecapCard extends StatelessWidget {
  final DayRecap recap;
  final RecapFormat format;
  final RecapStyle style;
  final RecapHero hero;
  final TraceInk ink;

  const DayRecapCard({
    super.key,
    required this.recap,
    this.format = RecapFormat.portrait,
    this.style = RecapStyle.night,
    this.hero = RecapHero.vertical,
    this.ink = TraceInk.speed,
  });

  @override
  Widget build(BuildContext context) {
    final r = recap;
    final p = RecapPalette.of(style);
    final m = RecapMetrics.of(format);
    final figures = r.figures(hero);
    final shape = TraceShape.of(r.profile);
    final clock = DateFormat('HH:mm');
    String hm(int ms) => clock.format(DateTime.fromMillisecondsSinceEpoch(ms));
    final fastest = r.fastest;
    return RecapCard(
      format: format,
      palette: p,
      children: [
        RecapHeader(
          palette: p,
          metrics: m,
          kicker: [r.place ?? DateFormat('EEEE').format(r.date), if (r.tripDay != null) 'Day ${r.tripDay}'].join(' · '),
          title: r.place == null ? DateFormat('d MMMM yyyy').format(r.date) : DateFormat('EEEE d MMMM yyyy').format(r.date),
          aside: '${hm(r.stats.firstTime)}–${hm(r.stats.lastTime)}',
        ),
        Expanded(
          child: shape == null
              ? const SizedBox.expand()
              : SizedBox.expand(
                  child: CustomPaint(painter: TracePainter(shape, p, ink: ink, weight: m.trace, markPeak: m.peak)),
                ),
        ),
        RecapHeroFigure(figure: figures.first, palette: p, size: m.hero),
        SizedBox(height: m.gap),
        RecapFigureRow(figures: figures.skip(1).take(m.figures).toList(), palette: p, size: m.figure),
        SizedBox(height: m.gap + 2),
        RecapColourBar(colours: r.colours, palette: p),
        SizedBox(height: m.gap - 2),
        if (m.story && fastest != null && r.profile.runs.length > 1) ...[
          RecapLine(palette: p, label: 'Fastest run', value: fastest.name, trailing: '${formatSpeed(fastest.speed)} $speedUnit'),
          const SizedBox(height: 10),
        ],
        RecapFooter(
          palette: p,
          lead: r.pistes.isEmpty || m.square ? null : RecapPistesLine(pistes: r.pistes, palette: p, size: m.story ? 12.5 : 11.5),
        ),
      ],
    );
  }
}

/// The picture of a trip in the same hand as a day's: the days side by side
/// as small shapes (the best in gold), the totals, records, the fastest run
/// and the pistes.
class TripRecapCard extends StatelessWidget {
  final TripRecap recap;
  final RecapFormat format;
  final RecapStyle style;
  final RecapHero hero;
  final TraceInk ink;

  const TripRecapCard({
    super.key,
    required this.recap,
    this.format = RecapFormat.portrait,
    this.style = RecapStyle.night,
    this.hero = RecapHero.vertical,
    this.ink = TraceInk.speed,
  });

  @override
  Widget build(BuildContext context) {
    final r = recap;
    final p = RecapPalette.of(style);
    final m = RecapMetrics.of(format);
    final figures = r.figures(hero);
    final a = dayFromKey(r.trip.first), b = dayFromKey(r.trip.last);
    final range = a.month == b.month && a.year == b.year
        ? '${a.day}–${DateFormat('d MMMM yyyy').format(b)}'
        : a.year == b.year
            ? '${DateFormat('d MMM').format(a)} – ${DateFormat('d MMM yyyy').format(b)}'
            : '${DateFormat('d MMM yyyy').format(a)} – ${DateFormat('d MMM yyyy').format(b)}';
    final days = r.totals.days;
    String weekday(int day) => DateFormat('EEEE').format(dayFromKey(day));
    final best = r.trip.days.firstWhere((e) => e.day == r.bestDay);
    final lines = <Widget>[
      for (final t in r.records)
        RecapLine(
          palette: p,
          label: t.record.scope.label,
          gold: true,
          value: '${t.record.kindLabel} on ${weekday(t.day)}',
          trailing: switch (t.record.kind) {
            RecordKind.vertical => '${formatMetres(t.value)} m',
            RecordKind.topSpeed => '${formatSpeed(t.value)} $speedUnit',
            RecordKind.distance => '${formatDistance(t.value)} $distanceUnit',
            RecordKind.runs => '${t.value.round()}',
          },
        ),
      if (!r.records.any((t) => t.record.kind == RecordKind.vertical && t.day == best.day))
        RecapLine(palette: p, label: 'Best day', value: weekday(best.day), trailing: '${formatMetres(best.stats.verticalDescentM)} m'),
      if (r.fastest case final fast?)
        RecapLine(
          palette: p,
          label: 'Fastest run',
          value: '${fast.name} · ${DateFormat('EEE').format(dayFromKey(fast.day))}',
          trailing: '${formatSpeed(fast.speed)} $speedUnit',
        ),
    ];
    final shown = m.square ? const <Widget>[] : lines.take(m.story ? 3 : 2).toList();
    return RecapCard(
      format: format,
      palette: p,
      children: [
        RecapHeader(
          palette: p,
          metrics: m,
          kicker: [r.place ?? 'Ski trip', '$days ${days == 1 ? 'day' : 'days'}'].join(' · '),
          title: range,
        ),
        SizedBox(height: m.gap),
        Expanded(child: _DayStrip(recap: r, palette: p, ink: ink, values: !m.square)),
        SizedBox(height: m.gap),
        RecapHeroFigure(figure: figures.first, palette: p, size: m.hero * 0.92),
        SizedBox(height: m.gap),
        RecapFigureRow(figures: figures.skip(1).take(m.figures).toList(), palette: p, size: m.figure),
        if (shown.isNotEmpty) ...[
          SizedBox(height: m.gap),
          for (final (i, l) in shown.indexed) ...[
            if (i > 0) SizedBox(height: m.story ? 9 : 6),
            l,
          ],
        ],
        SizedBox(height: m.gap + 2),
        RecapColourBar(colours: r.colours, palette: p),
        SizedBox(height: m.gap - 2),
        RecapFooter(
          palette: p,
          lead: r.pistes.isEmpty || m.square ? null : RecapPistesLine(pistes: r.pistes, palette: p, size: 11.5),
        ),
      ],
    );
  }
}

/// Sizes of one format: one design, set larger where there is room.
class RecapMetrics {
  final bool story, square;

  /// The big number, the small ones, the trace's line weight.
  final double hero, figure, trace;

  /// How many small numbers.
  final int figures;
  final double gap, title, kicker;

  /// Whether the highest point is labelled on the trace.
  final bool peak;

  const RecapMetrics._({
    required this.story,
    required this.square,
    required this.hero,
    required this.figure,
    required this.trace,
    required this.figures,
    required this.gap,
    required this.title,
    required this.kicker,
    required this.peak,
  });

  static RecapMetrics of(RecapFormat f) => switch (f) {
        RecapFormat.portrait => const RecapMetrics._(
            story: false, square: false, hero: 72, figure: 21, trace: 2.5, figures: 4, gap: 12, title: 18, kicker: 10.5, peak: true),
        RecapFormat.story => const RecapMetrics._(
            story: true, square: false, hero: 92, figure: 23, trace: 2.8, figures: 4, gap: 16, title: 20, kicker: 11.5, peak: true),
        RecapFormat.square => const RecapMetrics._(
            story: false, square: true, hero: 60, figure: 20, trace: 2.2, figures: 3, gap: 10, title: 17, kicker: 10, peak: false),
      };
}

/// The days of a trip side by side: each day's shape, its weekday and
/// vertical, the best day framed in gold. A fortnight takes two rows.
class _DayStrip extends StatelessWidget {
  final TripRecap recap;
  final RecapPalette palette;
  final TraceInk ink;
  final bool values;
  const _DayStrip({required this.recap, required this.palette, required this.ink, required this.values});

  @override
  Widget build(BuildContext context) {
    final days = recap.days;
    final best = recap.bestDay;
    final perRow = days.length <= 7 ? days.length : (days.length / 2).ceil();
    final rows = (days.length / perRow).ceil();
    const gap = 6.0;
    return Column(
      children: [
        for (int row = 0; row < rows; row++) ...[
          if (row > 0) const SizedBox(height: gap),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (int k = 0; k < perRow; k++) ...[
                  if (k > 0) const SizedBox(width: gap),
                  Expanded(
                    child: row * perRow + k < days.length
                        ? _DayCell(
                            day: days[row * perRow + k],
                            best: days[row * perRow + k].day == best,
                            palette: palette,
                            ink: ink,
                            value: values,
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  final TripRecapDay day;
  final bool best, value;
  final RecapPalette palette;
  final TraceInk ink;
  const _DayCell({required this.day, required this.best, required this.palette, required this.ink, required this.value});

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final shape = day.profile == null ? null : TraceShape.of(day.profile!);
    final v = day.stats.verticalDescentM;
    return LayoutBuilder(builder: (context, box) {
      final narrow = box.maxWidth < 34;
      final wd = DateFormat('EEE').format(dayFromKey(day.day)).toUpperCase();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: p.ink.withValues(alpha: p.dark ? 0.035 : 0.03),
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: best ? p.gold : p.hairline, width: best ? 1.4 : 1),
              ),
              child: shape == null
                  ? null
                  : CustomPaint(
                      painter: TracePainter(shape, p,
                          ink: ink, weight: (box.maxWidth / 36).clamp(1.0, 1.7), markPeak: false, markEnds: false),
                    ),
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(narrow ? wd.substring(0, 1) : wd, maxLines: 1, style: recapCaps(8.5, best ? p.goldInk : p.dim)),
          ),
          if (value)
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                v >= 9950 ? '${(v / 1000).toStringAsFixed(1)}k' : formatMetres(v),
                maxLines: 1,
                style: recapText(10.5, best ? p.goldInk : p.ink, weight: FontWeight.w800, height: 1.25),
              ),
            ),
        ],
      );
    });
  }
}

/// The frame every picture shares: its size, the background, type kept from
/// the phone's text size, and a column of [children] inside the format's
/// margins.
class RecapCard extends StatelessWidget {
  final RecapFormat format;
  final RecapPalette palette;
  final List<Widget> children;
  const RecapCard({super.key, required this.format, required this.palette, required this.children});

  /// 3 x the layout size: 1080 pixels wide.
  static const double pixelRatio = 3;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    // The picture must not change with the phone's font-size setting.
    return MediaQuery.withNoTextScaling(
      child: Directionality(
        textDirection: ui.TextDirection.ltr,
        child: SizedBox.fromSize(
          size: format.size,
          child: DefaultTextStyle(
            // The app's sans, whatever the platform calls it.
            style: (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).merge(recapText(12, p.ink)),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: p.background,
                  stops: const [0, 0.55, 1],
                ),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CustomPaint(painter: RecapBackdrop(p)),
                  Padding(
                    padding: format.insets,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "LES MENUIRES · DAY 4" (and the time on the right) over the date.
class RecapHeader extends StatelessWidget {
  final RecapPalette palette;
  final RecapMetrics metrics;
  final String kicker;
  final String title;
  final String? aside;
  const RecapHeader({super.key, required this.palette, required this.metrics, required this.kicker, required this.title, this.aside});

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final m = metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(kicker.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: recapCaps(m.kicker, p.accent)),
            ),
            if (aside != null) ...[
              const SizedBox(width: 10),
              Text(aside!, maxLines: 1, style: recapMono(m.kicker, p.dim)),
            ],
          ],
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(title, maxLines: 1, style: recapText(m.title, p.ink, weight: FontWeight.w800, spacing: -0.2, height: 1.15)),
        ),
      ],
    );
  }
}

/// The big number: its label (and record) over it, its unit beside it.
class RecapHeroFigure extends StatelessWidget {
  final RecapFigure figure;
  final RecapPalette palette;
  final double size;
  const RecapHeroFigure({super.key, required this.figure, required this.palette, required this.size});

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final record = figure.record;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Text(figure.label.toUpperCase(), maxLines: 1, style: recapCaps(11.5, p.accent)),
            if (record != null) ...[
              const SizedBox(width: 8),
              Flexible(child: RecapRecordChip(record: record, palette: p)),
            ],
          ],
        ),
        // Heavy figures carry side bearing: nudge the number onto the
        // margin its label starts at.
        Transform.translate(
          offset: Offset(-size * 0.03, 0),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.bottomLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  figure.value,
                  maxLines: 1,
                  style: recapText(size, p.ink, weight: FontWeight.w900, spacing: -size * 0.04, height: 1.02),
                ),
                if (figure.unit != null) ...[
                  SizedBox(width: size * 0.08),
                  Text(figure.unit!, maxLines: 1, style: recapText(size * 0.3, p.dim, weight: FontWeight.w800)),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// "★ SEASON BEST" in gold.
class RecapRecordChip extends StatelessWidget {
  final RecapRecord record;
  final RecapPalette palette;
  const RecapRecordChip({super.key, required this.record, required this.palette});

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 2, 7, 2),
      decoration: BoxDecoration(
        color: p.gold.withValues(alpha: p.dark ? 0.16 : 0.3),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.star_rounded, size: 11, color: p.goldInk),
          const SizedBox(width: 2),
          Flexible(
            child: Text(record.scope.label.toUpperCase(),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: recapCaps(8.5, p.goldInk, weight: FontWeight.w900)),
          ),
        ],
      ),
    );
  }
}

/// The other numbers, spread across the width (scaled down together when a
/// value is long). A number that set a record says so under its label.
class RecapFigureRow extends StatelessWidget {
  final List<RecapFigure> figures;
  final RecapPalette palette;
  final double size;
  const RecapFigureRow({super.key, required this.figures, required this.palette, this.size = 21});

  @override
  Widget build(BuildContext context) {
    final p = palette;
    if (figures.isEmpty) return const SizedBox.shrink();
    final anyRecord = figures.any((f) => f.record != null);
    return LayoutBuilder(builder: (context, box) {
      final cells = [
        for (final f in figures)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(f.value, maxLines: 1, style: recapText(size, p.ink, weight: FontWeight.w800, spacing: -0.4, height: 1.1)),
                  if (f.unit != null) ...[
                    SizedBox(width: size * 0.12),
                    Text(f.unit!, maxLines: 1, style: recapText(size * 0.5, p.dim, weight: FontWeight.w700)),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(f.label.toUpperCase(), maxLines: 1, style: recapCaps(8.5, p.dim)),
              if (anyRecord) ...[
                const SizedBox(height: 4),
                if (f.record != null) RecapRecordChip(record: f.record!, palette: p) else const SizedBox(height: 15),
              ],
            ],
          ),
      ];
      return FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: box.maxWidth),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: cells,
          ),
        ),
      );
    });
  }
}

/// "● Léo Lacroix ×2  ● Jerusalem  ● Biolley  +3": as many of the most
/// skied pistes as fit on one line, then how many more.
class RecapPistesLine extends StatelessWidget {
  final List<PisteSkied> pistes;
  final RecapPalette palette;
  final double size;
  const RecapPistesLine({super.key, required this.pistes, required this.palette, this.size = 12});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: size * 1.5,
      width: double.infinity,
      child: CustomPaint(painter: _PistesPainter(pistes, palette, size, DefaultTextStyle.of(context).style)),
    );
  }
}

class _PistesPainter extends CustomPainter {
  final List<PisteSkied> pistes;
  final RecapPalette palette;
  final double size;

  /// The card's own type, which a painter does not inherit.
  final TextStyle base;
  _PistesPainter(this.pistes, this.palette, this.size, this.base);

  TextPainter _tp(String text, TextStyle style) =>
      TextPainter(text: TextSpan(text: text, style: style), textDirection: ui.TextDirection.ltr, maxLines: 1)..layout();

  @override
  void paint(Canvas canvas, Size box) {
    final p = palette;
    final nameStyle = base.merge(recapText(size, p.ink, weight: FontWeight.w700));
    final timesStyle = base.merge(recapText(size * 0.92, p.accent, weight: FontWeight.w800));
    final moreStyle = base.merge(recapText(size, p.dim, weight: FontWeight.w700));
    final dotR = size * 0.34, gapDot = size * 0.42, gapItem = size * 1.0;
    final items = [
      for (final piste in pistes.take(6))
        (piste, _tp(piste.name, nameStyle), piste.times > 1 ? _tp('×${piste.times}', timesStyle) : null),
    ];
    double itemW((PisteSkied, TextPainter, TextPainter?) it) =>
        dotR * 2 + gapDot + it.$2.width + (it.$3 == null ? 0 : size * 0.25 + it.$3!.width);
    // As many as fit with "+rest" after them.
    int n = items.length;
    TextPainter? more;
    while (n > 0) {
      final rest = pistes.length - n;
      more?.dispose();
      more = rest > 0 ? _tp('+$rest', moreStyle) : null;
      final w = items.take(n).fold<double>(0, (a, it) => a + itemW(it)) + gapItem * (n - 1) + (more == null ? 0 : gapItem + more.width);
      if (w <= box.width) break;
      n--;
    }
    final cy = box.height / 2;
    double x = 0;
    if (n == 0 && items.isNotEmpty) {
      // Not even one name fits whole: the first, cut short.
      final it = items.first;
      p.dot(canvas, Offset(dotR, cy), it.$1.difficulty, dotR);
      final cut = TextPainter(
        text: TextSpan(text: it.$1.name, style: nameStyle),
        textDirection: ui.TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(0, box.width - dotR * 2 - gapDot));
      cut.paint(canvas, Offset(dotR * 2 + gapDot, cy - cut.height / 2));
      cut.dispose();
    }
    for (int i = 0; i < n; i++) {
      final it = items[i];
      p.dot(canvas, Offset(x + dotR, cy), it.$1.difficulty, dotR);
      x += dotR * 2 + gapDot;
      it.$2.paint(canvas, Offset(x, cy - it.$2.height / 2));
      x += it.$2.width;
      if (it.$3 != null) {
        x += size * 0.25;
        it.$3!.paint(canvas, Offset(x, cy - it.$3!.height / 2));
        x += it.$3!.width;
      }
      x += gapItem;
    }
    if (n > 0) more?.paint(canvas, Offset(x, cy - more.height / 2));
    more?.dispose();
    for (final it in items) {
      it.$2.dispose();
      it.$3?.dispose();
    }
  }

  @override
  bool shouldRepaint(_PistesPainter old) =>
      !identical(old.pistes, pistes) || old.palette != palette || old.size != size || old.base != base;
}

/// Vertical by piste colour as the rule above the footer; a plain rule when
/// no colour is known.
class RecapColourBar extends StatelessWidget {
  final List<({Difficulty? difficulty, double vertical})> colours;
  final RecapPalette palette;
  const RecapColourBar({super.key, required this.colours, required this.palette});

  @override
  Widget build(BuildContext context) {
    final p = palette;
    if (colours.isEmpty) return Container(height: 1, color: p.hairline);
    final total = colours.fold<double>(0, (a, c) => a + c.vertical);
    Color colour(Difficulty? d) => switch (d) {
          Difficulty.advanced => p.dark ? const Color(0xFFE8E8E8) : p.ink,
          null => p.faint.withValues(alpha: 0.5),
          _ => difficultyColor(d),
        };
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: SizedBox(
        height: 3,
        child: Row(
          children: [
            for (int i = 0; i < colours.length; i++) ...[
              if (i > 0) const SizedBox(width: 2),
              Expanded(
                flex: (colours[i].vertical / total * 1000).round().clamp(1, 1000),
                child: ColoredBox(color: colour(colours[i].difficulty), child: const SizedBox.expand()),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A labelled line: "FASTEST  Léo Lacroix  87.5 km/h".
class RecapLine extends StatelessWidget {
  final RecapPalette palette;
  final String label;
  final String value;
  final String? trailing;

  /// A record: the label in gold with a star.
  final bool gold;
  const RecapLine({super.key, required this.palette, required this.label, required this.value, this.trailing, this.gold = false});

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 92,
          child: Row(
            children: [
              if (gold) ...[Icon(Icons.star_rounded, size: 11, color: p.goldInk), const SizedBox(width: 2)],
              Flexible(
                child: Text(label.toUpperCase(),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: recapCaps(8.5, gold ? p.goldInk : p.dim)),
              ),
            ],
          ),
        ),
        Expanded(
          child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: recapText(12.5, p.ink, weight: FontWeight.w700)),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 8),
          Text(trailing!, maxLines: 1, style: recapText(12.5, p.ink, weight: FontWeight.w800)),
        ],
      ],
    );
  }
}

/// [lead] (the pistes, the fastest run) on the left, the wordmark on the
/// right.
class RecapFooter extends StatelessWidget {
  final RecapPalette palette;
  final Widget? lead;
  const RecapFooter({super.key, required this.palette, this.lead});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: lead ?? const SizedBox.shrink()),
        const SizedBox(width: 14),
        Wordmark(palette: palette, size: 12),
      ],
    );
  }
}

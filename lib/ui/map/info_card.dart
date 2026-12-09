import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/terrain.dart';
import '../theme.dart';
import '../widgets.dart';
import 'map_panel.dart';
import 'slope_view.dart';

/// What was tapped on the map, in three bands under its name: the numbers,
/// whether it is open, and my rating; then room for an action.
class MapInfoCard extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String title;

  /// What it is, under a name ("Blue piste", "Chairlift"); null when the
  /// title already says it.
  final String? kind;

  /// Its numbers, label over value, in [factColumns] equal columns: a fact
  /// that arrives late takes an empty column and moves nothing.
  final List<MapFact> facts;
  final int factColumns;

  /// Its heights from end to end, under the numbers, in [color].
  final HeightProfile? profile;

  /// Open or closed in a word ("OPEN", "OPENS 09:10"), a tag in
  /// [statusColor] at the head of the status line.
  final String? badge;

  /// The hours, after the [badge] ("until 16:30").
  final String? status;
  final Color? statusColor;

  /// Minutes until it closes, when that is soon: said loudest on the line.
  final int? closingIn;

  /// Small print under the status ("Checked 1 h ago").
  final String? meta;

  /// My stars (see `RatingRow`), set off by a hairline.
  final Widget? rating;

  /// An action at the bottom, the full width of the card.
  final Widget? footer;
  final VoidCallback onClose;
  const MapInfoCard({
    super.key,
    required this.color,
    required this.icon,
    required this.title,
    required this.onClose,
    this.kind,
    this.facts = const [],
    this.factColumns = 3,
    this.profile,
    this.status,
    this.statusColor,
    this.badge,
    this.closingIn,
    this.meta,
    this.rating,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final hasStatus = badge != null || status != null;
    return MapPanel(
      radius: Radii.lg,
      // The stars' targets carry their own room below.
      padding: EdgeInsets.fromLTRB(Space.md, Space.sm, Space.xxs, rating != null && footer == null ? Space.xs : Space.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconDisc(icon: icon, color: color, size: 40),
              const SizedBox(width: Space.md),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.heading.copyWith(fontSize: 18, height: 1.2)),
                    if (kind != null)
                      Text(kind!,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.caption.copyWith(fontSize: 13, height: 1.3)),
                  ],
                ),
              ),
              IconButton(
                onPressed: onClose,
                tooltip: 'Close',
                icon: const Icon(Icons.close, size: Sizes.icon, color: AppColors.textDim),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: Space.md - Space.xxs),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (facts.isNotEmpty) ...[
                  const SizedBox(height: Space.sm),
                  _FactRow(facts: facts, columns: math.max(factColumns, facts.length)),
                ],
                // The profile comes with the drop: it opens out, then fades in.
                AnimatedSize(
                  duration: Motion.of(context),
                  curve: Motion.standard,
                  alignment: Alignment.topCenter,
                  child: AnimatedSwitcher(
                    duration: Motion.of(context, Motion.slow),
                    child: profile == null
                        ? const SizedBox(width: double.infinity)
                        : Padding(
                            key: const ValueKey('profile'),
                            padding: const EdgeInsets.only(top: Space.sm + 2),
                            child: HeightProfileStrip(profile: profile!, color: color),
                          ),
                  ),
                ),
                if (hasStatus) ...[
                  const SizedBox(height: Space.md),
                  _StatusLine(
                    badge: badge,
                    status: status,
                    color: statusColor ?? AppColors.textDim,
                    closingIn: closingIn,
                    meta: meta,
                  ),
                ],
                if (rating != null) ...[
                  const SizedBox(height: Space.sm),
                  const Hairline(),
                  rating!,
                ],
                if (footer != null) ...[
                  SizedBox(height: rating == null ? Space.md : Space.xxs),
                  footer!,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A way seen from the side, as low as a line of text: its heights at the
/// ends beside it, the higher end's at the top.
class HeightProfileStrip extends StatelessWidget {
  final HeightProfile profile;
  final Color color;
  const HeightProfileStrip({super.key, required this.profile, required this.color});

  static const double height = 30;

  @override
  Widget build(BuildContext context) {
    final first = profile.heightM.first, last = profile.heightM.last;
    // The two ends' heights as a small axis on the right, the higher at the
    // top: the profile keeps the width and starts under the numbers.
    final style = AppType.mono.copyWith(fontSize: 11, height: 1.1, color: AppColors.textDim);
    Widget mark(double h) => Text('${formatMetres(h)} m', maxLines: 1, style: style);
    return Semantics(
      label: 'Profile from ${formatMetres(first)} to ${formatMetres(last)} metres',
      excludeSemantics: true,
      child: ReadoutScale(
        child: SizedBox(
          // Room for both heights at larger text.
          height: height * ReadoutScale.of(context),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: CustomPaint(painter: _ProfilePainter(profile, color))),
              const SizedBox(width: Space.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [mark(math.max(first, last)), mark(math.min(first, last))],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfilePainter extends CustomPainter {
  final HeightProfile profile;
  final Color color;
  _ProfilePainter(this.profile, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final at = profile.atM, hs = profile.heightM;
    final top = profile.top, bottom = profile.bottom;
    // A nearly flat way stays nearly flat: never stretch less than 60 m.
    final range = math.max(top - bottom, 60.0);
    const pad = 2.0;
    Offset p(int i) => Offset(at[i] / profile.lengthM * size.width, pad + (top - hs[i]) / range * (size.height - 2 * pad));
    final line = Path()..moveTo(p(0).dx, p(0).dy);
    for (int i = 1; i < at.length; i++) {
      line.lineTo(p(i).dx, p(i).dy);
    }
    final area = Path.from(line)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.42), color.withValues(alpha: 0.05)],
        ).createShader(Offset.zero & size),
    );
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(line, stroke);
    // The steepest stretch drawn bolder.
    final s = profile.steepest;
    final steep = Path()..moveTo(p(s.from).dx, p(s.from).dy);
    for (int i = s.from + 1; i <= s.to; i++) {
      steep.lineTo(p(i).dx, p(i).dy);
    }
    canvas.drawPath(steep, stroke..strokeWidth = 3.4);
  }

  @override
  bool shouldRepaint(_ProfilePainter old) => !identical(old.profile, profile) || old.color != color;
}

/// A card's numbers side by side, hairlines between them.
class _FactRow extends StatelessWidget {
  final List<MapFact> facts;
  final int columns;
  const _FactRow({required this.facts, required this.columns});

  @override
  Widget build(BuildContext context) {
    // One label size across the card: "DISTANCE" is not fitted down alone.
    if (columns < 4 || facts.length < 4) return SameLabelSize(child: _row(context, facts, columns));
    // Four numbers in a narrow card (a small phone, large text): two rows of
    // two, rather than "TOP SPE…".
    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth / ReadoutScale.of(context) >= 300) return SameLabelSize(child: _row(context, facts, columns));
      return SameLabelSize(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _row(context, facts.sublist(0, 2), 2),
            const SizedBox(height: Space.sm),
            _row(context, facts.sublist(2), 2),
          ],
        ),
      );
    });
  }

  Widget _row(BuildContext context, List<MapFact> facts, int columns) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int i = 0; i < columns; i++) ...[
            if (i > 0 && i < facts.length) ...[
              const Hairline.vertical(),
              const SizedBox(width: Space.sm + 2),
            ] else if (i > 0)
              const SizedBox(width: Space.sm + 3),
            Expanded(
              child: AnimatedSwitcher(
                duration: Motion.of(context),
                child: i < facts.length
                    ? InlineStat(
                        key: ValueKey(facts[i].label),
                        label: facts[i].label,
                        value: facts[i].value,
                        unit: facts[i].unit,
                        size: StatSize.compact,
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Open or closed and the hours on one line, the warning when it shuts soon,
/// and how old the news is, quietly, under the hours.
class _StatusLine extends StatelessWidget {
  static const _words = TextStyle(fontSize: 14, height: 1.35, fontWeight: FontWeight.w600, fontFeatures: AppType.tabular);
  final String? badge, status, meta;
  final Color color;
  final int? closingIn;
  const _StatusLine({required this.badge, required this.status, required this.color, this.closingIn, this.meta});

  @override
  Widget build(BuildContext context) {
    final closingIn = this.closingIn;
    final badge = this.badge;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (badge != null) ...[
          StatusTag(label: badge, color: color),
          const SizedBox(width: Space.sm + 2),
        ] else
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 6, Space.sm, 0),
            child: Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: Space.sm + 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    // Words, not read-outs: sans, with figures that line up.
                    if (status != null) Text(status!, style: _words.copyWith(color: AppColors.text)),
                    if (closingIn != null)
                      Text('Closes in ${formatMinutesLeft(closingIn)}',
                          style: _words.copyWith(fontWeight: FontWeight.w800, color: AppColors.warning)),
                  ],
                ),
                if (meta != null) Text(meta!, style: _words.copyWith(fontSize: 13, color: AppColors.textDim)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// A quiet label and my stars at the end of the row, each star a glove-sized
/// target: the rating line of a map card.
class RatingRow extends StatelessWidget {
  /// "My rating", or the piste's name when a run went down several.
  final String label;
  final bool caps;
  final int? stars;
  final ValueChanged<int> onRate;
  const RatingRow({super.key, required this.label, required this.stars, required this.onRate, this.caps = true});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      // A glove-sized target per star; a touch narrower on the smallest
      // phones, so that the label still has room.
      final width = ((box.maxWidth - 84) / 5).clamp(40.0, Sizes.tap - 4);
      return Row(
        children: [
          Expanded(
            child: ReadoutScale(
              child: ShrinkToFit(
                child: Text(
                  caps ? label.toUpperCase() : label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: caps ? AppType.label.copyWith(fontSize: 12, letterSpacing: 1) : AppType.caption.copyWith(fontSize: 13),
                ),
              ),
            ),
          ),
          StarRating(size: 24, tapSize: Size(width, Sizes.tap - 4), stars: stars, onRate: onRate),
        ],
      );
    });
  }
}

/// Open or closed in a word: a small solid tag that reads over the map.
class StatusTag extends StatelessWidget {
  final String label;
  final Color color;
  const StatusTag({super.key, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(7, 3, 8, 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(Radii.sm),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 5),
          Text(label, maxLines: 1, style: TextStyle(fontSize: 12, height: 1.2, fontWeight: FontWeight.w900, letterSpacing: 1, color: color)),
        ],
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';

import 'animated_number.dart';
import 'fit.dart';
import 'panel.dart';
import 'tokens.dart';

/// How loud a stat is. Pick by importance, not by available space:
/// one [hero] per screen at most, [standard] for the numbers people came for,
/// [compact] for the supporting cast.
enum StatSize {
  hero(124, AppType.readoutXl, 18, 20),
  standard(96, AppType.readoutLg, 16, 18),
  compact(76, AppType.readoutMd, 13, 16);

  const StatSize(this.height, this.valueStyle, this.unitSize, this.iconSize);

  /// Tile height at text scale 1 (see [StatGrid]).
  final double height;
  final TextStyle valueStyle;
  final double unitSize;
  final double iconSize;
}

/// A labelled number on its own card: "TOP SPEED 87.5 km/h".
///
/// `StatTile(label:, value:)` shows a ready-made string; `StatTile.number`
/// takes the number and a formatter and eases between values. Lay tiles out
/// with [StatGrid], which gives them the right height.
class StatTile extends StatelessWidget {
  final String label;
  final String? value;
  final double? number;
  final String Function(double)? format;
  final String? unit;
  final IconData? icon;

  /// Colours the icon and the value (activity colours, mostly).
  final Color? color;
  final StatSize size;
  final VoidCallback? onTap;

  const StatTile({
    super.key,
    required this.label,
    required String this.value,
    this.unit,
    this.icon,
    this.color,
    this.size = StatSize.standard,
    this.onTap,
  }) : number = null,
       format = null;

  const StatTile.number({
    super.key,
    required this.label,
    required double this.number,
    required String Function(double) this.format,
    this.unit,
    this.icon,
    this.color,
    this.size = StatSize.standard,
    this.onTap,
  }) : value = null;

  @override
  Widget build(BuildContext context) {
    final compact = size == StatSize.compact;
    return ReadoutScale(
      child: SurfaceCard(
        onTap: onTap,
        padding: compact ? const EdgeInsets.fromLTRB(12, 8, 12, 8) : const EdgeInsets.fromLTRB(14, 10, 14, 10),
        child: _StatBody(
          label: label,
          value: value,
          number: number,
          format: format,
          unit: unit,
          icon: icon,
          color: color,
          valueStyle: size.valueStyle,
          unitSize: size.unitSize,
          iconSize: size.iconSize,
          labelStyle: compact ? AppType.label.copyWith(fontSize: 12, letterSpacing: 1) : AppType.label,
          center: false,
        ),
      ),
    );
  }
}

/// A labelled number without a card of its own, for use inside a panel, a
/// row or a [StatStrip]: "VERTICAL 312 m".
class InlineStat extends StatelessWidget {
  final String label;
  final String? value;
  final double? number;
  final String Function(double)? format;
  final String? unit;
  final IconData? icon;
  final Color? color;

  /// [StatSize.hero] 38 px, [StatSize.standard] 28 px, [StatSize.compact] 20 px.
  final StatSize size;
  final bool center;

  const InlineStat({
    super.key,
    required this.label,
    required String this.value,
    this.unit,
    this.icon,
    this.color,
    this.size = StatSize.standard,
    this.center = false,
  }) : number = null,
       format = null;

  const InlineStat.number({
    super.key,
    required this.label,
    required double this.number,
    required String Function(double) this.format,
    this.unit,
    this.icon,
    this.color,
    this.size = StatSize.standard,
    this.center = false,
  }) : value = null;

  @override
  Widget build(BuildContext context) {
    final style = switch (size) {
      StatSize.hero => AppType.readoutLg,
      StatSize.standard => AppType.readoutMd,
      StatSize.compact => AppType.readoutSm,
    };
    return ReadoutScale(
      child: _StatBody(
        label: label,
        value: value,
        number: number,
        format: format,
        unit: unit,
        icon: icon,
        color: color,
        valueStyle: style,
        unitSize: size == StatSize.hero ? 16 : 13,
        iconSize: 14,
        labelStyle: AppType.label.copyWith(fontSize: 12, letterSpacing: 1),
        center: center,
      ),
    );
  }
}

class _StatBody extends StatelessWidget {
  final String label;
  final String? value;
  final double? number;
  final String Function(double)? format;
  final String? unit;
  final IconData? icon;
  final Color? color;
  final TextStyle valueStyle;
  final TextStyle labelStyle;
  final double unitSize;
  final double iconSize;
  final bool center;

  const _StatBody({
    required this.label,
    required this.value,
    required this.number,
    required this.format,
    required this.unit,
    required this.icon,
    required this.color,
    required this.valueStyle,
    required this.labelStyle,
    required this.unitSize,
    required this.iconSize,
    required this.center,
  });

  @override
  Widget build(BuildContext context) {
    final text = value ?? format!(number!);
    final style = valueStyle.copyWith(color: color ?? AppColors.text);
    return Semantics(
      label:
          '$label: $text${unit == null
              ? ''
              : unit == '%'
              ? '%'
              : ' $unit'}',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: center ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: center ? MainAxisSize.min : MainAxisSize.max,
            children: [
              if (icon != null) ...[
                Icon(icon, size: iconSize, color: color ?? AppColors.textDim),
                const SizedBox(width: 6),
              ],
              // A long label shrinks before it is cut ("LIFT VERTICAL" in a
              // narrow tile at a large text size).
              Flexible(
                child: ShrinkToFit(
                  alignment: center ? Alignment.center : Alignment.centerLeft,
                  child: Text(
                    label.toUpperCase(),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: labelStyle,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.xxs),
          // A fixed line for the value: when a long number is scaled down to
          // fit, the label above stays level with its neighbours'.
          SizedBox(
            height: MediaQuery.textScalerOf(context).scale(style.fontSize!) * (style.height ?? 1.2),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: center ? Alignment.center : Alignment.centerLeft,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  if (number != null)
                    AnimatedNumber(value: number!, format: format!, style: style)
                  else
                    Text(text, maxLines: 1, style: style),
                  if (unit != null) ...[
                    // "41%", "12 km/h".
                    if (unit != '%') SizedBox(width: unitSize >= 16 ? 5 : 4),
                    Text(unit!, style: AppType.unit.copyWith(fontSize: unitSize)),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Lays [StatTile]s out in equal columns with the height their [size] needs
/// (which grows with the text scale, so big numbers never clip).
/// The tiles' own `size` should match [size].
class StatGrid extends StatelessWidget {
  final List<Widget> tiles;
  final int columns;
  final StatSize size;

  const StatGrid({super.key, required this.tiles, this.columns = 2, this.size = StatSize.standard});

  @override
  Widget build(BuildContext context) {
    final height = size.height * ReadoutScale.of(context);
    final grid = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < tiles.length; i += columns) ...[
          if (i > 0) const SizedBox(height: Space.sm),
          SizedBox(
            height: height,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (int c = 0; c < columns; c++) ...[
                  if (c > 0) const SizedBox(width: Space.sm),
                  Expanded(child: i + c < tiles.length ? tiles[i + c] : const SizedBox.shrink()),
                ],
              ],
            ),
          ),
        ],
      ],
    );
    return SameLabelSize(child: grid);
  }
}

/// Two to four [InlineStat]s side by side in one card, separated by
/// hairlines: the "headline numbers" of something.
///
/// [framed] false drops the card so the strip can sit inside another panel.
///
/// Columns are equal unless [flex] gives each its share (a one-digit count
/// needs less room than "12,345 m").
class StatStrip extends StatelessWidget {
  final List<Widget> stats;
  final List<int>? flex;
  final bool framed;
  final Color? tint;

  /// Left and right inset of an unframed strip, to line it up with the
  /// content of flat sections around it.
  final double inset;

  const StatStrip({super.key, required this.stats, this.flex, this.framed = true, this.tint, this.inset = 0});

  @override
  Widget build(BuildContext context) {
    assert(flex == null || flex!.length == stats.length, 'one flex per stat');
    final row = IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int i = 0; i < stats.length; i++) ...[
            if (i > 0) ...[const Hairline.vertical(), const SizedBox(width: Space.md)],
            Expanded(
              flex: flex?[i] ?? 1,
              child: Padding(
                padding: EdgeInsets.only(right: i == stats.length - 1 ? 0 : Space.sm),
                child: stats[i],
              ),
            ),
          ],
        ],
      ),
    );
    // One label size along the strip.
    if (!framed) {
      return Padding(padding: EdgeInsets.symmetric(horizontal: inset), child: SameLabelSize(child: row));
    }
    return SurfaceCard(tint: tint, padding: const EdgeInsets.fromLTRB(14, 12, 14, 12), child: SameLabelSize(child: row));
  }
}

/// One share of a [SplitBar].
class SplitPart {
  final String label;

  /// Size of the share (any unit; only proportions matter).
  final double amount;

  /// The amount as text ("1h 12m").
  final String text;
  final Color color;

  /// What this part is made of. With more than one kind that has an amount
  /// the part can be opened out to show them.
  final List<SplitPart> of;
  const SplitPart({
    required this.label,
    required this.amount,
    required this.text,
    required this.color,
    this.of = const [],
  });
}

/// How a whole divides into parts: a segmented bar with a legend underneath
/// (time skiing / on lifts / stopped). Empty parts keep their legend entry.
/// A part made of more than one kind ([SplitPart.of]) has a chevron: tapping
/// it splits that part of the bar and opens its kinds underneath.
class SplitBar extends StatefulWidget {
  final List<SplitPart> parts;
  const SplitBar({super.key, required this.parts});

  @override
  State<SplitBar> createState() => _SplitBarState();
}

class _SplitBarState extends State<SplitBar> {
  /// Label of the part that is opened out.
  String? _open;

  static List<SplitPart> _kinds(SplitPart p) => [
    for (final c in p.of)
      if (c.amount > 0) c,
  ];

  Widget _bar(List<SplitPart> shown, double total, {double height = 10, double gap = 3}) => SizedBox(
    height: height,
    child: total <= 0
        ? DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.hairline,
              borderRadius: BorderRadius.all(Radius.circular(height / 2)),
            ),
          )
        : LayoutBuilder(
            builder: (context, box) {
              final usable = box.maxWidth - gap * (shown.length - 1);
              return Row(
                children: [
                  for (int i = 0; i < shown.length; i++) ...[
                    if (i > 0) SizedBox(width: gap),
                    AnimatedContainer(
                      duration: Motion.of(context, Motion.slow),
                      curve: Motion.standard,
                      // The last part takes whatever rounding left over.
                      width: i == shown.length - 1 ? null : (usable * shown[i].amount / total).floorToDouble(),
                      constraints: const BoxConstraints(minWidth: 4),
                      decoration: BoxDecoration(color: shown[i].color, borderRadius: BorderRadius.circular(height / 2)),
                    ).expandedIf(i == shown.length - 1),
                  ],
                ],
              );
            },
          ),
  );

  @override
  Widget build(BuildContext context) {
    final parts = widget.parts;
    final total = parts.fold<double>(0, (a, p) => a + (p.amount > 0 ? p.amount : 0));
    bool opens(SplitPart p) => _kinds(p).length > 1;
    final open = parts.where((p) => p.label == _open && opens(p)).firstOrNull;
    final shown = [
      for (final p in parts)
        if (identical(p, open)) ..._kinds(p) else if (p.amount > 0) p,
    ];
    return ReadoutScale(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(child: _bar(shown, total)),
          const SizedBox(height: Space.sm + 2),
          SameLabelSize(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final p in parts)
                  Expanded(
                    child: Semantics(
                      label: '${p.label} ${p.text}',
                      button: opens(p),
                      expanded: opens(p) ? identical(p, open) : null,
                      excludeSemantics: true,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: opens(p) ? () => setState(() => _open = identical(p, open) ? null : p.label) : null,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(color: p.color, shape: BoxShape.circle),
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: ShrinkToFit(
                                    child: Text(
                                      p.label.toUpperCase(),
                                      maxLines: 1,
                                      softWrap: false,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppType.label.copyWith(fontSize: 12, letterSpacing: 1),
                                    ),
                                  ),
                                ),
                                if (opens(p))
                                  AnimatedRotation(
                                    turns: identical(p, open) ? 0.5 : 0,
                                    duration: Motion.of(context, Motion.base),
                                    child: const Icon(Icons.expand_more, size: 18, color: AppColors.textDim),
                                  ),
                              ],
                            ),
                            const SizedBox(height: Space.xxs),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(p.text, maxLines: 1, style: AppType.readoutSm),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          AnimatedSize(
            duration: Motion.of(context, Motion.base),
            curve: Motion.standard,
            alignment: Alignment.topCenter,
            child: open == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: Space.md),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceHigh.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(Radii.sm),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // The part on its own scale: a short queue still shows.
                          ExcludeSemantics(
                            child: _bar(_kinds(open), _kinds(open).fold(0, (a, c) => a + c.amount), height: 7, gap: 2),
                          ),
                          const SizedBox(height: Space.sm),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Row(
                              children: [
                                for (final c in _kinds(open)) ...[
                                  if (!identical(c, _kinds(open).first)) const SizedBox(width: Space.lg),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 7,
                                        height: 7,
                                        decoration: BoxDecoration(color: c.color, shape: BoxShape.circle),
                                      ),
                                      const SizedBox(width: 6),
                                      Text.rich(
                                        TextSpan(
                                          children: [
                                            TextSpan(
                                              text: '${c.label} ',
                                              style: const TextStyle(color: AppColors.textDim),
                                            ),
                                            TextSpan(
                                              text: c.text,
                                              style: const TextStyle(
                                                color: AppColors.text,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ],
                                        ),
                                        style: const TextStyle(fontSize: 13, height: 1.2),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

extension on Widget {
  Widget expandedIf(bool expand) => expand ? Expanded(child: this) : this;
}

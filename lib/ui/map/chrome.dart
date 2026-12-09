import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/map_way.dart';
import '../../core/terrain.dart';
import '../../services/app.dart';
import '../theme.dart';
import '../widgets.dart';
import 'map_style.dart';
import 'slope_view.dart';

/// Everything that floats over the map, built from the shared design system.
/// What is local here is what the system has no part for: a square icon
/// button, a tappable pill, the legend, the attribution line, track badges.

/// A [GlassPanel] lifted off the map by a shadow.
class MapPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? tint;
  final bool glow;
  final VoidCallback? onTap;
  final String? semanticLabel;
  const MapPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm),
    this.radius = Radii.md,
    this.tint,
    this.glow = false,
    this.onTap,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(radius), boxShadow: Glow.overlay),
      child: GlassPanel(
        padding: padding,
        radius: radius,
        tint: tint,
        glow: glow,
        onTap: onTap,
        semanticLabel: semanticLabel,
        child: child,
      ),
    );
  }
}

/// A square map control, [Sizes.tap] on a side.
class MapButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  /// Lit in the accent colour (e.g. "following me").
  final bool active;
  const MapButton({super.key, required this.icon, required this.tooltip, required this.onPressed, this.active = false});

  static const double size = Sizes.tap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: MapPanel(
        padding: EdgeInsets.zero,
        tint: active ? AppColors.accent : null,
        glow: active,
        onTap: onPressed,
        semanticLabel: tooltip,
        // The panel's edge is part of the 48 dp.
        child: SizedBox.square(
          dimension: size - 3,
          child: Icon(icon, size: Sizes.icon + 2, color: active ? AppColors.accent : AppColors.text),
        ),
      ),
    );
  }
}

/// North, on a map that has been turned: a needle that points to it, and a
/// tap puts north back up. Nothing at all while the map is north-up.
class MapCompass extends StatelessWidget {
  final MapController controller;
  const MapCompass({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<MapEvent>(
      stream: controller.mapEventStream,
      builder: (context, _) {
        final double turn;
        try {
          turn = controller.camera.rotation;
        } catch (_) {
          return const SizedBox.shrink(); // Not on a map yet.
        }
        if (turn.abs() % 360 < 0.5) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: Space.sm),
          child: Tooltip(
            message: 'North up',
            child: MapPanel(
              padding: EdgeInsets.zero,
              onTap: () => controller.rotate(0),
              semanticLabel: 'North up',
              child: SizedBox.square(
                dimension: MapButton.size - 3,
                child: Transform.rotate(
                  angle: turn * math.pi / 180,
                  child: const Icon(Icons.navigation, size: Sizes.icon + 2, color: AppColors.accent),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A vertical stack of [MapButton]s.
class MapButtonColumn extends StatelessWidget {
  final List<Widget> children;
  const MapButtonColumn({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(height: Space.sm),
          children[i],
        ],
      ],
    );
  }
}

/// The map's legend: the speed scale of my track, and on a tap what the piste
/// colours and lift symbols mean.
class MapLegend extends StatelessWidget {
  final MapPalette palette;
  final bool showSpeed;
  final bool showPistes;
  final bool open;
  final VoidCallback onToggle;

  /// Some ways on the map are drawn closed: say what that looks like.
  final bool showClosed;

  /// Some pistes carry my stars.
  final bool showRated;

  const MapLegend({
    super.key,
    required this.palette,
    required this.showSpeed,
    required this.showPistes,
    required this.open,
    required this.onToggle,
    this.showClosed = false,
    this.showRated = false,
  });

  static const double _width = 176;

  /// Finds the legend in tests.
  static const tapKey = ValueKey('map-legend');

  @override
  Widget build(BuildContext context) {
    if (!showSpeed && !showPistes) return const SizedBox.shrink();
    final expanded = open && showPistes;
    return ReadoutScale(
      child: MapPanel(
        key: tapKey,
        padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.md, Space.sm),
        onTap: showPistes ? onToggle : null,
        semanticLabel: showPistes ? (expanded ? 'Map legend, shown' : 'Map legend') : null,
        child: SizedBox(
          width: _width,
          child: EaseSize(
            alignment: Alignment.bottomLeft,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (expanded) ...[
                  // Without the speed scale, its header (and the way to fold
                  // the key away) moves to the top.
                  if (!showSpeed) ...[_header('PISTES', null), const SizedBox(height: Space.sm)],
                  _pisteKey(),
                  const SizedBox(height: Space.sm),
                  _liftKey(),
                  if (showClosed || showRated) ...[
                    const SizedBox(height: Space.sm),
                    _stateKey(),
                  ],
                  if (showSpeed) const Padding(padding: EdgeInsets.symmetric(vertical: Space.sm), child: Hairline()),
                ],
                // Folded, the speed scale is one line: the map keeps its
                // corner, and a tap opens the full key.
                if (showSpeed) expanded || !showPistes ? _speedKey() : _compactSpeedKey(),
                if (!showSpeed && !expanded) _collapsedPisteKey(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static final _label = AppType.monoLabel.copyWith(letterSpacing: 1.2, height: 1.1);
  static final _item = AppType.caption.copyWith(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.text, height: 1.1);
  static final _scale = AppType.mono.copyWith(fontSize: 12, color: AppColors.text, height: 1.1);

  /// Gap between a symbol and its word: wider than the gaps inside a dashed
  /// symbol, so the two do not read as one.
  static const double _gap = 7;

  /// "SPEED  km/h ⌄": a label, an aside, and the chevron when the key folds.
  Widget _header(String label, String? aside) {
    return Row(
      children: [
        Expanded(child: Text(label, style: _label)),
        if (aside != null) Text(aside, style: _label.copyWith(letterSpacing: 0)),
        if (showPistes) ...[
          const SizedBox(width: Space.xs),
          Icon(open ? Icons.expand_more : Icons.expand_less, size: Sizes.iconSm, color: AppColors.textDim),
        ],
      ],
    );
  }

  Widget _speedKey() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _header('SPEED', speedUnit),
        const SizedBox(height: 6),
        Container(
          height: 7,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            gradient: LinearGradient(colors: speedGradientColors),
          ),
        ),
        const SizedBox(height: Space.xs),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('0', style: _scale),
            Text(speedScaleLabels.mid, style: _scale),
            Text(speedScaleLabels.top, style: _scale),
          ],
        ),
      ],
    );
  }

  /// "0 ▬▬▬ 80+ km/h ⌃": the speed scale on one line, as tall as a glove
  /// needs to tap it open.
  Widget _compactSpeedKey() {
    return SizedBox(
      height: Sizes.tap - 2 * Space.sm,
      child: Row(
        children: [
          Text('0', style: _scale),
          const SizedBox(width: 6),
          Expanded(
            child: Container(
              height: 7,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                gradient: LinearGradient(colors: speedGradientColors),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(speedScaleLabels.top, style: _scale),
          const SizedBox(width: Space.xs),
          Text(speedUnit, style: _label.copyWith(letterSpacing: 0)),
          const SizedBox(width: Space.xxs),
          const Icon(Icons.expand_less, size: Sizes.iconSm, color: AppColors.textDim),
        ],
      ),
    );
  }

  Widget _collapsedPisteKey() {
    return Row(
      children: [
        for (final d in const [Difficulty.novice, Difficulty.easy, Difficulty.intermediate, Difficulty.advanced]) ...[
          _swatch(d),
          const SizedBox(width: 5),
        ],
        const Spacer(),
        Text('PISTES', style: _label),
        const SizedBox(width: Space.xxs),
        const Icon(Icons.expand_less, size: Sizes.iconSm, color: AppColors.textDim),
      ],
    );
  }

  Widget _swatch(Difficulty difficulty) {
    final black = difficulty == Difficulty.advanced;
    if (difficulty == Difficulty.freeride) {
      // Dotted, as on the map.
      return SizedBox(
        width: 16,
        height: 6,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (int i = 0; i < 3; i++)
              Container(width: 4, height: 4, decoration: BoxDecoration(color: palette.piste(difficulty), shape: BoxShape.circle)),
          ],
        ),
      );
    }
    return Container(
      width: 16,
      height: 6,
      decoration: BoxDecoration(
        color: palette.piste(difficulty),
        borderRadius: BorderRadius.circular(3),
        border: black ? Border.all(color: const Color(0xFFE8E8E8), width: 1) : null,
      ),
    );
  }

  Widget _pisteKey() {
    Widget item(Difficulty difficulty, String name) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _swatch(difficulty),
            const SizedBox(width: _gap),
            Text(name, style: _item),
          ],
        );
    return Wrap(
      spacing: 10,
      runSpacing: 7,
      children: [
        item(Difficulty.novice, 'Green'),
        item(Difficulty.easy, 'Blue'),
        item(Difficulty.intermediate, 'Red'),
        item(Difficulty.advanced, 'Black'),
        item(Difficulty.freeride, 'Route'),
      ],
    );
  }

  Widget _stateKey() {
    return Wrap(
      spacing: 10,
      runSpacing: 7,
      children: [
        if (showClosed)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(width: 22, height: 9, child: CustomPaint(painter: _ClosedSymbol(palette))),
              const SizedBox(width: _gap),
              Text('Closed', style: _item),
            ],
          ),
        if (showRated)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.star_rounded, size: 15, color: StarRating.gold),
              const SizedBox(width: 3),
              Text('My rating', style: _item),
            ],
          ),
      ],
    );
  }

  Widget _liftKey() {
    Widget item(Widget symbol, String name) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(width: 22, height: 9, child: symbol),
            const SizedBox(width: _gap),
            Text(name, style: _item),
          ],
        );
    return Wrap(
      spacing: 10,
      runSpacing: 7,
      children: [
        item(const CustomPaint(painter: _LiftSymbol(_LiftSymbolKind.cabin)), 'Gondola'),
        item(const CustomPaint(painter: _LiftSymbol(_LiftSymbolKind.chair)), 'Chair'),
        item(const CustomPaint(painter: _LiftSymbol(_LiftSymbolKind.surface)), 'Drag'),
        item(const CustomPaint(painter: _LiftSymbol(_LiftSymbolKind.mine)), 'My lifts'),
      ],
    );
  }
}

/// A closed piste as the map draws it: faded colour, barred.
class _ClosedSymbol extends CustomPainter {
  final MapPalette palette;
  const _ClosedSymbol(this.palette);

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final line = Paint()
      ..strokeWidth = 4
      ..color = palette.easy.withValues(alpha: 0.5);
    canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    line
      ..color = AppColors.surface.withValues(alpha: 0.85)
      ..strokeWidth = 4.6;
    for (double x = 4; x < size.width; x += 9) {
      canvas.drawLine(Offset(x, y), Offset(x + 4.5, y), line);
    }
  }

  @override
  bool shouldRepaint(_ClosedSymbol old) => !identical(old.palette, palette);
}

enum _LiftSymbolKind { cabin, chair, surface, mine }

/// The lift line styles of the map, in miniature.
class _LiftSymbol extends CustomPainter {
  final _LiftSymbolKind kind;
  const _LiftSymbol(this.kind);

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final line = Paint()
      ..color = kind == _LiftSymbolKind.mine ? AppColors.lift : const Color(0xFFDCE3EA)
      ..strokeWidth = kind == _LiftSymbolKind.mine ? 2.4 : 1.6;
    switch (kind) {
      case _LiftSymbolKind.cabin:
        canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
        // Round cabins, each with a chevron ahead of it, as on the map.
        final ahead = Paint()
          ..color = line.color
          ..strokeWidth = 1.4
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        for (final x in [4.0, size.width - 9]) {
          canvas.drawCircle(Offset(x, y), 2.5, line);
          canvas.drawPath(
              Path()
                ..moveTo(x + 4.2, y - 2.6)
                ..lineTo(x + 6.8, y)
                ..lineTo(x + 4.2, y + 2.6),
              ahead);
        }
      case _LiftSymbolKind.chair:
        canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
        _chevrons(canvas, size, y, line, 6.2);
      case _LiftSymbolKind.surface:
        for (double x = 0; x < size.width; x += 7) {
          canvas.drawLine(Offset(x, y), Offset(x + 4, y), line);
        }
        _chevrons(canvas, size, y, line, 14);
      case _LiftSymbolKind.mine:
        for (double x = 0; x < size.width; x += 9) {
          canvas.drawLine(Offset(x, y), Offset(x + 5.5, y), line);
        }
    }
  }

  void _chevrons(Canvas canvas, Size size, double y, Paint line, double every) {
    final stroke = Paint()
      ..color = line.color
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (double x = 4; x < size.width - 1; x += every) {
      canvas.drawPath(
          Path()
            ..moveTo(x - 1.8, y - 3.2)
            ..lineTo(x + 1.8, y)
            ..lineTo(x - 1.8, y + 3.2),
          stroke);
    }
  }

  @override
  bool shouldRepaint(_LiftSymbol old) => old.kind != kind;
}

/// Who made the map data. Always on screen, never under another control.
class MapAttribution extends StatelessWidget {
  final String text;
  final bool darkMap;
  const MapAttribution({super.key, required this.text, required this.darkMap});

  static const double height = 16;

  @override
  Widget build(BuildContext context) {
    final color = darkMap ? const Color(0xFFC4CDD6) : const Color(0xFF2A3038);
    final halo = darkMap ? const Color(0xE6000000) : const Color(0xE6FFFFFF);
    // The one text below the 12 px floor: a credit line, not a read-out, and
    // it has to fit beside the legend on a small phone.
    return MediaQuery.withNoTextScaling(
      child: SizedBox(
        height: height,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: Text(
            text,
            maxLines: 1,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
              shadows: [
                Shadow(color: halo, blurRadius: 2),
                Shadow(color: halo, blurRadius: 4),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A pill in the map's top bar that can be tapped: a friend (go to them), the
/// state of the friend sync. The shared `Pill` is a tag, not an action, and is
/// translucent, which does not read over a map.
class MapPill extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String? detail;
  final VoidCallback? onTap;

  /// The label is cut with an ellipsis beyond this width (names in a row of
  /// pills); a pill on its own can afford more.
  final double maxLabelWidth;

  /// Working on it: a small spinner in place of the icon.
  final bool busy;
  const MapPill({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.label,
    this.detail,
    this.onTap,
    this.maxLabelWidth = 110,
    this.busy = false,
  });

  /// Height of the tap target; the pill itself is slimmer.
  static const double height = Sizes.tap;

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;
    return MergeSemantics(
      child: Semantics(
        button: onTap != null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap == null
              ? null
              : () {
                  Haptics.tick();
                  onTap();
                },
          child: SizedBox(
            height: height,
            child: Center(
              widthFactor: 1,
              child: ReadoutScale(
                child: MapPanel(
                  radius: Radii.pill,
                  padding: const EdgeInsets.fromLTRB(10, 7, 13, 7),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      busy
                          ? SizedBox.square(
                              dimension: Sizes.iconSm + 2,
                              child: Padding(
                                padding: const EdgeInsets.all(2),
                                child: CircularProgressIndicator(strokeWidth: 2, color: iconColor),
                              ),
                            )
                          : Icon(icon, size: Sizes.iconSm + 2, color: iconColor),
                      const SizedBox(width: 6),
                      // Narrower still where the pill has less room.
                      Flexible(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: maxLabelWidth),
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.caption.copyWith(fontWeight: FontWeight.w700, color: AppColors.text, height: 1.15),
                          ),
                        ),
                      ),
                      if (detail != null) ...[
                        const SizedBox(width: 6),
                        Text(detail!, style: AppType.mono.copyWith(fontSize: 12, height: 1.15)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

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

/// A small round badge pinned to the track (start, finish).
class TrackBadge extends StatelessWidget {
  final IconData icon;
  final Color color;
  const TrackBadge({super.key, required this.icon, required this.color});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surfaceLow,
        shape: BoxShape.circle,
        border: Border.all(color: color, width: 1.6),
        boxShadow: Glow.overlay,
      ),
      child: Center(child: Icon(icon, size: 13, color: color)),
    );
  }
}

/// A point picked on the track (the moment under the finger on a chart): a
/// white dot with a dark ring, readable on the track's colours and on every
/// map style, and clearly not my own position.
class TrackMarker extends StatelessWidget {
  const TrackMarker({super.key});

  static const double size = 18;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.surfaceLow, width: 3),
        boxShadow: Glow.overlay,
      ),
    );
  }
}

/// The fastest moment of the day, pinned where it happened.
class TopSpeedBadge extends StatelessWidget {
  final String kmh;
  const TopSpeedBadge({super.key, required this.kmh});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.surfaceLow,
          borderRadius: BorderRadius.circular(Radii.pill),
          border: Border.all(color: speedGradientColors.last, width: 1.4),
          boxShadow: Glow.overlay,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(5, 2, 7, 2),
          child: MediaQuery.withNoTextScaling(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.bolt, size: 13, color: speedGradientColors.last),
                const SizedBox(width: 1),
                Text(kmh, style: AppType.mono.copyWith(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.text, height: 1.1)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom sheet: map style, pistes on/off, the way to offline maps.
Future<void> showMapLayersSheet(
  BuildContext context, {
  required bool pistesShown,
  required ValueChanged<bool> onPistesChanged,
  required VoidCallback onOfflineMaps,
}) {
  bool pistes = pistesShown;
  return showAppSheet<void>(
    context,
    title: 'Map',
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        void setPistes(bool v) {
          setSheet(() => pistes = v);
          onPistesChanged(v);
        }

        return ListenableBuilder(
          listenable: MapPrefs.instance,
          builder: (ctx, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionHeader('STYLE'),
              Row(
                children: [
                  for (final s in MapStyle.values) ...[
                    if (s != MapStyle.values.first) const SizedBox(width: Space.sm),
                    Expanded(child: _StyleChoice(style: s, selected: MapPrefs.instance.style == s)),
                  ],
                ],
              ),
              const SizedBox(height: Space.lg),
              RowGroup(
                children: [
                  ListRow(
                    leading: const Icon(Icons.downhill_skiing),
                    title: 'Pistes and lifts',
                    subtitle: 'Drawn from OpenStreetMap data',
                    trailing: Switch(value: pistes, onChanged: setPistes),
                    onTap: () => setPistes(!pistes),
                  ),
                  const SavedMapsOnlyRow(),
                  ListRow(
                    leading: const Icon(Icons.download_for_offline_outlined),
                    title: 'Offline maps',
                    subtitle: 'Save an area for use without signal',
                    onTap: () {
                      Navigator.of(ctx).pop();
                      onOfflineMaps();
                    },
                  ),
                ],
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// The data saver switch, the same in the layers sheet and on the Offline
/// maps screen.
class SavedMapsOnlyRow extends StatelessWidget {
  final bool card;
  const SavedMapsOnlyRow({super.key, this.card = false});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: MapPrefs.instance,
      builder: (context, _) {
        final on = MapPrefs.instance.savedMapsOnly;
        void set(bool v) {
          MapPrefs.instance.setSavedMapsOnly(v);
          // At once, also with no map on screen to pass it on.
          App.instance.tiles.allowNetwork = !v;
        }

        return ListRow(
          card: card,
          leading: const Icon(Icons.cloud_off_outlined),
          title: 'Use saved maps only',
          subtitle: 'Browse without downloading, for roaming or a small data plan. Areas you save still download.',
          subtitleLines: 3,
          chevron: false,
          trailing: Switch(value: on, onChanged: set),
          onTap: () => set(!on),
        );
      },
    );
  }
}

class _StyleChoice extends StatelessWidget {
  final MapStyle style;
  final bool selected;
  const _StyleChoice({required this.style, required this.selected});

  @override
  Widget build(BuildContext context) {
    final p = style.palette;
    final color = selected ? AppColors.accent : AppColors.text;
    return SurfaceCard(
      padding: const EdgeInsets.all(Space.xs + 2),
      tint: selected ? AppColors.accent : null,
      onTap: () => MapPrefs.instance.setStyle(style),
      semanticLabel: '${style.label} map${selected ? ', selected' : ''}',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(Radii.sm),
            child: SizedBox(
              height: 56,
              child: ColoredBox(
                color: p.background,
                child: CustomPaint(painter: _StylePreview(p), child: const SizedBox.expand()),
              ),
            ),
          ),
          const SizedBox(height: Space.sm),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(style.icon, size: Sizes.iconSm, color: selected ? AppColors.accent : AppColors.textDim),
                const SizedBox(width: 5),
                Text(style.label, style: AppType.caption.copyWith(fontWeight: FontWeight.w700, color: color)),
              ],
            ),
          ),
          const SizedBox(height: Space.xxs),
        ],
      ),
    );
  }
}

/// Three pistes and a lift on the style's background: enough to tell the
/// styles apart at a glance.
class _StylePreview extends CustomPainter {
  final MapPalette palette;
  const _StylePreview(this.palette);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    void piste(Color c, Color casing, List<Offset> pts) {
      final path = Path()..moveTo(pts[0].dx * w, pts[0].dy * h);
      path.cubicTo(pts[1].dx * w, pts[1].dy * h, pts[2].dx * w, pts[2].dy * h, pts[3].dx * w, pts[3].dy * h);
      final stroke = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawPath(
          path,
          stroke
            ..strokeWidth = 5
            ..color = casing);
      canvas.drawPath(
          path,
          stroke
            ..strokeWidth = 3
            ..color = c);
    }

    piste(palette.easy, palette.pisteCasing,
        const [Offset(0.12, 0.2), Offset(0.3, 0.5), Offset(0.1, 0.7), Offset(0.35, 0.88)]);
    piste(palette.intermediate, palette.pisteCasing,
        const [Offset(0.45, 0.15), Offset(0.4, 0.5), Offset(0.65, 0.55), Offset(0.6, 0.9)]);
    piste(palette.advanced, palette.advancedCasing,
        const [Offset(0.8, 0.15), Offset(0.95, 0.4), Offset(0.7, 0.6), Offset(0.88, 0.85)]);
    canvas.drawLine(
        Offset(w * 0.08, h * 0.9),
        Offset(w * 0.92, h * 0.1),
        Paint()
          ..color = palette.lift
          ..strokeWidth = 1.4);
  }

  @override
  bool shouldRepaint(_StylePreview old) => !identical(old.palette, palette);
}

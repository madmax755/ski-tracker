
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/map_way.dart';
import '../theme.dart';
import '../widgets.dart';
import 'map_panel.dart';
import 'map_style.dart';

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

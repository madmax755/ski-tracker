import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'map_style.dart';

/// Everything that floats over the map lives here, small and in one place, so
/// it can move onto the shared design system in one go.

const _panelColor = Color(0xE60A0D11);
const _mono = TextStyle(fontFamily: monoFamily, fontFamilyFallback: monoFallback);

/// A near-black translucent panel with a hairline border.
class MapPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? borderColor;
  const MapPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    this.radius = 14,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _panelColor,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? AppColors.hairline),
        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 10, offset: Offset(0, 2))],
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// A square map control: 46 dp, big enough for a gloved thumb.
class MapButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  /// Lit in the accent colour (e.g. "following me").
  final bool active;
  const MapButton({super.key, required this.icon, required this.tooltip, required this.onPressed, this.active = false});

  static const double size = 46;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: active ? AppColors.accent : _panelColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: active ? AppColors.accent : AppColors.hairline),
          ),
          elevation: 3,
          shadowColor: Colors.black,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: SizedBox(
              width: size,
              height: size,
              child: Icon(icon, size: 24, color: active ? Colors.black : AppColors.text),
            ),
          ),
        ),
      ),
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
          if (i > 0) const SizedBox(height: 8),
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

  const MapLegend({
    super.key,
    required this.palette,
    required this.showSpeed,
    required this.showPistes,
    required this.open,
    required this.onToggle,
  });

  static const double _width = 168;

  /// Finds the legend in tests.
  static const tapKey = ValueKey('map-legend');

  @override
  Widget build(BuildContext context) {
    if (!showSpeed && !showPistes) return const SizedBox.shrink();
    final expanded = open && showPistes;
    return Semantics(
      button: showPistes,
      label: 'Map legend',
      child: GestureDetector(
        key: tapKey,
        behavior: HitTestBehavior.opaque,
        onTap: showPistes ? onToggle : null,
        child: MapPanel(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 7),
          child: SizedBox(
            width: _width,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (expanded) ...[
                  _pisteKey(),
                  const SizedBox(height: 7),
                  _liftKey(),
                  if (showSpeed) const Padding(padding: EdgeInsets.symmetric(vertical: 7), child: _Rule()),
                ],
                if (showSpeed) _speedKey(),
                if (!showSpeed && !expanded) _collapsedPisteKey(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static final _label = _mono.copyWith(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppColors.textDim, height: 1.1);

  Widget _speedKey() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(child: Text('SPEED', style: _label.copyWith(letterSpacing: 1.1))),
            Text('km/h', style: _label),
            if (showPistes) ...[
              const SizedBox(width: 4),
              Icon(open ? Icons.expand_more : Icons.expand_less, size: 14, color: AppColors.textDim),
            ],
          ],
        ),
        const SizedBox(height: 5),
        Container(
          height: 7,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            gradient: LinearGradient(colors: speedGradientColors),
          ),
        ),
        const SizedBox(height: 3),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('0', style: _label.copyWith(color: AppColors.text)),
            Text('40', style: _label.copyWith(color: AppColors.text)),
            Text('80+', style: _label.copyWith(color: AppColors.text)),
          ],
        ),
      ],
    );
  }

  Widget _collapsedPisteKey() {
    return Row(
      children: [
        for (final d in const ['novice', 'easy', 'intermediate', 'advanced']) ...[
          _swatch(d),
          const SizedBox(width: 5),
        ],
        const Spacer(),
        Text('PISTES', style: _label.copyWith(letterSpacing: 1.1)),
        const SizedBox(width: 2),
        const Icon(Icons.expand_less, size: 14, color: AppColors.textDim),
      ],
    );
  }

  Widget _swatch(String difficulty) {
    final black = difficulty == 'advanced';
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
    Widget item(String difficulty, String name) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _swatch(difficulty),
            const SizedBox(width: 5),
            Text(name, style: _label.copyWith(color: AppColors.text)),
          ],
        );
    return Wrap(
      spacing: 10,
      runSpacing: 6,
      children: [
        item('novice', 'Green'),
        item('easy', 'Blue'),
        item('intermediate', 'Red'),
        item('advanced', 'Black'),
        item('freeride', 'Route'),
      ],
    );
  }

  Widget _liftKey() {
    Widget item(Widget symbol, String name) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(width: 22, height: 9, child: symbol),
            const SizedBox(width: 5),
            Text(name, style: _label.copyWith(color: AppColors.text)),
          ],
        );
    return Wrap(
      spacing: 10,
      runSpacing: 6,
      children: [
        item(const CustomPaint(painter: _LiftSymbol(_LiftSymbolKind.cabin)), 'Gondola'),
        item(const CustomPaint(painter: _LiftSymbol(_LiftSymbolKind.chair)), 'Chair'),
        item(const CustomPaint(painter: _LiftSymbol(_LiftSymbolKind.surface)), 'Drag'),
        item(const CustomPaint(painter: _LiftSymbol(_LiftSymbolKind.mine)), 'My lift rides'),
      ],
    );
  }
}

class _Rule extends StatelessWidget {
  const _Rule();
  @override
  Widget build(BuildContext context) => const SizedBox(height: 1, child: ColoredBox(color: AppColors.hairline));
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
        for (final x in [5.0, size.width - 5]) {
          canvas.drawCircle(Offset(x, y), 2.4, line);
        }
      case _LiftSymbolKind.chair:
        canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
        for (double x = 3; x < size.width; x += 5.3) {
          canvas.drawLine(Offset(x, y - 3), Offset(x, y + 3), line);
        }
      case _LiftSymbolKind.surface:
        for (double x = 0; x < size.width; x += 7) {
          canvas.drawLine(Offset(x, y), Offset(x + 4, y), line);
        }
      case _LiftSymbolKind.mine:
        for (double x = 0; x < size.width; x += 9) {
          canvas.drawLine(Offset(x, y), Offset(x + 5.5, y), line);
        }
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
    final color = darkMap ? const Color(0xFFB8C2CC) : const Color(0xFF2A3038);
    final halo = darkMap ? const Color(0xE6000000) : const Color(0xE6FFFFFF);
    return SizedBox(
      height: height,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerRight,
        child: Text(
          text,
          maxLines: 1,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: color,
            shadows: [
              Shadow(color: halo, blurRadius: 2),
              Shadow(color: halo, blurRadius: 4),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small pill in the top bar: a friend, or the state of the friend sync.
class MapPill extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String? detail;
  final VoidCallback? onTap;
  const MapPill({super.key, required this.icon, required this.iconColor, required this.label, this.detail, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          // Tall enough to hit with a glove even though the pill looks slim.
          constraints: const BoxConstraints(minHeight: 40),
          child: Center(
            widthFactor: 1,
            child: MapPanel(
              radius: 999,
              padding: const EdgeInsets.fromLTRB(9, 6, 12, 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 16, color: iconColor),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 110),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.text, height: 1.1),
                    ),
                  ),
                  if (detail != null) ...[
                    const SizedBox(width: 6),
                    Text(detail!, style: _mono.copyWith(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textDim, height: 1.1)),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What was tapped on the map: a title, a line of read-outs, a way to close.
class MapInfoCard extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback onClose;
  final VoidCallback? onTap;
  const MapInfoCard({
    super.key,
    required this.color,
    required this.icon,
    required this.title,
    required this.detail,
    required this.onClose,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: MapPanel(
        padding: const EdgeInsets.fromLTRB(10, 6, 2, 6),
        child: Row(
          children: [
            Container(width: 4, height: 34, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: 9),
            Icon(icon, size: 20, color: AppColors.textDim),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.text, height: 1.15)),
                  if (detail.isNotEmpty)
                    Text(detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _mono.copyWith(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.textDim, height: 1.3)),
                ],
              ),
            ),
            IconButton(
              onPressed: onClose,
              tooltip: 'Close',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.close, size: 20, color: AppColors.textDim),
            ),
          ],
        ),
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
        color: _panelColor,
        shape: BoxShape.circle,
        border: Border.all(color: color, width: 1.6),
        boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 4)],
      ),
      child: Center(child: Icon(icon, size: 13, color: color)),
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
          color: _panelColor,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: speedGradientColors.last, width: 1.4),
          boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 4)],
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(5, 2, 7, 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.bolt, size: 13, color: speedGradientColors.last),
              const SizedBox(width: 1),
              Text(kmh, style: _mono.copyWith(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.text, height: 1.1)),
            ],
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
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    showDragHandle: true,
    builder: (ctx) {
      bool pistes = pistesShown;
      return StatefulBuilder(
        builder: (ctx, setSheet) => ListenableBuilder(
          listenable: MapPrefs.instance,
          builder: (ctx, _) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('MAP STYLE',
                      style: _mono.copyWith(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1.2, color: AppColors.textDim)),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      for (final s in MapStyle.values) ...[
                        if (s != MapStyle.values.first) const SizedBox(width: 8),
                        Expanded(child: _StyleChoice(style: s, selected: MapPrefs.instance.style == s)),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Pistes and lifts'),
                    subtitle: const Text('Drawn from OpenStreetMap data'),
                    value: pistes,
                    onChanged: (v) {
                      setSheet(() => pistes = v);
                      onPistesChanged(v);
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.download_for_offline_outlined),
                    title: const Text('Offline maps'),
                    subtitle: const Text('Save this area for use without signal'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      onOfflineMaps();
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _StyleChoice extends StatelessWidget {
  final MapStyle style;
  final bool selected;
  const _StyleChoice({required this.style, required this.selected});

  @override
  Widget build(BuildContext context) {
    final p = style.palette;
    return Semantics(
      button: true,
      selected: selected,
      label: '${style.label} map',
      child: GestureDetector(
        onTap: () => MapPrefs.instance.setStyle(style),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 58,
              decoration: BoxDecoration(
                color: p.background,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: selected ? AppColors.accent : AppColors.hairline, width: selected ? 2.2 : 1),
              ),
              child: CustomPaint(painter: _StylePreview(p), child: const SizedBox.expand()),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(style.icon, size: 15, color: selected ? AppColors.accent : AppColors.textDim),
                const SizedBox(width: 5),
                Text(style.label,
                    style: TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w700, color: selected ? AppColors.accent : AppColors.text)),
              ],
            ),
          ],
        ),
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

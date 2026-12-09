import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'map_panel.dart';
import 'map_style.dart';

export 'info_card.dart';
export 'legend.dart';
export 'map_panel.dart';

/// Everything that floats over the map, built from the shared design system.
/// What is local here is what the system has no part for: a square icon
/// button, a tappable pill, the legend, the attribution line, track badges.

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
          AppScope.of(context).tiles.allowNetwork = !v;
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

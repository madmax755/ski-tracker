import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';

import '../../core/tile_math.dart';
import '../theme.dart';
import 'geometry.dart';

/// My position: a dot that glides from fix to fix, a beam in the direction of
/// travel and a disc the size of the GPS uncertainty.
class MeLayer extends StatefulWidget {
  final LatLng position;

  /// Course over ground in degrees, null when unknown or standing still.
  final double? heading;

  /// Horizontal accuracy of the fix in metres.
  final double? accuracyM;
  final bool darkMap;

  const MeLayer({super.key, required this.position, this.heading, this.accuracyM, this.darkMap = true});

  @override
  State<MeLayer> createState() => _MeLayerState();
}

class _MeLayerState extends State<MeLayer> with SingleTickerProviderStateMixin {
  // Fixes arrive about once a second: gliding for that long makes the dot
  // move continuously instead of hopping.
  late final AnimationController _glide =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 950), value: 1);
  late LatLng _from = widget.position, _to = widget.position;
  double? _fromHeading, _toHeading;

  @override
  void initState() {
    super.initState();
    _fromHeading = _toHeading = widget.heading;
  }

  LatLng get _now {
    final t = _glide.value;
    return LatLng(
      _from.latitude + (_to.latitude - _from.latitude) * t,
      _from.longitude + (_to.longitude - _from.longitude) * t,
    );
  }

  double? get _headingNow {
    final a = _fromHeading, b = _toHeading;
    if (b == null) return null;
    if (a == null) return b;
    // The short way round the compass.
    final d = ((b - a + 540) % 360) - 180;
    return a + d * _glide.value;
  }

  @override
  void didUpdateWidget(MeLayer old) {
    super.didUpdateWidget(old);
    if (old.position == widget.position && old.heading == widget.heading) return;
    final here = _now;
    final jump = const Distance().as(LengthUnit.Meter, here, widget.position);
    _fromHeading = _headingNow ?? widget.heading;
    _toHeading = widget.heading;
    _to = widget.position;
    if (jump > 400 || !Visibility.of(context) || Motion.reduced(context)) {
      // Back from a tunnel or a GPS outage: appear there, do not fly across.
      // Nor is there anything to glide for on a hidden tab.
      _from = widget.position;
      _glide.value = 1;
    } else {
      _from = here;
      _glide.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _glide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    return MobileLayerTransformer(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _glide,
          builder: (context, _) {
            final p = _now;
            final scale = worldScale(camera.zoom);
            final at = Offset(
              mercatorX(p.longitude) * scale - camera.pixelOrigin.dx,
              mercatorY(p.latitude) * scale - camera.pixelOrigin.dy,
            );
            final metresPerPixel = 40075016.686 * math.cos(p.latitude * math.pi / 180) / scale;
            return CustomPaint(
              size: camera.size,
              painter: _MePainter(
                at,
                _headingNow,
                widget.accuracyM == null ? 0 : widget.accuracyM! / metresPerPixel,
                widget.darkMap,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _MePainter extends CustomPainter {
  final Offset at;
  final double? heading;
  final double accuracyPx;
  final bool darkMap;
  _MePainter(this.at, this.heading, this.accuracyPx, this.darkMap);

  static const double dotRadius = 8.5;

  @override
  void paint(Canvas canvas, Size size) {
    const blue = AppColors.accent;
    // Only worth showing when the uncertainty is bigger than the dot itself.
    if (accuracyPx > dotRadius + 6) {
      canvas.drawCircle(at, accuracyPx, Paint()..color = blue.withValues(alpha: 0.13));
      canvas.drawCircle(
          at,
          accuracyPx,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = blue.withValues(alpha: 0.45));
    }
    final h = heading;
    if (h != null) {
      const reach = 46.0, halfAngle = 0.50;
      final a = (h - 90) * math.pi / 180;
      final beam = Path()
        ..moveTo(at.dx, at.dy)
        ..arcTo(Rect.fromCircle(center: at, radius: reach), a - halfAngle, halfAngle * 2, false)
        ..close();
      canvas.drawPath(
        beam,
        Paint()
          ..shader = ui.Gradient.radial(at, reach, [blue.withValues(alpha: 0.75), blue.withValues(alpha: 0)], [0.2, 1]),
      );
    }
    canvas.drawCircle(
        at,
        dotRadius + 3.5,
        Paint()
          ..color = Colors.black.withValues(alpha: 0.45)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));
    canvas.drawCircle(at, dotRadius + 3, Paint()..color = Colors.white);
    canvas.drawCircle(at, dotRadius, Paint()..color = blue);
    if (h != null) {
      // A notch on the rim pointing the way, visible even where the beam is
      // lost against a pale map.
      final a = (h - 90) * math.pi / 180;
      final tip = at + Offset(math.cos(a), math.sin(a)) * (dotRadius + 9);
      final l = at + Offset(math.cos(a - 0.55), math.sin(a - 0.55)) * (dotRadius + 2.2);
      final r = at + Offset(math.cos(a + 0.55), math.sin(a + 0.55)) * (dotRadius + 2.2);
      final arrow = Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(l.dx, l.dy)
        ..lineTo(r.dx, r.dy)
        ..close();
      canvas.drawPath(arrow, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_MePainter old) =>
      old.at != at || old.heading != heading || old.accuracyPx != accuracyPx || old.darkMap != darkMap;
}

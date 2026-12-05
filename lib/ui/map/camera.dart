import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

/// Glides the map camera instead of jumping it. One move at a time: a new
/// target takes over from wherever the camera is.
class MapAnimator {
  final MapController controller;
  final AnimationController _anim;
  LatLng? _fromCenter, _toCenter;
  double _fromZoom = 0, _toZoom = 0;
  Curve _curve = Curves.linear;

  MapAnimator(this.controller, TickerProvider vsync) : _anim = AnimationController(vsync: vsync) {
    _anim.addListener(_tick);
  }

  bool get isAnimating => _anim.isAnimating;

  void _tick() {
    final from = _fromCenter, to = _toCenter;
    if (from == null || to == null) return;
    final t = _curve.transform(_anim.value);
    controller.move(
      LatLng(
        from.latitude + (to.latitude - from.latitude) * t,
        from.longitude + (to.longitude - from.longitude) * t,
      ),
      _fromZoom + (_toZoom - _fromZoom) * t,
    );
  }

  /// Move to [center] (and [zoom], default: keep) over [duration].
  void moveTo(
    LatLng center, {
    double? zoom,
    Duration duration = const Duration(milliseconds: 450),
    Curve curve = Curves.easeOutCubic,
  }) {
    final camera = controller.camera;
    final targetZoom = zoom ?? camera.zoom;
    final shift = (camera.projectAtZoom(center) - camera.projectAtZoom(camera.center)).distance;
    if (shift < 0.5 && (targetZoom - camera.zoom).abs() < 0.01) return;
    // Further than a few screens: gliding would only show blank map.
    if (shift > 4 * camera.size.longestSide || duration == Duration.zero) {
      _anim.stop();
      controller.move(center, targetZoom);
      return;
    }
    _fromCenter = camera.center;
    _toCenter = center;
    _fromZoom = camera.zoom;
    _toZoom = targetZoom;
    _curve = curve;
    _anim
      ..duration = duration
      ..forward(from: 0);
  }

  /// Glide so that [fit] is satisfied.
  void fit(CameraFit fit, {Duration duration = const Duration(milliseconds: 550)}) {
    final target = fit.fit(controller.camera);
    moveTo(target.center, zoom: target.zoom, duration: duration);
  }

  /// A finger on the map takes over.
  void stop() => _anim.stop();

  void dispose() => _anim.dispose();
}

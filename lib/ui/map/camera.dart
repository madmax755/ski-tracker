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

  /// The zoom the camera is heading for (where it is, when at rest).
  double get targetZoom => _anim.isAnimating ? _toZoom : controller.camera.zoom;

  // Two animators can hold the same controller (the screen's and the map
  // widget's own): whichever starts a move takes the camera from the other.
  static final Expando<MapAnimator> _driving = Expando();

  void _takeOver() {
    final other = _driving[controller];
    if (other != null && !identical(other, this)) other.stop();
    _driving[controller] = this;
  }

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

  /// Move to [center] (and [zoom]; default: the zoom a move in flight is
  /// heading for, else keep) over [duration].
  void moveTo(
    LatLng center, {
    double? zoom,
    Duration duration = const Duration(milliseconds: 450),
    Curve curve = Curves.easeOutCubic,
  }) {
    final camera = controller.camera;
    // A follow-me step arriving while "centre on me" is still zooming in must
    // not freeze the zoom halfway.
    final targetZoom = zoom ?? this.targetZoom;
    _takeOver();
    final shift = (camera.projectAtZoom(center) - camera.projectAtZoom(camera.center)).distance;
    if (shift < 0.5 && (targetZoom - camera.zoom).abs() < 0.01) {
      _anim.stop();
      return;
    }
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
  void stop() {
    if (!_disposed) _anim.stop();
  }

  bool _disposed = false;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    // The other animator of this controller may live on (a map widget that
    // goes away under a screen that stays): it must not find this one.
    if (identical(_driving[controller], this)) _driving[controller] = null;
    _anim.dispose();
  }
}

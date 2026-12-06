import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Keeps a one-line [child] (a label) whole in less room than it wants: the
/// child is drawn smaller, down to [minScale]; only below that does it get
/// less width than it asked for, so a [Text] with an ellipsis is cut last and
/// at its smallest size.
///
/// The height stays that of the unscaled child, so a shrunken label still
/// lines up with its neighbours. Unlike a LayoutBuilder it answers intrinsic
/// size questions, so it works inside IntrinsicHeight rows and tables.
///
/// ```dart
/// ShrinkToFit(child: Text('LIFT VERTICAL', maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis))
/// ```
class ShrinkToFit extends SingleChildRenderObjectWidget {
  /// Smallest factor the child is drawn at (0.72: a 12 px label stays above
  /// 8.5 px before the ellipsis takes over).
  final double minScale;

  /// Where the shrunken child sits in the box.
  final Alignment alignment;

  const ShrinkToFit({super.key, this.minScale = 0.72, this.alignment = Alignment.centerLeft, required Widget super.child})
      : assert(minScale > 0 && minScale <= 1);

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderShrinkToFit(minScale, alignment);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) {
    (renderObject as _RenderShrinkToFit)
      ..minScale = minScale
      ..alignment = alignment;
  }
}

class _RenderShrinkToFit extends RenderBox with RenderObjectWithChildMixin<RenderBox> {
  _RenderShrinkToFit(this._minScale, this._alignment);

  double _minScale;
  set minScale(double v) {
    if (v == _minScale) return;
    _minScale = v;
    markNeedsLayout();
  }

  Alignment _alignment;
  set alignment(Alignment v) {
    if (v == _alignment) return;
    _alignment = v;
    markNeedsLayout();
  }

  double _scale = 1;
  Offset _childOffset = Offset.zero;

  @override
  double computeMinIntrinsicWidth(double height) => (child?.getMinIntrinsicWidth(double.infinity) ?? 0) * _minScale;

  @override
  double computeMaxIntrinsicWidth(double height) => child?.getMaxIntrinsicWidth(double.infinity) ?? 0;

  @override
  double computeMinIntrinsicHeight(double width) => child?.getMaxIntrinsicHeight(double.infinity) ?? 0;

  @override
  double computeMaxIntrinsicHeight(double width) => child?.getMaxIntrinsicHeight(double.infinity) ?? 0;

  /// The child's size and the factor it is drawn at, for [constraints].
  (Size, double) _fit(BoxConstraints constraints, Size Function(BoxConstraints) measure) {
    var natural = measure(const BoxConstraints());
    var scale = 1.0;
    final room = constraints.maxWidth;
    if (room.isFinite && natural.width > room) {
      scale = room / natural.width;
      if (scale < _minScale) {
        scale = _minScale;
        natural = measure(BoxConstraints(maxWidth: room / _minScale));
      }
    }
    return (natural, scale);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final c = child;
    if (c == null) return constraints.smallest;
    final (natural, scale) = _fit(constraints, c.getDryLayout);
    return constraints.constrain(Size(natural.width * scale, natural.height));
  }

  @override
  void performLayout() {
    final c = child;
    if (c == null) {
      size = constraints.smallest;
      return;
    }
    final (natural, scale) = _fit(constraints, (box) {
      c.layout(box, parentUsesSize: true);
      return c.size;
    });
    _scale = scale;
    size = constraints.constrain(Size(natural.width * scale, natural.height));
    _childOffset = _alignment.alongOffset((size - natural * scale) as Offset);
  }

  Matrix4 get _transform => Matrix4.diagonal3Values(_scale, _scale, 1)..setTranslationRaw(_childOffset.dx, _childOffset.dy, 0);

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) {
    final b = child?.getDistanceToActualBaseline(baseline);
    return b == null ? null : _childOffset.dy + b * _scale;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    if (c == null) return;
    if (_scale == 1) {
      layer = null;
      context.paintChild(c, offset + _childOffset);
      return;
    }
    layer = context.pushTransform(needsCompositing, offset, _transform, (context, offset) => context.paintChild(c, offset),
        oldLayer: layer is TransformLayer ? layer as TransformLayer : null);
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) => transform.multiply(_transform);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final c = child;
    if (c == null) return false;
    return result.addWithPaintTransform(
      transform: _transform,
      position: position,
      hitTest: (result, position) => c.hitTest(result, position: position),
    );
  }
}

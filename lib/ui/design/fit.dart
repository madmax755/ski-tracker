import 'dart:math' as math;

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
/// Inside a [SameLabelSize] every label is drawn at the smallest factor any
/// of them needs, so siblings never end up in three sizes.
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
  RenderObject createRenderObject(BuildContext context) => _RenderShrinkToFit(minScale, alignment, SameLabelSize._of(context));

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) {
    (renderObject as _RenderShrinkToFit)
      ..minScale = minScale
      ..alignment = alignment
      ..group = SameLabelSize._of(context);
  }
}

/// The [ShrinkToFit] labels below it share one size: the smallest any of
/// them needs to fit. Put it round a row (or a grid) of stats.
class SameLabelSize extends StatefulWidget {
  final Widget child;
  const SameLabelSize({super.key, required this.child});

  static _LabelGroup? _of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_GroupScope>()?.group;

  @override
  State<SameLabelSize> createState() => _SameLabelSizeState();
}

class _SameLabelSizeState extends State<SameLabelSize> {
  final _group = _LabelGroup();

  @override
  Widget build(BuildContext context) => _GroupScope(group: _group, child: widget.child);
}

class _GroupScope extends InheritedWidget {
  final _LabelGroup group;
  const _GroupScope({required this.group, required super.child});

  @override
  bool updateShouldNotify(_GroupScope old) => old.group != group;
}

/// What each label of a group needs; laid out first, drawn at the smallest.
class _LabelGroup {
  final _needs = <_RenderShrinkToFit, double>{};

  double get scale => _needs.values.fold(1.0, math.min);

  void report(_RenderShrinkToFit box, double need) {
    if (_needs[box] == need) return;
    final before = scale;
    _needs[box] = need;
    if (scale != before) _repaint(box);
  }

  void leave(_RenderShrinkToFit box) {
    final before = scale;
    if (_needs.remove(box) != null && scale != before) _repaint(null);
  }

  void _repaint(_RenderShrinkToFit? except) {
    for (final b in _needs.keys) {
      if (b != except && b.attached) b.markNeedsPaint();
    }
  }
}

class _RenderShrinkToFit extends RenderBox with RenderObjectWithChildMixin<RenderBox> {
  _RenderShrinkToFit(this._minScale, this._alignment, this._group);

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

  _LabelGroup? _group;
  set group(_LabelGroup? v) {
    if (v == _group) return;
    _group?.leave(this);
    _group = v;
    markNeedsLayout();
  }

  double _scale = 1;
  Size _natural = Size.zero;

  /// Drawn at: its own factor, or the group's when that is smaller.
  double get _drawn => math.max(_minScale, math.min(_scale, _group?.scale ?? 1));

  Offset get _childOffset => _alignment.alongOffset((size - _natural * _drawn) as Offset);

  @override
  void detach() {
    _group?.leave(this);
    super.detach();
  }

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
    _natural = natural;
    _group?.report(this, scale);
    size = constraints.constrain(Size(natural.width * scale, natural.height));
  }

  Matrix4 get _transform {
    final o = _childOffset;
    return Matrix4.diagonal3Values(_drawn, _drawn, 1)..setTranslationRaw(o.dx, o.dy, 0);
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) {
    final b = child?.getDistanceToActualBaseline(baseline);
    return b == null ? null : _childOffset.dy + b * _drawn;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    if (c == null) return;
    if (_drawn == 1) {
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

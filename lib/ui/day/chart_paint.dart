import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// Text and icon helpers for the custom-painted charts.

TextPainter layoutText(String text, TextStyle style, TextScaler scaler, {double maxWidth = double.infinity}) {
  return TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: ui.TextDirection.ltr,
    textScaler: scaler,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: maxWidth);
}

/// An icon as text, so it can be measured and painted like a label.
TextPainter layoutIcon(IconData icon, double size, Color color) {
  return TextPainter(
    text: TextSpan(
      text: String.fromCharCode(icon.codePoint),
      style: TextStyle(fontFamily: icon.fontFamily, package: icon.fontPackage, fontSize: size, color: color, height: 1),
    ),
    textDirection: ui.TextDirection.ltr,
  )..layout();
}

/// A dashed straight line (Canvas has no dash support of its own).
void drawDashedLine(Canvas canvas, Offset a, Offset b, Paint paint, {double dash = 4, double gap = 4}) {
  final total = (b - a).distance;
  if (total <= 0) return;
  final dir = (b - a) / total;
  for (double d = 0; d < total; d += dash + gap) {
    final end = d + dash < total ? d + dash : total;
    canvas.drawLine(a + dir * d, a + dir * end, paint);
  }
}

/// A dot with a dark halo and white ring: the scrub marker on a curve.
void drawMarker(Canvas canvas, Offset at, Color color, {double radius = 4.5}) {
  canvas.drawCircle(at, radius + 3, Paint()..color = Colors.black.withValues(alpha: 0.55));
  canvas.drawCircle(at, radius + 1.5, Paint()..color = Colors.white);
  canvas.drawCircle(at, radius, Paint()..color = color);
}

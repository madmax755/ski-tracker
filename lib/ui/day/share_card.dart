import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/day_profile.dart';
import '../../core/format.dart';
import '../../core/motion_classifier.dart';
import '../theme.dart';
import '../widgets.dart';
import 'chart_paint.dart';
import 'day_style.dart';

/// The picture of a day that gets sent to friends: the track's shape on
/// dark, the numbers that matter, the date. No map tiles, so it needs no
/// network and shows no more of where you were than the shape itself.
///
/// Laid out at a fixed 360 x 450 so it looks the same on every phone;
/// [renderShareCard] rasterises it at 3x (1080 x 1350, the 4:5 portrait that
/// chats and feeds show without cropping).
class ShareCard extends StatelessWidget {
  final DayProfile profile;
  final DayStats stats;
  final DateTime date;

  const ShareCard({super.key, required this.profile, required this.stats, required this.date});

  static const Size size = Size(360, 450);

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final clock = DateFormat('HH:mm');
    String hm(int ms) => clock.format(DateTime.fromMillisecondsSinceEpoch(ms));
    // The picture must not change with the phone's font-size setting.
    return MediaQuery.withNoTextScaling(
      child: SizedBox.fromSize(
        size: size,
        child: Material(
          type: MaterialType.transparency,
          child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF0C1A24), Color(0xFF05090D), Color(0xFF000000)],
                stops: [0, 0.55, 1],
              ),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                const CustomPaint(painter: _BackdropPainter()),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(DateFormat('EEEE').format(date).toUpperCase(), style: _caps(11, AppColors.accent)),
                      const SizedBox(height: 2),
                      Text(
                        DateFormat('d MMMM yyyy').format(date),
                        style: AppType.title.copyWith(fontSize: 21, height: 1.1, letterSpacing: -0.3),
                      ),
                      const SizedBox(height: 6),
                      Expanded(
                        child: SizedBox.expand(
                          child: CustomPaint(painter: TrackShapePainter(profile)),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.bottomLeft,
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(formatMetres(s.verticalDescentM), style: figureStyle(size: 62)),
                                  const SizedBox(width: 5),
                                  Text('m', style: monoStyle(size: 22)),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.south_east, size: 14, color: AppColors.skiing),
                                const SizedBox(width: 4),
                                Text('VERTICAL', style: _caps(11, AppColors.skiing)),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        // At least the card's width (so the figures spread
                        // out), wider and scaled down if the numbers are long.
                        child: ConstrainedBox(
                          constraints: BoxConstraints(minWidth: ShareCard.size.width - 48),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              _Figure(value: '${s.runCount}', label: s.runCount == 1 ? 'Run' : 'Runs', size: 22),
                              _Figure(value: formatDistance(s.skiDistanceM), unit: distanceUnit, label: 'Distance', size: 22),
                              _Figure(value: formatSpeed(s.topSpeed), unit: speedUnit, label: 'Top speed', size: 22),
                              _Figure(value: formatMetres(s.maxAltitudeM), unit: 'm', label: 'Highest', size: 22),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 34,
                        width: double.infinity,
                        child: CustomPaint(painter: _MiniProfilePainter(profile)),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${hm(s.firstTime)} – ${hm(s.lastTime)}  ·  ${formatDuration(s.lastTime - s.firstTime)}',
                              maxLines: 1,
                              style: monoStyle(size: 10),
                            ),
                          ),
                          const Icon(Icons.landscape, size: 13, color: AppColors.textDim),
                          const SizedBox(width: 5),
                          Text('SKI TRACKER', style: _caps(9.5, AppColors.textDim).copyWith(letterSpacing: 2)),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A faint instrument grid that fades towards the bottom, and a cool glow
/// behind the track.
class _BackdropPainter extends CustomPainter {
  const _BackdropPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawCircle(
      Offset(size.width * 0.5, size.height * 0.36),
      size.width * 0.62,
      Paint()
        ..shader = RadialGradient(colors: [AppColors.skiing.withValues(alpha: 0.10), AppColors.skiing.withValues(alpha: 0)])
            .createShader(Rect.fromCircle(center: Offset(size.width * 0.5, size.height * 0.36), radius: size.width * 0.62)),
    );
    const step = 30.0;
    for (double y = step; y < size.height * 0.62; y += step) {
      final fade = 1 - y / (size.height * 0.62);
      final paint = Paint()..color = Colors.white.withValues(alpha: 0.05 * fade);
      for (double x = step; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 0.8, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_BackdropPainter old) => false;
}

/// The day's track drawn as a shape: runs as a glowing line, lifts as thin
/// dashes, a dot where the day ended and a mark at the highest point.
class TrackShapePainter extends CustomPainter {
  final DayProfile profile;
  TrackShapePainter(this.profile);

  @override
  void paint(Canvas canvas, Size size) {
    final pts = profile.points;
    if (pts.length < 2 || size.isEmpty) return;
    double south = 90, north = -90, west = 180, east = -180;
    for (final q in pts) {
      south = math.min(south, q.lat);
      north = math.max(north, q.lat);
      west = math.min(west, q.lon);
      east = math.max(east, q.lon);
    }
    // Equirectangular is plenty over a ski area.
    final kx = math.cos((south + north) / 2 * math.pi / 180);
    final spanX = math.max((east - west) * kx, 1e-6), spanY = math.max(north - south, 1e-6);
    const pad = 16.0;
    final scale = math.min((size.width - 2 * pad) / spanX, (size.height - 2 * pad) / spanY);
    final ox = (size.width - spanX * scale) / 2, oy = (size.height - spanY * scale) / 2;
    Offset at(int i) => Offset(ox + (pts[i].lon - west) * kx * scale, oy + (north - pts[i].lat) * scale);

    Path pathOf(int a, int b) {
      final path = Path();
      Offset last = at(a);
      path.moveTo(last.dx, last.dy);
      for (int i = a + 1; i <= b; i++) {
        final o = at(i);
        // Fixes closer than a pixel add nothing but work.
        if (i == b || (o - last).distanceSquared >= 1) {
          path.lineTo(o.dx, o.dy);
          last = o;
        }
      }
      return path;
    }

    final lifts = Path(), runs = Path();
    for (final s in profile.spans) {
      if (s.kind == SpanKind.lift) lifts.addPath(pathOf(s.start, s.end), Offset.zero);
      if (s.kind == SpanKind.run) runs.addPath(pathOf(s.start, s.end), Offset.zero);
    }
    final liftPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round
      ..color = AppColors.lift.withValues(alpha: 0.75);
    for (final metric in lifts.computeMetrics()) {
      for (double d = 0; d < metric.length; d += 8) {
        canvas.drawPath(metric.extractPath(d, math.min(d + 4, metric.length)), liftPaint);
      }
    }
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      runs,
      stroke
        ..strokeWidth = 9
        ..color = AppColors.skiing.withValues(alpha: 0.30)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
    );
    canvas.drawPath(
      runs,
      stroke
        ..strokeWidth = 2.6
        ..color = AppColors.skiing
        ..maskFilter = null,
    );
    canvas.drawPath(
      runs,
      stroke
        ..strokeWidth = 0.9
        ..color = Colors.white.withValues(alpha: 0.75),
    );

    // Highest point of the day.
    int top = 0;
    for (int i = 1; i < pts.length; i++) {
      if (profile.altitude[i] > profile.altitude[top]) top = i;
    }
    final peak = at(top);
    final label = layoutText('${formatMetres(profile.altitude[top])} m', monoStyle(size: 9.5, color: AppColors.text), TextScaler.noScaling);
    final icon = layoutIcon(Icons.terrain, 12, AppColors.text);
    final lw = icon.width + 4 + label.width;
    // Summits sit at an end of the track: push the label outwards, away
    // from the middle of the shape, just far enough to clear the point.
    final out = peak - Offset(size.width / 2, size.height / 2);
    final dir = out.distance < 1 ? const Offset(0, -1) : out / out.distance;
    final reach = math.min((lw / 2 + 12) / math.max(dir.dx.abs(), 1e-6), 18 / math.max(dir.dy.abs(), 1e-6));
    final centre = peak + dir * reach;
    double lx = (centre.dx - lw / 2).clamp(5.0, size.width - lw - 5);
    final double ly = (centre.dy - 6).clamp(2.0, size.height - 16);
    if (Rect.fromLTWH(lx - 5, ly - 2, lw + 10, 16).inflate(3).contains(peak)) {
      // No room above or below (the summit touches the edge of the drawing):
      // sit beside the point instead, on the outer side if it fits.
      final left = peak.dx - 13 - lw, right = peak.dx + 13;
      final leftFits = left >= 5, rightFits = right + lw <= size.width - 5;
      lx = (dir.dx <= 0 && leftFits) || !rightFits ? math.max(left, 5.0) : right;
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(lx - 5, ly - 2, lw + 10, 16), const Radius.circular(8)),
      Paint()..color = Colors.black.withValues(alpha: 0.6),
    );
    icon.paint(canvas, Offset(lx, ly));
    label.paint(canvas, Offset(lx + icon.width + 4, ly + (12 - label.height) / 2));
    canvas.drawCircle(peak, 2.5, Paint()..color = Colors.white);

    // Where the day ended.
    drawMarker(canvas, at(pts.length - 1), AppColors.skiing, radius: 3);
  }

  @override
  bool shouldRepaint(TrackShapePainter old) => !identical(old.profile, profile);
}

/// The altitude profile as a small silhouette, coloured like the timeline.
class _MiniProfilePainter extends CustomPainter {
  final DayProfile profile;
  _MiniProfilePainter(this.profile);

  @override
  void paint(Canvas canvas, Size size) {
    if (profile.points.length < 2) return;
    final t0 = profile.startTime;
    final total = math.max(1, profile.endTime - t0).toDouble();
    final lo = profile.minAltitude, range = math.max(40.0, profile.maxAltitude - profile.minAltitude);
    double y(double alt) => size.height * (1 - 0.92 * (alt - lo) / range) - 1;
    for (final s in profile.spans) {
      if (s.kind == SpanKind.gap) continue;
      final columns = math.max(2, (s.durationMs / total * size.width).ceil());
      final idx = downsample(s.start, s.end, columns, (i) => profile.points[i].t.toDouble(), (i) => profile.altitude[i]);
      if (idx.length < 2) continue;
      double x(int i) => (profile.points[i].t - t0) / total * size.width;
      final line = Path()..moveTo(x(idx.first), y(profile.altitude[idx.first]));
      for (final i in idx.skip(1)) {
        line.lineTo(x(i), y(profile.altitude[i]));
      }
      final color = spanColor(s.kind);
      final stop = s.kind == SpanKind.stop;
      canvas.drawPath(
        Path.from(line)
          ..lineTo(x(idx.last), size.height)
          ..lineTo(x(idx.first), size.height)
          ..close(),
        Paint()..color = color.withValues(alpha: stop ? 0.10 : 0.30),
      );
      canvas.drawPath(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = color.withValues(alpha: stop ? 0.4 : 1),
      );
    }
    canvas.drawLine(Offset(0, size.height), Offset(size.width, size.height), Paint()..color = AppColors.hairline);
  }

  @override
  bool shouldRepaint(_MiniProfilePainter old) => !identical(old.profile, profile);
}

/// Rasterise the [ShareCard] under [boundaryKey] to PNG bytes.
Future<Uint8List> renderShareCard(GlobalKey boundaryKey, {double pixelRatio = 3}) async {
  final boundary = boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: pixelRatio);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

/// The picture is drawn at a fixed size with its own small type: it is an
/// image, not a screen, so the read-out sizes of the app do not apply.
TextStyle _caps(double size, Color color) => AppType.label.copyWith(fontSize: size, letterSpacing: 1.4, color: color);

/// A number of the card with its unit and a label underneath.
class _Figure extends StatelessWidget {
  final String value;
  final String? unit;
  final String label;
  final double size;
  const _Figure({required this.value, required this.label, this.unit, required this.size});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(value, maxLines: 1, style: figureStyle(size: size)),
            if (unit != null) ...[
              SizedBox(width: size * 0.16),
              Text(unit!, maxLines: 1, style: monoStyle(size: size * 0.5)),
            ],
          ],
        ),
        const SizedBox(height: 3),
        Text(label.toUpperCase(), maxLines: 1, style: _caps(11, AppColors.textDim)),
      ],
    );
  }
}

/// Show the card and offer to send it.
Future<void> showShareCardSheet(BuildContext context, {required DayProfile profile, required DayStats stats, required DateTime date}) {
  // The button rasterises exactly what the preview shows.
  final cardKey = GlobalKey();
  return showAppSheet<void>(
    context,
    title: 'Share your day',
    subtitle: 'Just the shape of your track and the numbers. No map, no place names.',
    builder: (context) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.5),
      child: Semantics(
        image: true,
        label: 'Picture of your day: the shape of your track, ${formatMetres(stats.verticalDescentM)} metres vertical, '
            '${stats.runCount} runs, top speed ${formatSpeed(stats.topSpeed)} $speedUnitSpoken',
        excludeSemantics: true,
        child: FittedBox(
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.lg),
              border: Border.all(color: AppColors.hairline),
              boxShadow: Glow.overlay,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Radii.lg - 1),
              // The boundary is inside the rounding: the exported picture
              // has square corners and no frame.
              child: RepaintBoundary(
                key: cardKey,
                child: ShareCard(profile: profile, stats: stats, date: date),
              ),
            ),
          ),
        ),
      ),
    ),
    actions: [_ShareButton(cardKey: cardKey, date: date)],
  );
}

class _ShareButton extends StatefulWidget {
  final GlobalKey cardKey;
  final DateTime date;
  const _ShareButton({required this.cardKey, required this.date});

  @override
  State<_ShareButton> createState() => _ShareButtonState();
}

class _ShareButtonState extends State<_ShareButton> {
  bool _busy = false;

  Future<void> _share() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final png = await renderShareCard(widget.cardKey);
      final dir = await getTemporaryDirectory();
      final name = 'ski-${DateFormat('yyyy-MM-dd').format(widget.date)}.png';
      final file = File(p.join(dir.path, name));
      await file.writeAsBytes(png, flush: true);
      if (!mounted) return;
      final box = context.findRenderObject() as RenderBox?;
      await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path, mimeType: 'image/png', name: name)],
        // iPad needs an anchor for the share popover.
        sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
      ));
    } catch (e) {
      if (mounted) showSnack(context, 'Could not share: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PrimaryButton(
        label: _busy ? 'Preparing…' : 'Share picture',
        icon: Icons.ios_share,
        onPressed: _busy ? null : _share,
      );
}

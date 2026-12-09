// Three candidate layouts for "where the day's time went", drawn side by
// side for choosing between. Prototypes only: nothing here ships.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/ui/design/panel.dart';
import 'package:skitracker/ui/design/tokens.dart';

import 'support.dart';

const _min = 60000;

class _Day {
  final String name;
  final int ski, lift, queue, pause, brk;

  /// The day in order: (kind, minutes). Kinds: s l q p b.
  final List<(String, double)> order;
  final String from, to;
  const _Day(this.name, this.ski, this.lift, this.queue, this.pause, this.brk, this.order, this.from, this.to);
  int get stopped => queue + pause + brk;
  int get total => ski + lift + stopped;
}

const _short = _Day('A short afternoon', 17 * _min, 33 * _min, 32000, 5 * _min, 57 * _min, [
  ('b', 9), ('l', 9), ('s', 4), ('p', 1), ('s', 2), ('q', .5), ('l', 8), ('s', 5), ('p', 2), ('s', 2),
  ('b', 44), ('l', 7), ('s', 3), ('p', 2), ('s', 1), ('l', 9), ('b', 4),
], '14:42', '16:36');

const _full = _Day('A full day', 96 * _min, 118 * _min, 19 * _min, 63 * _min, 84 * _min, [
  ('b', 6), ('q', 3), ('l', 11), ('s', 7), ('p', 3), ('s', 5), ('q', 2), ('l', 9), ('s', 9), ('p', 5),
  ('s', 4), ('q', 4), ('l', 14), ('s', 8), ('p', 6), ('s', 6), ('l', 10), ('s', 7), ('p', 4), ('q', 2),
  ('l', 12), ('s', 6), ('b', 62), ('q', 3), ('l', 13), ('s', 9), ('p', 8), ('s', 6), ('l', 11), ('s', 8),
  ('p', 9), ('q', 2), ('l', 12), ('s', 7), ('p', 12), ('s', 5), ('q', 3), ('l', 14), ('s', 9), ('p', 16),
  ('l', 12), ('b', 16),
], '09:04', '16:21');

Color _of(String k) => switch (k) {
      's' => AppColors.skiing,
      'l' => AppColors.lift,
      'q' => AppColors.queue,
      'p' => AppColors.pause,
      _ => AppColors.textFaint,
    };

Widget _dot(Color c, [double d = 8]) =>
    Container(width: d, height: d, decoration: BoxDecoration(color: c, shape: BoxShape.circle));

String _pct(int part, int total) => part > 0 && part * 200 < total ? '<1%' : '${(100 * part / total).round()}%';

// ---------------------------------------------------------------- option A
/// Rows: every kind on its own line with its own bar, stopped time as a
/// group with its three kinds indented beneath it.
class _Rows extends StatelessWidget {
  final _Day d;
  const _Rows(this.d);

  @override
  Widget build(BuildContext context) {
    final most = [d.ski, d.lift, d.stopped].reduce(math.max);
    Widget row(String label, int ms, Color c, {bool sub = false}) => Padding(
          padding: EdgeInsets.only(left: sub ? 18 : 0, top: sub ? 7 : 12),
          child: Row(
            children: [
              SizedBox(
                width: sub ? 74 : 92,
                child: Text(label,
                    style: sub
                        ? AppType.caption
                        : AppType.body.copyWith(fontWeight: FontWeight.w700)),
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: math.max(ms / most, 0.012),
                    child: Container(
                      height: sub ? 6 : 10,
                      decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(5)),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: Space.md),
              SizedBox(
                width: 76,
                child: Text(formatDuration(ms),
                    textAlign: TextAlign.right,
                    style: sub
                        ? AppType.body.copyWith(fontWeight: FontWeight.w700, fontFeatures: AppType.tabular)
                        : AppType.readoutSm),
              ),
            ],
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row('Skiing', d.ski, AppColors.skiing),
        row('On lifts', d.lift, AppColors.lift),
        row('Stopped', d.stopped, AppColors.textFaint),
        row('Queues', d.queue, AppColors.queue, sub: true),
        row('Pauses', d.pause, AppColors.pause, sub: true),
        row('Breaks', d.brk, AppColors.textFaint, sub: true),
      ],
    );
  }
}

// ---------------------------------------------------------------- option B
/// Ring: the whole day as a ring with the time out in the middle, and the
/// five kinds listed beside it.
class _Ring extends StatelessWidget {
  final _Day d;
  const _Ring(this.d);

  @override
  Widget build(BuildContext context) {
    Widget line(String label, int ms, Color c) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              _dot(c, 9),
              const SizedBox(width: 9),
              Expanded(child: Text(label, style: AppType.body.copyWith(color: AppColors.textDim))),
              Text(formatDuration(ms), style: AppType.readoutSm.copyWith(fontSize: 17)),
              SizedBox(
                width: 42,
                child: Text(_pct(ms, d.total), textAlign: TextAlign.right, style: AppType.mono.copyWith(fontSize: 12)),
              ),
            ],
          ),
        );
    return Row(
      children: [
        SizedBox(
          width: 132,
          height: 132,
          child: CustomPaint(
            painter: _RingPainter([
              (d.ski, AppColors.skiing),
              (d.lift, AppColors.lift),
              (d.queue, AppColors.queue),
              (d.pause, AppColors.pause),
              (d.brk, AppColors.textFaint),
            ]),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(formatDuration(d.total), style: AppType.readoutSm.copyWith(fontSize: 22)),
                  Text('OUT', style: AppType.monoLabel.copyWith(fontSize: 10)),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: Space.lg),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              line('Skiing', d.ski, AppColors.skiing),
              line('On lifts', d.lift, AppColors.lift),
              line('Queues', d.queue, AppColors.queue),
              line('Pauses', d.pause, AppColors.pause),
              line('Breaks', d.brk, AppColors.textFaint),
            ],
          ),
        ),
      ],
    );
  }
}

class _RingPainter extends CustomPainter {
  final List<(int, Color)> parts;
  _RingPainter(this.parts);

  @override
  void paint(Canvas canvas, Size size) {
    const w = 13.0;
    final r = Rect.fromLTWH(w / 2, w / 2, size.width - w, size.height - w);
    final total = parts.fold<int>(0, (a, p) => a + p.$1);
    const gap = 0.05;
    double a = -math.pi / 2;
    for (final (ms, c) in parts) {
      final sweep = 2 * math.pi * ms / total;
      final shown = math.max(sweep - gap, 0.035);
      canvas.drawArc(
          r,
          a + (sweep - shown) / 2,
          shown,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = w
            ..strokeCap = StrokeCap.butt
            ..color = c);
      a += sweep;
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => false;
}

// ---------------------------------------------------------------- option C
/// Timeline: the day as it happened, left to right, with the totals as five
/// small figures underneath.
class _Timeline extends StatelessWidget {
  final _Day d;
  const _Timeline(this.d);

  @override
  Widget build(BuildContext context) {
    Widget fig(String label, int ms, Color c) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(height: 3, width: 22, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2))),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(formatDuration(ms), maxLines: 1, style: AppType.readoutSm.copyWith(fontSize: 17)),
              ),
              const SizedBox(height: 1),
              Text(label, maxLines: 1, style: AppType.caption.copyWith(fontSize: 12)),
            ],
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: 34, child: CustomPaint(painter: _TimelinePainter(d.order))),
        const SizedBox(height: 5),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(d.from, style: AppType.mono.copyWith(fontSize: 12)),
            Text(d.to, style: AppType.mono.copyWith(fontSize: 12)),
          ],
        ),
        const SizedBox(height: Space.md),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            fig('Skiing', d.ski, AppColors.skiing),
            fig('Lifts', d.lift, AppColors.lift),
            fig('Queues', d.queue, AppColors.queue),
            fig('Pauses', d.pause, AppColors.pause),
            fig('Breaks', d.brk, AppColors.textFaint),
          ],
        ),
      ],
    );
  }
}

class _TimelinePainter extends CustomPainter {
  final List<(String, double)> order;
  _TimelinePainter(this.order);

  @override
  void paint(Canvas canvas, Size size) {
    final total = order.fold<double>(0, (a, p) => a + p.$2);
    canvas.clipRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(7)));
    canvas.drawRect(Offset.zero & size, Paint()..color = AppColors.surfaceHigh);
    double x = 0;
    for (final (k, m) in order) {
      final w = size.width * m / total;
      // Skiing stands full height, lifts a little lower, stops low: the
      // shape of the day reads even without the colours.
      final h = switch (k) { 's' => 1.0, 'l' => 0.72, 'q' => 0.42, 'p' => 0.42, _ => 0.24 };
      canvas.drawRect(
          Rect.fromLTWH(x, size.height * (1 - h), math.max(w - 0.6, 0.8), size.height * h), Paint()..color = _of(k));
      x += w;
    }
  }

  @override
  bool shouldRepaint(_TimelinePainter old) => false;
}


// ------------------------------------------------- second round: split bar
const _q = Color(0xFFDDE3EA), _p = Color(0xFF98A4B1), _b = Color(0xFF56616E);

Widget _bar(List<(int, Color)> parts, {double h = 10, double gap = 3}) => SizedBox(
      height: h,
      child: Row(children: [
        for (int i = 0; i < parts.length; i++) ...[
          if (i > 0) SizedBox(width: gap),
          Expanded(
            flex: math.max(parts[i].$1 ~/ 1000, 1),
            child: Container(
              constraints: const BoxConstraints(minWidth: 4),
              decoration: BoxDecoration(color: parts[i].$2, borderRadius: BorderRadius.circular(h / 2)),
            ),
          ),
        ],
      ]),
    );

Widget _big(String label, int ms, Color c) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          _dot(c),
          const SizedBox(width: 6),
          Text(label.toUpperCase(), style: AppType.label.copyWith(fontSize: 12, letterSpacing: 1)),
        ]),
        const SizedBox(height: 2),
        Text(formatDuration(ms), style: AppType.readoutSm),
      ],
    );

Widget _small(String label, int ms, Color c) => Row(mainAxisSize: MainAxisSize.min, children: [
      _dot(c, 7),
      const SizedBox(width: 6),
      Text('$label ', style: const TextStyle(fontSize: 13, color: AppColors.textDim)),
      Text(formatDuration(ms), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.text)),
    ]);

/// D: the bar as it was, the stopped part in three shades of one grey, and
/// its three kinds hung as a small tree under the Stopped figure.
class _Tree extends StatelessWidget {
  final _Day d;
  const _Tree(this.d);

  @override
  Widget build(BuildContext context) {
    Widget leaf(String label, int ms, Color c, {bool last = false}) => IntrinsicHeight(
          child: Row(children: [
            SizedBox(width: 14, child: CustomPaint(painter: _BranchPainter(last), child: const SizedBox.expand())),
            Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: _small(label, ms, c)),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _bar([(d.ski, AppColors.skiing), (d.lift, AppColors.lift), (d.queue, _q), (d.pause, _p), (d.brk, _b)]),
      const SizedBox(height: 10),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: _big('Skiing', d.ski, AppColors.skiing)),
        Expanded(child: _big('On lifts', d.lift, AppColors.lift)),
        Expanded(
          flex: 2,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _big('Stopped', d.stopped, _p),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(left: 3),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                leaf('Queues', d.queue, _q),
                leaf('Pauses', d.pause, _p),
                leaf('Breaks', d.brk, _b, last: true),
              ]),
            ),
          ]),
        ),
      ]),
    ]);
  }
}

class _BranchPainter extends CustomPainter {
  final bool last;
  _BranchPainter(this.last);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = AppColors.hairline
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final mid = size.height / 2;
    canvas.drawLine(const Offset(1, 0), Offset(1, last ? mid : size.height), p);
    canvas.drawLine(Offset(1, mid), Offset(size.width - 4, mid), p);
  }

  @override
  bool shouldRepaint(_BranchPainter old) => false;
}

/// E: the three-part bar, and the stopped part opened out underneath into a
/// bar of its own.
class _Zoom extends StatelessWidget {
  final _Day d;
  const _Zoom(this.d);

  @override
  Widget build(BuildContext context) {
    final from = (d.ski + d.lift) / d.total;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: _big('Skiing', d.ski, AppColors.skiing)),
        Expanded(child: _big('On lifts', d.lift, AppColors.lift)),
        Expanded(child: _big('Stopped', d.stopped, _p)),
      ]),
      const SizedBox(height: 10),
      _bar([(d.ski, AppColors.skiing), (d.lift, AppColors.lift), (d.stopped, _p)]),
      SizedBox(height: 20, child: CustomPaint(painter: _FunnelPainter(from))),
      Container(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 11),
        decoration: BoxDecoration(
          color: _p.withValues(alpha: 0.13),
          borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _bar([(d.queue, _q), (d.pause, _p), (d.brk, _b)], h: 7, gap: 2),
          const SizedBox(height: 9),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            _small('Queues', d.queue, _q),
            _small('Pauses', d.pause, _p),
            _small('Breaks', d.brk, _b),
          ]),
        ]),
      ),
    ]);
  }
}

class _FunnelPainter extends CustomPainter {
  final double from;
  _FunnelPainter(this.from);
  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width * from + 3;
    final path = Path()
      ..moveTo(x, 2)
      ..lineTo(size.width, 2)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = _p.withValues(alpha: 0.13));
  }

  @override
  bool shouldRepaint(_FunnelPainter old) => false;
}

/// F: one bar; the stopped part sits in a bracket that names it, and its
/// kinds are written along the bracket.
class _Bracket extends StatelessWidget {
  final _Day d;
  const _Bracket(this.d);

  @override
  Widget build(BuildContext context) {
    final go = d.ski + d.lift;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _bar([(d.ski, AppColors.skiing), (d.lift, AppColors.lift), (d.queue, _q), (d.pause, _p), (d.brk, _b)]),
      const SizedBox(height: 4),
      Row(children: [
        Spacer(flex: go ~/ 1000),
        Expanded(
          flex: d.stopped ~/ 1000,
          child: Container(
            height: 7,
            decoration: const BoxDecoration(
              border: Border(
                left: BorderSide(color: _b, width: 1.5),
                right: BorderSide(color: _b, width: 1.5),
                bottom: BorderSide(color: _b, width: 1.5),
              ),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(4)),
            ),
          ),
        ),
      ]),
      const SizedBox(height: 8),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: _big('Skiing', d.ski, AppColors.skiing)),
        Expanded(child: _big('On lifts', d.lift, AppColors.lift)),
        Expanded(child: _big('Stopped', d.stopped, _p)),
      ]),
      const SizedBox(height: 10),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.hairline),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          _small('Queues', d.queue, _q),
          _small('Pauses', d.pause, _p),
          _small('Breaks', d.brk, _b),
        ]),
      ),
    ]);
  }
}

// ---------------------------------------------------------------- the sheet
Widget _sheet(String title, String note, Widget Function(_Day) build) => Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(Space.gutter),
          children: [
            Text(title, style: AppType.title),
            const SizedBox(height: 4),
            Text(note, style: AppType.caption),
            for (final d in const [_short, _full]) ...[
              const SizedBox(height: Space.lg),
              Text(d.name.toUpperCase(), style: AppType.monoLabel),
              const SizedBox(height: Space.sm),
              SurfaceCard(padding: const EdgeInsets.all(Space.lg), child: build(d)),
            ],
          ],
        ),
      ),
    );

void main() {
  final options = <(String, String, String, Widget Function(_Day))>[
    ('a_rows', 'A · Rows', 'One line per kind; what the stopped time was sits under it.', _Rows.new),
    ('b_ring', 'B · Ring', 'The whole day as a ring, five kinds beside it.', _Ring.new),
    ('c_timeline', 'C · Timeline', 'The day as it happened, totals underneath.', _Timeline.new),
    ('d_tree', 'D · Tree', 'The bar as now; stopped in greys, its kinds hung under it.', _Tree.new),
    ('e_zoom', 'E · Opened out', 'The stopped part opens into a bar of its own.', _Zoom.new),
    ('f_bracket', 'F · Bracket', 'One bar; a bracket gathers the stopped part.', _Bracket.new),
  ];
  for (final (file, title, note, build) in options) {
    testWidgets('time split option $file', (tester) async {
      await tester.runAsync(loadShotFonts);
      shotPhone(tester, size: const Size(412, 700));
      await pumpShot(tester, _sheet(title, note, build));
      await shot(tester, 'time_split_$file');
    }, skip: skipShots != null);
  }
}

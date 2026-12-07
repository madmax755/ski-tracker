import 'package:material_ui/material_ui.dart';

import '../../core/day_profile.dart';
import '../../core/motion_classifier.dart';
import '../../core/pistes.dart';
import '../../core/track_point.dart';
import '../../services/app.dart';
import '../theme.dart';
import '../widgets.dart';
import 'day_style.dart';

/// One piste skied during the day, however many runs it was part of.
class PisteSkied {
  final String name;
  final String? difficulty;

  /// Numbers of the runs that went down it, in order.
  final List<int> runs;

  /// Somewhere on it, for the rating (a name is only unique within a resort).
  final double lat, lon;
  const PisteSkied(this.name, this.difficulty, this.runs, this.lat, this.lon);

  int get times => runs.length;
}

/// The pistes of a day, most skied first. A run that linked several pistes
/// ("Jerusalem · Biolley") counts for each of them.
List<PisteSkied> pistesSkied(DayProfile profile) {
  final index = App.instance.pistes.index;
  final byName = <String, ({String? difficulty, List<int> runs, double lat, double lon})>{};
  for (int r = 0; r < profile.runs.length; r++) {
    final run = profile.runs[r];
    final name = run.name;
    final a = profile.analysisOf(run);
    if (name == null || name.isEmpty || a == null) continue;
    final parts = [for (final p in name.split(' · ')) if (p.trim().isNotEmpty) p.trim()];
    // What the map says each piece is, from a few fixes along the run.
    final votes = <String, Map<String, int>>{};
    final where = <String, TrackPoint>{};
    final step = ((run.endIndex - run.startIndex) ~/ 24).clamp(1, 1 << 30);
    for (int i = run.startIndex; i <= run.endIndex; i += step) {
      final p = a.points[i];
      final w = index?.nearest(p.lat, p.lon, MapWayKind.piste, maxDistanceM: 60);
      if (w == null || !parts.contains(w.name)) continue;
      final v = votes.putIfAbsent(w.name, () => {});
      v[w.detail] = (v[w.detail] ?? 0) + 1;
      where.putIfAbsent(w.name, () => p);
    }
    final mid = a.points[(run.startIndex + run.endIndex) ~/ 2];
    for (final part in parts) {
      final v = votes[part];
      final difficulty = v != null && v.isNotEmpty
          ? v.keys.reduce((x, y) => v[x]! >= v[y]! ? x : y)
          // A run of one piste is that piste's colour; in a linked run the
          // colour is the hardest piece's, so it says nothing of the others.
          : (parts.length == 1 ? run.difficulty : null);
      final at = where[part] ?? mid;
      final seen = byName[part];
      if (seen == null) {
        byName[part] = (difficulty: difficulty, runs: [r + 1], lat: at.lat, lon: at.lon);
      } else {
        seen.runs.add(r + 1);
      }
    }
  }
  final out = [for (final e in byName.entries) PisteSkied(e.key, e.value.difficulty, e.value.runs, e.value.lat, e.value.lon)];
  // Most skied first; the order of the day among equals.
  out.sort((a, b) => a.times != b.times ? b.times.compareTo(a.times) : a.runs.first.compareTo(b.runs.first));
  return out;
}

/// Which pistes the day went down and how often, the mix of colours, and the
/// skier's own stars for each (to give them over a drink that evening).
class PistesCard extends StatefulWidget {
  final DayProfile profile;

  /// [pistesSkied] of [profile].
  final List<PisteSkied> pistes;
  const PistesCard({super.key, required this.profile, required this.pistes});

  /// Pistes listed before "Show all".
  static const int fold = 6;

  /// Whether any run of the day has a known piste colour.
  static bool hasColours(DayProfile profile) => !_ColourMix.of(profile.runs).isEmpty;

  @override
  State<PistesCard> createState() => _PistesCardState();
}

class _PistesCardState extends State<PistesCard> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final pistes = widget.pistes;
    final mix = _ColourMix.of(widget.profile.runs);
    if (pistes.isEmpty && mix.isEmpty) return const SizedBox.shrink();
    final ratings = App.instance.ratings;
    // Folding away a single row would save nothing.
    final shown = _all || pistes.length <= PistesCard.fold + 1 ? pistes : pistes.take(PistesCard.fold).toList();
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(14, Space.md + 2, Space.xs, Space.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!mix.isEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 10, bottom: Space.sm),
              child: _MixBar(mix: mix),
            ),
          if (pistes.isNotEmpty) ...[
            if (!mix.isEmpty) const Padding(padding: EdgeInsets.only(right: 10, bottom: Space.xs), child: Hairline()),
            ListenableBuilder(
              listenable: ratings,
              builder: (context, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final p in shown)
                    _PisteRow(
                      piste: p,
                      stars: ratings.starsFor(p.name, p.lat, p.lon),
                      onRate: (s) => ratings.rate(p.name, p.lat, p.lon, s),
                    ),
                ],
              ),
            ),
          ],
          if (shown.length < pistes.length)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _all = true),
                style: TextButton.styleFrom(foregroundColor: AppColors.accent, minimumSize: const Size(Sizes.tap, Sizes.tap)),
                child: Text('Show all ${pistes.length} pistes'),
              ),
            )
          else
            const SizedBox(height: Space.xs),
        ],
      ),
    );
  }
}

/// Vertical skied by the colour of each run (its hardest piste).
class _ColourMix {
  final List<({String? difficulty, double vertical, int runs})> parts;
  final double total;
  const _ColourMix(this.parts, this.total);

  bool get isEmpty => parts.isEmpty;

  static const _order = ['novice', 'easy', 'intermediate', 'advanced', 'expert'];

  factory _ColourMix.of(List<Segment> runs) {
    final vertical = <String?, double>{};
    final count = <String?, int>{};
    bool anyKnown = false;
    for (final r in runs) {
      var d = r.difficulty;
      if (d == 'freeride' || d == 'extreme') d = 'expert';
      if (difficultyName(d).isEmpty) d = null;
      anyKnown |= d != null;
      vertical[d] = (vertical[d] ?? 0) + r.verticalDropM;
      count[d] = (count[d] ?? 0) + 1;
    }
    if (!anyKnown) return const _ColourMix([], 0);
    final parts = [
      for (final d in [..._order, null])
        if ((vertical[d] ?? 0) > 0) (difficulty: d, vertical: vertical[d]!, runs: count[d]!),
    ];
    return _ColourMix(parts, parts.fold(0.0, (a, p) => a + p.vertical));
  }
}

class _MixBar extends StatelessWidget {
  final _ColourMix mix;
  const _MixBar({required this.mix});

  static Color _colour(String? d) => d == 'advanced' ? const Color(0xFF5A6470) : difficultyColor(d);

  @override
  Widget build(BuildContext context) {
    String pct(double v) => '${(v / mix.total * 100).round()}%';
    String name(String? d) => d == null ? 'Unknown' : difficultyName(d);
    return Semantics(
      label: 'Vertical by piste colour: ${mix.parts.map((p) => '${name(p.difficulty)} ${pct(p.vertical)}').join(', ')}',
      excludeSemantics: true,
      child: ReadoutScale(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('VERTICAL BY COLOUR', style: AppType.label.copyWith(fontSize: 12, letterSpacing: 1)),
            const SizedBox(height: Space.sm),
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: SizedBox(
                height: 10,
                child: Row(
                  children: [
                    for (int i = 0; i < mix.parts.length; i++) ...[
                      if (i > 0) const SizedBox(width: 2),
                      Expanded(
                        flex: (mix.parts[i].vertical / mix.total * 1000).round().clamp(1, 1000),
                        child: ColoredBox(color: _colour(mix.parts[i].difficulty), child: const SizedBox.expand()),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: Space.sm),
            Wrap(
              spacing: Space.md,
              runSpacing: Space.xxs,
              children: [
                for (final p in mix.parts)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (p.difficulty == null)
                        Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(color: AppColors.textDim, shape: BoxShape.circle),
                        )
                      else
                        DifficultyDot(p.difficulty, size: 9),
                      const SizedBox(width: 5),
                      Text(name(p.difficulty), style: AppType.caption.copyWith(fontSize: 13, fontWeight: FontWeight.w600)),
                      const SizedBox(width: 4),
                      Text(pct(p.vertical),
                          style: AppType.caption.copyWith(
                              fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.text, fontFeatures: AppType.tabular)),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PisteRow extends StatelessWidget {
  final PisteSkied piste;
  final int? stars;
  final ValueChanged<int> onRate;
  const _PisteRow({required this.piste, required this.stars, required this.onRate});

  @override
  Widget build(BuildContext context) {
    final p = piste;
    final colour = difficultyName(p.difficulty);
    final runs = p.runs.length == 1 ? 'run ${p.runs.first}' : 'runs ${p.runs.join(', ')}';
    final title = Semantics(
      label: '${p.name}${colour.isEmpty ? '' : ', $colour'}, skied ${p.times} ${p.times == 1 ? 'time' : 'times'}, $runs',
      excludeSemantics: true,
      child: Row(
        children: [
          SizedBox(width: 14, child: Center(child: DifficultyDot(p.difficulty, size: 10))),
          const SizedBox(width: Space.sm + 2),
          Flexible(
            child: Text(p.name,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.body.copyWith(fontWeight: FontWeight.w700, height: 1.2)),
          ),
          // Only a piste skied more than once says so: "×1" on every row is noise.
          if (p.times > 1) ...[
            const SizedBox(width: Space.sm),
            Text('×${p.times}', style: monoStyle(size: 13, weight: FontWeight.w800, color: AppColors.skiing)),
          ],
        ],
      ),
    );
    final rate = StarRating(stars: stars, onRate: onRate, size: 19);
    return LayoutBuilder(builder: (context, box) {
      // Stars beside the name, or under it when the name would be squeezed.
      final beside = box.maxWidth / ReadoutScale.of(context) >= 330;
      return Padding(
        padding: const EdgeInsets.only(right: Space.xs),
        child: beside
            ? Row(children: [Expanded(child: title), rate])
            : Padding(
                padding: const EdgeInsets.only(top: Space.xs),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [title, Padding(padding: const EdgeInsets.only(left: 18), child: rate)],
                ),
              ),
      );
    });
  }
}

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/map_way.dart';
import '../../core/slope_status.dart';
import '../../services/ratings.dart';
import '../../services/slope_status_service.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'chrome.dart';
import 'slope_view.dart';

/// "Les Menuires  14/30 lifts  43/141 pistes": how much of the valley in view
/// is running right now, in one line over the map. A tap opens the detail.
class ValleyStatusChip extends StatefulWidget {
  final String areaId;
  final VoidCallback onTap;
  const ValleyStatusChip({super.key, required this.areaId, required this.onTap});

  /// Height of the tap target; the chip itself is slimmer.
  static const double height = MapPill.height;

  @override
  State<ValleyStatusChip> createState() => _ValleyStatusChipState();
}

class _ValleyStatusChipState extends State<ValleyStatusChip> with AppState<ValleyStatusChip> {
  // Lifts close by the clock, not when the board changes.
  late final Timer _minute;

  @override
  void initState() {
    super.initState();
    _minute = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _minute.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app.slopeStatus,
      builder: (context, _) {
        final v = ValleyBoard.of(app.slopeStatus.board, widget.areaId, SlopeClock.minutes(app.slopeStatus));
        if (v.isEmpty) return const SizedBox.shrink();
        final lifts = v.liftsOpen, pistes = v.pistesOpen;
        // None running yet: when the first one starts says more than "0/31".
        final opens = lifts == 0 ? v.firstOpening : null;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            Haptics.tick();
            widget.onTap();
          },
          child: Semantics(
            button: true,
            label: opens != null
                ? '${v.name}: no lift running yet, the first opens at $opens'
                : '${v.name}: $lifts of ${v.lifts.length} lifts open, $pistes of ${v.pistes.length} pistes open',
            excludeSemantics: true,
            child: SizedBox(
              height: ValleyStatusChip.height,
              child: Center(
                widthFactor: 1,
                child: ReadoutScale(
                  child: MapPanel(
                    radius: Radii.pill,
                    padding: const EdgeInsets.fromLTRB(12, 7, 7, 7),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // The numbers are the point: on a narrow phone the
                        // name goes (the sheet names the valley), not cut to
                        // "Les Men…".
                        Flexible(
                          child: _WholeOrNothing(Text(v.name,
                              maxLines: 1,
                              softWrap: false,
                              style: AppType.caption.copyWith(fontWeight: FontWeight.w700, color: AppColors.text, height: 1.15))),
                        ),
                        if (opens != null)
                          _Opens(opens)
                        else ...[
                          _Count(icon: AppIcons.lift, open: lifts, total: v.lifts.length),
                          if (v.pistes.isNotEmpty) ...[
                            const SizedBox(width: 10),
                            _Count(icon: Icons.downhill_skiing, open: pistes, total: v.pistes.length),
                          ],
                        ],
                        const SizedBox(width: 2),
                        const Icon(Icons.chevron_right, size: 18, color: AppColors.textDim),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A name that is shown whole or not at all, followed by a gap.
class _WholeOrNothing extends StatelessWidget {
  final Text text;
  const _WholeOrNothing(this.text);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final painter = TextPainter(
        text: TextSpan(text: text.data, style: DefaultTextStyle.of(context).style.merge(text.style)),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final fits = painter.width + 10 <= box.maxWidth;
      painter.dispose();
      return fits ? Padding(padding: const EdgeInsets.only(right: 10), child: text) : const SizedBox.shrink();
    });
  }
}

class _Opens extends StatelessWidget {
  final String at;
  const _Opens(this.at);

  @override
  Widget build(BuildContext context) {
    final style = AppType.mono.copyWith(fontSize: 13, height: 1.15);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(AppIcons.lift, size: 15, color: AppColors.textDim),
        const SizedBox(width: 4),
        Text.rich(
          TextSpan(children: [
            TextSpan(text: 'opens ', style: AppType.caption.copyWith(fontSize: 13, height: 1.15, color: AppColors.textDim)),
            TextSpan(text: at, style: style.copyWith(fontWeight: FontWeight.w800, color: AppColors.text)),
          ]),
          maxLines: 1,
        ),
      ],
    );
  }
}

class _Count extends StatelessWidget {
  final IconData icon;
  final int open, total;
  const _Count({required this.icon, required this.open, required this.total});

  @override
  Widget build(BuildContext context) {
    final style = AppType.mono.copyWith(fontSize: 13, height: 1.15);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: AppColors.textDim),
        const SizedBox(width: 4),
        Text.rich(
          TextSpan(children: [
            TextSpan(
                text: '$open',
                // None open is the hour, not a fault: not red.
                style: style.copyWith(fontWeight: FontWeight.w800, color: open > 0 ? AppColors.start : AppColors.textDim)),
            TextSpan(text: '/$total', style: style.copyWith(color: AppColors.textDim)),
          ]),
          maxLines: 1,
        ),
      ],
    );
  }
}

/// The valley in detail: how much is open, the lifts in the order they shut
/// (the last way home), my rated runs here, and what is not running.
Future<void> showValleySheet(
  BuildContext context, {
  required String areaId,
  required ValueChanged<SlopeStatus> onShow,
  required ValueChanged<PisteRating> onShowRated,
}) {
  return showAppSheet<void>(
    context,
    title: valleyName(areaId),
    builder: (ctx) => ListenableBuilder(
      listenable: Listenable.merge([AppScope.of(context).slopeStatus, AppScope.of(context).ratings]),
      builder: (ctx, _) => ValleySheetBody(
        areaId: areaId,
        onShow: (s) {
          Navigator.of(ctx).pop();
          onShow(s);
        },
        onShowRated: (r) {
          Navigator.of(ctx).pop();
          onShowRated(r);
        },
      ),
    ),
  );
}

class ValleySheetBody extends StatelessWidget {
  final String areaId;
  final ValueChanged<SlopeStatus> onShow;
  final ValueChanged<PisteRating> onShowRated;
  const ValleySheetBody({super.key, required this.areaId, required this.onShow, required this.onShowRated});

  @override
  Widget build(BuildContext context) {
    final service = AppScope.of(context).slopeStatus;
    final board = service.board;
    final now = SlopeClock.minutes(service);
    final v = ValleyBoard(board, areaId, now);
    if (v.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.lg),
        child: Text('No opening status for ${v.name} right now.', style: AppType.caption),
      );
    }
    final age = SlopeClock.now(service).millisecondsSinceEpoch - board.checkedAt;
    final rated = [
      for (final r in AppScope.of(context).ratings.all)
        if (valleyAt(r.lat, r.lon)?.id == areaId) r,
    ];
    final running = v.liftsByClosing;
    final stopped = v.liftsNotRunning;
    final offSeason = v.liftsOffSeason;
    final colours = v.pistesByColour.where((c) => c.total > 0).toList();
    String clock(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: _OpenTile(label: 'LIFTS OPEN', open: v.liftsOpen, total: v.lifts.length)),
            const SizedBox(width: Space.sm),
            Expanded(child: _OpenTile(label: 'PISTES OPEN', open: v.pistesOpen, total: v.pistes.length)),
          ],
        ),
        if (colours.isNotEmpty) ...[
          const SizedBox(height: Space.sm),
          SurfaceCard(
            padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.md),
            child: Row(
              children: [
                for (int i = 0; i < colours.length; i++) ...[
                  if (i > 0) const SizedBox(width: Space.md),
                  Expanded(child: _ColourCount(colours[i].difficulty, colours[i].open, colours[i].total)),
                ],
              ],
            ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.xs, Space.sm, Space.xs, 0),
          child: Text(
            'Checked ${formatAgo(age)} · ${SlopeStatusService.attribution.replaceFirst('Open/closed: ', '')}',
            style: AppType.caption.copyWith(fontSize: 13, color: AppColors.textDim),
          ),
        ),
        if (rated.isNotEmpty) ...[
          const SizedBox(height: Space.lg),
          const SectionHeader('MY RATED RUNS HERE'),
          RowGroup(
            children: [
              for (final r in rated) _ratedRow(r, statusForRating(AppScope.of(context).pistes.index, board, r.name, r.lat, r.lon), now),
            ],
          ),
        ],
        const SizedBox(height: Space.lg),
        SectionHeader(running.isEmpty ? 'LIFTS' : 'LIFTS BY CLOSING TIME', trailing: 'NOW ${clock(now)}'),
        if (running.isEmpty)
          Padding(
            padding: const EdgeInsets.only(left: Space.xs, bottom: Space.sm),
            child: Text('No lift is running now.', style: AppType.caption),
          )
        else
          RowGroup(children: [for (final s in running) _liftRow(s, now)]),
        if (stopped.isNotEmpty) ...[
          const SizedBox(height: Space.lg),
          const SectionHeader('NOT RUNNING NOW'),
          RowGroup(children: [for (final s in stopped) _liftRow(s, now)]),
        ],
        if (offSeason > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.xs, Space.sm, Space.xs, 0),
            child: Text(
              offSeason == 1 ? 'And 1 lift closed for the season.' : 'And $offSeason lifts closed for the season.',
              style: AppType.caption,
            ),
          ),
        const SizedBox(height: Space.sm),
      ],
    );
  }

  Widget _liftRow(SlopeStatus s, int now) {
    final words = slopeWording(s, now);
    final running = runningNow(s, now);
    final type = sourceLiftType(s.detail);
    final left = minutesToClose(s, now);
    final soon = left != null && left <= closingSoonMinutes;
    return ListRow(
      title: slopeDisplayName(s.name),
      subtitle: running ? (type.isEmpty ? null : type) : [if (type.isNotEmpty) type, words.detail].join(' · '),
      subtitleLines: 1,
      chevron: false,
      onTap: () => onShow(s),
      trailing: running && s.closes != null
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(s.closes!,
                    style: AppType.readoutSm.copyWith(fontSize: 20, color: soon ? AppColors.warning : AppColors.text)),
                if (left != null)
                  Text('in ${formatMinutesLeft(left)}',
                      style: AppType.mono.copyWith(
                          fontSize: 12, fontWeight: soon ? FontWeight.w800 : FontWeight.w500, color: soon ? AppColors.warning : AppColors.textDim)),
              ],
            )
          : StatusTag(label: words.badge, color: words.color),
    );
  }

  Widget _ratedRow(PisteRating r, SlopeStatus? s, int now) {
    final words = s == null ? null : slopeWording(s, now);
    final colour = s == null ? null : sourceDifficulty(s.detail);
    return ListRow(
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < 5; i++)
            Icon(i < r.stars ? Icons.star_rounded : Icons.star_outline_rounded,
                size: 14, color: i < r.stars ? StarRating.gold : AppColors.textFaint),
        ],
      ),
      title: r.name,
      subtitle: words == null ? 'No opening status' : [if (colour != null) '${difficultyName(colour)} piste', words.detail].join(' · '),
      // The status is what the row is for: never cut.
      subtitleLines: 2,
      chevron: false,
      onTap: () => onShowRated(r),
      trailing: words == null ? null : StatusTag(label: words.badge, color: words.color),
    );
  }
}

/// "14 / 30" with a bar of the share that is open.
class _OpenTile extends StatelessWidget {
  final String label;
  final int open, total;
  const _OpenTile({required this.label, required this.open, required this.total});

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.md),
      child: Semantics(
        label: '$label: $open of $total',
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, maxLines: 1, style: AppType.monoLabel.copyWith(letterSpacing: 1.2)),
            const SizedBox(height: Space.xs),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: '$open', style: AppType.readoutLg.copyWith(color: open > 0 ? AppColors.text : AppColors.textDim)),
                  TextSpan(text: ' / $total', style: AppType.readoutSm.copyWith(color: AppColors.textDim)),
                ]),
                maxLines: 1,
              ),
            ),
            const SizedBox(height: Space.sm),
            ProgressBar(value: total == 0 ? 0 : open / total, color: AppColors.start, height: 6),
          ],
        ),
      ),
    );
  }
}

/// Open pistes of one colour, out of all of that colour.
class _ColourCount extends StatelessWidget {
  final Difficulty difficulty;
  final int open, total;
  const _ColourCount(this.difficulty, this.open, this.total);

  @override
  Widget build(BuildContext context) {
    final colour = difficultyColor(difficulty);
    return Semantics(
      label: '${difficultyName(difficulty)}: $open of $total open',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: '$open', style: AppType.readoutSm.copyWith(color: AppColors.text)),
                TextSpan(text: '/$total', style: AppType.mono.copyWith(fontSize: 13, color: AppColors.textDim)),
              ]),
              maxLines: 1,
            ),
          ),
          const SizedBox(height: Space.xs),
          ProgressBar(value: total == 0 ? 0 : open / total, color: colour, height: 5),
          const SizedBox(height: Space.xs),
          Text(difficultyName(difficulty).toUpperCase(),
              maxLines: 1, style: AppType.monoLabel.copyWith(fontSize: 11, letterSpacing: 1, color: AppColors.textDim)),
        ],
      ),
    );
  }
}

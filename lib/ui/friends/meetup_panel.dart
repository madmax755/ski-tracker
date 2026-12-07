import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/friends/models.dart';
import '../../core/friends/whereabouts.dart';
import '../theme.dart';
import '../widgets.dart';
import 'distance.dart';
import 'friend_view.dart';
import 'kit.dart';
import 'meetup_arrivals.dart';
import 'meetup_eta.dart';

/// The group's meet-up point, large enough to be the first thing read: where,
/// when and how far from me as two read-outs, then how far everyone else is,
/// then who set it.
class MeetupPanel extends StatelessWidget {
  final MeetPoint meetup;

  /// Where it is seen from me; null when my position is not known.
  final RelativePosition? relative;

  /// The lift or piste it is on, used as its name when it was set without one.
  final Whereabouts? where;

  /// The group's distances to it, nearest first; without anyone but me the
  /// strip is left out.
  final List<Arrival> arrivals;

  /// My way there by piste and lift, said under the read-outs; null (no
  /// piste map, no way found) leaves the card as it was.
  final MeetupEta? eta;
  final int? serverNowMs;
  final bool setByMe;
  final bool busy;
  final VoidCallback onShowOnMap;

  /// The way there by piste and lift, on the map; null offers none.
  final VoidCallback? onDirections;
  final VoidCallback onChange;
  final VoidCallback onClear;

  const MeetupPanel({
    super.key,
    required this.meetup,
    required this.onShowOnMap,
    required this.onChange,
    required this.onClear,
    this.onDirections,
    this.relative,
    this.where,
    this.arrivals = const [],
    this.eta,
    this.serverNowMs,
    this.setByMe = false,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final m = meetup;
    final time = m.timeLocal;
    final now = DateTime.now();
    final title = m.label ?? (where == null ? 'Meet-up point' : 'At ${where!.text}');
    final serverNow = serverNowMs;
    final setAgo = serverNow == null || m.setAt == 0 ? null : formatAgo(serverNow - m.setAt);
    final by = 'Set by ${setByMe ? 'you' : m.setByName}${setAgo == null ? '' : ' · $setAgo'}';
    final until = time == null ? null : formatUntil(time, now);
    final late = time != null && now.difference(time).inMinutes >= 1;
    final rel = relative;
    // Within reach of the point there is no way to work out, only arriving.
    final e = rel != null && rel.distanceM > arrivedWithinM ? eta : null;
    final spoken = [
      'Meet-up point: $title',
      if (time != null) 'at ${formatTimeOfDay(time)}, $until',
      if (rel != null) rel.sentence,
      by,
    ].join('. ');

    final readouts = <Widget>[
      if (time != null)
        _Readout(
          icon: Icons.schedule_rounded,
          figure: formatTimeOfDay(time),
          line: until!,
          lineColor: late ? AppColors.warning : meetupColor,
        ),
      if (rel != null)
        _Readout(
          icon: Icons.near_me_outlined,
          figure: rel.distanceM < 15 ? 'Here' : rel.away,
          line: rel.distanceM < 15 ? 'where you are' : rel.compassWord,
          lineColor: AppColors.textDim,
        ),
    ];

    return GlassPanel(
      tint: meetupColor,
      glow: true,
      padding: const EdgeInsets.fromLTRB(14, 14, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            container: true,
            label: spoken,
            excludeSemantics: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const IconDisc(icon: Icons.flag_rounded, color: meetupColor, size: 44),
                    const SizedBox(width: Space.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('MEET-UP', style: AppType.monoLabel.copyWith(color: meetupColor)),
                          const SizedBox(height: Space.xxs),
                          Text(title,
                              maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.title.copyWith(fontSize: 22)),
                        ],
                      ),
                    ),
                  ],
                ),
                if (readouts.isNotEmpty) ...[
                  const SizedBox(height: Space.md),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < readouts.length; i++) ...[
                          if (i > 0)
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: Space.md),
                              child: VerticalDivider(width: 1, thickness: 1, color: AppColors.hairline),
                            ),
                          Expanded(child: readouts[i]),
                        ],
                      ],
                    ),
                  ),
                ],
                if (rel == null)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.sm),
                    child: Text('Start recording to see how far it is.', style: AppType.caption.copyWith(fontSize: 13)),
                  ),
              ],
            ),
          ),
          if (e != null) ...[
            const SizedBox(height: Space.md),
            MeetupVerdict(eta: e),
          ],
          if (arrivals.any((a) => !a.isMe)) ...[
            const SizedBox(height: Space.md),
            MeetupArrivals(arrivals: arrivals),
          ],
          const SizedBox(height: Space.md),
          Text(by, style: AppType.caption.copyWith(fontSize: 13)),
          const SizedBox(height: Space.sm),
          Row(
            children: [
              if (onDirections != null) ...[
                Expanded(
                  child: PrimaryButton(
                    label: 'Directions',
                    icon: Icons.directions_rounded,
                    color: meetupColor,
                    semanticLabel: 'Directions to the meet-up point',
                    onPressed: onDirections,
                  ),
                ),
                IconButton(
                  tooltip: 'Show on map',
                  constraints: const BoxConstraints(minWidth: Sizes.tap, minHeight: Sizes.tap),
                  icon: const Icon(Icons.map_outlined, color: AppColors.text),
                  onPressed: onShowOnMap,
                ),
              ] else
                Expanded(
                  child: PrimaryButton(label: 'Show on map', icon: Icons.map_outlined, color: meetupColor, onPressed: onShowOnMap),
                ),
              // The way there on one side, changing the point on the other.
              Container(
                width: 1,
                height: 28,
                margin: const EdgeInsets.symmetric(horizontal: Space.xs),
                color: AppColors.hairline,
              ),
              IconButton(
                tooltip: 'Change the meet-up point',
                constraints: const BoxConstraints(minWidth: Sizes.tap, minHeight: Sizes.tap),
                icon: Icon(Icons.edit_outlined, color: busy ? AppColors.textFaint : AppColors.text),
                onPressed: busy ? null : onChange,
              ),
              IconButton(
                tooltip: 'Clear the meet-up point',
                constraints: const BoxConstraints(minWidth: Sizes.tap, minHeight: Sizes.tap),
                icon: Icon(Icons.delete_outline, color: busy ? AppColors.textFaint : AppColors.textDim),
                onPressed: busy ? null : onClear,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One of the two things to know about meeting: a big figure ("16:59",
/// "1.8 km") over the words that make it useful ("in 25 min", "north-east").
class _Readout extends StatelessWidget {
  final IconData icon;
  final String figure;
  final String line;
  final Color lineColor;
  const _Readout({required this.icon, required this.figure, required this.line, required this.lineColor});

  @override
  Widget build(BuildContext context) {
    final cut = figure.indexOf(' ');
    final number = cut < 0 ? figure : figure.substring(0, cut);
    final unit = cut < 0 ? null : figure.substring(cut + 1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        ReadoutScale(
          child: Row(
            children: [
              Icon(icon, size: 18, color: AppColors.textDim),
              const SizedBox(width: 6),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text.rich(
                    TextSpan(
                      text: number,
                      style: AppType.readoutMd,
                      children: [
                        if (unit != null) TextSpan(text: ' $unit', style: AppType.unit.copyWith(fontSize: 15)),
                      ],
                    ),
                    maxLines: 1,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.xxs),
        Text(
          keepTogether(line),
          maxLines: 2,
          style: factText(size: 14, color: lineColor, weight: FontWeight.w700),
        ),
      ],
    );
  }
}

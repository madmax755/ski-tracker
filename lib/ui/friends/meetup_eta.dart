import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/friends/models.dart';
import '../../core/ski_route.dart';
import '../../services/app.dart';
import '../../services/ski_router.dart';
import '../theme.dart';
import 'distance.dart';
import 'friend_view.dart';
import 'kit.dart';

export '../../services/ski_router.dart' show SkiRoutes, myPace;

enum EtaTone { calm, tight, late }

Color etaColor(EtaTone? t) => switch (t) {
      EtaTone.calm => AppColors.start,
      EtaTone.tight => AppColors.warning,
      EtaTone.late => AppColors.stop,
      null => AppColors.textDim,
    };

/// Minutes as they are said of an estimate: to the minute up to 15, then
/// to the nearest 5.
int etaMinutes(double seconds) {
  final m = seconds / 60;
  if (m <= 15) return math.max(1, m.round());
  return (m / 5).round() * 5;
}

/// "8 min", "25 min", "1 h 05".
String etaText(double seconds) {
  final m = etaMinutes(seconds);
  return m < 60 ? '$m min' : '${m ~/ 60} h ${(m % 60).toString().padLeft(2, '0')}';
}

/// One person's way to the meet-up point by piste and lift, if they set off
/// [now], against the time to meet.
class MeetupEta {
  final SkiRoute route;
  final DateTime now;
  final DateTime? meetAt;
  const MeetupEta(this.route, {required this.now, this.meetAt});

  int get minutes => etaMinutes(route.seconds);
  String get text => etaText(route.seconds);

  /// Leaving now, about when they would be there.
  DateTime get arrive => now.add(Duration(seconds: route.seconds.round()));

  /// The time to meet has come already.
  bool get timePassed => meetAt != null && !meetAt!.isAfter(now);

  /// When to set off to be there on time, by the rounded estimate as shown.
  DateTime? get leaveBy {
    final t = meetAt;
    if (t == null || timePassed) return null;
    return t.subtract(Duration(minutes: minutes));
  }

  /// Seconds to spare when leaving now (negative: late).
  double? get spareS => meetAt == null ? null : meetAt!.difference(now).inSeconds - route.seconds;

  /// On time with room for the estimate to be off by a quarter (at least 5
  /// minutes), tight within that, late when even the estimate is not enough.
  EtaTone? get tone {
    final spare = spareS;
    if (spare == null || timePassed) return null;
    if (spare < 0) return EtaTone.late;
    if (spare < math.max(300, route.seconds * 0.25)) return EtaTone.tight;
    return EtaTone.calm;
  }

  /// "by piste and lift", "on skis", "on foot".
  String get how {
    if (route.usesLift) return 'by piste and lift';
    return route.legs.any((l) => l.kind == LegKind.piste) ? 'on skis' : 'on foot';
  }

  /// The headline: what to do about it.
  String get headline {
    final leave = leaveBy;
    switch (tone) {
      case EtaTone.calm:
        return 'Leave by ${formatTimeOfDay(leave!)}';
      case EtaTone.tight:
        return leave!.difference(now).inMinutes < 2 ? 'Leave now' : 'Leave by ${formatTimeOfDay(leave)}';
      case EtaTone.late:
        return 'About ${etaText(-spareS!)} late';
      case null:
        return 'About $text to get there';
    }
  }

  /// The line under it: why. The headline already says "about" where it is
  /// an estimate; once is enough.
  String get detail => switch (tone) {
        EtaTone.calm => '${_capital(text)} $how · on time',
        EtaTone.tight => '${_capital(text)} $how · tight',
        EtaTone.late => 'Leave now to be there at ${formatTimeOfDay(arrive)}',
        null => timePassed ? 'Leave now to be there at ${formatTimeOfDay(arrive)}' : _capital(how),
      };

  /// Lifts on the way that close first, said plainly; null with none.
  String? get closingWarning {
    final late = route.lateLifts;
    if (late.isEmpty) return null;
    final l = late.first;
    final name = l.way.name.isEmpty ? 'A lift on the way' : l.way.name;
    return '$name closes ${l.closes}, before you would reach it';
  }

  /// For a screen reader.
  String get spoken => [
        if (tone != null) headline,
        'about $minutes minutes $how',
        if (tone != null) switch (tone!) { EtaTone.calm => 'on time', EtaTone.tight => 'tight', EtaTone.late => 'late' },
        ?closingWarning,
      ].join(', ');
}

String _capital(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

/// How long from ([lat], [lon]) to [meetup] by piste and lift, if there is
/// a piste map to go by and a way on it; null otherwise. The same way the
/// map's directions would take: the same router, preference (fastest or
/// easiest, avoiding blacks) and lift status; at this skier's own pace when
/// it is [me], an ordinary skier's for a friend.
MeetupEta? meetupEta(MeetPoint meetup,
    {required double lat, required double lon, bool onLift = false, bool me = true, DateTime? now}) {
  final app = App.instance;
  final graph = SkiRoutes.instance.graphFor(app.pistes.index);
  if (graph == null) return null;
  final at = now ?? DateTime.now();
  final ways = SkiRoutes.instance.waysFor(graph,
      fromLat: lat, fromLon: lon, toLat: meetup.lat, toLon: meetup.lon, onLift: onLift, me: me, at: now);
  final route = ways.chosen(easy: app.settings.routeEasy)?.route;
  if (route == null) return null;
  return MeetupEta(route, now: at, meetAt: meetup.timeLocal);
}

/// The answer to "will I make it": a tinted strip with what to do, why, and
/// the way there.
class MeetupVerdict extends StatelessWidget {
  final MeetupEta eta;
  const MeetupVerdict({super.key, required this.eta});

  @override
  Widget build(BuildContext context) {
    final tone = eta.tone;
    final color = tone == null ? meetupColor : etaColor(tone);
    final icon = switch (tone) {
      EtaTone.calm => Icons.check_circle_rounded,
      EtaTone.tight => Icons.directions_run_rounded,
      EtaTone.late => Icons.error_rounded,
      null => Icons.route_rounded,
    };
    final via = eta.route.summary;
    final steps = eta.route.steps;
    final warning = eta.closingWarning;
    return Semantics(
      container: true,
      label: [eta.spoken, if (via.isNotEmpty) 'via $via'].join('. '),
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.13),
          borderRadius: BorderRadius.circular(Radii.md),
          border: Border.all(color: color.withValues(alpha: 0.55)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 22, color: color)),
                const SizedBox(width: Space.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(eta.headline, style: factText(size: 17, color: AppColors.text, weight: FontWeight.w800)),
                      const SizedBox(height: 2),
                      Text(eta.detail, style: factText(size: 14, color: tone == null ? AppColors.textDim : color, weight: FontWeight.w700)),
                    ],
                  ),
                ),
              ],
            ),
            if (warning != null) ...[
              const SizedBox(height: Space.xs),
              Text(warning, style: factText(size: 13, color: AppColors.warning, weight: FontWeight.w700)),
            ],
            if (steps.isNotEmpty) ...[
              const SizedBox(height: Space.xs),
              Text.rich(
                TextSpan(children: [
                  const TextSpan(text: 'Via '),
                  for (var i = 0; i < steps.length; i++) ...[
                    if (i > 0)
                      const WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: 4),
                          child: Icon(Icons.arrow_forward_rounded, size: 14, color: AppColors.textFaint),
                        ),
                      ),
                    TextSpan(text: keepTogether(steps[i])),
                  ],
                ]),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: factText(size: 13),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// "15 min" beside a person's distance, coloured by whether they make it.
String etaChipText(MeetupEta eta) => keepTogether(eta.text);

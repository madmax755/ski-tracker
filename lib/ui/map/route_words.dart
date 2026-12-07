import 'package:material_ui/material_ui.dart';

import '../../core/format.dart' show formatMetres;
import '../../core/friends/whereabouts.dart' show pisteColourWord;
import '../../core/pistes.dart';
import '../../core/route_guide.dart';
import '../friends/distance.dart';
import '../friends/meetup_eta.dart' show etaText;
import '../theme.dart';

/// How directions are said: one place for the words, so the list, the
/// banner and the screen reader agree. Times are estimates and say so.

/// "about 25 min".
String aboutTime(double seconds) => 'about ${etaText(seconds)}';

/// Parts said in a row, "35 min · 16:22 · 7.6 km": a line breaks only
/// after a dot, never inside a part nor before its dot.
String joinParts(Iterable<String> parts) => [for (final p in parts) p.replaceAll(' ', '\u00A0')].join('\u00A0· ');

/// "red", "black", "" (unknown).
String colourOf(RouteStep s) => s.kind == StepKind.ski ? pisteColourWord(s.detail) ?? '' : '';

/// "Roc 1 gondola", "the chairlift".
String _lift(RouteStep s) {
  final type = liftTypeName(s.detail).toLowerCase();
  return s.name.isEmpty ? 'the $type' : '${s.name} $type';
}

/// The step's name as listed: "Roc 1 gondola", "Jerusalem", "Blue piste",
/// "Walk 80 m".
String stepTitle(RouteStep s) => switch (s.kind) {
  StepKind.lift || StepKind.liftDown =>
    s.name.isEmpty ? _cap(liftTypeName(s.detail)) : '${s.name} ${liftTypeName(s.detail).toLowerCase()}',
  StepKind.ski => s.name.isNotEmpty ? s.name : (colourOf(s).isEmpty ? 'Piste' : '${_cap(colourOf(s))} piste'),
  StepKind.walk => 'Walk ${friendDistance(_roundWalk(s.lengthM))}',
};

/// Under the title: "↑ 6 min", "red · ↓ 4 min", "2 min".
String stepMeta(RouteStep s) => switch (s.kind) {
  StepKind.lift => '↑ ${etaText(s.seconds)}',
  StepKind.liftDown => 'ride down · ${etaText(s.seconds)}',
  StepKind.ski => [if (s.name.isNotEmpty && colourOf(s).isNotEmpty) colourOf(s), '↓ ${etaText(s.seconds)}'].join(' · '),
  StepKind.walk => etaText(s.seconds),
};

/// What to do now: "Take Roc 1 gondola", "Ski Jerusalem (red)", "Walk 150 m".
/// [riding]: already on the lift.
String instruction(RouteStep s, {bool riding = false}) => switch (s.kind) {
  StepKind.lift => riding ? 'Ride ${_lift(s)} to the top' : 'Take ${_lift(s)}',
  StepKind.liftDown => 'Ride ${_lift(s)} down',
  StepKind.ski =>
    s.name.isEmpty
        ? (colourOf(s).isEmpty ? 'Ski the piste' : 'Ski the ${colourOf(s)} piste')
        : (colourOf(s).isEmpty ? 'Ski ${s.name}' : 'Ski ${s.name} (${colourOf(s)})'),
  StepKind.walk => 'Walk ${friendDistance(_roundWalk(s.lengthM))}',
};

/// What comes after: "then take Roc 1 gondola"; at the end, "then you are
/// at [destination]".
String thenText(RouteStep? next, String destination) {
  if (next == null) return 'then you are at $destination';
  final i = instruction(next);
  return 'then ${i[0].toLowerCase()}${i.substring(1)}';
}

double _roundWalk(double m) => m < 100 ? (m / 10).round() * 10.0 : (m / 50).round() * 50.0;

String _cap(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

IconData stepIcon(RouteStep s) => switch (s.kind) {
  StepKind.lift || StepKind.liftDown => liftIcon(s.detail),
  StepKind.ski => Icons.downhill_skiing,
  StepKind.walk => Icons.directions_walk_rounded,
};

/// A lift by how it carries people: a cabin, a chair, a drag; a funicular.
IconData liftIcon(String aerialway) => aerialway == 'funicular'
    ? Icons.directions_railway_rounded
    : switch (liftClass(aerialway)) {
        LiftClass.cabin => AppIcons.lift,
        LiftClass.chair => Icons.chair_alt_rounded,
        // Not the six-dot "drag" handle: that means "reorder" everywhere.
        LiftClass.surface => AppIcons.lift,
      };

/// What the guidance banner says now and next.
class GuidanceWords {
  final RouteStep step;
  final RouteStep? next;

  /// "Take Roc 1 gondola", "Stay on Roc 1 gondola".
  final String now;

  /// "then ski Biolley (blue)", "Get off at the top, then ...",
  /// "In 150 m: ski Biolley (blue)".
  final String then;

  /// The next step is close: show it early (its colour, its name).
  final bool nextSoon;
  const GuidanceWords(this.step, this.next, this.now, this.then, {this.nextSoon = false});
}

/// The words for following [r] at [p]; [destination] names the end.
GuidanceWords guidanceWords(PlannedRoute r, RouteProgress p, String destination) {
  final i = p.step.clamp(0, r.steps.length - 1);
  final step = r.steps[i];
  final next = i + 1 < r.steps.length ? r.steps[i + 1] : null;
  final len = r.stepEndM(i) - r.stepStartM[i];
  final riding = step.isLift && len > 0 && (p.alongM - r.stepStartM[i]) / len > 0.05;
  final left = (r.stepEndM(i) - p.alongM).clamp(0.0, double.infinity);
  if (riding) {
    final off = step.kind == StepKind.liftDown ? 'Get off at the bottom' : 'Get off at the top';
    final after = next == null ? 'you are at $destination' : _lower(instruction(next));
    return GuidanceWords(step, next, 'Stay on ${_lift(step)}', '$off, then $after');
  }
  // Coming up to the next piste or lift: say which, early.
  if (next != null && !step.isLift && left < 250 && left > 15) {
    return GuidanceWords(step, next, instruction(step), 'In ${friendDistance(_roundWalk(left))}: ${_lower(instruction(next))}',
        nextSoon: true);
  }
  return GuidanceWords(step, next, instruction(step), thenText(next, destination));
}

String _lower(String s) => s.isEmpty ? s : '${s[0].toLowerCase()}${s.substring(1)}';

Color stepColor(RouteStep s) => switch (s.kind) {
  StepKind.lift || StepKind.liftDown => AppColors.lift,
  StepKind.ski => s.detail.isEmpty ? AppColors.skiing : difficultyColor(s.detail),
  StepKind.walk => AppColors.textDim,
};

/// The hardest colour on the way in a word ("red"), '' with no piste.
String hardestWord(PlannedRoute r) {
  final h = r.hardest;
  if (h.isEmpty) return '';
  return pisteColourWord(h) ?? '';
}

/// What to know before setting off, most serious first.
List<String> routeWarnings(PlannedRoute r, {bool blackUnavoidable = false}) {
  final out = <String>[];
  for (final l in r.route.lateLifts) {
    final name = l.way.name.isEmpty ? 'A lift on the way' : l.way.name;
    out.add('$name closes at ${l.closes}, before you would reach it');
  }
  if (blackUnavoidable) out.add('No way there without a black piste');
  final black = r.steps.where((s) => s.kind == StepKind.ski && difficultyRank(s.detail) == 4).toList();
  if (black.isNotEmpty && !blackUnavoidable) {
    final named = black.firstWhere((s) => s.name.isNotEmpty, orElse: () => black.first);
    out.add(named.name.isEmpty ? 'Includes a black piste' : 'Includes a black piste: ${named.name}');
  }
  if (r.hasExpert) out.add('Includes an expert run or ungroomed ski route');
  return out;
}

/// "2 lifts", "no lift".
String liftCount(PlannedRoute r) {
  final lifts = r.steps.where((s) => s.isLift).length;
  return lifts == 0 ? 'no lift' : (lifts == 1 ? '1 lift' : '$lifts lifts');
}

/// "2 lifts · 1,040 m up · 820 m down": what the way asks of legs and lifts.
String routeEffort(PlannedRoute r, {double? climbM, double? descentM}) =>
    joinParts([liftCount(r), ...climbParts(climbM: climbM, descentM: descentM)]);

/// "1,040 m up", "820 m down": up and down on the way, when worth saying.
List<String> climbParts({double? climbM, double? descentM}) => [
  if (climbM != null && climbM >= 20) '${formatMetres((climbM / 10).round() * 10.0)} m up',
  if (descentM != null && descentM >= 20) '${formatMetres((descentM / 10).round() * 10.0)} m down',
];

/// "3.4 km" in the user's unit.
String routeDistance(PlannedRoute r) => friendDistance(r.lengthM);

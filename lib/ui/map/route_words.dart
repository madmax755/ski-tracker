import 'package:material_ui/material_ui.dart';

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
  StepKind.lift => Icons.north_east_rounded,
  StepKind.liftDown => Icons.south_east_rounded,
  StepKind.ski => Icons.downhill_skiing,
  StepKind.walk => Icons.directions_walk_rounded,
};

Color stepColor(RouteStep s) => switch (s.kind) {
  StepKind.lift || StepKind.liftDown => AppColors.lift,
  StepKind.ski => s.detail.isEmpty ? AppColors.skiing : difficultyColor(s.detail),
  StepKind.walk => AppColors.textDim,
};

/// The hardest colour on the way in a word ("Red"), '' with no piste.
String hardestWord(PlannedRoute r) {
  final h = r.hardest;
  if (h.isEmpty) return '';
  return _cap(pisteColourWord(h) ?? '');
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

/// "3.4 km" in the user's unit.
String routeDistance(PlannedRoute r) => friendDistance(r.lengthM);

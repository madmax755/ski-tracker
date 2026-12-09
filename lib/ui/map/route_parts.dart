/// Small pieces the directions panel, its step list and the guidance banner
/// share.
library;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart' show formatAgo;
import '../friends/distance.dart';
import '../theme.dart';
import 'directions.dart';

/// A round close button that is easy to hit with a glove.
class RouteCloseButton extends StatelessWidget {
  final String tooltip;
  final VoidCallback onPressed;
  const RouteCloseButton({super.key, required this.onPressed, this.tooltip = 'Close directions'});

  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: onPressed,
    tooltip: tooltip,
    constraints: const BoxConstraints(minWidth: Sizes.tap, minHeight: Sizes.tap),
    icon: const Icon(Icons.close, size: Sizes.icon, color: AppColors.textDim),
  );
}

TextStyle get routeSmallText => AppType.mono.copyWith(fontSize: 13, height: 1.3);

/// Numbers said in a line: proportional, figures in columns.
TextStyle get routeValueText =>
    AppType.body.copyWith(fontSize: 15, height: 1.3, fontWeight: FontWeight.w600, fontFeatures: AppType.tabular);

/// "Where Samantha was 2 min ago", warned when it is old.
(IconData, String, Color) friendNote(String name, int ageMs, {required bool stale}) => (
  Icons.person_pin_circle_outlined,
  'Where $name was ${formatAgo(ageMs)}${stale ? ': may have moved' : ''}',
  stale ? AppColors.warning : AppColors.textDim,
);

/// "Leave by 15:55 to make Plein Sud (closes 16:30)", toned by how soon.
(IconData, String, Color) leaveNote(LeaveBy leave, DateTime now, {bool unofficial = false}) {
  final mins = leave.at.difference(now).inMinutes;
  final what = 'to make ${leave.liftName} (closes ${leave.closes}${unofficial ? ', unofficial' : ''})';
  if (mins < 2) return (Icons.directions_run_rounded, 'Leave now $what', AppColors.stop);
  return (
    Icons.schedule_rounded,
    'Leave by ${DateFormat('HH:mm').format(leave.at)} $what',
    mins <= 10 ? AppColors.stop : (mins <= 30 ? AppColors.warning : AppColors.textDim),
  );
}

/// While on the way: how much slack is left before the last lift closes.
(IconData, String, Color) spareNote(LeaveBy leave, DateTime now) {
  final mins = leave.at.difference(now).inMinutes;
  final closes = '${leave.liftName} ${keepTogether('closes ${leave.closes}')}';
  if (mins < 2) return (Icons.directions_run_rounded, 'Hurry: $closes', AppColors.stop);
  // The dot stays with the lift: never a line starting "· 6 min".
  return (
    Icons.schedule_rounded,
    '$closes · ${keepTogether('$mins min to spare')}',
    mins <= 10 ? AppColors.stop : AppColors.warning,
  );
}

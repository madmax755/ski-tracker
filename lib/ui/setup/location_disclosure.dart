import 'package:material_ui/material_ui.dart';

import '../../services/app.dart';
import '../../services/permissions.dart';

/// What is said before the system asks for location: what is collected, for
/// what, that it goes on with the app closed, and who it is shared with.
/// (App stores require this to be shown in the app, ahead of the prompt.)
const locationDisclosureTitle = 'Your location';
const locationDisclosureBody =
    'Fall Line: Ski Tracker collects location data to record your ski day (speed, distance, runs and lifts) '
    'even when the app is closed or not in use, for as long as a recording is running.\n\n'
    'Recorded days are stored on this phone. Your position is sent to others only if you join a friend '
    'group and leave sharing on: then the group sees where you are while you record.\n\n'
    'Nothing is used for advertising.';

/// Shows the disclosure once; true when the person agreed (now or before).
Future<bool> discloseLocation(BuildContext context) async {
  final s = App.instance.settings;
  if (s.locationDisclosed) return true;
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: const Text(locationDisclosureTitle),
      content: const SingleChildScrollView(child: Text(locationDisclosureBody, style: TextStyle(fontSize: 16, height: 1.35))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Continue')),
      ],
    ),
  );
  if (ok != true) return false;
  await s.setLocationDisclosed(true);
  return true;
}

/// Makes every request for location go through [discloseLocation] first.
void installLocationDisclosure(GlobalKey<NavigatorState> navigator) {
  Permissions.beforeLocationRequest = () async {
    final ctx = navigator.currentContext;
    if (ctx == null) return true;
    return discloseLocation(ctx);
  };
}

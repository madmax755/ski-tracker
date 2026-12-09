import 'package:material_ui/material_ui.dart';

import '../../services/permissions.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets.dart';

/// What is said before the system asks for location: what is collected, for
/// what, that it goes on with the app closed, and who it is shared with.
/// (App stores require this to be shown in the app, ahead of the prompt.)
const locationDisclosureTitle = 'Fall Line uses your location';

/// The sentence the disclosure exists for, shown first and brightest.
const locationDisclosureLead = 'Fall Line collects location data to record your ski day (speed, distance, runs and '
    'lifts) even when the app is closed or not in use, for as long as a recording is running.';

/// Where it goes, and where it does not.
const locationDisclosureRest = [
  'Recorded days are stored on this phone. They go to the app\'s server only if you sign in to an account to '
      'back them up. Your position is shared only if you join a friend group and leave sharing on: then the group '
      'sees where you are while you record.',
  'Nothing is used for advertising.',
];

/// Shows the disclosure once; true when the person agreed (now or before).
Future<bool> discloseLocation(BuildContext context) async {
  final s = AppScope.of(context).settings;
  if (s.locationDisclosed) return true;
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) {
      const base = AppType.body;
      return AlertDialog(
        title: const Text(locationDisclosureTitle),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(locationDisclosureLead, style: base),
              for (final p in locationDisclosureRest) ...[
                const SizedBox(height: Space.md),
                Text(p, style: base.copyWith(color: AppColors.textDim)),
              ],
            ],
          ),
        ),
        // One answer that matters, full width; declining is quiet, under it.
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PrimaryButton(label: 'Continue', onPressed: () => Navigator.pop(ctx, true)),
              const SizedBox(height: Space.xs),
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size.fromHeight(Sizes.tap)),
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Not now'),
              ),
            ],
          ),
        ],
      );
    },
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

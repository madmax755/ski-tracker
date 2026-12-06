import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/settings.dart';
import '../../services/app.dart';
import '../settings/haptics_setting.dart';
import 'onboarding_screen.dart';

/// Shows the first-run introduction instead of [child] on a brand-new
/// install, and [child] alone ever after.
///
/// Whether an install is new is decided once, from what is stored, and the
/// answer is written down (`onboardingSeen`):
///  * the flag is already stored: it decides;
///  * any setting is stored (a name, a group, anything the app ever wrote):
///    the app has been used, no introduction;
///  * any recording exists in the database: likewise;
///  * otherwise it is a first run.
/// When in doubt (the database cannot be read in time) the answer is "not
/// new": an existing user must never be sent through the introduction.
///
/// [child] is built only once the introduction is out of the way and is then
/// returned directly, so its state is created once and never moved.
///
/// Being the first widget built after the app's services exist, the gate is
/// also where the stored vibration setting is applied.
class OnboardingGate extends StatefulWidget {
  final Widget child;
  const OnboardingGate({super.key, required this.child});

  /// The answer when it can be given without touching the database; null when
  /// only the database can tell.
  static bool? decideFromSettings(AppSettings settings) {
    final seen = settings.onboardingSeen;
    if (seen != null) return !seen;
    if (settings.hadStoredValues) return false;
    return null;
  }

  /// Whether to show the introduction. Decides if that has not been done yet
  /// for this install, and stores the decision. Never throws.
  static Future<bool> shouldShow(AppSettings settings, AppDatabase db) async {
    final quick = decideFromSettings(settings);
    if (quick != null) {
      // An existing install that predates the flag: write the answer down.
      if (settings.onboardingSeen == null) await _remember(settings, seen: !quick);
      return quick;
    }
    final used = await _hasRecordings(db);
    await _remember(settings, seen: used);
    return !used;
  }

  static Future<void> _remember(AppSettings settings, {required bool seen}) async {
    try {
      await settings.setOnboardingSeen(seen);
    } catch (_) {
      // Not stored: the same decision is simply made again next time.
    }
  }

  /// True when anything was ever recorded, and also when that cannot be found
  /// out: only a database that answers "empty" makes an install new.
  static Future<bool> _hasRecordings(AppDatabase db) async {
    try {
      final rows = await db.db
          .rawQuery('SELECT EXISTS(SELECT 1 FROM sessions) AS used')
          .timeout(const Duration(seconds: 3));
      return (rows.first['used'] as int? ?? 1) != 0;
    } catch (_) {
      return true;
    }
  }

  @override
  State<OnboardingGate> createState() => _OnboardingGateState();
}

class _OnboardingGateState extends State<OnboardingGate> {
  /// Null while the database is being asked (first launch only).
  bool? _show;

  @override
  void initState() {
    super.initState();
    final app = App.instance;
    bindHapticsSetting(app.settings);
    _show = OnboardingGate.decideFromSettings(app.settings);
    // Stores the decision; for a possibly new install, also makes it.
    unawaited(OnboardingGate.shouldShow(app.settings, app.db).then((show) {
      if (mounted && _show == null) setState(() => _show = show);
    }));
  }

  Future<void> _done() async {
    await OnboardingGate._remember(App.instance.settings, seen: true);
    if (mounted) setState(() => _show = false);
  }

  @override
  Widget build(BuildContext context) {
    return switch (_show) {
      null => const Scaffold(body: Center(child: CircularProgressIndicator())),
      true => OnboardingScreen(onDone: _done),
      false => widget.child,
    };
  }
}

import '../../data/settings.dart';
import '../design/haptics.dart';

AppSettings? _bound;

void _apply() {
  final s = _bound;
  if (s != null) Haptics.enabled = s.hapticsEnabled;
}

/// Make [Haptics] follow the stored "vibration" setting: applied now, and
/// again whenever [settings] changes. Called once at startup (from
/// `OnboardingGate`, the first widget built once the app's services exist);
/// calling it again with other settings moves the binding.
void bindHapticsSetting(AppSettings settings) {
  if (!identical(_bound, settings)) {
    _bound?.removeListener(_apply);
    _bound = settings..addListener(_apply);
  }
  _apply();
}

/// Store the choice and apply it straight away, bound or not.
Future<void> setHapticsEnabled(AppSettings settings, bool enabled) async {
  Haptics.enabled = enabled;
  await settings.setHapticsEnabled(enabled);
  // Felt as the answer to switching it on.
  if (enabled) Haptics.confirm();
}

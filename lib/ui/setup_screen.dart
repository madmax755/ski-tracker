import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';

import '../services/permissions.dart';
import 'theme.dart';

/// Checklist of everything needed for recording to survive a whole day with
/// the screen off, with one-tap fixes.
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> with WidgetsBindingObserver {
  ReliabilityStatus? _s;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final s = await Permissions.check();
    if (mounted) setState(() => _s = s);
  }

  Future<void> _do(Future<void> Function() action) async {
    await action();
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Scaffold(
      appBar: AppBar(title: const Text('Background recording')),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(14),
              children: [
                const Text(
                  'Phones try hard to stop apps running in your pocket. Get every line green before you ski.',
                  style: TextStyle(fontSize: 16, color: AppColors.textDim),
                ),
                const SizedBox(height: 12),
                _item(
                  ok: s.locationServiceOn,
                  title: 'Location switched on',
                  detail: 'GPS must be enabled on the phone.',
                  action: 'Open settings',
                  onTap: () => _do(Permissions.openLocationSettings),
                ),
                _item(
                  ok: s.locationGranted && s.preciseLocation,
                  title: 'Precise location permission',
                  detail: 'Allow location "While using the app" (or always) with Precise turned on.',
                  action: 'Allow',
                  onTap: () => _do(Permissions.requestLocation),
                ),
                if (Platform.isAndroid) ...[
                  _item(
                    ok: s.notificationsGranted,
                    title: 'Notifications allowed',
                    detail: 'Recording runs as a foreground service with a permanent notification. '
                        'It should stay visible while recording.',
                    action: 'Allow',
                    onTap: () => _do(Permissions.requestNotifications),
                  ),
                  _item(
                    ok: s.batteryUnrestricted,
                    title: 'No battery optimisation',
                    detail: 'Let Ski Tracker ignore battery optimisation so Android does not freeze it with the screen off.',
                    action: 'Exempt',
                    onTap: () => _do(Permissions.requestBatteryExemption),
                  ),
                ],
                _item(
                  ok: s.locationAlways,
                  optional: true,
                  title: 'Location "Allow all the time" (recommended)',
                  detail: Platform.isAndroid
                      ? 'Not strictly required, but it lets recording restart by itself if Android interrupts GPS in the background.'
                      : 'Not required. If iOS later asks whether to keep allowing background location, choose "Always Allow".',
                  action: 'Open',
                  onTap: () => _do(Permissions.requestAlwaysLocation),
                ),
                const SizedBox(height: 8),
                if (Platform.isAndroid) _onePlusCard() else _iosCard(),
              ],
            ),
    );
  }

  Widget _item({
    required bool ok,
    required String title,
    required String detail,
    required String action,
    required VoidCallback onTap,
    bool optional = false,
  }) {
    final color = ok ? AppColors.start : (optional ? AppColors.textDim : AppColors.warning);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(14)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(ok ? Icons.check_circle : (optional ? Icons.radio_button_unchecked : Icons.error), color: color, size: 30),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(detail, style: const TextStyle(fontSize: 14, color: AppColors.textDim)),
                if (!ok) ...[
                  const SizedBox(height: 8),
                  FilledButton(onPressed: onTap, child: Text(action)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(String title, List<String> lines, {Widget? footer}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.warning, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('•  ', style: TextStyle(fontSize: 15, color: AppColors.warning)),
                  Expanded(child: Text(l, style: const TextStyle(fontSize: 15))),
                ],
              ),
            ),
          ?footer,
        ],
      ),
    );
  }

  Widget _onePlusCard() {
    return _card(
      'OnePlus / OxygenOS: do these by hand',
      const [
        'Settings → Apps → App management → Ski Tracker → Battery usage: turn on "Allow background activity" '
            '(and "Allow auto-launch" if shown).',
        'Settings → Battery → Battery optimisation (or "Advanced settings → Optimise battery use"): set Ski Tracker to "Don\'t optimise".',
        'Open Recents, long-press (or tap ⋮ on) the Ski Tracker card and choose "Lock" so "Clear all" does not kill it.',
        'Do not swipe the app away from Recents while recording. Switching apps or turning the screen off is fine.',
        'Avoid extreme "Power saving mode" while recording; it can pause GPS.',
        'If the app is ever killed, just open it again: the recording resumes and nothing already logged is lost.',
      ],
      footer: Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: Permissions.openAppSettings,
          icon: const Icon(Icons.settings),
          label: const Text('Open app settings'),
        ),
      ),
    );
  }

  Widget _iosCard() {
    return _card(
      'iPhone tips',
      const [
        'While recording, iOS shows a blue location indicator; that is expected.',
        'Do not swipe the app away in the app switcher while recording: iOS stops location updates for force-quit apps.',
        'Low Power Mode is fine, but keep Location Services and Precise Location on.',
        'A sideloaded build expires after 7 days: re-sign it before then (your recorded days stay on the phone).',
      ],
    );
  }
}

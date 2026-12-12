import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/lift_alert.dart';
import '../../services/permissions.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'setting_rows.dart';

/// The "nearly at the top" warnings: on or off, with a chime or without,
/// and a way to feel them without riding a lift.
class LiftAlertsGroup extends StatefulWidget {
  const LiftAlertsGroup({super.key});

  /// How long after the first warning "Try it" gives the second.
  static const Duration tryGap = Duration(seconds: 4);

  @override
  State<LiftAlertsGroup> createState() => _LiftAlertsGroupState();
}

class _LiftAlertsGroupState extends State<LiftAlertsGroup> with WidgetsBindingObserver, AppState<LiftAlertsGroup> {
  /// Whether the phone lets the app notify; null until it has answered.
  bool? _allowed;
  bool _trying = false;
  bool _wasVisible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = Visibility.of(context);
    if (visible && !_wasVisible) _check();
    _wasVisible = visible;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Notifications are allowed in the system's settings: look again on return.
    if (state == AppLifecycleState.resumed && _wasVisible) _check();
  }

  Future<void> _check() async {
    final allowed = await app.liftNotifier.allowed();
    if (mounted) setState(() => _allowed = allowed);
  }

  /// Ask the phone (it only asks the first time). A no is said, with the
  /// way to change it.
  Future<bool> _ask() async {
    final allowed = await app.liftNotifier.ask();
    if (!mounted) return allowed;
    setState(() => _allowed = allowed);
    if (!allowed) {
      showSnack(context, 'Notifications are off for Fall Line, so this cannot reach you.',
          action: 'Settings', onAction: Permissions.openAppSettings);
    }
    return allowed;
  }

  Future<void> _setOn(bool on) async {
    await app.settings.setLiftAlerts(on);
    // On Android the recorder is in another isolate: it reads them again.
    await app.tracking.recorderSettingsChanged();
    if (on) await _ask();
  }

  Future<void> _setChime(bool on) async {
    await app.settings.setLiftAlertChime(on);
    await app.tracking.recorderSettingsChanged();
  }

  Future<void> _setTiming(LiftAlertTiming timing) async {
    await app.settings.setLiftAlertTiming(timing);
    await app.tracking.recorderSettingsChanged();
  }

  /// The warnings asked for as they come on the lift, a few seconds apart.
  Future<void> _try() async {
    if (_trying || !await _ask()) return;
    setState(() => _trying = true);
    try {
      final wanted = LiftAlert.values.where(app.settings.liftAlertTiming.gives).toList();
      for (final alert in wanted) {
        if (alert != wanted.first) await Future<void>.delayed(LiftAlertsGroup.tryGap);
        await app.liftNotifier.show(
          alert,
          title: liftAlertTitle(alert),
          body: 'Trying it out: this is how it feels on the lift',
          chime: app.settings.liftAlertChime,
        );
      }
    } finally {
      if (mounted) setState(() => _trying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = app.settings;
    // iOS chooses the buzz of a notification itself.
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => SettingsGroup(
        title: 'ON THE LIFT',
        footnote: 'For lifts on the saved piste map of the area. The time is worked out from how the lift has run '
            'so far, so it is an estimate; a lift that stops is waited for.',
        children: [
          SwitchRow(
            icon: Icons.notifications_active_outlined,
            title: 'Nearly at the top',
            subtitle: s.liftAlerts && _allowed == false
                ? 'Notifications are off for Fall Line: allow them in the phone\'s settings'
                : ios
                    ? 'A buzz shortly before the top of the lift you are on'
                    : 'A run of short sharp buzzes shortly before the top of the lift you are on',
            value: s.liftAlerts,
            onChanged: _setOn,
          ),
          if (s.liftAlerts)
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.lg, Space.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('How early', style: AppType.caption),
                  const SizedBox(height: Space.sm),
                  SegmentedButton<LiftAlertTiming>(
                    showSelectedIcon: false,
                    style: ButtonStyle(
                      backgroundColor: WidgetStateProperty.resolveWith((s) =>
                          s.contains(WidgetState.selected) ? AppColors.accent.withValues(alpha: 0.18) : Colors.transparent),
                      foregroundColor: WidgetStateProperty.resolveWith(
                          (s) => s.contains(WidgetState.selected) ? AppColors.accent : AppColors.textDim),
                      side: WidgetStateProperty.resolveWith((s) => BorderSide(
                          color:
                              s.contains(WidgetState.selected) ? AppColors.accent.withValues(alpha: 0.6) : AppColors.textFaint)),
                    ),
                    segments: const [
                      ButtonSegment(value: LiftAlertTiming.halfMinute, label: Text('30 s')),
                      ButtonSegment(value: LiftAlertTiming.minute, label: Text('1 min')),
                      ButtonSegment(value: LiftAlertTiming.both, label: Text('Both')),
                    ],
                    selected: {s.liftAlertTiming},
                    onSelectionChanged: (chosen) => _setTiming(chosen.first),
                  ),
                ],
              ),
            ),
          SwitchRow(
            icon: Icons.volume_up_outlined,
            title: 'Chime as well',
            subtitle: 'Out loud too: one note a minute out, two at half a minute. Silent when the phone is.',
            value: s.liftAlerts && s.liftAlertChime,
            onChanged: s.liftAlerts ? _setChime : null,
          ),
          if (s.liftAlerts)
            ListRow(
              subtitleLines: 6,
              leading: _trying ? const RowSpinner() : const Icon(Icons.play_circle_outline),
              title: 'Try it',
              subtitle: s.liftAlertTiming == LiftAlertTiming.both
                  ? 'Both, a few seconds apart, as they come on the lift'
                  : 'As it comes on the lift',
              chevron: false,
              onTap: _trying ? null : _try,
            ),
        ],
      ),
    );
  }
}

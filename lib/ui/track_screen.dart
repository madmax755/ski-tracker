import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/motion_classifier.dart';
import '../services/app.dart';
import '../services/permissions.dart';
import '../services/recorder.dart';
import '../services/tracking_service.dart';
import 'setup_screen.dart';
import 'theme.dart';
import 'widgets.dart';

/// Main screen: start/stop, live speed and state, today's numbers.
class TrackScreen extends StatefulWidget {
  const TrackScreen({super.key});

  @override
  State<TrackScreen> createState() => _TrackScreenState();
}

class _TrackScreenState extends State<TrackScreen> with WidgetsBindingObserver {
  ReliabilityStatus? _status;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshStatus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final t = App.instance.tracking;
      if (t.resumedAfterRestart && mounted) {
        showSnack(context, 'Recording resumed after the app was restarted');
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshStatus();
  }

  Future<void> _refreshStatus() async {
    final s = await Permissions.check();
    if (mounted) setState(() => _status = s);
  }

  Future<void> _openSetup() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SetupScreen()));
    await _refreshStatus();
  }

  Future<void> _start() async {
    if (_busy) return;
    setState(() => _busy = true);
    final app = App.instance;
    try {
      // Android 13+: without this the "recording" notification is hidden.
      await Permissions.askNotificationsOnce();
      final failure = await app.tracking.start();
      if (!mounted) return;
      switch (failure) {
        case null:
          break;
        case StartFailure.locationServiceOff:
          showSnack(context, 'Location is switched off. Turn it on to record.');
          await Permissions.openLocationSettings();
        case StartFailure.permissionDenied:
          showSnack(context, 'Location permission is needed to record your day.');
        case StartFailure.permissionDeniedForever:
          showSnack(context, 'Location permission is blocked. Allow it in the app settings.');
          await Permissions.openAppSettings();
        case StartFailure.serviceFailed:
          showSnack(context, app.tracking.gpsProblem ?? 'Could not start recording.');
      }
      await _refreshStatus();
      // First recording: walk through the background-reliability checklist once.
      if (failure == null && mounted && !app.settings.setupSeen && !(_status?.allGood ?? true)) {
        await app.settings.setSetupSeen();
        if (mounted) await _openSetup();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    if (_busy) return;
    final ok = await confirm(context,
        title: 'Stop recording?', message: 'Your day so far is saved. You can start again later today.', action: 'Stop', destructive: true);
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await App.instance.tracking.stop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tracking = App.instance.tracking;
    return ListenableBuilder(
      listenable: tracking,
      builder: (context, _) {
        final recording = tracking.isRecording;
        final stats = tracking.todayAnalysis.stats;
        final activity = tracking.activity;
        final status = _status;
        return SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 20),
            children: [
              if (status != null && !status.allGood) _warningBanner(status),
              if (tracking.gpsProblem != null) _banner(Icons.gps_off, tracking.gpsProblem!, AppColors.stop),
              _liveCard(tracking, recording, activity),
              const SizedBox(height: 16),
              _RecordButton(recording: recording, onPressed: _busy ? null : (recording ? _stop : _start)),
              const SizedBox(height: 20),
              const _SectionHeader('TODAY'),
              StatGrid(tiles: [
                StatTile(label: 'Runs', value: '${stats.runCount}', icon: Icons.downhill_skiing, color: AppColors.skiing),
                StatTile(label: 'Top speed', value: formatKmh(stats.topSpeed), unit: 'km/h', icon: Icons.speed),
                StatTile(label: 'Vertical', value: formatMetres(stats.verticalDescentM), unit: 'm', icon: Icons.south_east),
                StatTile(label: 'Ski distance', value: formatKm(stats.skiDistanceM), unit: 'km', icon: Icons.straighten),
                StatTile(label: 'Lifts', value: '${stats.liftCount}', icon: Icons.cable, color: AppColors.lift),
                StatTile(label: 'Max altitude', value: stats.isEmpty ? '–' : formatMetres(stats.maxAltitudeM), unit: 'm', icon: Icons.terrain),
                StatTile(label: 'Skiing', value: formatDuration(stats.skiMs), icon: Icons.timer_outlined, color: AppColors.skiing),
                StatTile(label: 'On lifts', value: formatDuration(stats.liftMs), icon: Icons.timer_outlined, color: AppColors.lift),
                StatTile(label: 'Idle', value: formatDuration(stats.idleMs), icon: Icons.timer_outlined),
                StatTile(label: 'Lift vertical', value: formatMetres(stats.liftVerticalM), unit: 'm', icon: Icons.north_east),
              ]),
            ],
          ),
        );
      },
    );
  }

  Widget _liveCard(TrackingService tracking, bool recording, Activity activity) {
    final color = recording ? activityColor(activity) : AppColors.idle;
    final acc = tracking.lastFixAccuracy;
    final fixAt = tracking.lastFixAt;
    String gps;
    Color gpsColor = AppColors.textDim;
    if (!recording) {
      gps = 'Not recording';
    } else if (fixAt == null) {
      gps = 'Waiting for GPS…';
      gpsColor = AppColors.warning;
    } else if (acc != null && acc > Recorder.maxAccuracyM) {
      gps = 'Weak GPS (±${acc.round()} m) – not logging';
      gpsColor = AppColors.warning;
    } else {
      final alt = tracking.lastFix?.alt;
      gps = 'GPS ±${acc?.round() ?? '?'} m${alt != null ? ' · ${formatMetres(alt)} m' : ''}';
    }
    final waiting = gpsColor == AppColors.warning;
    final gpsIcon = recording && !waiting ? Icons.gps_fixed : Icons.gps_not_fixed;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.surfaceHigh, AppColors.surface],
        ),
        border: Border.all(color: recording ? color.withValues(alpha: 0.7) : AppColors.hairline, width: 1.5),
        boxShadow: [if (recording) BoxShadow(color: color.withValues(alpha: 0.22), blurRadius: 28, spreadRadius: 1)],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(21),
        child: Stack(
          children: [
            // Glass-panel inner highlight along the top edge.
            const Positioned(
              left: 24,
              right: 24,
              top: 0,
              height: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: LinearGradient(colors: [Colors.transparent, AppColors.highlight, Colors.transparent])),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: _statusChip(
                          recording ? activityLabel(activity) : 'READY',
                          recording ? activityIcon(activity) : Icons.radio_button_unchecked,
                          color,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text('SPEED', style: _monoLabel),
                    ],
                  ),
                  const SizedBox(height: 4),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          formatKmh(tracking.currentSpeed),
                          style: const TextStyle(
                            fontSize: 112,
                            height: 1.08,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -3,
                            color: AppColors.text,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'km/h',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            fontFamily: monoFamily,
                            fontFamilyFallback: monoFallback,
                            color: AppColors.textDim,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Divider(height: 1, thickness: 1, color: AppColors.hairline),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(gpsIcon, size: 18, color: waiting ? AppColors.warning : AppColors.textDim),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          gps,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            fontFamily: monoFamily,
                            fontFamilyFallback: monoFallback,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: gpsColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static const _monoLabel = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w700,
    letterSpacing: 2,
    fontFamily: monoFamily,
    fontFamilyFallback: monoFallback,
    color: AppColors.textDim,
  );

  /// Activity badge: READY / SKIING / ON A LIFT / IDLE.
  Widget _statusChip(String label, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 14, 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.8), width: 1.2),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: 2, color: color),
            ),
          ],
        ),
      ),
    );
  }

  Widget _warningBanner(ReliabilityStatus s) {
    final String text;
    if (!s.locationServiceOn) {
      text = 'Location is switched off';
    } else if (!s.locationGranted) {
      text = 'Location permission needed';
    } else if (!s.batteryUnrestricted) {
      text = Platform.isAndroid
          ? 'Battery optimisation may stop recording when the screen is off. Tap to fix.'
          : 'Background setup incomplete. Tap to fix.';
    } else if (!s.preciseLocation) {
      text = 'Precise location is off. Tap to fix.';
    } else {
      text = 'Notifications are off: the recording notification is hidden. Tap to fix.';
    }
    return GestureDetector(onTap: _openSetup, child: _banner(Icons.warning_amber_rounded, text, AppColors.warning));
  }

  Widget _banner(IconData icon, String text, Color color) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      constraints: const BoxConstraints(minHeight: 60),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.9), width: 1.2),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 26),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text),
            ),
          ),
          const Icon(Icons.chevron_right, color: AppColors.textDim),
        ],
      ),
    );
  }
}

/// "TODAY" style section label followed by a hairline rule.
class _SectionHeader extends StatelessWidget {
  final String text;
  const _SectionHeader(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 10),
      child: Row(
        children: [
          Container(width: 3, height: 14, color: AppColors.accent),
          const SizedBox(width: 8),
          Text(
            text,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, letterSpacing: 2.4, color: AppColors.text),
          ),
          const SizedBox(width: 12),
          const Expanded(child: Divider(height: 1, thickness: 1, color: AppColors.hairline)),
        ],
      ),
    );
  }
}

/// Big glove-friendly START / STOP button. While recording it pulses a soft
/// red glow ring; the animation only ticks while recording.
class _RecordButton extends StatefulWidget {
  final bool recording;
  final VoidCallback? onPressed;
  const _RecordButton({required this.recording, required this.onPressed});

  @override
  State<_RecordButton> createState() => _RecordButtonState();
}

class _RecordButtonState extends State<_RecordButton> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_RecordButton old) {
    super.didUpdateWidget(old);
    if (old.recording != widget.recording) _sync();
  }

  void _sync() {
    if (widget.recording) {
      _pulse.repeat(reverse: true);
    } else {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final recording = widget.recording;
    final color = recording ? AppColors.stop : AppColors.start;
    final button = SizedBox(
      height: 96,
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: color,
          foregroundColor: recording ? Colors.white : Colors.black,
          disabledBackgroundColor: color.withValues(alpha: 0.45),
          disabledForegroundColor: (recording ? Colors.white : Colors.black).withValues(alpha: 0.7),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          elevation: 0,
        ),
        onPressed: widget.onPressed,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(recording ? Icons.stop_rounded : Icons.play_arrow_rounded, size: 52),
              const SizedBox(width: 8),
              Text(recording ? 'STOP' : 'START', style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w900, letterSpacing: 4)),
            ],
          ),
        ),
      ),
    );
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, child) {
        final t = Curves.easeInOut.transform(_pulse.value);
        return Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: recording ? color.withValues(alpha: 0.35 + 0.55 * t) : color.withValues(alpha: 0.35), width: 2),
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: recording ? 0.18 + 0.32 * t : 0.14),
                blurRadius: recording ? 14 + 18 * t : 18,
                spreadRadius: recording ? 1 + 3 * t : 0,
              ),
            ],
          ),
          child: child,
        );
      },
      child: button,
    );
  }
}

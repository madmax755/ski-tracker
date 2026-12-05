import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/motion_classifier.dart';
import '../services/app.dart';
import '../services/permissions.dart';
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
              if (tracking.dbErrors > 0)
                _banner(Icons.error_outline, 'Storage problem: ${tracking.dbErrors} points could not be saved', AppColors.stop),
              _liveCard(tracking, recording, activity),
              const SizedBox(height: 12),
              _startStopButton(recording),
              const SizedBox(height: 16),
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 8),
                child: Text('TODAY',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: AppColors.textDim)),
              ),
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
    } else if (acc != null && acc > TrackingService.maxAccuracyM) {
      gps = 'Weak GPS (±${acc.round()} m) – not logging';
      gpsColor = AppColors.warning;
    } else {
      final alt = tracking.lastFix?.alt;
      gps = 'GPS ±${acc?.round() ?? '?'} m${alt != null ? ' · ${formatMetres(alt)} m' : ''}';
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: color, width: 3),
      ),
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(recording ? activityIcon(activity) : Icons.stop_circle_outlined, color: color, size: 34),
                const SizedBox(width: 10),
                Text(
                  recording ? activityLabel(activity) : 'READY',
                  style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, letterSpacing: 1.5, color: color),
                ),
              ],
            ),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  formatKmh(tracking.currentSpeed),
                  style: const TextStyle(
                    fontSize: 104,
                    height: 1.1,
                    fontWeight: FontWeight.w900,
                    color: AppColors.text,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 8),
                const Text('km/h', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: AppColors.textDim)),
              ],
            ),
          ),
          Text(gps, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: gpsColor)),
        ],
      ),
    );
  }

  Widget _startStopButton(bool recording) {
    final color = recording ? AppColors.stop : AppColors.start;
    return SizedBox(
      height: 92,
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: color,
          foregroundColor: recording ? Colors.white : Colors.black,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        ),
        onPressed: _busy ? null : (recording ? _stop : _start),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(recording ? Icons.stop_rounded : Icons.play_arrow_rounded, size: 52),
              const SizedBox(width: 8),
              Text(recording ? 'STOP' : 'START',
                  style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w900, letterSpacing: 2)),
            ],
          ),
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
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color, width: 1.5),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 26),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text))),
          const Icon(Icons.chevron_right, color: AppColors.textDim),
        ],
      ),
    );
  }
}

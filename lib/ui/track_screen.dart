import 'dart:io' show Platform;

import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../core/day_profile.dart';
import '../core/format.dart';
import '../core/geo.dart';
import '../core/motion_classifier.dart';
import '../core/pistes.dart';
import '../core/weather.dart';
import '../data/database.dart';
import '../services/app.dart';
import '../services/permissions.dart';
import '../services/recorder.dart';
import '../services/tracking_service.dart';
import 'app_scope.dart';
import 'conditions_card.dart';
import 'day_screen.dart';
import 'map/directions.dart';
import 'map/map_style.dart';
import 'map/route_strips.dart';
import 'setup/checklist.dart';
import 'setup_screen.dart';
import 'share/recap_sheet.dart';
import 'theme.dart';
import 'track/lift_progress_view.dart';
import 'track/now_card.dart';
import 'track/ready_panel.dart';
import 'track/today_panel.dart';
import 'widgets.dart';

export 'track/now_card.dart' show NowKind, NowState, RunHeadline;

/// Main screen. Before recording: a calm "ready" panel that says whether
/// everything is set, and START. While recording: live speed and state, the
/// current run or lift, then today's numbers in order of importance, with
/// STOP (press and hold) docked at the bottom.
class TrackScreen extends StatefulWidget {
  /// Directions being followed, if any: their next step shows here.
  final DirectionsController? directions;

  /// Shows the map (a guided way, or the way home).
  final VoidCallback? onOpenMap;
  const TrackScreen({super.key, this.directions, this.onOpenMap});

  @override
  State<TrackScreen> createState() => _TrackScreenState();
}

/// The last thing the skier was doing that was not standing still.
enum _Leg { none, lift, run }

class _TrackScreenState extends State<TrackScreen> with WidgetsBindingObserver, AppState<TrackScreen> {
  ReliabilityStatus? _status;
  DeviceIdentity? _device;
  bool _busy = false;

  /// The most recent earlier day with data: shown before recording when
  /// there is nothing from today yet.
  DayRow? _lastDay;

  // For the haptic on lift/run transitions.
  bool _wasRecording = false;
  _Leg _leg = _Leg.none;
  bool _foreground = true;
  DateTime _quietUntil = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    app.tracking.addListener(_onTracking);
    _onTracking();
    _refreshStatus();
    _loadLastDay();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final t = app.tracking;
      if (t.resumedAfterRestart && mounted) {
        showSnack(context, 'Recording resumed after the app was restarted');
      }
    });
  }

  @override
  void dispose() {
    app.tracking.removeListener(_onTracking);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      // Whatever happened while the phone was in the pocket is caught up in
      // one go now: that is not a transition worth a buzz.
      _quietUntil = DateTime.now().add(const Duration(seconds: 6));
      _refreshStatus();
    }
  }

  /// A double beat when a lift is boarded or a run begins, so the change is
  /// felt without looking. Standing still in between does not count.
  void _onTracking() {
    final t = app.tracking;
    if (!t.isRecording) {
      // Ended (here or from the notification): history has a new day.
      if (_wasRecording) _loadLastDay();
      _wasRecording = false;
      _leg = _Leg.none;
      return;
    }
    final leg = switch (t.activity) {
      Activity.lift => _Leg.lift,
      Activity.skiing => _Leg.run,
      Activity.idle => _leg,
    };
    final changed = leg != _leg;
    _leg = leg;
    if (!_wasRecording) {
      // Just started, or joined a recording in progress: only a baseline.
      _wasRecording = true;
      return;
    }
    if (changed && _foreground && mounted && DateTime.now().isAfter(_quietUntil)) Haptics.transition();
  }

  Future<void> _refreshStatus() async {
    final s = await Permissions.check();
    final d = await Permissions.device();
    if (mounted) {
      setState(() {
        _status = s;
        _device = d;
      });
    }
  }

  /// The background checklist for this phone as it stands: the same list the
  /// checklist screen and the Settings row are built from, so the three
  /// cannot disagree. Null while the phone is still being asked.
  RecordingChecklist? get _checklist {
    final status = _status, device = _device;
    if (status == null || device == null) return null;
    return RecordingChecklist.build(status: status, device: device, confirmed: app.settings.setupConfirmed);
  }

  Future<void> _loadLastDay() async {
    try {
      final today = dayKey(DateTime.now());
      final days = await app.db.listDays(); // newest first
      DayRow? last;
      for (final d in days) {
        if (d.day < today && d.stats != null && d.stats!.runCount > 0) {
          last = d;
          break;
        }
      }
      if (mounted) setState(() => _lastDay = last);
    } catch (_) {
      // No history to show: the first-run hint stays.
    }
  }

  Future<void> _openDay(int day) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DayScreen(day: day)));
    if (mounted) await _loadLastDay();
  }

  Future<void> _openSetup() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SetupScreen()));
    await _refreshStatus();
  }

  Future<void> _start() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      // What location is for is said before the system asks for it.
      if (await Permissions.locationNotYetAsked() && !await Permissions.mayAskForLocation()) return;
      // Android 13+: without this the "recording" notification is hidden.
      await Permissions.askNotificationsOnce();
      // iOS: the warnings near the top of a lift are notifications, which it
      // asks about once. Answered before recording starts, so its question
      // and the one about location do not come on top of each other.
      if (Platform.isIOS && app.settings.liftAlerts) await app.liftNotifier.ask();
      final failure = await app.tracking.start();
      if (!mounted) return;
      switch (failure) {
        case null:
          Haptics.confirm();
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
      // First recording by someone who has not been through the checklist
      // (the introduction shows it; an older install or a skipped
      // introduction has not): open it once, and only when something on it
      // is still open. After that the warning on this screen is enough.
      final summary = _checklist?.summary;
      if (failure == null && mounted && !app.settings.setupSeen && summary != null && !summary.complete) {
        await app.settings.setSetupSeen();
        if (mounted) await _openSetup();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The hold on STOP completed: that was the confirmation.
  Future<void> _stop() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final tracking = app.tracking;
      await tracking.stop();
      if (!mounted) return;
      // The end of a day with runs in it: offer its picture, once, where the
      // confirmation goes anyway. It leaves by itself.
      final day = tracking.today;
      final runs = tracking.todayAnalysis.stats.runCount;
      if (runs == 0) {
        showSnack(context, 'Recording stopped. Your day is saved in History.');
      } else {
        showSnack(context, 'Your day is saved. Share the recap?', action: 'Share', onAction: () => _shareDay(day));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareDay(int day) async {
    final a = await app.tracking.analyseDay(day);
    if (!mounted || a.isEmpty) return;
    await showDayRecapSheet(context, day: day, profile: DayProfile.of(a.sessions), stats: a.stats);
  }

  /// STOP through a screen reader or keyboard, where holding is not possible.
  Future<void> _stopWithConfirm() async {
    if (_busy) return;
    final ok = await confirm(context,
        title: 'Stop recording?',
        message: 'Your day so far is saved. You can start again later today.',
        action: 'Stop',
        destructive: true);
    if (ok && mounted) await _stop();
  }

  final _liftProgress = LiftProgressTracker();

  /// No fixes for a while, yet the newest ones were on a mapped lift well
  /// short of its top: the cabin stands (a mid-station, a stoppage) and the
  /// rider is still on the lift. Not for ever: after [_heldLimit] it is a stop.
  static const Duration _heldLimit = Duration(minutes: 10);
  bool _heldOnLift(TrackingService tracking, List<TrackAnalysis> sessions, PisteIndex? index) {
    final live = tracking.live;
    final at = tracking.lastFixAt;
    if (live.points.isEmpty || live.segments.isEmpty || at == null) return false;
    if (DateTime.now().difference(at) > _heldLimit) return false;
    final seg = live.segments.last;
    if (seg.type != SegmentType.lift || live.points.last.t - seg.endTime > live.config.liftTrailMs) return false;
    final p = _liftProgress.of(live, seg, sessions, index);
    return p != null && p.remainingM > 120;
  }

  // One key, so the card keeps its state as it moves when recording starts.
  final _conditionsKey = GlobalKey();

  Widget _conditions(App app, {required bool brief}) => ConditionsCard(
        key: _conditionsKey,
        service: app.weather,
        place: WeatherPlace.threeValleys,
        placeName: 'Les 3 Vallées',
        brief: brief,
      );

  /// The forecast is for the Three Valleys only so far. It is shown there, and
  /// to someone whose whereabouts are not known yet (the card names the
  /// place); a skier known to be elsewhere gets no card rather than another
  /// mountain's weather.
  bool _showConditions(App app) {
    if (!app.weather.enabled) return false;
    final fix = app.tracking.lastFix;
    final at = fix != null ? LatLng(fix.lat, fix.lon) : MapPrefs.instance.lastFix;
    if (at == null) return true;
    const home = WeatherPlace.threeValleys;
    return haversine(at.latitude, at.longitude, home.lat, home.lon) <= 40000;
  }

  @override
  Widget build(BuildContext context) {
    final tracking = app.tracking;
    return ListenableBuilder(
      listenable: Listenable.merge([tracking, app.friends, app.settings, ?widget.directions]),
      builder: (context, _) {
        final recording = tracking.isRecording;
        final dir = widget.directions;
        final openMap = widget.onOpenMap ?? () {};
        final directions = <Widget>[
          if (dir != null && GuidanceStrip.shows(dir)) GuidanceStrip(controller: dir, onTap: openMap),
          if (dir != null && !dir.guiding && dir.resumeOffer != null) ResumeDirections(controller: dir, onResumed: openMap),
          if (dir != null && recording && HomeLeaveByBanner.shows(dir))
            HomeLeaveByBanner(
              controller: dir,
              onTap: () {
                if (!(dir.guiding && dir.destination?.kind == DestinationKind.home)) dir.directionsHome();
                openMap();
              },
            ),
        ];
        final day = tracking.todayAnalysis;
        var activity = tracking.activity;
        // A cabin standing in a mid-station sends no fixes, which reads as
        // stopped: part-way up a mapped line, it is still the lift.
        final held = recording && activity == Activity.idle && _heldOnLift(tracking, day.sessions, app.pistes.index);
        if (held) activity = Activity.lift;
        final checklist = _checklist;
        final readiness = Readiness.of(checklist, _sharingNote(app));
        final toFix = [
          if (checklist != null)
            for (final c in checklist.checks)
              if (c.state == CheckState.needsAction && !c.optional) c,
        ];
        final now = NowState.from(tracking.live, activity, DateTime.now().millisecondsSinceEpoch);
        final lastRun = recording ? lastRunOf(tracking.live, now) : null;
        // Standing after a run: the full card below is that run; no second,
        // smaller one above it.
        final showNow = !(now.kind == NowKind.waiting && day.stats.isEmpty) &&
            !(now.kind == NowKind.lastRun && lastRun != null);
        // A short screen (a small phone, or a large text size on any phone):
        // say less, so that the state, the forecast and the last day are
        // all in sight above START without scrolling.
        final short = MediaQuery.sizeOf(context).height / ReadoutScale.of(context) < 700;
        final showConditions = _showConditions(app);
        // The dock floats over the end of the list; leave room for it.
        final dockHeight = recording ? _Dock.stopHeight : _Dock.startHeight;
        return SafeArea(
          child: Stack(
            children: [
              ListView(
                padding: EdgeInsets.fromLTRB(Space.gutter, Space.sm, Space.gutter, dockHeight + Space.sm),
                children: [
                  for (final w in directions) ...[w, const SizedBox(height: Space.sm + 2)],
                  if (tracking.gpsProblem != null) ...[
                    InlineBanner(tone: BannerTone.error, icon: Icons.gps_off, title: tracking.gpsProblem!),
                    const SizedBox(height: Space.sm + 2),
                  ],
                  // All in order and not the first day ever: nothing to say,
                  // so nothing is said. What is shared with friends still is.
                  if (!recording && readiness.clear && !(day.stats.isEmpty && _lastDay == null))
                    for (final c in readiness.checks)
                      if (c.level == CheckLevel.note)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: Space.xs),
                          child: CheckRow(check: c, onTap: null),
                        )
                      else
                        const SizedBox.shrink()
                  else
                  GlassPanel(
                    tint: recording
                        ? (_findingGps(tracking) ? AppColors.warning : activityColor(activity))
                        : (readiness.blocked || readiness.warned ? AppColors.warning : null),
                    glow: recording,
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                    child: SwapFade(
                      duration: Motion.slow,
                      child: recording
                          ? _LiveReadout(key: const ValueKey('live'), tracking: tracking, activity: activity, short: short)
                          : ReadyPanel(
                              key: const ValueKey('ready'),
                              readiness: readiness,
                              today: day.stats,
                              compact: short,
                              onFix: _openSetup,
                            ),
                    ),
                  ),
                  // While recording, a setup problem can silently end the day:
                  // keep it in sight, but under the speed, which is what a
                  // glance is for. Before recording it is part of the panel.
                  if (recording && toFix.isNotEmpty) ...[
                    const SizedBox(height: Space.sm + 2),
                    InlineBanner(
                      tone: BannerTone.warning,
                      title: toFix.length == 1 ? toFix.first.title : checklist!.summary.label,
                      message: 'Recording may stop in your pocket.',
                      onTap: _openSetup,
                      actionLabel: 'Fix',
                    ),
                  ],
                  if (recording && showNow) ...[
                    const SizedBox(height: Space.sm + 2),
                    NowCard(
                      now: now,
                      today: day.stats,
                      progress: now.kind == NowKind.lift
                          ? _liftProgress.of(tracking.live, now.segment!, day.sessions, app.pistes.index)
                          : null,
                      // Fixes come every second or so: the bar runs on from
                      // the newest by the time since it came in.
                      held: held,
                      nowMs: tracking.live.points.isEmpty
                          ? 0
                          : held
                              ? tracking.live.points.last.t
                          : tracking.live.points.last.t +
                              DateTime.now().difference(tracking.lastFixAt ?? DateTime.now()).inMilliseconds,
                    ),
                  ],
                  // On the lift (or stopped after it): the run just skied, in
                  // full, while it is still fresh.
                  if (lastRun case final run?) ...[
                    const SizedBox(height: Space.sm + 2),
                    LastRunCard(analysis: tracking.live, run: run, number: day.stats.runCount, today: day.runs),
                  ],
                  // Before the first lift the forecast is what you want to
                  // know; once skiing it gives way to the day's numbers.
                  if (!recording && showConditions) ...[
                    const SizedBox(height: Space.sm + 2),
                    _conditions(app, brief: true),
                  ],
                  const SizedBox(height: Space.lg + 2),
                  if (!recording && day.stats.isEmpty && _lastDay != null)
                    LastDayPanel(day: _lastDay!, onOpen: () => _openDay(_lastDay!.day))
                  else
                    TodayPanel(day: day, recording: recording, onOpen: () => _openDay(tracking.today)),
                  if (recording && showConditions) ...[
                    const SizedBox(height: Space.sm),
                    _conditions(app, brief: true),
                  ],
                ],
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _Dock(
                  recording: recording,
                  busy: _busy,
                  onStart: _start,
                  onStop: _stop,
                  onStopAccessible: _stopWithConfirm,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String? _sharingNote(App app) {
    final creds = app.friends.engine.credentials;
    if (creds == null) return null;
    final group = app.friends.engine.groupName ?? creds.groupName;
    return app.settings.sharingEnabled ? 'Position shared with $group while recording' : 'Position sharing is paused';
  }
}

// ---------------------------------------------------------------------------
// Live (recording)
// ---------------------------------------------------------------------------

/// No position yet in this recording. (Standing still produces no fixes
/// either, so after reopening the app there may be none to show for a while:
/// that is not "finding GPS" when the recording already has points.)
bool _findingGps(TrackingService t) => t.lastFixAt == null && t.live.points.isEmpty;

class _LiveReadout extends StatelessWidget {
  final TrackingService tracking;
  final Activity activity;

  /// A short screen: a smaller speed, so the card under it is in sight.
  final bool short;
  const _LiveReadout({super.key, required this.tracking, required this.activity, this.short = false});

  /// The speed's size: the one number of the screen, except on a lift, where
  /// how long to the top matters more than how fast it climbs.
  double get _heroSize => switch ((activity == Activity.lift, short)) {
        (false, false) => AppType.readoutHero.fontSize!,
        (false, true) => 88,
        (true, false) => 72,
        (true, true) => 64,
      };

  @override
  Widget build(BuildContext context) {
    final acc = tracking.lastFixAccuracy;
    final fixAt = tracking.lastFixAt;
    final finding = _findingGps(tracking);
    final live = tracking.live;
    final alt = tracking.altitude;
    final String gps;
    final bool gpsOk;
    if (finding) {
      // The pill says it is looking: say what to expect instead.
      gps = 'Usually under a minute';
      gpsOk = false;
    } else if (fixAt == null) {
      // Joined a recording in progress and nothing has moved since.
      gps = 'GPS on · last fix ${DateFormat('HH:mm').format(DateTime.fromMillisecondsSinceEpoch(live.points.last.t))}';
      gpsOk = true;
    } else if (acc != null && acc > Recorder.maxAccuracyM) {
      gps = 'Weak GPS ±${acc.round()} m · paused';
      gpsOk = false;
    } else {
      gps = 'GPS ±${acc?.round() ?? '?'} m';
      gpsOk = true;
    }
    final speed = tracking.currentSpeed;
    final hero = AppType.readoutHero.copyWith(fontSize: _heroSize, letterSpacing: _heroSize * -3 / 112);
    final elapsed = live.stats.isEmpty ? null : live.stats.lastTime - live.stats.firstTime;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: finding
                    ? const Pill(label: 'FINDING GPS', icon: Icons.gps_not_fixed, color: AppColors.warning, size: PillSize.large)
                    : ActivityBadge(activity),
              ),
            ),
            const SizedBox(width: Space.sm),
            Semantics(
              label: elapsed == null ? 'Recording' : 'Recording for ${formatDuration(elapsed)}',
              excludeSemantics: true,
              child: ReadoutScale(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const StatusDot(color: AppColors.stop, pulse: true),
                    const SizedBox(width: Space.sm),
                    Text(elapsed == null ? 'REC' : 'REC ${formatDuration(elapsed)}',
                        style: AppType.monoLabel.copyWith(letterSpacing: 1.5, color: AppColors.text)),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: Space.xs),
        Semantics(
          label: finding ? 'Speed unknown, waiting for GPS' : 'Speed ${formatSpeed(speed)} $speedUnitSpoken',
          excludeSemantics: true,
          // Already as large as the panel allows: does not follow text scale.
          // Eased when it shrinks for a lift.
          child: MediaQuery.withNoTextScaling(
            child: EaseSize(
              alignment: Alignment.center,
              child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  if (finding)
                    // One dash, "no value": a dashed-out number at this size
                    // reads as broken glyphs.
                    Text('—', style: hero.copyWith(color: AppColors.textFaint))
                  else
                    AnimatedNumber(
                      value: speed,
                      format: formatSpeed,
                      style: hero.copyWith(color: gpsOk ? AppColors.text : AppColors.textFaint),
                    ),
                  const SizedBox(width: Space.sm),
                  Text(speedUnit, style: AppType.unit.copyWith(fontSize: _heroSize >= 88 ? 24 : 20, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        const Hairline(),
        const SizedBox(height: 10),
        ReadoutScale(
          child: Row(
            children: [
              Icon(gpsOk ? Icons.gps_fixed : Icons.gps_not_fixed, size: 18, color: gpsOk ? AppColors.textDim : AppColors.warning),
              const SizedBox(width: Space.sm),
              Expanded(
                child: Text(gps,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.mono.copyWith(color: gpsOk ? AppColors.textDim : AppColors.warning)),
              ),
              if (alt != null) ...[
                const SizedBox(width: Space.sm),
                const Icon(Icons.terrain, size: 18, color: AppColors.textDim),
                const SizedBox(width: 6),
                Semantics(
                  label: 'Altitude ${formatMetres(alt)} metres',
                  excludeSemantics: true,
                  child: AnimatedNumber(
                    value: alt,
                    format: (v) => '${formatMetres(v)} m',
                    style: AppType.mono.copyWith(color: AppColors.text),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Dock: START / STOP
// ---------------------------------------------------------------------------

/// The record control, fixed at the bottom where a thumb reaches it. START is
/// one tap. STOP must be held: a glove brushing the screen cannot end the day.
class _Dock extends StatelessWidget {
  final bool recording;
  final bool busy;
  final VoidCallback onStart;
  final VoidCallback onStop;
  final VoidCallback onStopAccessible;

  const _Dock({
    required this.recording,
    required this.busy,
    required this.onStart,
    required this.onStop,
    required this.onStopAccessible,
  });

  /// Taller than a line of text, so what goes under the dock dissolves
  /// rather than being sliced through the middle of a line.
  static const double _fade = 40;
  static const double _bottom = 12;
  static const double _ring = 12; // GlowRing: 2 border + 4 gap, both sides

  /// A gloved thumb's height: STOP is used once a day and need not shout.
  static const double _stop = Sizes.glove;

  static const double startHeight = _fade + Sizes.hero + _ring + _bottom;
  static const double stopHeight = _fade + _stop + _bottom;

  @override
  Widget build(BuildContext context) {
    final f = _fade / (recording ? stopHeight : startHeight);
    return DecoratedBox(
      // The list fades out under the dock instead of being cut off.
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: const [Color(0x00000000), Color(0xB3000000), AppColors.background, AppColors.background],
          stops: [0, f * 0.55, f, 1],
        ),
      ),
      child: Padding(
        // START's ring sits in the margin; STOP lines up with the cards.
        padding: EdgeInsets.fromLTRB(recording ? Space.gutter : Space.gutter - 4, _fade,
            recording ? Space.gutter : Space.gutter - 4, _bottom),
        child: SwapFade(
          alignment: Alignment.bottomCenter,
          child: recording
              // No ring or glow: REC in the panel already says it is live.
              ? HoldButton(
                  key: const ValueKey('stop'),
                  label: 'STOP',
                  hint: 'PRESS AND HOLD',
                  icon: Icons.stop_rounded,
                  height: _stop,
                  semanticLabel: 'Stop recording',
                  onConfirmed: busy ? null : onStop,
                  onAccessibleActivate: onStopAccessible,
                )
              : GlowRing(
                  key: const ValueKey('start'),
                  color: AppColors.start,
                  radius: 28,
                  child: PrimaryButton(
                    label: 'START',
                    icon: Icons.play_arrow_rounded,
                    size: ButtonSize.hero,
                    color: AppColors.start,
                    semanticLabel: 'Start recording',
                    onPressed: busy ? null : onStart,
                  ),
                ),
        ),
      ),
    );
  }
}

import 'dart:io' show Platform;

import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../core/pistes.dart';
import '../core/day_profile.dart';
import '../core/format.dart';
import '../core/geo.dart';
import '../core/lift_progress.dart';
import '../core/motion_classifier.dart';
import '../core/weather.dart';
import '../data/database.dart';
import '../services/app.dart';
import '../services/permissions.dart';
import '../services/recorder.dart';
import '../services/tracking_service.dart';
import 'conditions_card.dart';
import 'map/directions.dart';
import 'map/map_style.dart';
import 'map/route_strips.dart';
import 'day/segment_cards.dart';
import 'day_screen.dart';
import 'setup/checklist.dart';
import 'setup_screen.dart';
import 'share/recap_sheet.dart';
import 'theme.dart';
import 'track/lift_progress_view.dart';
import 'track/run_vs_today.dart';
import 'track/today_chart.dart';
import 'widgets.dart';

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

class _TrackScreenState extends State<TrackScreen> with WidgetsBindingObserver {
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
    App.instance.tracking.addListener(_onTracking);
    _onTracking();
    _refreshStatus();
    _loadLastDay();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final t = App.instance.tracking;
      if (t.resumedAfterRestart && mounted) {
        showSnack(context, 'Recording resumed after the app was restarted');
      }
    });
  }

  @override
  void dispose() {
    App.instance.tracking.removeListener(_onTracking);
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
    final t = App.instance.tracking;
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
    return RecordingChecklist.build(status: status, device: device, confirmed: App.instance.settings.setupConfirmed);
  }

  Future<void> _loadLastDay() async {
    try {
      final today = dayKey(DateTime.now());
      final days = await App.instance.db.listDays(); // newest first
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
    final app = App.instance;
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
      final tracking = App.instance.tracking;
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
    final a = await App.instance.tracking.analyseDay(day);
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
    final app = App.instance;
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
        final readiness = _Readiness.of(checklist, _sharingNote(app));
        final toFix = [
          if (checklist != null)
            for (final c in checklist.checks)
              if (c.state == CheckState.needsAction && !c.optional) c,
        ];
        final now = NowState.from(tracking.live, activity, DateTime.now().millisecondsSinceEpoch);
        final lastRun = recording ? _lastRunOf(tracking.live, now) : null;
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
                      if (c.level == _Level.note)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: Space.xs),
                          child: _CheckRow(check: c, onTap: null),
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
                          : _ReadyPanel(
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
                    _NowCard(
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
                    _LastRunCard(analysis: tracking.live, run: run, number: day.stats.runCount, today: day.runs),
                  ],
                  // Before the first lift the forecast is what you want to
                  // know; once skiing it gives way to the day's numbers.
                  if (!recording && showConditions) ...[
                    const SizedBox(height: Space.sm + 2),
                    _conditions(app, brief: true),
                  ],
                  const SizedBox(height: Space.lg + 2),
                  if (!recording && day.stats.isEmpty && _lastDay != null)
                    _LastDay(day: _lastDay!, onOpen: () => _openDay(_lastDay!.day))
                  else
                    _Today(day: day, recording: recording, onOpen: () => _openDay(tracking.today)),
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
// Ready (not recording)
// ---------------------------------------------------------------------------

enum _Level { ok, note, warn, block }

class _Check {
  final _Level level;
  final String text;
  final bool fixable;
  const _Check(this.level, this.text, {this.fixable = false});
}

/// What the ready panel says: is everything set for a day in the pocket?
/// A reading of the background checklist ([RecordingChecklist]), in its
/// words: open items are listed by the titles they have there.
class _Readiness {
  final List<_Check> checks;

  /// The checklist's count of what is left; null while still asking.
  final ChecklistSummary? summary;
  const _Readiness(this.checks, this.summary);

  /// Still asking the system.
  bool get pending => summary == null;

  /// Recording cannot work at all until this is fixed.
  bool get blocked => checks.any((c) => c.level == _Level.block);

  /// Something the app can see is wrong.
  bool get warned => (summary?.toFix ?? 0) > 0;

  /// Nothing is wrong and nothing is asked of the user.
  bool get clear =>
      !pending && !blocked && !warned && checks.every((c) => c.level == _Level.ok || (c.level == _Level.note && !c.fixable));

  static _Readiness of(RecordingChecklist? list, String? sharing) {
    final share = [if (sharing != null) _Check(_Level.note, sharing)];
    if (list == null) {
      return _Readiness([const _Check(_Level.note, 'Checking location and permissions…'), ...share], null);
    }
    final summary = list.summary;
    bool open(CheckItem c) => c.state == CheckState.needsAction && !c.optional;
    final lines = <_Check>[
      for (final c in list.checks)
        if (open(c))
          switch (c.id) {
            'location-on' => _Check(_Level.block, c.title, fixable: true),
            // START asks for it: not yet a fault.
            'location-permission' when c.fix == FixAction.requestLocation =>
              _Check(_Level.warn, '${c.title} (asked at START)', fixable: true),
            _ => _Check(_Level.warn, c.title, fixable: true),
          },
    ];
    // What is in order, in two lines rather than one per check.
    const location = {'location-on', 'location-permission'};
    if (!list.checks.any((c) => location.contains(c.id) && open(c))) {
      lines.add(const _Check(_Level.ok, 'Location on, precise'));
    }
    if (!list.checks.any((c) => !location.contains(c.id) && open(c))) {
      lines.add(const _Check(_Level.ok, 'Keeps recording with the screen off'));
    }
    if (summary.toCheck > 0) lines.add(_Check(_Level.note, summary.toCheckLine, fixable: true));
    return _Readiness([...lines, ...share], summary);
  }
}

class _ReadyPanel extends StatelessWidget {
  final _Readiness readiness;
  final DayStats today;

  /// On a short screen: only the lines that ask for something.
  final bool compact;
  final VoidCallback onFix;
  const _ReadyPanel({super.key, required this.readiness, required this.today, required this.compact, required this.onFix});

  @override
  Widget build(BuildContext context) {
    final r = readiness;
    final String headline;
    final String detail;
    final summary = r.summary;
    if (r.blocked) {
      headline = 'Turn location on to record';
      detail = 'Location is switched off on this phone. Nothing can be recorded without GPS.';
    } else if (summary != null && summary.toFix > 0) {
      // The checklist's own words.
      headline = summary.headline;
      detail = summary.detail;
    } else if (!today.isEmpty) {
      headline = 'Ready for more';
      detail = 'START adds to today\'s numbers below.';
    } else {
      // The pill says ready: the headline says what to do.
      headline = 'Start, then put it away';
      detail = 'Lifts and runs log themselves.';
    }
    // The green ticks are reassurance; where room is short the pill says it.
    final lines = [
      for (final c in r.checks)
        if (!compact || c.level != _Level.ok) c,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: r.blocked
                    ? const Pill(
                        label: 'LOCATION OFF', icon: Icons.location_off, color: AppColors.warning, size: PillSize.large)
                    : Pill(
                        // The checklist's verdict, word for word.
                        label: summary?.verdict ?? 'READY',
                        icon: r.warned
                            ? Icons.error
                            : (summary?.complete ?? false)
                                ? Icons.check_circle_outline
                                : Icons.radio_button_unchecked,
                        color: r.warned
                            ? AppColors.warning
                            : (summary?.complete ?? false)
                                ? AppColors.start
                                : AppColors.idle,
                        size: PillSize.large,
                      ),
              ),
            ),
            const SizedBox(width: Space.sm),
            ReadoutScale(
              child: Text(DateFormat('EEE d MMM').format(DateTime.now()).toUpperCase(), style: AppType.monoLabel),
            ),
          ],
        ),
        const SizedBox(height: Space.lg),
        Text(headline, style: AppType.title),
        const SizedBox(height: Space.xs),
        Text(detail, style: AppType.body.copyWith(color: AppColors.textDim)),
        if (lines.isNotEmpty) ...[
          const SizedBox(height: Space.md + 2),
          const Hairline(),
          const SizedBox(height: Space.sm),
          for (final c in lines) _CheckRow(check: c, onTap: c.fixable ? onFix : null),
        ] else
          const SizedBox(height: Space.xs),
      ],
    );
  }
}

class _CheckRow extends StatelessWidget {
  final _Check check;
  final VoidCallback? onTap;
  const _CheckRow({required this.check, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final (IconData icon, Color color) = switch (check.level) {
      _Level.ok => (Icons.check_circle, AppColors.start),
      _Level.note => (Icons.info_outline, AppColors.textDim),
      _Level.warn => (Icons.error, AppColors.warning),
      _Level.block => (Icons.error, AppColors.warning),
    };
    final attention = check.level == _Level.warn || check.level == _Level.block;
    final onTap = this.onTap;
    final row = ConstrainedBox(
      // Rows that lead somewhere are full touch targets; the rest sit closer.
      constraints: BoxConstraints(minHeight: onTap == null ? 36 : Sizes.tap),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Icon(icon, size: 22, color: color),
            const SizedBox(width: Space.md),
            Expanded(
              child: Text(
                check.text,
                style: AppType.body.copyWith(
                  fontSize: 15,
                  height: 1.25,
                  fontWeight: attention ? FontWeight.w700 : FontWeight.w600,
                  color: attention ? AppColors.text : AppColors.textDim,
                ),
              ),
            ),
            if (onTap != null)
              Icon(Icons.chevron_right, size: 22, color: attention ? AppColors.warning : AppColors.textFaint),
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    return MergeSemantics(
      child: Semantics(
        button: true,
        hint: 'Opens the background recording checklist',
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(borderRadius: BorderRadius.circular(Radii.sm), onTap: onTap, child: row),
        ),
      ),
    );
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

enum NowKind {
  /// Recording, but no lift or run yet.
  waiting,

  /// On a run (possibly standing still on it).
  run,

  /// Moving downhill, not yet enough for the classifier to call it a run.
  runStarting,

  /// On a confirmed lift.
  lift,

  /// Climbing like a lift, not yet confirmed.
  liftStarting,

  /// Standing still; the last thing was this run.
  lastRun,

  /// Standing still; the last thing was this lift.
  lastLift,
}

/// What the "now" card shows: the current run or lift so far, derived from
/// the live classification (its last non-idle segment) and the live activity.
class NowState {
  final NowKind kind;
  final Segment? segment;

  /// On a run but standing still.
  final bool paused;
  const NowState(this.kind, [this.segment, this.paused = false]);

  /// Standing still for longer than this, a run is "the last run".
  static const int pauseLimitMs = 5 * 60 * 1000;

  /// [nowMs] is the wall clock: standing still produces no fixes, so the
  /// length of a stop cannot be read from the track alone.
  static NowState from(TrackAnalysis live, Activity activity, int nowMs) {
    final segs = live.segments;
    Segment? last;
    for (int i = segs.length - 1; i >= 0; i--) {
      if (segs[i].type != SegmentType.idle) {
        last = segs[i];
        break;
      }
    }
    switch (activity) {
      case Activity.lift:
        // A confirmed lift reaches the newest fix; anything else is older.
        final open = last != null && last.type == SegmentType.lift && live.points.last.t - last.endTime <= live.config.liftTrailMs;
        return open ? NowState(NowKind.lift, last) : const NowState(NowKind.liftStarting);
      case Activity.skiing:
        // Everything between two lifts is one run, so a run that exists is
        // the one being skied.
        return last != null && last.type == SegmentType.run ? NowState(NowKind.run, last) : const NowState(NowKind.runStarting);
      case Activity.idle:
        if (last == null) return const NowState(NowKind.waiting);
        if (last.type == SegmentType.lift) return NowState(NowKind.lastLift, last);
        final stoppedMs = nowMs - last.endTime;
        return stoppedMs < pauseLimitMs ? NowState(NowKind.run, last, true) : NowState(NowKind.lastRun, last);
    }
  }
}

/// The run to show in full: the last one finished, once the skier is on a
/// lift or standing after it. Null while a run is being skied.
Segment? _lastRunOf(TrackAnalysis live, NowState now) {
  switch (now.kind) {
    case NowKind.lift || NowKind.liftStarting || NowKind.lastLift || NowKind.lastRun:
      break;
    default:
      return null;
  }
  for (int i = live.segments.length - 1; i >= 0; i--) {
    final s = live.segments[i];
    if (s.type == SegmentType.run && s.endIndex > s.startIndex) return s;
  }
  return null;
}

/// The run just skied, as the Day screen will show it: numbers, the speed and
/// altitude along it, and the skier's own rating of the piste.
class _LastRunCard extends StatefulWidget {
  final TrackAnalysis analysis;
  final Segment run;
  final int number;

  /// Today's runs, to say where this one stands.
  final List<Segment> today;
  const _LastRunCard({required this.analysis, required this.run, required this.number, required this.today});

  @override
  State<_LastRunCard> createState() => _LastRunCardState();
}

class _LastRunCardState extends State<_LastRunCard> {
  final ValueNotifier<int?> _scrub = ValueNotifier(null);
  SegmentProfile? _profile;
  int _profileStart = -1, _profileEnd = -1;

  @override
  void dispose() {
    _scrub.dispose();
    super.dispose();
  }

  SegmentProfile _profileOf(Segment run) {
    final p = _profile;
    // The live analysis is redone as fixes arrive; the run itself stays put.
    if (p != null && identical(p.analysis, widget.analysis) && _profileStart == run.startIndex && _profileEnd == run.endIndex) {
      return p;
    }
    _profileStart = run.startIndex;
    _profileEnd = run.endIndex;
    _scrub.value = null;
    return _profile = SegmentProfile.of(widget.analysis, run);
  }

  @override
  Widget build(BuildContext context) {
    final run = widget.run;
    final name = run.name;
    final named = name != null && name.isNotEmpty;
    final mid = widget.analysis.points[(run.startIndex + run.endIndex) ~/ 2];
    final ratings = App.instance.ratings;
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ReadoutScale(
            child: Row(
              children: [
                Container(width: 3, height: 14, color: AppColors.skiing),
                const SizedBox(width: Space.sm),
                Expanded(
                  child: Text('LAST RUN',
                      maxLines: 1,
                      style: AppType.overline.copyWith(fontSize: 13, letterSpacing: 1.8, color: AppColors.skiing)),
                ),
                if (widget.number > 0)
                  Text('RUN ${widget.number}', maxLines: 1, style: AppType.monoLabel.copyWith(letterSpacing: 1.5)),
              ],
            ),
          ),
          if (named) ...[
            const SizedBox(height: Space.sm),
            Row(
              children: [
                if (difficultyName(run.difficulty).isNotEmpty) ...[
                  DifficultyDot(run.difficulty),
                  const SizedBox(width: Space.sm),
                ],
                Expanded(child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.heading)),
              ],
            ),
          ],
          const SizedBox(height: Space.sm + 2),
          // The same three numbers as while it was skied, in the same place.
          RunHeadline(run),
          if (widget.today.length > 1) ...[
            const SizedBox(height: Space.md),
            const Hairline(),
            const SizedBox(height: Space.md),
            RunVsToday(run: run, runs: widget.today),
          ],
          const SizedBox(height: Space.md),
          RunDetail(
            run: run,
            profile: _profileOf(run),
            scrub: _scrub,
            flatStart: 0,
            padding: EdgeInsets.zero,
          ),
          if (named) ...[
            const SizedBox(height: Space.sm),
            const Hairline(),
            ListenableBuilder(
              listenable: ratings,
              builder: (context, _) => Row(
                children: [
                  Expanded(child: Text('How was it?', style: AppType.caption)),
                  StarRating(
                    stars: ratings.starsFor(name, mid.lat, mid.lon),
                    onRate: (s) => ratings.rate(name, mid.lat, mid.lon, s),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A run's three numbers, the same while it is skied and once it is done:
/// vertical, moving time, top speed.
class RunHeadline extends StatelessWidget {
  final Segment run;
  const RunHeadline(this.run, {super.key});

  @override
  Widget build(BuildContext context) => StatStrip(
        framed: false,
        stats: [
          InlineStat.number(label: 'Vertical', number: run.verticalDropM, format: formatMetres, unit: 'm'),
          InlineStat(label: 'Time', value: formatRunTime(run.movingMs)),
          InlineStat.number(label: 'Top speed', number: run.maxSpeed, format: formatSpeed, unit: speedUnit),
        ],
      );
}

/// The current run or lift so far.
class _NowCard extends StatelessWidget {
  final NowState now;
  final DayStats today;

  /// How far up the mapped lift being ridden; null on an unmapped lift.
  final LiftProgress? progress;
  final int nowMs;

  /// Standing on the line with no fixes coming: see [_TrackScreenState._heldOnLift].
  final bool held;
  const _NowCard({required this.now, required this.today, this.progress, this.nowMs = 0, this.held = false});

  @override
  Widget build(BuildContext context) {
    final seg = now.segment;
    final isLift = now.kind == NowKind.lift || now.kind == NowKind.liftStarting || now.kind == NowKind.lastLift;
    final color = now.kind == NowKind.waiting ? AppColors.idle : (isLift ? AppColors.lift : AppColors.skiing);
    final String title = switch (now.kind) {
      NowKind.waiting => 'WAITING FOR THE FIRST LIFT OR RUN',
      NowKind.run || NowKind.runStarting => 'THIS RUN',
      NowKind.lift || NowKind.liftStarting => 'THIS LIFT',
      NowKind.lastRun => 'LAST RUN',
      NowKind.lastLift => 'LAST LIFT',
    };
    final String? number = switch (now.kind) {
      NowKind.run || NowKind.lastRun when today.runCount > 0 => 'RUN ${today.runCount}',
      NowKind.lift || NowKind.lastLift when today.liftCount > 0 => 'LIFT ${today.liftCount}',
      _ => null,
    };
    final name = progress?.name ?? seg?.name;
    final Widget body;
    if (seg == null) {
      body = Text(
        switch (now.kind) {
          NowKind.runStarting => 'Just set off. Vertical, time and top speed appear after the first 30 m of descent.',
          NowKind.liftStarting => 'Looks like a lift. Its numbers appear once it is confirmed, in under a minute.',
          _ => 'Ride a lift or ski a run and it shows up here as it happens.',
        },
        style: AppType.caption,
      );
    } else if (seg.type == SegmentType.lift && progress != null) {
      body = LiftProgressView(progress: progress!, lift: seg, nowMs: nowMs, held: held);
    } else if (seg.type == SegmentType.lift) {
      final down = seg.verticalGainM < 0;
      body = StatStrip(
        framed: false,
        stats: [
          InlineStat.number(
              label: down ? 'Descent' : 'Climb', number: seg.verticalGainM.abs(), format: formatMetres, unit: 'm'),
          InlineStat(label: 'Time', value: formatRunTime(seg.durationMs)),
          InlineStat.number(label: 'Distance', number: seg.distanceM, format: formatDistance, unit: distanceUnit),
        ],
      );
    } else {
      body = RunHeadline(seg);
    }
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: SwapFade(
        alignment: Alignment.topLeft,
        child: Column(
          // One identity per run or lift, so a new one fades in.
          key: ValueKey('${now.kind.name}-${seg?.startTime}'),
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ReadoutScale(
              child: Row(
                children: [
                  Container(width: 3, height: 14, color: color),
                  const SizedBox(width: Space.sm),
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.overline.copyWith(fontSize: 13, letterSpacing: 1.8, color: color)),
                        ),
                        if (now.paused) ...[
                          const SizedBox(width: Space.sm),
                          const Pill(label: 'STOPPED', icon: Icons.pause),
                        ],
                      ],
                    ),
                  ),
                  if (number != null) ...[
                    const SizedBox(width: Space.sm),
                    Text(number, maxLines: 1, style: AppType.monoLabel.copyWith(letterSpacing: 1.5)),
                  ],
                ],
              ),
            ),
            if (seg != null && name != null && name.isNotEmpty) ...[
              const SizedBox(height: Space.sm),
              Row(
                children: [
                  if (seg.type == SegmentType.run && difficultyName(seg.difficulty).isNotEmpty) ...[
                    Semantics(
                      label: '${difficultyName(seg.difficulty)} piste',
                      child: DifficultyDot(seg.difficulty),
                    ),
                    const SizedBox(width: Space.sm),
                  ],
                  Expanded(child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.heading)),
                ],
              ),
            ],
            const SizedBox(height: Space.sm + 2),
            body,
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Today
// ---------------------------------------------------------------------------

/// Today's totals: the three numbers people ask each other about first, then
/// the day on a clock (every run, where the time went), then the rest.
class _Today extends StatelessWidget {
  final DayAnalysis day;
  final bool recording;
  final VoidCallback onOpen;
  const _Today({required this.day, required this.recording, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final s = day.stats;
    final hm = DateFormat('HH:mm');
    String at(int ms) => hm.format(DateTime.fromMillisecondsSinceEpoch(ms));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SectionHeader('TODAY', trailing: s.isEmpty ? null : '${at(s.firstTime)}–${at(s.lastTime)}'),
        if (s.isEmpty)
          SurfaceCard(
            child: EmptyState(
              compact: true,
              icon: recording ? Icons.satellite_alt : Icons.downhill_skiing,
              title: recording ? 'Nothing yet' : 'Nothing recorded yet today',
              message: recording
                  ? 'Runs, vertical and top speed build up here through the day.'
                  : 'Runs, vertical and top speed build up here once you start.',
            ),
          )
        else ...[
          // Under the live panel and the cards about now, the day's totals are
          // the quietest tier: straight on the background, between rules.
          StatStrip(
            framed: false,
            inset: Space.xs,
            flex: const [5, 7, 7],
            stats: [
              InlineStat.number(
                label: 'Runs',
                number: s.runCount.toDouble(),
                format: (v) => v.round().toString(),
                color: AppColors.skiing,
                size: StatSize.hero,
              ),
              InlineStat.number(
                  label: 'Vertical', number: s.verticalDescentM, format: formatMetres, unit: 'm', size: StatSize.hero),
              InlineStat.number(label: 'Top speed', number: s.topSpeed, format: formatSpeed, unit: speedUnit, size: StatSize.hero),
            ],
          ),
          const SizedBox(height: Space.md),
          const Hairline(),
          // The day on a clock and where the time went; opens the day in full.
          SurfaceCard.flat(
            padding: const EdgeInsets.fromLTRB(Space.xs, Space.md, Space.xs, Space.md + 2),
            onTap: onOpen,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (s.runCount > 0) ...[
                  TodayChart(sessions: day.sessions, opens: true),
                  // Close under the ribbon: the bar totals what it shows.
                  const SizedBox(height: Space.sm),
                ],
                SplitBar(parts: [
                  SplitPart(label: 'Skiing', amount: s.skiMs.toDouble(), text: formatDuration(s.skiMs), color: AppColors.skiing),
                  SplitPart(label: 'On lifts', amount: s.liftMs.toDouble(), text: formatDuration(s.liftMs), color: AppColors.lift),
                  SplitPart(label: 'Stopped', amount: s.idleMs.toDouble(), text: formatDuration(s.idleMs), color: AppColors.textFaint),
                ]),
              ],
            ),
          ),
          const Hairline(),
          const SizedBox(height: Space.md),
          StatStrip(
            framed: false,
            inset: Space.xs,
            stats: [
              InlineStat.number(
                  label: 'Distance', number: s.skiDistanceM, format: formatDistance, unit: distanceUnit, size: StatSize.compact),
              InlineStat.number(
                  label: 'Lifts',
                  number: s.liftCount.toDouble(),
                  format: (v) => v.round().toString(),
                  color: AppColors.lift,
                  size: StatSize.compact),
              InlineStat.number(label: 'Highest', number: s.maxAltitudeM, format: formatMetres, unit: 'm', size: StatSize.compact),
            ],
          ),
        ],
      ],
    );
  }
}

/// Before the first recording of the day: how the last day out went.
class _LastDay extends StatelessWidget {
  final DayRow day;
  final VoidCallback onOpen;
  const _LastDay({required this.day, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final s = day.stats!;
    final date = dayFromKey(day.day);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SectionHeader('LAST DAY', trailing: DateFormat('EEE d MMM').format(date).toUpperCase()),
        SurfaceCard(
          onTap: onOpen,
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          semanticLabel: 'Last day, ${DateFormat('EEEE d MMMM').format(date)}: ${s.runCount} runs, '
              '${formatMetres(s.verticalDescentM)} metres vertical, top speed ${formatSpeed(s.topSpeed)} $speedUnitSpoken. '
              'Opens the day',
          child: Row(
            children: [
              Expanded(
                child: StatStrip(
                  framed: false,
                  flex: const [5, 7, 7],
                  stats: [
                    InlineStat(label: 'Runs', value: '${s.runCount}', color: AppColors.skiing),
                    InlineStat(label: 'Vertical', value: formatMetres(s.verticalDescentM), unit: 'm'),
                    InlineStat(label: 'Top speed', value: formatSpeed(s.topSpeed), unit: speedUnit),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: AppColors.textFaint),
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

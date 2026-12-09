import 'dart:async';
import 'dart:isolate';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../core/format.dart';
import '../core/incremental_analyzer.dart';
import '../core/lift_lines.dart';
import '../core/motion_classifier.dart';
import '../core/pistes.dart';
import '../core/track_point.dart';
import '../data/database.dart';
import '../data/settings.dart';
import 'diagnostics.dart';
import 'recorder.dart';
import 'recorder_link.dart';

/// Why a recording could not start.
enum StartFailure { locationServiceOff, permissionDenied, permissionDeniedForever, serviceFailed }

/// Classified data for one calendar day (possibly several recordings).
class DayAnalysis {
  final int day;
  final List<TrackAnalysis> sessions;
  final DayStats stats;
  final int rawPointCount;
  const DayAnalysis(this.day, this.sessions, this.stats, this.rawPointCount);

  static DayAnalysis empty(int day) => DayAnalysis(day, const [], DayStats.empty, 0);

  bool get isEmpty => rawPointCount == 0;

  /// Runs of the day in time order.
  List<Segment> get runs => [for (final s in sessions) ...s.runs];
  List<Segment> get lifts => [for (final s in sessions) ...s.lifts];
}

/// The UI's view of the recording.
///
/// The GPS stream itself belongs to a [Recorder] behind [link]: on Android in
/// a foreground service with its own isolate (it survives the app being swiped
/// away), on iOS in this isolate. The recorder writes every fix to SQLite; this
/// class follows along through its events and, whenever it may have missed
/// some (app reopened, activity recreated), reads the gap from the database.
///
/// Live classification is incremental and only runs while the UI is visible.
class TrackingService extends ChangeNotifier {
  final AppDatabase db;
  final AppSettings settings;
  final MotionClassifier classifier;

  /// Null in widget tests: nothing can be recorded then.
  final RecorderLink? link;
  final Diagnostics? diagnostics;

  TrackingService(this.db, this.settings, {this.classifier = const MotionClassifier(), this.link, this.diagnostics}) {
    link?.onEvent = _onEvent;
  }

  void _log(String kind, String message) => diagnostics?.log(kind, message);

  /// A recording older than this is not resumed after a restart.
  static const Duration resumeWindow = Duration(hours: 6);

  /// Live classification is refreshed at most this often.
  static const Duration analysisInterval = Duration(seconds: 3);

  bool _recording = false;
  bool _stopping = false;
  bool _starting = false;
  int? _sessionId;
  Timer? _uiTimer;
  bool _uiVisible = true;
  DateTime _lastAnalysisAt = DateTime.fromMillisecondsSinceEpoch(0);
  Completer<int>? _startWaiter;
  String? _serviceStartError;

  /// The live recording, classified incrementally.
  IncrementalAnalyzer _analyzer = IncrementalAnalyzer();

  /// Stored points of the live recording known here, and the time of the newest.
  int _liveRaw = 0;
  int _lastRawT = -1;
  bool _catchingUp = false;
  bool _missedWhileCatchingUp = false;
  int _today = dayKey(DateTime.now());

  /// Earlier recordings of today (already finished).
  List<TrackAnalysis> _earlierToday = [];
  int _earlierRawCount = 0;
  TrackAnalysis _live = TrackAnalysis.empty;
  PisteIndex? _pisteIndex;

  /// The lift lines of [_pisteIndex]: with them the classifier finds lifts by
  /// the map, without them by the climb alone.
  LiftLines? _liftLines;

  /// Most recent fix (even if too inaccurate to store).
  TrackPoint? lastFix;
  double? lastFixAccuracy;
  DateTime? lastFixAt;
  String? gpsProblem;
  bool resumedAfterRestart = false;

  /// Friend-sharing status reported by the recorder.
  int sharePending = 0;
  bool shareMemberGone = false;
  DateTime? lastSharedAt;

  bool get isRecording => _recording;
  TrackAnalysis get live => _live;
  int get today => _today;

  DayAnalysis get todayAnalysis {
    final sessions = [..._earlierToday, if (_live.points.isNotEmpty) _live];
    return DayAnalysis(
      _today,
      sessions,
      DayStats.combine(sessions.map((s) => s.stats)),
      _earlierRawCount + _liveRaw,
    );
  }

  /// Altitude to show now: that of the classification (with the barometer
  /// where there is one, smoothed) while it is of the newest fixes, else the
  /// newest fix's own.
  double? get altitude {
    final fix = lastFix;
    final a = live;
    if (a.points.isNotEmpty && (fix == null || fix.t - a.points.last.t <= 10000)) return a.altitude.last;
    return fix?.alt;
  }

  Activity get activity => _recording ? _live.liveActivity(DateTime.now().millisecondsSinceEpoch) : Activity.idle;

  /// Current speed in m/s (0 when the last fix is stale).
  double get currentSpeed {
    final at = lastFixAt;
    if (!_recording || at == null || DateTime.now().difference(at) > const Duration(seconds: 8)) return 0;
    final v = lastFix?.speed ?? -1;
    // A phone can report nothing for a while as it moves off: see
    // MotionClassifier._movedSpeed. The analysed speed has that put right.
    if (v < 0) return _live.tailSpeed;
    final seen = _live.speed.isEmpty ? 0.0 : _live.speed.last;
    return seen > 2 && v < 0.5 * seen ? seen : v;
  }

  /// The piste data was loaded, downloaded or removed. Lifts are found by its
  /// lift lines, so what is on screen is classified again, not just renamed.
  set pisteIndex(PisteIndex? index) {
    if (identical(index, _pisteIndex)) return;
    _pisteIndex = index;
    LiftLines? lines;
    try {
      if (index != null) lines = LiftLines(index.ways);
    } catch (_) {
      // Without the lines the day is classified as it is without a map.
    }
    _liftLines = lines == null || lines.isEmpty ? null : lines;
    _earlierToday = [
      for (final a in _earlierToday) _named(classifier.analyzeClean(a.points, lines: _liftLines)),
    ];
    _analyzer.lines = _liftLines;
    if (_analyzer.isDirty) {
      _refreshLive();
    } else {
      index?.label(_live);
    }
    notifyListeners();
  }

  /// Runs, and the lifts no lift line named, get their names from the map.
  TrackAnalysis _named(TrackAnalysis a) {
    _pisteIndex?.label(a);
    return a;
  }

  /// Load today's data and attach to (or resume) a recording in progress.
  Future<void> init() async {
    await _loadToday(excludeSession: null);
    final link = this.link;
    if (link == null) return;
    final active = await db.activeSession();
    final running = await link.isRunning();
    if (active == null) {
      if (running) {
        _log(DiagKind.request, 'A recorder is running but no recording is open: stopping it');
        await link.stop();
      }
      return;
    }
    if (running) {
      // The usual case after the app was swiped away: the service kept
      // recording, the UI just has to catch up.
      _log(DiagKind.request, 'App opened while recording #${active.id} is running: following it');
      await _attach(active.id);
      return;
    }
    // The whole process died mid-recording (force stop, crash, reboot).
    final last = await db.lastPointTime(active.id) ?? active.startedAt;
    final age = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(last));
    _starting = true;
    try {
      final found = 'Recording #${active.id} was left open with no recorder running '
          '(the app was killed, crashed or the phone restarted); last data ${formatSpan(age.inMilliseconds)} ago';
      String? obstacle;
      if (age > resumeWindow) {
        obstacle = 'too old to continue';
      } else {
        final problem = await _permissionProblem(request: false);
        if (problem != null) {
          obstacle = 'location not available (${problem.name})';
        } else {
          final error = await link.start();
          if (error != null) obstacle = 'the recorder did not start ($error)';
        }
      }
      if (obstacle == null) {
        _log(DiagKind.request, '$found: continuing it');
        resumedAfterRestart = true;
        await _attach(active.id);
      } else {
        _log(DiagKind.request, '$found: closing it, $obstacle');
        await db.endSession(active.id, last);
      }
    } finally {
      _starting = false;
    }
  }

  Future<void> _loadToday({required int? excludeSession}) async {
    _today = dayKey(DateTime.now());
    final tracks = await db.tracksForDay(_today);
    final earlier = <TrackAnalysis>[];
    int raw = 0;
    for (final t in tracks) {
      if (t.sessionId == excludeSession) continue;
      earlier.add(_named(classifier.analyze(t.points, lines: _liftLines)));
      raw += t.points.length;
    }
    _earlierToday = earlier;
    _earlierRawCount = raw;
  }

  /// Follow the recording [sessionId], which the recorder is writing.
  Future<void> _attach(int sessionId) async {
    _sessionId = sessionId;
    _analyzer = IncrementalAnalyzer(classifier: classifier, lines: _liftLines);
    _live = TrackAnalysis.empty;
    _liveRaw = 0;
    _lastRawT = -1;
    await _loadToday(excludeSession: sessionId);
    _recording = true;
    gpsProblem = null;
    await _catchUp();
    _syncUiTimer();
    notifyListeners();
  }

  Future<StartFailure?> _permissionProblem({required bool request}) async {
    if (!await Geolocator.isLocationServiceEnabled()) return StartFailure.locationServiceOff;
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied && request) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied) return StartFailure.permissionDenied;
    if (perm == LocationPermission.deniedForever) return StartFailure.permissionDeniedForever;
    return null;
  }

  /// Called just before the recorder is started: whatever else listens to
  /// the position lets go first (on iOS the plugin would hand the recorder
  /// the same stream, with someone else's settings).
  final List<Future<void> Function()> beforeStart = [];

  /// Start a new recording. Returns null on success.
  Future<StartFailure?> start() async {
    final link = this.link;
    if (_recording || link == null) return null;
    final problem = await _permissionProblem(request: true);
    if (problem != null) {
      _log(DiagKind.request, 'START pressed, but recording cannot start: ${problem.name}');
      return problem;
    }
    _log(DiagKind.request, 'START pressed');
    resumedAfterRestart = false;
    _serviceStartError = null;
    for (final f in beforeStart) {
      try {
        await f();
      } catch (e) {
        // Never in the way of starting, but not lost either.
        _log(DiagKind.error, 'Something to do before recording failed: $e');
      }
    }
    final waiter = _startWaiter = Completer<int>();
    final error = await link.start();
    int? sid;
    if (error == null) {
      try {
        sid = await waiter.future.timeout(const Duration(seconds: 15));
      } on TimeoutException {
        // The "started" message got lost; the database knows.
        sid = (await db.activeSession())?.id;
      }
    }
    _startWaiter = null;
    if (sid == null) {
      gpsProblem = error != null
          ? 'Could not start recording: $error'
          : _serviceStartError ?? 'The recording service did not start';
      _log(DiagKind.error, 'Recording did not start: $gpsProblem');
      await link.stop();
      notifyListeners();
      return StartFailure.serviceFailed;
    }
    if (!_recording || _sessionId != sid) await _attach(sid);
    return null;
  }

  void _onEvent(RecorderEvent e) {
    switch (e) {
      case FixReceived(point: final pt, :final stored, :final count):
        lastFix = pt;
        lastFixAccuracy = pt.accuracy;
        lastFixAt = DateTime.now();
        gpsProblem = null;
        if (_recording && stored) _onStored(pt, count);
        if (_uiVisible) notifyListeners();
      case RecordingStarted(sessionId: final sid):
        final waiter = _startWaiter;
        if (waiter != null) {
          if (!waiter.isCompleted) waiter.complete(sid);
        } else if (!_starting && (!_recording || _sessionId != sid)) {
          // Android restarted the service by itself.
          _log(DiagKind.request, 'The recorder reports recording #$sid although the app did not start it: following it');
          unawaited(_attach(sid));
        }
      case RecordingStopped():
        // STOP on the notification, or our own stop() in progress.
        if (_recording && !_stopping) {
          _log(DiagKind.request, 'The recorder stopped without STOP being pressed in the app: closing the day');
          unawaited(_finishStopped());
        }
      case RecorderProblem(:final message):
        gpsProblem = message;
        if (_startWaiter != null) _serviceStartError = gpsProblem;
        notifyListeners();
      case ShareStatus(:final pending, :final memberGone, :final sharedAt):
        sharePending = pending;
        shareMemberGone = memberGone;
        lastSharedAt = sharedAt;
        notifyListeners();
    }
  }

  /// The recorder stored [pt] as point number [count] of the recording.
  void _onStored(TrackPoint pt, int count) {
    if (_catchingUp) {
      _missedWhileCatchingUp = true;
    } else if (count == _liveRaw + 1 && pt.t > _lastRawT) {
      _append(pt);
      if (_uiVisible && DateTime.now().difference(_lastAnalysisAt) >= analysisInterval) _refreshLive();
    } else if (count > _liveRaw) {
      unawaited(_catchUp());
    }
  }

  void _append(TrackPoint pt) {
    _analyzer.add(pt);
    _liveRaw++;
    _lastRawT = pt.t;
    final day = dayKey(DateTime.fromMillisecondsSinceEpoch(pt.t));
    if (day != _today) {
      // Recording ran past midnight: yesterday's finished recordings no
      // longer belong on the live view.
      _today = day;
      _earlierToday = [];
      _earlierRawCount = 0;
    }
  }

  /// Read from the database whatever the recorder stored that we have not seen.
  Future<void> _catchUp() async {
    if (_catchingUp) {
      _missedWhileCatchingUp = true;
      return;
    }
    _catchingUp = true;
    try {
      for (int round = 0; round < 3; round++) {
        _missedWhileCatchingUp = false;
        final sid = _sessionId;
        if (sid == null) break;
        for (final pt in await db.pointsForSession(sid, afterT: _lastRawT)) {
          _append(pt);
        }
        if (!_missedWhileCatchingUp) break;
      }
    } catch (_) {
      // Tried again on the next fix or when the app is next brought forward.
    } finally {
      _catchingUp = false;
    }
    _refreshLive();
    notifyListeners();
  }

  void _refreshLive() {
    if (_analyzer.isDirty) {
      _live = _analyzer.update();
      _pisteIndex?.label(_live);
    }
    _lastAnalysisAt = DateTime.now();
  }

  /// Tell the service whether anybody is looking. Hidden: fixes are only
  /// collected, nothing is classified or redrawn.
  void setUiVisible(bool visible) {
    if (_uiVisible == visible) return;
    _uiVisible = visible;
    _syncUiTimer();
    if (visible && _recording) unawaited(_resync());
  }

  Future<void> _resync() async {
    final link = this.link;
    if (link != null && !_stopping && !await link.isRunning()) {
      // The recorder is gone although the recording was never stopped
      // (the system killed the service): bring it back.
      if ((await db.activeSession())?.id == _sessionId && _sessionId != null) {
        final error = await link.start();
        _log(DiagKind.request,
            'App came to the front and found the recorder gone while recording #$_sessionId is open: '
            '${error == null ? 'started it again' : 'could not start it again ($error)'}');
      } else if (_recording && !_stopping) {
        await _finishStopped();
        return;
      }
    }
    await _catchUp();
  }

  void _syncUiTimer() {
    _uiTimer?.cancel();
    _uiTimer = null;
    if (!_recording || !_uiVisible) return;
    // Keeps the live state fresh when no fixes arrive (standing still).
    _uiTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_analyzer.isDirty && DateTime.now().difference(_lastAnalysisAt) >= analysisInterval) _refreshLive();
      notifyListeners();
    });
  }

  /// Stop the recording and cache the day's exact summary.
  Future<void> stop() async {
    if (!_recording || _stopping) return;
    _stopping = true;
    _log(DiagKind.request, 'STOP pressed');
    try {
      await link?.stop();
    } catch (e) {
      // The session is closed below whatever happened to the recorder.
      _log(DiagKind.error, 'The recorder did not stop cleanly: $e');
    }
    await _finishStopped();
  }

  Future<void> _finishStopped() async {
    _stopping = true;
    try {
      _recording = false;
      _syncUiTimer();
      final sid = _sessionId;
      _sessionId = null;
      final day = _today;
      try {
        final active = await db.activeSession();
        if (active != null && active.id == sid) {
          // The recorder could not close it.
          _log(DiagKind.request, 'Recording #$sid was still open after the recorder stopped: closed by the app');
          await db.endSession(active.id, DateTime.now().millisecondsSinceEpoch);
        }
        _analyzer = IncrementalAnalyzer(classifier: classifier, lines: _liftLines);
        _live = TrackAnalysis.empty;
        _liveRaw = 0;
        _lastRawT = -1;
        // Final numbers come from a full classification of the stored day.
        await analyseDay(day);
        await _loadToday(excludeSession: null);
      } catch (_) {
        // History recomputes the day when it is opened.
      }
    } finally {
      _stopping = false;
    }
    notifyListeners();
  }

  /// The user changed group, name, sharing or the lift warnings: pass it on
  /// to the recorder.
  Future<void> recorderSettingsChanged() async {
    try {
      await link?.settingsChanged();
    } catch (_) {
      // Not reached: the recorder reads them again when it next starts.
    }
  }

  /// Classify a stored day (history view).
  Future<DayAnalysis> analyseDay(int day) async {
    if (day == _today && _recording) return todayAnalysis;
    final tracks = await db.tracksForDay(day);
    final sessions = <TrackAnalysis>[];
    int raw = 0;
    for (final t in tracks) {
      sessions.add(_named(await _classifyStored(t.points)));
      raw += t.points.length;
    }
    final stats = DayStats.combine(sessions.map((s) => s.stats));
    if (raw > 0) await db.saveDaySummary(day, raw, stats);
    return DayAnalysis(day, sessions, stats, raw);
  }

  /// Classify stored days on a helper isolate, so opening a day or History
  /// recomputing a season does not freeze the screen. Off in tests, which
  /// run on one isolate; the app switches it on.
  bool analyseInBackground = false;

  Future<TrackAnalysis> _classifyStored(List<TrackPoint> points) async {
    // Short tracks are quicker done here than copied there and back.
    if (analyseInBackground && points.length >= 3000) {
      try {
        return await classifyOffUi(classifier, points, _liftLines);
      } catch (_) {
        // No helper isolate to be had: do it here, as before.
      }
    }
    return classifier.analyze(points, lines: _liftLines);
  }

  /// [MotionClassifier.analyze] on a helper isolate. Static so that nothing
  /// but its arguments is sent across.
  static Future<TrackAnalysis> classifyOffUi(MotionClassifier classifier, List<TrackPoint> points, LiftLines? lines) =>
      Isolate.run(() => classifier.analyze(points, lines: lines));

  /// Called when a day was deleted from history.
  Future<void> reloadToday() async {
    if (_recording) return;
    await _loadToday(excludeSession: null);
    notifyListeners();
  }
}

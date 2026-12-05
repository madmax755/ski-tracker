import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../core/format.dart';
import '../core/motion_classifier.dart';
import '../core/pistes.dart';
import '../core/track_point.dart';
import '../data/database.dart';
import '../data/settings.dart';

/// Why a recording could not start.
enum StartFailure { locationServiceOff, permissionDenied, permissionDeniedForever }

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

/// Owns the GPS stream and the current recording.
///
/// Reliability rules:
///  * the location stream runs inside a foreground service (Android) / with
///    background location updates (iOS), so it keeps going with the screen off;
///  * every accepted fix is written to SQLite immediately;
///  * a recording that was running when the app died is resumed on next start.
class TrackingService extends ChangeNotifier {
  final AppDatabase db;
  final AppSettings settings;
  final MotionClassifier classifier;

  TrackingService(this.db, this.settings, {this.classifier = const MotionClassifier()});

  /// Fixes worse than this are not stored.
  static const double maxAccuracyM = 40;

  /// A recording older than this is not resumed after a restart.
  static const Duration resumeWindow = Duration(hours: 6);

  bool _recording = false;
  int? _sessionId;
  StreamSubscription<Position>? _sub;
  Timer? _uiTimer;
  Timer? _restartTimer;
  bool _analysisDirty = false;
  DateTime _lastAnalysisAt = DateTime.fromMillisecondsSinceEpoch(0);
  Duration _analysisInterval = const Duration(seconds: 3);

  /// Points of the live recording that fall on [_today].
  final List<TrackPoint> _livePoints = [];
  int _today = dayKey(DateTime.now());

  /// Earlier recordings of today (already finished).
  List<TrackAnalysis> _earlierToday = [];
  int _earlierRawCount = 0;
  TrackAnalysis _live = TrackAnalysis.empty;
  PisteIndex? _pisteIndex;

  /// Most recent fix (even if too inaccurate to store).
  TrackPoint? lastFix;
  double? lastFixAccuracy;
  DateTime? lastFixAt;
  String? gpsProblem;
  bool resumedAfterRestart = false;
  int _dbErrors = 0;

  final _fixes = StreamController<TrackPoint>.broadcast();

  /// Accepted fixes of the live recording (used for friend sharing).
  Stream<TrackPoint> get fixes => _fixes.stream;

  bool get isRecording => _recording;
  TrackAnalysis get live => _live;
  int get today => _today;
  int get dbErrors => _dbErrors;

  DayAnalysis get todayAnalysis {
    final sessions = [..._earlierToday, if (_live.points.isNotEmpty) _live];
    return DayAnalysis(
      _today,
      sessions,
      DayStats.combine(sessions.map((s) => s.stats)),
      _earlierRawCount + _livePoints.length,
    );
  }

  Activity get activity => _recording ? _live.liveActivity(DateTime.now().millisecondsSinceEpoch) : Activity.idle;

  /// Current speed in m/s (0 when the last fix is stale).
  double get currentSpeed {
    final at = lastFixAt;
    if (!_recording || at == null || DateTime.now().difference(at) > const Duration(seconds: 8)) return 0;
    final v = lastFix?.speed ?? -1;
    return v >= 0 ? v : _live.tailSpeed;
  }

  set pisteIndex(PisteIndex? index) {
    _pisteIndex = index;
    if (index != null) {
      for (final a in _earlierToday) {
        index.label(a);
      }
      index.label(_live);
      notifyListeners();
    }
  }

  /// Load today's data and resume an interrupted recording.
  Future<void> init() async {
    await _loadToday(excludeSession: null);
    final active = await db.activeSession();
    if (active == null) return;
    final last = await db.lastPointTime(active.id) ?? active.startedAt;
    final age = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(last));
    if (age > resumeWindow) {
      await db.endSession(active.id, last);
      return;
    }
    // The app was killed mid-recording: carry on in the same session.
    if (await _permissionProblem(request: false) == null) {
      _sessionId = active.id;
      await _loadToday(excludeSession: active.id);
      resumedAfterRestart = true;
      _begin();
    } else {
      await db.endSession(active.id, last);
    }
  }

  Future<void> _loadToday({required int? excludeSession}) async {
    _today = dayKey(DateTime.now());
    final tracks = await db.tracksForDay(_today);
    _earlierToday = [];
    _earlierRawCount = 0;
    _livePoints.clear();
    for (final t in tracks) {
      if (t.sessionId == excludeSession) {
        _livePoints.addAll(t.points);
      } else {
        final a = classifier.analyze(t.points);
        _pisteIndex?.label(a);
        _earlierToday.add(a);
        _earlierRawCount += t.points.length;
      }
    }
    _reanalyse();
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

  /// Start a new recording. Returns null on success.
  Future<StartFailure?> start() async {
    if (_recording) return null;
    final problem = await _permissionProblem(request: true);
    if (problem != null) return problem;
    await _loadToday(excludeSession: null);
    _sessionId = await db.createSession(DateTime.now().millisecondsSinceEpoch);
    resumedAfterRestart = false;
    _begin();
    return null;
  }

  void _begin() {
    _recording = true;
    gpsProblem = null;
    _subscribe();
    _uiTimer?.cancel();
    // Keeps the live state fresh when no fixes arrive (standing still) and
    // batches re-analysis.
    _uiTimer = Timer.periodic(const Duration(seconds: 2), (_) => _onUiTick());
    notifyListeners();
  }

  LocationSettings _locationSettings() {
    if (Platform.isAndroid) {
      return AndroidSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 5,
        intervalDuration: const Duration(seconds: 1),
        // The foreground service (type "location") with an ongoing notification
        // is what keeps GPS alive with the screen off; the wake lock keeps the
        // Dart side running so each fix is stored as it arrives.
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Ski Tracker is recording',
          notificationText: 'Tracking your ski day. Open the app to stop.',
          notificationChannelName: 'Ski day recording',
          notificationIcon: AndroidResource(name: 'ic_stat_recording', defType: 'drawable'),
          enableWakeLock: true,
          setOngoing: true,
        ),
      );
    }
    if (Platform.isIOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.best,
        activityType: ActivityType.fitness,
        distanceFilter: 5,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: true,
        allowBackgroundLocationUpdates: true,
      );
    }
    return const LocationSettings(accuracy: LocationAccuracy.best, distanceFilter: 5);
  }

  void _subscribe() {
    _sub?.cancel();
    _sub = Geolocator.getPositionStream(locationSettings: _locationSettings()).listen(
      _onPosition,
      onError: (Object e) {
        gpsProblem = e is LocationServiceDisabledException
            ? 'Location is switched off'
            : e is PermissionDeniedException
                ? 'Location permission was removed'
                : 'GPS error: $e';
        notifyListeners();
        _scheduleRestart();
      },
      onDone: _scheduleRestart,
      cancelOnError: false,
    );
  }

  /// The stream should never end while recording; if it does, try again.
  void _scheduleRestart() {
    if (!_recording) return;
    _restartTimer?.cancel();
    _restartTimer = Timer(const Duration(seconds: 10), () {
      if (_recording) _subscribe();
    });
  }

  void _onPosition(Position pos) {
    if (!_recording) return;
    final t = pos.timestamp.millisecondsSinceEpoch;
    final speed = (pos.speed.isFinite && pos.speed >= 0) ? pos.speed : -1.0;
    final pt = TrackPoint(
      t: t,
      lat: pos.latitude,
      lon: pos.longitude,
      alt: pos.altitude - settings.geoidOffsetM,
      speed: speed,
      accuracy: pos.accuracy,
      heading: (pos.heading.isFinite && pos.heading >= 0 && speed > 0.5) ? pos.heading : -1,
    );
    lastFix = pt;
    lastFixAccuracy = pos.accuracy;
    lastFixAt = DateTime.now();
    gpsProblem = null;
    if (!pos.latitude.isFinite || !pos.longitude.isFinite || !pos.altitude.isFinite) return;
    if (pos.accuracy > maxAccuracyM) {
      notifyListeners();
      return;
    }
    if (_livePoints.isNotEmpty && t <= _livePoints.last.t) return;
    // A fix replayed from long ago (cached by the OS) must not enter the track.
    if (DateTime.now().millisecondsSinceEpoch - t > 120000) return;

    final sid = _sessionId;
    if (sid != null) {
      // Persist first, without waiting: sqflite queues the write natively.
      db.insertPoint(sid, pt).catchError((Object _) {
        _dbErrors++;
      });
    }
    final day = dayKey(DateTime.fromMillisecondsSinceEpoch(t));
    if (day != _today) {
      // Recording ran past midnight: start a fresh day view.
      _today = day;
      _earlierToday = [];
      _earlierRawCount = 0;
      _livePoints.clear();
    }
    _livePoints.add(pt);
    _analysisDirty = true;
    if (!_fixes.isClosed) _fixes.add(pt);
    // Re-analysing ~20k points takes a few ms; still, no need to do it per fix.
    if (DateTime.now().difference(_lastAnalysisAt) >= _analysisInterval) {
      _reanalyse();
    }
    notifyListeners();
  }

  void _onUiTick() {
    if (_analysisDirty && DateTime.now().difference(_lastAnalysisAt) >= _analysisInterval) _reanalyse();
    notifyListeners();
  }

  void _reanalyse() {
    final sw = Stopwatch()..start();
    _live = classifier.analyze(_livePoints);
    _pisteIndex?.label(_live);
    _analysisDirty = false;
    _lastAnalysisAt = DateTime.now();
    // The whole recording is re-classified each time (simple and always
    // consistent with history). Keep that under ~3% of CPU time as the day
    // grows: at least 3 s apart, at most 30 s.
    final ms = (sw.elapsedMilliseconds * 30).clamp(3000, 30000);
    _analysisInterval = Duration(milliseconds: ms);
  }

  /// Stop the recording and cache the day's summary.
  Future<void> stop() async {
    if (!_recording) return;
    _recording = false;
    _uiTimer?.cancel();
    _restartTimer?.cancel();
    await _sub?.cancel();
    _sub = null;
    final sid = _sessionId;
    _sessionId = null;
    _reanalyse();
    if (sid != null) {
      await db.endSession(sid, DateTime.now().millisecondsSinceEpoch);
    }
    final day = todayAnalysis;
    if (!day.isEmpty) {
      await db.saveDaySummary(day.day, day.rawPointCount, day.stats);
    }
    // The finished recording becomes one of "earlier today".
    await _loadToday(excludeSession: null);
    notifyListeners();
  }

  /// Classify a stored day (history view).
  Future<DayAnalysis> analyseDay(int day) async {
    if (day == _today && _recording) return todayAnalysis;
    final tracks = await db.tracksForDay(day);
    final sessions = <TrackAnalysis>[];
    int raw = 0;
    for (final t in tracks) {
      final a = classifier.analyze(t.points);
      _pisteIndex?.label(a);
      sessions.add(a);
      raw += t.points.length;
    }
    final stats = DayStats.combine(sessions.map((s) => s.stats));
    if (raw > 0) await db.saveDaySummary(day, raw, stats);
    return DayAnalysis(day, sessions, stats, raw);
  }

  /// Called when a day was deleted from history.
  Future<void> reloadToday() async {
    if (_recording) return;
    await _loadToday(excludeSession: null);
    notifyListeners();
  }
}

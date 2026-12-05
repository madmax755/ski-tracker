import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/format.dart';
import '../core/friends/api.dart';
import '../core/friends/friend_sync.dart';
import '../core/friends/models.dart';
import '../core/friends/position_queue.dart';
import '../core/incremental_analyzer.dart';
import '../core/motion_classifier.dart';
import '../core/track_point.dart';
import '../data/database.dart';
import '../data/settings.dart';

/// A location as delivered by the platform, before any filtering.
class RawFix {
  final int t;
  final double lat;
  final double lon;
  final double alt;
  final double speed;
  final double heading;
  final double accuracy;
  const RawFix({
    required this.t,
    required this.lat,
    required this.lon,
    required this.alt,
    required this.speed,
    required this.heading,
    required this.accuracy,
  });
}

/// What to tell the user when the location stream fails. The recorder keeps
/// retrying, so each text says what would make it work.
String gpsProblemText(Object error) {
  final text = '$error';
  if (text.contains('LOCATION_SETTINGS_CHANGE_FAILED')) {
    return "No GPS: turn on Location and its 'Location Accuracy' option in Android settings";
  }
  if (text.contains('LOCATION_SERVICES_NOT_AVAILABLE') || text.contains('LocationServiceDisabled')) {
    return 'No GPS: location is switched off';
  }
  if (text.contains('PermissionDenied') || text.contains('PERMISSION')) {
    return 'No GPS: location permission was removed';
  }
  return 'GPS problem: $text';
}

/// Starts the platform location stream. Called again after an error.
typedef LocationSource = Stream<RawFix> Function();

/// Events a [Recorder] reports to the UI. Plain maps, because on Android they
/// cross from the recording service's isolate to the UI isolate.
abstract class RecorderEvents {
  static const type = 'e';

  /// A fix arrived. `stored` says whether it was good enough to keep.
  static const fix = 'fix';

  /// Recording state: `session` id.
  static const started = 'started';
  static const stopped = 'stopped';

  /// GPS trouble: `msg` (null when it has cleared).
  static const problem = 'problem';

  /// Friend sharing status: `pending`, `memberGone`, `sharedAt`.
  static const share = 'share';

  /// [count] is the number of points stored in the recording so far, so the
  /// receiver can tell when it has missed some and must read the database.
  static Map<String, Object?> fixEvent(TrackPoint pt, {required bool stored, required int count}) => {
        'n': count,
        type: fix,
        't': pt.t,
        'lat': pt.lat,
        'lon': pt.lon,
        'alt': pt.alt,
        'spd': pt.speed,
        'acc': pt.accuracy,
        'hdg': pt.heading,
        'stored': stored,
      };

  static TrackPoint pointOf(Map<Object?, Object?> e) => TrackPoint(
        t: (e['t'] as num).toInt(),
        lat: (e['lat'] as num).toDouble(),
        lon: (e['lon'] as num).toDouble(),
        alt: (e['alt'] as num).toDouble(),
        speed: (e['spd'] as num).toDouble(),
        accuracy: (e['acc'] as num).toDouble(),
        heading: (e['hdg'] as num).toDouble(),
      );
}

/// Owns the GPS stream of a recording: filters fixes, writes each one to
/// SQLite immediately, keeps the recording classified and shares the position
/// with the friend group.
///
/// It lives wherever the location stream lives: inside the Android foreground
/// service's own isolate (so it survives the UI being swiped away), or in the
/// UI isolate on iOS (kept alive by background location updates).
class Recorder {
  final AppDatabase db;
  final AppSettings settings;
  final LocationSource source;
  final void Function(Map<String, Object?> event) emit;

  /// Directory for the friend-sharing queue file.
  final Directory supportDir;
  final FriendsApi Function() apiFactory;

  Recorder({
    required this.db,
    required this.settings,
    required this.source,
    required this.emit,
    required this.supportDir,
    FriendsApi Function()? apiFactory,
  }) : apiFactory = apiFactory ?? (() => HttpFriendsApi(userAgent: 'SkiTracker/1.0 (com.maxkendall.skitracker)'));

  /// Fixes with a worse reported accuracy are not stored.
  static const double maxAccuracyM = 40;

  final IncrementalAnalyzer analyzer = IncrementalAnalyzer();
  FriendSyncEngine? _sharer;
  StreamSubscription<RawFix>? _sub;
  Timer? _restartTimer;
  int? _sessionId;
  bool _running = false;
  int _lastStoredT = 0;
  int _stored = 0;
  DayStats _earlierToday = DayStats.empty;
  DateTime _lastAnalysisAt = DateTime.fromMillisecondsSinceEpoch(0);
  String? _lastShareStatus;
  int dbErrors = 0;

  bool get isRunning => _running;
  int? get sessionId => _sessionId;

  /// Today's totals: finished recordings plus this one (as of the last analysis).
  DayStats get todayStats => DayStats.combine([_earlierToday, analyzer.analysis.stats]);

  Activity get activity {
    _analyseIfStale(const Duration(seconds: 15));
    return analyzer.analysis.liveActivity(DateTime.now().millisecondsSinceEpoch);
  }

  /// Begin (or, after the process was killed, continue) the recording.
  Future<void> start() async {
    if (_running) return;
    final active = await db.activeSession();
    final sid = active?.id ?? await db.createSession(DateTime.now().millisecondsSinceEpoch);
    _sessionId = sid;
    if (active != null) {
      // Resuming: what was already recorded stays part of this recording.
      final existing = await db.pointsForSession(sid);
      analyzer.addAll(existing);
      _stored = existing.length;
      if (existing.isNotEmpty) _lastStoredT = existing.last.t;
    }
    try {
      final today = dayKey(DateTime.now());
      const classifier = MotionClassifier();
      _earlierToday = DayStats.combine([
        for (final t in await db.tracksForDay(today))
          if (t.sessionId != sid) classifier.analyze(t.points).stats,
      ]);
    } catch (_) {
      _earlierToday = DayStats.empty;
    }
    analyzer.update();
    await _setUpSharing(fresh: active == null);
    _running = true;
    _subscribe();
    emit({RecorderEvents.type: RecorderEvents.started, 'session': sid});
  }

  Future<void> _setUpSharing({required bool fresh}) async {
    final engine = FriendSyncEngine(
      api: apiFactory(),
      queue: PositionQueue(File(p.join(supportDir.path, 'friend_queue.json'))),
    );
    engine.tracking = true;
    engine.pollEnabled = false;
    engine.sharingEnabled = settings.sharingEnabled;
    engine.currentState = () => activityToWire(activity);
    await engine.init(settings.group);
    // Whatever an earlier recording could not send is history by now.
    if (fresh) await engine.queue.clear();
    _sharer = engine;
  }

  /// The user changed group, name or the sharing switch (possibly in another
  /// isolate): pick the new values up.
  Future<void> reloadSettings() async {
    await settings.reload();
    final engine = _sharer;
    if (engine == null) return;
    await engine.setCredentials(settings.group);
    await engine.setSharingEnabled(settings.sharingEnabled);
    _reportShareStatus();
  }

  void _subscribe() {
    _sub?.cancel();
    _sub = source().listen(
      _onFix,
      onError: (Object e) {
        emit({RecorderEvents.type: RecorderEvents.problem, 'msg': gpsProblemText(e)});
        _scheduleRestart();
      },
      onDone: _scheduleRestart,
      cancelOnError: false,
    );
  }

  /// The stream must never end while recording; if it does, start it again.
  void _scheduleRestart() {
    if (!_running) return;
    _restartTimer?.cancel();
    _restartTimer = Timer(const Duration(seconds: 10), () {
      if (_running) _subscribe();
    });
  }

  void _onFix(RawFix f) {
    if (!_running) return;
    if (!f.lat.isFinite || !f.lon.isFinite || !f.alt.isFinite) return;
    final speed = (f.speed.isFinite && f.speed >= 0) ? f.speed : -1.0;
    final pt = TrackPoint(
      t: f.t,
      lat: f.lat,
      lon: f.lon,
      alt: f.alt - settings.geoidOffsetM,
      speed: speed,
      accuracy: f.accuracy,
      heading: (f.heading.isFinite && f.heading >= 0 && speed > 0.5) ? f.heading : -1,
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    final usable = f.accuracy <= maxAccuracyM &&
        pt.t > _lastStoredT &&
        // A fix replayed from long ago (cached by the OS) must not enter the track.
        now - pt.t <= 120000;
    if (!usable) {
      emit(RecorderEvents.fixEvent(pt, stored: false, count: _stored));
      return;
    }
    _lastStoredT = pt.t;
    final sid = _sessionId;
    if (sid != null) {
      // Persist first, without waiting: sqflite queues the write natively.
      db.insertPoint(sid, pt).catchError((Object _) {
        dbErrors++;
        emit({RecorderEvents.type: RecorderEvents.problem, 'msg': 'Storage problem: $dbErrors points could not be saved'});
      });
    }
    _stored++;
    analyzer.add(pt);
    emit(RecorderEvents.fixEvent(pt, stored: true, count: _stored));

    final engine = _sharer;
    if (engine != null && engine.shareDue) {
      unawaited(engine
          .onPosition(SharedPosition(
            t: pt.t,
            lat: pt.lat,
            lon: pt.lon,
            alt: pt.alt,
            speed: pt.speed >= 0 ? pt.speed : null,
            heading: pt.heading >= 0 ? pt.heading : null,
            accuracy: pt.accuracy,
            state: activityToWire(activity),
          ))
          .then((_) => _reportShareStatus())
          .catchError((Object _) {}));
    }
  }

  void _analyseIfStale(Duration maxAge) {
    if (analyzer.isDirty && DateTime.now().difference(_lastAnalysisAt) >= maxAge) {
      analyzer.update();
      _lastAnalysisAt = DateTime.now();
    }
  }

  /// Call every few seconds: retries and heartbeats for friend sharing, and a
  /// periodic refresh of the classification (for [todayStats]).
  Future<void> tick({int? batteryPercent}) async {
    if (!_running) return;
    _analyseIfStale(const Duration(seconds: 30));
    final engine = _sharer;
    if (engine != null && engine.inGroup) {
      if (batteryPercent != null) engine.batteryPercent = batteryPercent;
      try {
        await engine.tick();
      } catch (_) {
        // Sharing trouble must never disturb the recording.
      }
      _reportShareStatus();
    }
  }

  void _reportShareStatus() {
    final engine = _sharer;
    if (engine == null) return;
    final status = '${engine.pendingCount}|${engine.membershipLost}|${engine.lastSharedAt?.millisecondsSinceEpoch}';
    if (status == _lastShareStatus) return;
    _lastShareStatus = status;
    emit({
      RecorderEvents.type: RecorderEvents.share,
      'pending': engine.pendingCount,
      'memberGone': engine.membershipLost,
      'sharedAt': engine.lastSharedAt?.millisecondsSinceEpoch,
    });
  }

  /// End the recording: stop GPS, close the session, send what is still queued.
  ///
  /// With [endSession] false only this recorder goes away (its service is being
  /// torn down by the system): the session stays open in the database and the
  /// next [start] continues it.
  Future<void> stop({bool endSession = true}) async {
    if (!_running) return;
    _running = false;
    _restartTimer?.cancel();
    await _sub?.cancel();
    _sub = null;
    final sid = _sessionId;
    _sessionId = null;
    if (!endSession) {
      _sharer?.dispose();
      _sharer = null;
      return;
    }
    if (sid != null) {
      try {
        await db.endSession(sid, DateTime.now().millisecondsSinceEpoch);
      } catch (_) {
        dbErrors++;
      }
    }
    final engine = _sharer;
    _sharer = null;
    if (engine != null) {
      try {
        // One last attempt so friends see where the day ended.
        await engine.syncNow().timeout(const Duration(seconds: 4));
      } catch (_) {}
      engine.dispose();
    }
    emit({RecorderEvents.type: RecorderEvents.stopped});
  }
}

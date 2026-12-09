import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/format.dart';
import '../core/friends/api.dart';
import '../core/friends/friend_sync.dart';
import '../core/friends/models.dart';
import '../core/friends/position_queue.dart';
import '../core/geo.dart';
import '../core/geoid.dart';
import '../core/gnss_fix.dart';
import '../core/incremental_analyzer.dart';
import '../core/lift_alert.dart';
import '../core/lift_progress.dart';
import '../core/recording_notice.dart';
import '../core/lift_lines.dart';
import '../core/motion_classifier.dart';
import '../core/track_point.dart';
import '../data/database.dart';
import '../data/settings.dart';
import 'barometer.dart';
import 'diagnostics.dart';
import 'gnss_log.dart';
import 'piste_service.dart';

/// A location as delivered by the platform, before any filtering.
class RawFix {
  final int t;
  final double lat;
  final double lon;
  final double alt;
  final double speed;
  final double heading;
  final double accuracy;

  /// How sure the source is of [speed], m/s; null where it does not say.
  /// Only kept for comparing sources.
  final double? speedAccuracy;
  const RawFix({
    required this.t,
    required this.lat,
    required this.lon,
    required this.alt,
    required this.speed,
    required this.heading,
    required this.accuracy,
    this.speedAccuracy,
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
        'prs': pt.pressure,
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
        pressure: (e['prs'] as num?)?.toDouble() ?? -1,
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

  /// The barometer, or null to record without pressure.
  final PressureSource? pressureSource;
  final Diagnostics? diagnostics;

  /// Given where the platform reports height above the ellipsoid (Android):
  /// the altitude correction then comes from the position. Null where the
  /// platform already reports height above sea level (iOS).
  final GeoidModel? geoid;

  /// Reads the lift lines of the map the classifier finds lifts by; null to
  /// read the piste data downloaded to [supportDir].
  final Future<LiftLines?> Function()? liftLines;

  /// Told when the lift being ridden is a minute, and half a minute, from
  /// its top (see [LiftAlertWatch]); null to give no such warnings. Only
  /// called while the "nearly at the top" setting is on.
  final void Function(LiftAlertDue due)? onLiftAlert;

  /// The satellite receiver's own fixes, kept beside the recording while the
  /// "Record raw GPS as well" setting is on (Android); null where there is no
  /// such second source. Never used for the recording itself.
  final RawGnssSource? rawGnssSource;

  Recorder({
    required this.db,
    required this.settings,
    required this.source,
    required this.emit,
    required this.supportDir,
    this.pressureSource,
    this.diagnostics,
    this.geoid,
    this.liftLines,
    this.onLiftAlert,
    this.rawGnssSource,
    FriendsApi Function()? apiFactory,
  }) : apiFactory = apiFactory ?? (() => HttpFriendsApi(userAgent: 'SkiTracker/1.0 (com.maxkendall.skitracker)'));

  /// Fixes with a worse reported accuracy are not stored.
  static const double maxAccuracyM = 40;

  /// A pause between two stored fixes longer than this goes into the
  /// diagnostics log.
  static const int gapLogMs = 60000;

  /// How often a line with the recording's counters is logged.
  static const Duration statusInterval = Duration(minutes: 10);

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

  /// Metres subtracted from the platform's altitude. One value for the whole
  /// recording (a step in altitude would look like a climb or a drop), chosen
  /// at its first fix.
  double? _altOffset;

  // For the diagnostics log: totals of this recorder, and what happened since
  // the last stored fix (to explain a gap when the next one is stored).
  BarometerSampler? _barometer;
  GnssLog? _gnssLog;
  TrackPoint? _lastStored;

  /// When the newest stored fix came in, by this phone's clock.
  DateTime? _lastStoredAt;
  final LiftAlertWatch _liftWatch = LiftAlertWatch();
  bool _ridingLift = false;
  int _storedHere = 0;
  int _withPressure = 0;
  final _Rejects _rejected = _Rejects();
  _Rejects _rejectedSinceStored = _Rejects();
  int _ticksSinceStored = 0;
  int _restartsSinceStored = 0;
  DateTime _startedAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastStatusAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _lastFixSeenAt;
  double _lastFixAccuracy = -1;
  int? _batteryLoggedBelow;

  bool get isRunning => _running;
  int? get sessionId => _sessionId;

  /// Today's totals: finished recordings plus this one (as of the last analysis).
  DayStats get todayStats => DayStats.combine([_earlierToday, analyzer.analysis.stats]);

  /// What the ongoing notification should say right now.
  ({String title, String text}) get notice {
    _analyseIfStale(const Duration(seconds: 10));
    final a = analyzer.analysis;
    final now = DateTime.now().millisecondsSinceEpoch;
    final act = a.liveActivity(now);
    final day = todayStats;
    final last = a.segments.isEmpty ? null : a.segments.last;
    LiftProgress? lift;
    final lines = analyzer.lines;
    if (act == Activity.lift && last != null && last.type == SegmentType.lift && lines != null) {
      // Worked out once per analysis: its arrival times are clock times.
      if (!identical(a, _progressFor)) {
        _progressFor = a;
        try {
          _progress = LiftProgress.of(lines: lines, pts: a.points, altitude: a.altitude, board: last.startIndex);
        } catch (_) {
          _progress = null;
        }
      }
      lift = _progress;
    }
    Segment? lastRun;
    for (final s in a.segments.reversed) {
      if (s.type == SegmentType.run) {
        lastRun = s;
        break;
      }
    }
    return recordingNotice(
      day: day,
      activity: act,
      nowMs: now,
      lift: lift,
      lastRun: lastRun,
      runNumber: last != null && last.type == SegmentType.run ? (day.runCount < 1 ? 1 : day.runCount) : day.runCount + 1,
    );
  }

  TrackAnalysis? _progressFor;
  LiftProgress? _progress;

  Activity get activity {
    _analyseIfStale(const Duration(seconds: 15));
    return analyzer.analysis.liveActivity(DateTime.now().millisecondsSinceEpoch);
  }

  void _log(String kind, String message, {Duration? atMostEvery}) =>
      diagnostics?.log(kind, message, atMostEvery: atMostEvery);

  /// Begin (or, after the process was killed, continue) the recording.
  /// [by] says who asked, for the diagnostics log.
  Future<void> start({String by = 'the app'}) async {
    if (_running) return;
    final active = await db.activeSession();
    final sid = active?.id ?? await db.createSession(DateTime.now().millisecondsSinceEpoch);
    _sessionId = sid;
    _altOffset = null;
    if (active != null) {
      // Resuming: what was already recorded stays part of this recording.
      final existing = await db.pointsForSession(sid);
      analyzer.addAll(existing);
      _stored = existing.length;
      if (existing.isNotEmpty) {
        _lastStoredT = existing.last.t;
        _lastStored = existing.last;
      }
      // Keep correcting altitude the way this recording started. A recording
      // begun by a build that did not write its offset down used the setting.
      _altOffset = active.altOffset ?? (existing.isEmpty ? null : settings.geoidOffsetM);
      final ago = existing.isEmpty
          ? ''
          : ', the last one ${formatSpan(DateTime.now().millisecondsSinceEpoch - existing.last.t)} ago';
      _log(DiagKind.recResume, 'Recording #$sid continued by $by: ${existing.length} points so far$ago');
    } else {
      _log(DiagKind.recStart, 'Recording #$sid started by $by');
    }
    try {
      _earlierToday = await _statsBefore(sid, null);
    } catch (_) {
      _earlierToday = DayStats.empty;
    }
    analyzer.update();
    await _setUpSharing(fresh: active == null);
    _running = true;
    _startedAt = _lastStatusAt = DateTime.now();
    _startBarometer();
    _subscribe();
    _applyRawGps();
    emit({RecorderEvents.type: RecorderEvents.started, 'session': sid});
    // Beside the recording, never before it: reading the map takes a moment.
    unawaited(_useLiftLines(sid));
  }

  /// Today's finished recordings, classified.
  Future<DayStats> _statsBefore(int sid, LiftLines? lines) async {
    const classifier = MotionClassifier();
    return DayStats.combine([
      for (final t in await db.tracksForDay(dayKey(DateTime.now())))
        if (t.sessionId != sid) classifier.analyze(t.points, lines: lines).stats,
    ]);
  }

  /// With the lift lines of the downloaded piste data the totals are the ones
  /// the app shows. No piste data, or anything wrong with it: the recording
  /// is classified without, as it was until they arrived.
  Future<void> _useLiftLines(int sid) async {
    try {
      final lines = await (liftLines ?? _readLiftLines)();
      if (lines == null || lines.isEmpty || !_running || _sessionId != sid) return;
      analyzer.lines = lines;
      analyzer.update();
      _earlierToday = await _statsBefore(sid, lines);
    } catch (_) {
      // Classified without the lines, or with them for this recording only.
    }
  }

  Future<LiftLines?> _readLiftLines() async {
    final pistes = PisteService(supportDir);
    try {
      // Skips what it cannot read, and decodes off this isolate.
      await pistes.load();
    } finally {
      pistes.client.close();
    }
    final index = pistes.index;
    return index == null ? null : LiftLines(index.ways);
  }

  Future<void> _setUpSharing({required bool fresh}) async {
    final engine = FriendSyncEngine(
      api: apiFactory(),
      queue: PositionQueue(File(p.join(supportDir.path, 'friend_queue.json'))),
    );
    engine.tracking = true;
    engine.pollEnabled = false;
    engine.sharingEnabled = settings.sharingEnabled;
    engine.currentActivity = () => activity;
    // Our day so far rides along with each position, for the group leaderboard.
    engine.currentStats = () => SharedDayStats.fromDayStats(todayStats, day: dayKey(DateTime.now()));
    await engine.init(settings.group);
    // Whatever an earlier recording could not send is history by now.
    if (fresh) await engine.queue.clear();
    _sharer = engine;
  }

  /// The user changed group, name or the sharing switch (possibly in another
  /// isolate): pick the new values up.
  Future<void> reloadSettings() async {
    await settings.reload();
    _applyRawGps();
    final engine = _sharer;
    if (engine == null) return;
    await engine.setCredentials(settings.group);
    await engine.setSharingEnabled(settings.sharingEnabled);
    _reportShareStatus();
  }

  /// Pressure is recorded when the phone has a barometer. Without one, or if
  /// anything about it fails, the recording is exactly what it was before.
  void _startBarometer() {
    final source = pressureSource;
    if (source == null) return;
    try {
      _barometer = BarometerSampler(
        source,
        onStatus: (status) => _log(DiagKind.barometer, 'Barometer $status'),
      )..start();
    } catch (e) {
      _barometer = null;
      _log(DiagKind.barometer, 'Barometer could not be started: $e');
    }
  }

  /// Starts or stops keeping the satellite receiver's own fixes, as the
  /// setting says. They are a passenger: whatever goes wrong with them is
  /// logged, and the recording is exactly what it is without them.
  void _applyRawGps() {
    try {
      final source = rawGnssSource;
      final sid = _sessionId;
      final log = _gnssLog;
      final wanted = source != null && sid != null && _running && settings.recordRawGps;
      if (wanted && log == null) {
        _gnssLog = GnssLog(db, source, onStatus: (status) => _log(DiagKind.rawGps, 'Raw GPS $status'))..start(sid);
      } else if (!wanted && log != null) {
        _gnssLog = null;
        _log(DiagKind.rawGps, 'Raw GPS switched off: ${log.summary}');
        unawaited(log.stop());
      }
    } catch (e) {
      _log(DiagKind.rawGps, 'Raw GPS could not be started: $e');
    }
  }

  /// The fused fix as it came, before anything here filters or corrects it,
  /// goes beside the receiver's own fixes so the two can be compared from one
  /// table. Only while those are kept, and never worth a fix.
  void _keepAsDelivered(RawFix f) {
    final log = _gnssLog;
    if (log == null) return;
    try {
      if (!f.lat.isFinite || !f.lon.isFinite) return;
      final fix = GnssFix(
        source: GnssSource.fused,
        t: f.t,
        receivedAt: DateTime.now().millisecondsSinceEpoch,
        lat: f.lat,
        lon: f.lon,
        // The fused plugin reports 0 for what it was not given.
        alt: f.alt.isFinite && f.alt != 0 ? f.alt : null,
        accuracy: _positive(f.accuracy),
        speed: f.speed.isFinite ? f.speed : null,
        speedAccuracy: _positive(f.speedAccuracy),
        bearing: f.heading.isFinite ? f.heading : null,
      );
      // Once the fix itself has been dealt with: the recording's own write
      // goes to the database first.
      scheduleMicrotask(() => log.keep(fix));
    } catch (_) {
      // The comparison goes without this one.
    }
  }

  static double? _positive(double? v) => v != null && v.isFinite && v > 0 ? v : null;

  String? _rawGpsStatus() {
    try {
      final log = _gnssLog;
      if (log != null) return log.summary;
      if (rawGnssSource == null) return null;
      return settings.recordRawGps ? 'raw GPS not running' : 'raw GPS switched off';
    } catch (_) {
      return null;
    }
  }

  double _pressureFor(int fixT) {
    try {
      return _barometer?.pressureFor(fixT) ?? -1;
    } catch (_) {
      return -1;
    }
  }

  void _subscribe() {
    _sub?.cancel();
    _sub = source().listen(
      _onFix,
      onError: (Object e) {
        emit({RecorderEvents.type: RecorderEvents.problem, 'msg': gpsProblemText(e)});
        _log(DiagKind.gpsError, 'Location stream failed: $e', atMostEvery: const Duration(minutes: 5));
        _scheduleRestart();
      },
      onDone: () {
        if (_running) {
          _log(DiagKind.gpsError, 'Location stream ended by itself', atMostEvery: const Duration(minutes: 5));
        }
        _scheduleRestart();
      },
      cancelOnError: false,
    );
  }

  /// The stream must never end while recording; if it does, start it again.
  void _scheduleRestart() {
    if (!_running) return;
    _restartTimer?.cancel();
    _restartTimer = Timer(const Duration(seconds: 10), () {
      if (!_running) return;
      _restartsSinceStored++;
      _log(DiagKind.gpsRestart, 'Location stream started again', atMostEvery: const Duration(minutes: 5));
      _subscribe();
    });
  }

  void _onFix(RawFix f) {
    if (!_running) return;
    _keepAsDelivered(f);
    if (!f.lat.isFinite || !f.lon.isFinite || !f.alt.isFinite) {
      _reject((r) => r.invalid++);
      return;
    }
    _lastFixSeenAt = DateTime.now();
    _lastFixAccuracy = f.accuracy;
    final speed = (f.speed.isFinite && f.speed >= 0) ? f.speed : -1.0;
    final now = DateTime.now().millisecondsSinceEpoch;
    final accurate = f.accuracy <= maxAccuracyM;
    final inOrder = f.t > _lastStoredT;
    // A fix replayed from long ago (cached by the OS) must not enter the track.
    final recent = now - f.t <= 120000;
    final accepted = accurate && inOrder && recent;
    // The correction is fixed for the whole recording, so it is only taken
    // from a position we trust: never from a stale or wild first fix.
    final altOffset = accepted ? (_altOffset ??= _chooseAltOffset(f.lat, f.lon)) : (_altOffset ?? settings.geoidOffsetM);
    final pt = TrackPoint(
      t: f.t,
      lat: f.lat,
      lon: f.lon,
      alt: f.alt - altOffset,
      speed: speed,
      accuracy: f.accuracy,
      heading: (f.heading.isFinite && f.heading >= 0 && speed > 0.5) ? f.heading : -1,
      pressure: _pressureFor(f.t),
    );
    if (!accepted) {
      _reject((r) {
        if (!accurate) {
          r.inaccurate++;
          if (f.accuracy.isFinite && (r.bestAccuracy < 0 || f.accuracy < r.bestAccuracy)) r.bestAccuracy = f.accuracy;
        } else if (!recent) {
          r.stale++;
        } else {
          r.outOfOrder++;
        }
      });
      emit(RecorderEvents.fixEvent(pt, stored: false, count: _stored));
      return;
    }
    _lastStoredT = pt.t;
    final sid = _sessionId;
    if (sid != null) {
      // Persist first, without waiting: sqflite queues the write natively.
      db.insertPoint(sid, pt).catchError((Object e) {
        dbErrors++;
        emit({RecorderEvents.type: RecorderEvents.problem, 'msg': 'Storage problem: $dbErrors points could not be saved'});
        _log(DiagKind.dbError, 'A point could not be saved ($dbErrors so far): $e',
            atMostEvery: const Duration(minutes: 2));
      });
    }
    _stored++;
    _lastStoredAt = DateTime.now();
    try {
      _noteStored(pt);
    } catch (_) {
      // Bookkeeping for the diagnostics log only: never worth a fix.
    }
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
            activity: activity,
          ))
          .then((_) => _reportShareStatus())
          .catchError((Object _) {}));
    }
  }

  /// The altitude correction for a recording that starts at [lat], [lon]:
  /// the value typed into Settings if there is one, else the geoid height
  /// there, else the platform default.
  double _chooseAltOffset(double lat, double lon) {
    double offset = settings.geoidOffsetM;
    String how = settings.geoidOffsetIsManual ? 'fixed value from Settings' : 'default for this platform';
    final model = geoid;
    if (!settings.geoidOffsetIsManual && model != null) {
      try {
        // Whole decimetres: the model is not better than that anyway.
        offset = (model.undulation(lat, lon) * 10).round() / 10;
        how = 'automatic: sea level is that far above the GPS ellipsoid here';
      } catch (e) {
        how = 'default, the geoid model failed: $e';
      }
    }
    final sid = _sessionId;
    if (sid != null) {
      try {
        unawaited(db.setSessionAltOffset(sid, offset).catchError((Object e) {
          _log(DiagKind.dbError, 'The altitude correction of recording #$sid could not be saved: $e');
        }));
      } catch (_) {
        // Only a note for later; the points themselves are what matters.
      }
    }
    _log(DiagKind.altitude, 'Altitude correction for recording #$sid: ${offset.toStringAsFixed(1)} m ($how)');
    return offset;
  }

  void _reject(void Function(_Rejects r) count) {
    count(_rejected);
    count(_rejectedSinceStored);
  }

  /// Bookkeeping for the diagnostics log when [pt] is about to be stored: a
  /// long pause since the previous stored fix is written down together with
  /// everything that can explain it. Rejected fixes are only ever counted.
  void _noteStored(TrackPoint pt) {
    final prev = _lastStored;
    if (prev != null && pt.t - prev.t > gapLogMs) {
      final moved = haversine(prev.lat, prev.lon, pt.lat, pt.lon);
      final b = StringBuffer('No stored fix for ${formatSpan(pt.t - prev.t)}, moved ${moved.round()} m');
      if (_storedHere == 0) {
        b.write('; the recorder was restarted in between');
      } else {
        final r = _rejectedSinceStored;
        b.write('; meanwhile ${r.total} fixes rejected');
        if (r.total > 0) b.write(' (${r.describe()})');
        // The recorder is ticked every 5 s. Far less running time than the
        // pause means the whole process was frozen or asleep.
        b.write(', recorder ran about ${formatSpan(_ticksSinceStored * 5000)} of it');
        if (_restartsSinceStored > 0) b.write(', location stream restarted $_restartsSinceStored times');
      }
      _log(DiagKind.gap, b.toString());
    }
    _lastStored = pt;
    _storedHere++;
    if (pt.pressure >= 0) _withPressure++;
    _rejectedSinceStored = _Rejects();
    _ticksSinceStored = 0;
    _restartsSinceStored = 0;
  }

  String _statusText({int? batteryPercent}) {
    final seen = _lastFixSeenAt;
    final b = StringBuffer('$_stored points in the recording, $_storedHere stored by this recorder'
        ' ($_withPressure with pressure), ${_rejected.total} rejected');
    if (_rejected.total > 0) b.write(' (${_rejected.describe()})');
    if (seen == null) {
      b.write(', no fix received yet');
    } else {
      b.write(', last fix ${formatSpan(DateTime.now().difference(seen).inMilliseconds)} ago');
      if (_lastFixAccuracy.isFinite && _lastFixAccuracy >= 0) b.write(' at ${_lastFixAccuracy.round()} m accuracy');
    }
    if (batteryPercent != null) b.write(', battery $batteryPercent %');
    if (dbErrors > 0) b.write(', $dbErrors POINTS COULD NOT BE SAVED');
    final raw = _rawGpsStatus();
    if (raw != null) b.write('; $raw');
    return b.toString();
  }

  void _logBattery(int percent) {
    for (final threshold in const [5, 10, 20]) {
      if (percent <= threshold) {
        final logged = _batteryLoggedBelow;
        if (logged == null || threshold < logged) {
          _batteryLoggedBelow = threshold;
          _log(DiagKind.battery, 'Battery low: $percent %');
        }
        return;
      }
    }
    // Charged again: a later drop is news once more.
    if (percent > 25) _batteryLoggedBelow = null;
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
    _ticksSinceStored++;
    if (batteryPercent != null) _logBattery(batteryPercent);
    final now = DateTime.now();
    if (now.difference(_lastStatusAt) >= statusInterval || now.isBefore(_lastStatusAt)) {
      _lastStatusAt = now;
      _log(DiagKind.recStatus, _statusText(batteryPercent: batteryPercent));
    }
    // On a lift whose top is watched for, the classification follows the
    // ride tick by tick; otherwise a look now and then is enough.
    _analyseIfStale(Duration(seconds: !_watchesLifts ? 30 : (_ridingLift ? 0 : 15)));
    _watchLift();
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

  bool get _watchesLifts => onLiftAlert != null && settings.liftAlerts && analyzer.lines != null;

  /// Gives the warnings that the lift being ridden is nearly at its top.
  /// Called at every tick, so they come on time between fixes too.
  void _watchLift() {
    final last = _lastStored, lastAt = _lastStoredAt;
    final lines = analyzer.lines;
    if (!_watchesLifts || lines == null || last == null || lastAt == null) {
      _ridingLift = false;
      return;
    }
    try {
      final a = analyzer.analysis;
      // The fixes' own clock, carried on by how long ago the newest came in.
      final since = DateTime.now().difference(lastAt).inMilliseconds;
      final due = _liftWatch.check(a, lines, last.t + (since < 0 ? 0 : since));
      _ridingLift = LiftAlertWatch.ridden(a) != null;
      if (due == null) return;
      final p = due.progress;
      _log(
          DiagKind.liftAlert,
          '${liftAlertTitle(due.alert, descends: p.descends)}${p.name == null ? '' : ' of ${p.name}'}: '
          '${p.remainingM.round()} m of ${p.lengthM.round()} m to go at ${p.speed?.toStringAsFixed(1)} m/s');
      onLiftAlert?.call(due);
    } catch (_) {
      // A warning is a nicety: never worth a recording.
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
  /// next [start] continues it. [by] says who asked, for the diagnostics log.
  Future<void> stop({bool endSession = true, String by = 'the app'}) async {
    if (!_running) return;
    _running = false;
    _restartTimer?.cancel();
    await _sub?.cancel();
    _sub = null;
    final barometer = _barometer;
    _barometer = null;
    unawaited(barometer?.stop());
    final gnssLog = _gnssLog;
    unawaited(gnssLog?.stop());
    final sid = _sessionId;
    _sessionId = null;
    _log(
        DiagKind.recStop,
        'Recording #$sid ${endSession ? 'ended' : 'left open'} by $by after '
        '${formatSpan(DateTime.now().difference(_startedAt).inMilliseconds)}: ${_statusText()}');
    _gnssLog = null;
    if (!endSession) {
      _sharer?.dispose();
      _sharer = null;
      return;
    }
    if (sid != null) {
      try {
        await db.endSession(sid, DateTime.now().millisecondsSinceEpoch);
      } catch (e) {
        dbErrors++;
        _log(DiagKind.dbError, 'Recording #$sid could not be closed: $e');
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

/// Fixes that were not stored, by reason.
class _Rejects {
  int inaccurate = 0;
  int stale = 0;
  int outOfOrder = 0;
  int invalid = 0;

  /// Best accuracy among the fixes rejected as too inaccurate (m), or -1.
  double bestAccuracy = -1;

  int get total => inaccurate + stale + outOfOrder + invalid;

  String describe() => [
        if (inaccurate > 0) '$inaccurate too inaccurate${bestAccuracy >= 0 ? ', best ${bestAccuracy.round()} m' : ''}',
        if (stale > 0) '$stale too old',
        if (outOfOrder > 0) '$outOfOrder out of order',
        if (invalid > 0) '$invalid without a position',
      ].join('; ');
}

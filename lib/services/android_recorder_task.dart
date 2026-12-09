import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:path_provider/path_provider.dart';

import '../core/format.dart' as format;
import '../data/database.dart';
import '../data/settings.dart';
import 'barometer.dart';
import 'diagnostics.dart';
import 'geoid_asset.dart';
import 'lift_alert_notifier.dart';
import 'location_sources.dart';
import 'recorder.dart';

/// Messages the UI sends to the recording service.
abstract class RecorderCommands {
  static const stop = 'stop';
  static const reloadSettings = 'reload';
}

const recorderStopButtonId = 'stop';
const recorderNotificationTitle = 'Fall Line';

/// Entry point of the Android recording service. It runs in the service's own
/// Flutter engine and isolate, which Android keeps alive (foreground service of
/// type "location") after the app is swiped away from Recents.
@pragma('vm:entry-point')
void recorderServiceMain() {
  FlutterForegroundTask.setTaskHandler(RecorderTaskHandler());
}

class RecorderTaskHandler extends TaskHandler {
  Recorder? _recorder;
  Diagnostics? _diagnostics;
  final Battery _battery = Battery();
  int? _batteryPercent;
  DateTime _batteryReadAt = DateTime.fromMillisecondsSinceEpoch(0);
  String? _shownText;
  bool _stopping = false;
  final LiftAlertNotifier _liftAlerts = LiftAlertNotifier();

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    try {
      await _start(starter);
    } catch (e) {
      // Without this the UI would only see a recording that never starts.
      _diagnostics?.log(DiagKind.error, 'The recording service failed to start: $e');
      FlutterForegroundTask.sendDataToMain(
          <String, Object?>{RecorderEvents.type: RecorderEvents.problem, 'msg': 'The recorder could not start: $e'});
      if (_recorder?.isRunning != true) {
        // A service that stays up without a recorder would keep showing
        // "Recording" and stop the app from starting a working one. Stopped,
        // the recording stays open and the app restarts it when next opened.
        try {
          await FlutterForegroundTask.stopService();
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<void> _start(TaskStarter starter) async {
    final settings = AppSettings();
    await settings.load();
    // The notification speaks the units the app is set to.
    format.useMiles = settings.useMiles;
    final db = AppDatabase();
    await db.openRetrying();
    final diagnostics = _diagnostics = Diagnostics(db, source: 'service');
    final bySystem = starter == TaskStarter.system;
    final active = await db.activeSession();
    if (bySystem) {
      diagnostics.log(
          DiagKind.serviceRestart,
          'Android restarted the recording service by itself'
          '${active == null ? ', but no recording is open: stopping again' : ' (it had been killed mid-recording)'}');
    } else {
      diagnostics.log(DiagKind.serviceStart, 'Recording service started by the app');
    }
    if (bySystem && active == null) {
      // Android brought the service back although no recording is open
      // (it was stopped in the meantime): nothing to do.
      await FlutterForegroundTask.stopService();
      return;
    }
    // Phone, permissions and battery settings as they are right now; several
    // platform calls, so it runs beside the recording, not before it.
    unawaited(diagnostics.prune().then((_) => diagnostics.logEnvironment()));
    final recorder = Recorder(
      db: db,
      settings: settings,
      source: androidServiceLocationSource,
      emit: FlutterForegroundTask.sendDataToMain,
      supportDir: await getApplicationSupportDirectory(),
      pressureSource: platformPressureSource,
      diagnostics: diagnostics,
      // Android reports height above the ellipsoid, not above sea level.
      geoid: await loadGeoidModel(),
      // From here, not from the app: it is felt with the app swiped away.
      onLiftAlert: (due) => _liftAlerts.present(due, chime: settings.liftAlertChime),
      // A second source beside the fused one, for comparing the two.
      rawGnssSource: androidRawGnssSource,
    );
    _recorder = recorder;
    await recorder.start(by: bySystem ? 'Android (service restart)' : 'the app');
    _showStats();
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    unawaited(_tick());
  }

  Future<void> _tick() async {
    final recorder = _recorder;
    if (recorder == null || !recorder.isRunning) return;
    final now = DateTime.now();
    if (now.difference(_batteryReadAt) >= const Duration(seconds: 60)) {
      _batteryReadAt = now;
      try {
        _batteryPercent = await _battery.batteryLevel;
      } catch (_) {
        // Unknown battery level just means the normal sharing interval.
      }
    }
    await recorder.tick(batteryPercent: _batteryPercent);
    _showStats();
  }

  void _showStats() {
    final recorder = _recorder;
    if (recorder == null || !recorder.isRunning) return;
    final n = recorder.notice;
    final shown = '${n.title}\n${n.text}';
    if (shown == _shownText) return;
    _shownText = shown;
    unawaited(FlutterForegroundTask.updateService(notificationTitle: n.title, notificationText: n.text));
  }

  @override
  void onReceiveData(Object data) {
    if (data == RecorderCommands.stop) {
      unawaited(_stopForGood('STOP in the app'));
    } else if (data == RecorderCommands.reloadSettings) {
      unawaited(_recorder?.reloadSettings().then((_) {
        final s = _recorder?.settings;
        if (s != null) format.useMiles = s.useMiles;
      }).catchError((Object _) {}));
    }
  }

  @override
  void onNotificationButtonPressed(String id) {
    if (id == recorderStopButtonId) unawaited(_stopForGood('Stop on the notification'));
  }

  /// The user ended the day (STOP in the app or on the notification).
  Future<void> _stopForGood(String by) async {
    if (_stopping) return;
    _stopping = true;
    try {
      await _recorder?.stop(by: by);
    } finally {
      await FlutterForegroundTask.stopService();
    }
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    // Reached after a user stop (already handled) or when Android tears the
    // service down by itself. In the second case the recording stays open so
    // that the restarted service, or the app when next opened, continues it.
    final recorder = _recorder;
    if (recorder != null && recorder.isRunning) {
      _diagnostics?.log(
          DiagKind.serviceEnd,
          'Android is destroying the recording service while recording'
          '${isTimeout ? ' (foreground service time limit reached)' : ''}');
      await recorder.stop(endSession: false, by: 'Android (service destroyed)');
    } else {
      _diagnostics?.log(DiagKind.serviceEnd, 'Recording service stopped');
    }
  }
}

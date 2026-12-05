import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:path_provider/path_provider.dart';

import '../core/format.dart';
import '../data/database.dart';
import '../data/settings.dart';
import 'location_sources.dart';
import 'recorder.dart';

/// Messages the UI sends to the recording service.
abstract class RecorderCommands {
  static const stop = 'stop';
  static const reloadSettings = 'reload';
}

const recorderStopButtonId = 'stop';
const recorderNotificationTitle = 'Ski Tracker';

/// Entry point of the Android recording service. It runs in the service's own
/// Flutter engine and isolate, which Android keeps alive (foreground service of
/// type "location") after the app is swiped away from Recents.
@pragma('vm:entry-point')
void recorderServiceMain() {
  FlutterForegroundTask.setTaskHandler(RecorderTaskHandler());
}

class RecorderTaskHandler extends TaskHandler {
  Recorder? _recorder;
  final Battery _battery = Battery();
  int? _batteryPercent;
  DateTime _batteryReadAt = DateTime.fromMillisecondsSinceEpoch(0);
  String? _shownText;
  bool _stopping = false;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    final settings = AppSettings();
    await settings.load();
    final db = AppDatabase();
    await db.open();
    if (starter == TaskStarter.system && await db.activeSession() == null) {
      // Android brought the service back although no recording is open
      // (it was stopped in the meantime): nothing to do.
      await FlutterForegroundTask.stopService();
      return;
    }
    final recorder = Recorder(
      db: db,
      settings: settings,
      source: androidServiceLocationSource,
      emit: FlutterForegroundTask.sendDataToMain,
      supportDir: await getApplicationSupportDirectory(),
    );
    _recorder = recorder;
    await recorder.start();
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
    final stats = recorder.todayStats;
    final text = recordingNotificationText(runs: stats.runCount, verticalM: stats.verticalDescentM);
    if (text == _shownText) return;
    _shownText = text;
    unawaited(FlutterForegroundTask.updateService(notificationTitle: recorderNotificationTitle, notificationText: text));
  }

  @override
  void onReceiveData(Object data) {
    if (data == RecorderCommands.stop) {
      unawaited(_stopForGood());
    } else if (data == RecorderCommands.reloadSettings) {
      unawaited(_recorder?.reloadSettings().catchError((Object _) {}));
    }
  }

  @override
  void onNotificationButtonPressed(String id) {
    if (id == recorderStopButtonId) unawaited(_stopForGood());
  }

  /// The user ended the day (STOP in the app or on the notification).
  Future<void> _stopForGood() async {
    if (_stopping) return;
    _stopping = true;
    try {
      await _recorder?.stop();
    } finally {
      await FlutterForegroundTask.stopService();
    }
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    // Reached after a user stop (already handled) or when Android tears the
    // service down by itself. In the second case the recording stays open so
    // that the restarted service, or the app when next opened, continues it.
    await _recorder?.stop(endSession: false);
  }
}

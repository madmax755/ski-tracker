import 'dart:async';
import 'dart:io';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../data/database.dart';
import '../data/settings.dart';
import 'android_recorder_task.dart';
import 'barometer.dart';
import 'diagnostics.dart';
import 'lift_alert_notifier.dart';
import 'location_sources.dart';
import 'recorder.dart';

typedef RecorderEventHandler = void Function(RecorderEvent event);

/// How the UI reaches the [Recorder], wherever it runs.
abstract class RecorderLink {
  /// Receives everything the recorder reports.
  RecorderEventHandler? onEvent;

  Future<bool> isRunning();

  /// Start the recorder (it continues the open session if there is one).
  /// Returns an error text, or null when it is starting.
  Future<String?> start();

  /// End the recording for good.
  Future<void> stop();

  /// Group, name, the sharing switch or the lift warnings changed: the
  /// recorder must re-read them.
  Future<void> settingsChanged();
}

/// Android: the recorder lives in a foreground service with its own isolate,
/// so it carries on when the activity is destroyed or swiped away.
class AndroidServiceLink extends RecorderLink {
  Completer<void>? _stopped;

  AndroidServiceLink() {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'recording',
        channelName: 'Ski day recording',
        channelDescription: 'Shown while your ski day is being recorded.',
        // LOW: always visible in the shade and status bar, but silent.
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
        onlyAlertOnce: true,
        showWhen: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(showNotification: false, playSound: false),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(5000),
        autoRunOnBoot: false,
        allowWakeLock: true,
        allowWifiLock: false,
        allowAutoRestart: true,
        stopWithTask: false,
      ),
    );
    FlutterForegroundTask.addTaskDataCallback(_onData);
  }

  void _onData(Object data) {
    final event = RecorderEvent.fromWire(data);
    if (event == null) return;
    if (event is RecordingStopped) {
      final c = _stopped;
      if (c != null && !c.isCompleted) c.complete();
    }
    onEvent?.call(event);
  }

  @override
  Future<bool> isRunning() => FlutterForegroundTask.isRunningService;

  @override
  Future<String?> start() async {
    if (await FlutterForegroundTask.isRunningService) return null;
    await _preflight();
    final result = await FlutterForegroundTask.startService(
      serviceId: 4201,
      serviceTypes: const [ForegroundServiceTypes.location],
      notificationTitle: recorderNotificationTitle,
      notificationText: 'Recording',
      notificationIcon: const NotificationIcon(metaDataName: 'com.maxkendall.skitracker.RECORDING_ICON'),
      notificationButtons: const [NotificationButton(id: recorderStopButtonId, text: 'Stop')],
      callback: recorderServiceMain,
    );
    return switch (result) {
      ServiceRequestSuccess() => null,
      ServiceRequestFailure(:final error) => '$error',
    };
  }

  /// Open the same location request once from the UI. If Android's location
  /// settings do not allow it, this is what makes the system offer its
  /// "turn on location accuracy" dialog; the service has no activity to show
  /// it with and would only be able to retry. Never blocks the start: with the
  /// dialog still open the service simply retries until the answer is yes.
  Future<void> _preflight() async {
    try {
      await androidServiceLocationSource().first.timeout(const Duration(seconds: 3));
    } catch (_) {
      // No fix yet, or settings refused: the recorder reports what is wrong.
    }
  }

  @override
  Future<void> stop() async {
    if (!await FlutterForegroundTask.isRunningService) return;
    final stopped = _stopped = Completer<void>();
    // Ask the recorder to close the session itself (and send the last
    // position); it then stops its own service.
    FlutterForegroundTask.sendDataToTask(RecorderCommand.stop.wire);
    try {
      await stopped.future.timeout(const Duration(seconds: 6));
    } on TimeoutException {
      // Not answering: take the service down anyway.
    }
    _stopped = null;
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
  }

  @override
  Future<void> settingsChanged() async {
    if (await FlutterForegroundTask.isRunningService) {
      FlutterForegroundTask.sendDataToTask(RecorderCommand.reloadSettings.wire);
    }
  }
}

/// iOS (and anything else): the recorder runs in the UI isolate, which iOS
/// keeps running in the background while location updates are active.
class LocalRecorderLink extends RecorderLink {
  final AppDatabase db;
  final AppSettings settings;
  final Directory supportDir;
  final LocationSource source;
  final PressureSource? pressureSource;
  final Diagnostics? diagnostics;

  /// Shows the "nearly at the top" warnings; null to give none.
  final LiftAlertNotifier? liftAlerts;
  final Battery _battery = Battery();

  Recorder? _recorder;
  Timer? _timer;
  int _ticks = 0;
  int? _batteryPercent;

  LocalRecorderLink({
    required this.db,
    required this.settings,
    required this.supportDir,
    LocationSource? source,
    this.pressureSource = platformPressureSource,
    this.diagnostics,
    this.liftAlerts,
  }) : source = source ?? appleLocationSource;

  @override
  Future<bool> isRunning() async => _recorder?.isRunning ?? false;

  @override
  Future<String?> start() async {
    if (_recorder?.isRunning ?? false) return null;
    final recorder = Recorder(
      db: db,
      settings: settings,
      source: source,
      emit: (e) => onEvent?.call(e),
      supportDir: supportDir,
      pressureSource: pressureSource,
      diagnostics: diagnostics,
      onLiftAlert: liftAlerts == null ? null : (due) => liftAlerts?.present(due, chime: settings.liftAlertChime),
    );
    _recorder = recorder;
    try {
      await recorder.start();
    } catch (e) {
      _recorder = null;
      diagnostics?.log(DiagKind.error, 'The recorder failed to start: $e');
      return '$e';
    }
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _tick());
    return null;
  }

  Future<void> _tick() async {
    final recorder = _recorder;
    if (recorder == null) return;
    if (_ticks++ % 12 == 0) {
      try {
        _batteryPercent = await _battery.batteryLevel;
      } catch (_) {
        // No battery reading: the last one stands.
      }
    }
    await recorder.tick(batteryPercent: _batteryPercent);
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    final recorder = _recorder;
    _recorder = null;
    await recorder?.stop(by: 'STOP in the app');
  }

  @override
  Future<void> settingsChanged() async {
    // Same isolate, same settings object: only the engine needs telling.
    await _recorder?.reloadSettings();
  }
}

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'package:raw_gnss/raw_gnss.dart';

import '../core/lift_alert.dart';

/// How the phone buzzes for each warning, as Android takes it: a wait, then
/// on and off in turn, in milliseconds. Both are a run of short sharp
/// bursts, which is neither the one or two buzzes of a message nor the long
/// pulses of a call: five with a beat between them a minute out, seven
/// close together at half a minute.
const liftAlertBuzz = <LiftAlert, List<int>>{
  LiftAlert.minute: [0, 90, 180, 90, 180, 90, 180, 90, 180, 90],
  LiftAlert.halfMinute: [0, 90, 70, 90, 70, 90, 70, 90, 70, 90, 70, 90, 70, 90],
};

/// Tells the rider the top of the lift is coming up, with the phone in a
/// pocket and its screen off: a notification, which is the one thing both
/// platforms let an app in the background buzz and chime with (and which a
/// watch repeats on the wrist).
///
/// On Android the app buzzes the phone itself, at full strength, and the
/// notification is silent of buzz: a channel's own pattern is the phone
/// maker's to cut down to its usual single pulse. On iOS the system chooses the buzz; without
/// the chime the notification plays a silent sound, which is what makes an
/// iPhone vibrate for it.
///
/// It runs wherever the recorder does (the Android service's isolate, the UI
/// isolate on iOS) and in the UI for Settings. Nothing here may disturb the
/// recording: every failure is swallowed.
class LiftAlertNotifier {
  LiftAlertNotifier();

  /// The recording service's notification is 4201.
  static const int notificationId = 4202;

  /// A warning left on the screen is wrong soon after: it goes by itself.
  static const Duration shownFor = Duration(seconds: 45);

  static const _icon = 'ic_stat_recording';
  static const _sound = {LiftAlert.minute: 'lift_minute', LiftAlert.halfMinute: 'lift_half_minute'};
  static const _silence = 'lift_silent';

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  Future<bool>? _ready;
  Timer? _clear;

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  IOSFlutterLocalNotificationsPlugin? get _ios =>
      _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();

  Future<bool> _init() => _ready ??= () async {
        try {
          await _plugin.initialize(
            settings: const InitializationSettings(
              android: AndroidInitializationSettings(_icon),
              // Asked for when it is wanted (see [ask]), not at startup.
              iOS: DarwinInitializationSettings(
                requestAlertPermission: false,
                requestSoundPermission: false,
                requestBadgePermission: false,
              ),
            ),
          );
          return true;
        } catch (_) {
          _ready = null;
          return false;
        }
      }();

  /// Android gives sound and buzz to a channel, for good, when it is made.
  /// So a warning has one channel with the chime and one without, and only
  /// the pair in use exists (the phone's settings list them). The number
  /// changes with what a channel is made with.
  static String channelId(LiftAlert alert, {required bool chime}) =>
      'lift_${alert.name}_${chime ? 'chime' : 'buzz'}_3';

  /// The channels that buzzed by themselves.
  static List<String> get oldChannelIds => [
        for (final alert in LiftAlert.values)
          for (final kind in const ['chime', 'buzz'])
            for (final made in const ['', '_2']) 'lift_${alert.name}_$kind$made',
      ];

  static String channelName(LiftAlert alert) => switch (alert) {
        LiftAlert.minute => 'Top of the lift: 1 minute',
        LiftAlert.halfMinute => 'Top of the lift: 30 seconds',
      };

  /// Whether the phone lets the app show notifications at all.
  Future<bool> allowed() async {
    if (!await _init()) return false;
    try {
      if (Platform.isAndroid) return await _android?.areNotificationsEnabled() ?? false;
      if (Platform.isIOS) return (await _ios?.checkPermissions())?.isEnabled ?? false;
    } catch (_) {
      // No answer from the plugin counts as not allowed.
    }
    return false;
  }

  /// Ask for the permission if it has never been decided (the system asks
  /// once; after a no this only reports it). Whether warnings can be shown.
  Future<bool> ask() async {
    if (!await _init()) return false;
    try {
      if (Platform.isAndroid) return await _android?.requestNotificationsPermission() ?? false;
      if (Platform.isIOS) return await _ios?.requestPermissions(alert: true, sound: true) ?? false;
    } catch (_) {
      // No answer from the plugin counts as not allowed.
    }
    return false;
  }

  /// Show [alert]: [title] over [body] (the lift's name, when the map has
  /// one). With [chime] it is heard as well as felt.
  Future<void> show(LiftAlert alert, {required String title, String? body, required bool chime}) async {
    if (!await _init()) return;
    try {
      // The pair of channels not in use goes, so the phone's settings show
      // each warning once.
      for (final other in LiftAlert.values) {
        await _android?.deleteNotificationChannel(channelId: channelId(other, chime: !chime));
      }
      for (final old in oldChannelIds) {
        await _android?.deleteNotificationChannel(channelId: old);
      }
    } catch (_) {
      // A channel left behind does no harm.
    }
    if (Platform.isAndroid) unawaited(RawGnss.buzz(liftAlertBuzz[alert]!));
    try {
      await _plugin.show(
        id: notificationId,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channelId(alert, chime: chime),
            channelName(alert),
            channelDescription: 'A buzz of its own shortly before the lift you are riding reaches its top station.',
            icon: _icon,
            // High: it buzzes (and chimes) at once, and shows over the lock screen.
            importance: Importance.high,
            priority: Priority.high,
            playSound: chime,
            sound: chime ? RawResourceAndroidNotificationSound(_sound[alert]) : null,
            // The app buzzes itself (above).
            enableVibration: false,
            // A timer going off, which is what it is: Android does not
            // soften the second of two notifications close together
            // ("notification cooldown") when they are of this kind.
            category: AndroidNotificationCategory.alarm,
            visibility: NotificationVisibility.public,
            channelShowBadge: false,
            timeoutAfter: shownFor.inMilliseconds,
          ),
          iOS: DarwinNotificationDetails(
            presentBanner: true,
            presentList: true,
            presentBadge: false,
            presentSound: true,
            sound: '${chime ? _sound[alert] : _silence}.wav',
            interruptionLevel: InterruptionLevel.active,
          ),
        ),
      );
    } catch (_) {
      return;
    }
    // Android takes it down itself ([shownFor] above), also when this
    // isolate is gone by then. iOS has no such thing.
    if (!Platform.isAndroid) {
      _clear?.cancel();
      _clear = Timer(shownFor, clear);
    }
  }

  /// Show the warning that has come [due] on the recording.
  void present(LiftAlertDue due, {required bool chime}) {
    final p = due.progress;
    unawaited(show(due.alert, title: liftAlertTitle(due.alert, descends: p.descends), body: p.name, chime: chime));
  }

  /// Take the warning off the screen.
  Future<void> clear() async {
    _clear?.cancel();
    _clear = null;
    if (!await _init()) return;
    try {
      await _plugin.cancel(id: notificationId);
    } catch (_) {
      // Nothing shown, or the plugin gone: nothing to take away.
    }
  }
}

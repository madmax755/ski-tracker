import 'dart:io' show Platform;

import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart' as ph;

/// What the app needs to record reliably in the background.
class ReliabilityStatus {
  final bool locationServiceOn;
  final bool locationGranted;
  final bool locationAlways;
  final bool preciseLocation;
  final bool notificationsGranted;
  final bool batteryUnrestricted;

  const ReliabilityStatus({
    required this.locationServiceOn,
    required this.locationGranted,
    required this.locationAlways,
    required this.preciseLocation,
    required this.notificationsGranted,
    required this.batteryUnrestricted,
  });

  /// Everything that matters for surviving a day with the screen off.
  bool get allGood =>
      locationServiceOn && locationGranted && preciseLocation && notificationsGranted && batteryUnrestricted;
}

class Permissions {
  static Future<ReliabilityStatus> check() async {
    bool serviceOn = false;
    LocationPermission perm = LocationPermission.denied;
    bool precise = true;
    try {
      serviceOn = await Geolocator.isLocationServiceEnabled();
      perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.always || perm == LocationPermission.whileInUse) {
        precise = await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.precise;
      }
    } catch (_) {}
    bool notifications = true;
    bool battery = true;
    if (Platform.isAndroid) {
      try {
        notifications = await ph.Permission.notification.isGranted;
        battery = await ph.Permission.ignoreBatteryOptimizations.isGranted;
      } catch (_) {}
    }
    return ReliabilityStatus(
      locationServiceOn: serviceOn,
      locationGranted: perm == LocationPermission.always || perm == LocationPermission.whileInUse,
      locationAlways: perm == LocationPermission.always,
      preciseLocation: precise,
      notificationsGranted: notifications,
      batteryUnrestricted: battery,
    );
  }

  static Future<void> requestLocation() async {
    try {
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.deniedForever) {
        await Geolocator.openAppSettings();
      } else {
        await Geolocator.requestPermission();
      }
    } catch (_) {}
  }

  /// Ask for "Allow all the time". Android shows its settings page; on iOS
  /// the system offers the upgrade itself once the app has run in background.
  static Future<void> requestAlwaysLocation() async {
    try {
      if (Platform.isAndroid) {
        final s = await ph.Permission.locationAlways.request();
        if (!s.isGranted) await Geolocator.openAppSettings();
      } else {
        await Geolocator.openAppSettings();
      }
    } catch (_) {}
  }

  /// Android 13+: needed for the ongoing "recording" notification to show.
  static Future<void> requestNotifications() async {
    if (!Platform.isAndroid) return;
    try {
      final s = await ph.Permission.notification.request();
      if (s.isPermanentlyDenied) await ph.openAppSettings();
    } catch (_) {}
  }

  /// Ask for the notification permission if it has never been decided; never
  /// bounces the user to the settings page (used right before recording starts).
  static Future<void> askNotificationsOnce() async {
    if (!Platform.isAndroid) return;
    try {
      if (await ph.Permission.notification.isDenied) await ph.Permission.notification.request();
    } catch (_) {}
  }

  /// Shows Android's "let this app ignore battery optimisation?" dialog.
  static Future<void> requestBatteryExemption() async {
    if (!Platform.isAndroid) return;
    try {
      final s = await ph.Permission.ignoreBatteryOptimizations.request();
      if (!s.isGranted) await ph.openAppSettings();
    } catch (_) {}
  }

  static Future<void> openLocationSettings() async {
    try {
      await Geolocator.openLocationSettings();
    } catch (_) {}
  }

  static Future<void> openAppSettings() async {
    try {
      await ph.openAppSettings();
    } catch (_) {}
  }
}

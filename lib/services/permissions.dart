import 'dart:io' show Platform;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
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

/// Which phone this is, as far as the background checklist cares.
class DeviceIdentity {
  final bool android;
  final bool ios;

  /// As the phone reports them (`Build.MANUFACTURER`, `Build.BRAND`,
  /// `Build.MODEL`); empty when unknown and on iOS.
  final String manufacturer;
  final String brand;
  final String model;

  /// "Android 15", "iOS 18.1"; empty when unknown.
  final String os;

  const DeviceIdentity({
    required this.android,
    required this.ios,
    this.manufacturer = '',
    this.brand = '',
    this.model = '',
    this.os = '',
  });
}

/// The one-tap fixes of the background checklist.
enum FixAction {
  openLocationSettings,
  requestLocation,

  /// Location is allowed, but only approximately.
  requestPreciseLocation,
  requestNotifications,
  requestBatteryExemption,
  requestAlwaysLocation,
  openAppSettings,
}

/// Stands in for the phone in widget tests and screenshot renders: what
/// [Permissions.check] and [Permissions.device] answer, and a record of the
/// fixes that were asked for. [onPerform] can change [status] in response.
@visibleForTesting
class PermissionsFake {
  ReliabilityStatus status;
  DeviceIdentity device;
  final List<FixAction> performed = [];
  void Function(FixAction action)? onPerform;
  PermissionsFake({required this.status, required this.device, this.onPerform});
}

class Permissions {
  /// Set in tests and screenshot renders; never in the app.
  @visibleForTesting
  static PermissionsFake? fake;

  static DeviceIdentity? _device;

  static Future<ReliabilityStatus> check() async {
    final fake = Permissions.fake;
    if (fake != null) return fake.status;
    bool serviceOn = false;
    LocationPermission perm = LocationPermission.denied;
    bool precise = true;
    try {
      serviceOn = await Geolocator.isLocationServiceEnabled();
      perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.always || perm == LocationPermission.whileInUse) {
        precise = await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.precise;
      }
    } catch (_) {
      // No answer from the platform: reported as off, which is what Setup then asks about.
    }
    bool notifications = true;
    bool battery = true;
    if (Platform.isAndroid) {
      try {
        notifications = await ph.Permission.notification.isGranted;
        battery = await ph.Permission.ignoreBatteryOptimizations.isGranted;
      } catch (_) {
        // No answer from the platform: taken as granted rather than nagging.
      }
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

  /// Which phone this is. Asked once and remembered; a plugin that fails or
  /// hangs yields a phone of the right platform with no maker, never an error.
  static Future<DeviceIdentity> device() async {
    final fake = Permissions.fake;
    if (fake != null) return fake.device;
    final known = _device;
    if (known != null) return known;
    DeviceIdentity found = DeviceIdentity(android: Platform.isAndroid, ios: Platform.isIOS);
    try {
      final plugin = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final a = await plugin.androidInfo;
        found = DeviceIdentity(
          android: true,
          ios: false,
          manufacturer: a.manufacturer,
          brand: a.brand,
          model: a.model,
          os: 'Android ${a.version.release}',
        );
        _device = found;
      } else if (Platform.isIOS) {
        final i = await plugin.iosInfo;
        found = DeviceIdentity(
            android: false, ios: true, model: i.utsname.machine, os: '${i.systemName} ${i.systemVersion}');
        _device = found;
      }
    } catch (_) {
      // Not remembered: the next call asks again.
    }
    return found;
  }

  /// Asked before the system is asked for location: false leaves the system
  /// unasked (the person declined the explanation). Set by the app's shell.
  static Future<bool> Function()? beforeLocationRequest;

  /// Whether the system may be asked for location now.
  static Future<bool> mayAskForLocation() async => await beforeLocationRequest?.call() ?? true;

  /// Whether starting to record would bring up the system's location prompt.
  static Future<bool> locationNotYetAsked() async {
    if (fake != null) return false;
    try {
      return await Geolocator.checkPermission() == LocationPermission.denied;
    } catch (_) {
      return false;
    }
  }

  /// Run one of the checklist's fixes. Never throws.
  static Future<void> perform(FixAction action) async {
    final fake = Permissions.fake;
    if (fake != null) {
      fake.performed.add(action);
      fake.onPerform?.call(action);
      return;
    }
    switch (action) {
      case FixAction.openLocationSettings:
        await openLocationSettings();
      case FixAction.requestLocation:
        if (await mayAskForLocation()) await requestLocation();
      case FixAction.requestPreciseLocation:
        await requestPreciseLocation();
      case FixAction.requestNotifications:
        await requestNotifications();
      case FixAction.requestBatteryExemption:
        await requestBatteryExemption();
      case FixAction.requestAlwaysLocation:
        if (await mayAskForLocation()) await requestAlwaysLocation();
      case FixAction.openAppSettings:
        await openAppSettings();
    }
  }

  static Future<void> requestLocation() async {
    try {
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.deniedForever) {
        await Geolocator.openAppSettings();
      } else {
        await Geolocator.requestPermission();
      }
    } catch (_) {
      // The system would not show it: Setup still says what is missing.
    }
  }

  /// Location is allowed, but only approximately. Android offers the upgrade
  /// in a prompt when asked again; if that changes nothing (or on iOS, where
  /// the switch only exists in Settings) the app's settings page is opened.
  static Future<void> requestPreciseLocation() async {
    try {
      if (Platform.isAndroid) {
        await Geolocator.requestPermission();
        if (await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.precise) return;
      }
      await Geolocator.openAppSettings();
    } catch (_) {
      // The system would not show it: Setup still says what is missing.
    }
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
    } catch (_) {
      // The system would not show it: Setup still says what is missing.
    }
  }

  /// Android 13+: needed for the ongoing "recording" notification to show.
  static Future<void> requestNotifications() async {
    if (!Platform.isAndroid) return;
    try {
      final s = await ph.Permission.notification.request();
      if (s.isPermanentlyDenied) await ph.openAppSettings();
    } catch (_) {
      // The system would not show it: Setup still says what is missing.
    }
  }

  /// Ask for the notification permission if it has never been decided; never
  /// bounces the user to the settings page (used right before recording starts).
  static Future<void> askNotificationsOnce() async {
    if (!Platform.isAndroid) return;
    try {
      if (await ph.Permission.notification.isDenied) await ph.Permission.notification.request();
    } catch (_) {
      // The system would not show it: Setup still says what is missing.
    }
  }

  /// Shows Android's "let this app ignore battery optimisation?" dialog.
  static Future<void> requestBatteryExemption() async {
    if (!Platform.isAndroid) return;
    try {
      final s = await ph.Permission.ignoreBatteryOptimizations.request();
      if (!s.isGranted) await ph.openAppSettings();
    } catch (_) {
      // The system would not show it: Setup still says what is missing.
    }
  }

  static Future<void> openLocationSettings() async {
    try {
      await Geolocator.openLocationSettings();
    } catch (_) {
      // The system would not show it: Setup still says what is missing.
    }
  }

  static Future<void> openAppSettings() async {
    try {
      await ph.openAppSettings();
    } catch (_) {
      // The system would not show it: Setup still says what is missing.
    }
  }
}

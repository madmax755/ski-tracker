// A pretend phone for the background checklist, Settings and onboarding:
// which make it is and which permissions it has granted, without plugins.
import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/services/permissions.dart';

/// A phone with everything granted unless said otherwise. With [ios] it is an
/// iPhone; otherwise an Android phone by [manufacturer] (empty: unknown make).
PermissionsFake fakePhone({
  bool ios = false,
  String manufacturer = '',
  String brand = '',
  String model = '',
  String os = '',
  bool serviceOn = true,
  bool granted = true,
  bool precise = true,
  bool always = true,
  bool notifications = true,
  bool battery = true,
}) {
  return PermissionsFake(
    status: ReliabilityStatus(
      locationServiceOn: serviceOn,
      locationGranted: granted,
      locationAlways: granted && always,
      preciseLocation: precise,
      notificationsGranted: ios || notifications,
      batteryUnrestricted: ios || battery,
    ),
    device: DeviceIdentity(android: !ios, ios: ios, manufacturer: manufacturer, brand: brand, model: model, os: os),
  );
}

/// The same phone with some answers changed (after a fix was applied).
ReliabilityStatus withStatus(
  ReliabilityStatus s, {
  bool? serviceOn,
  bool? granted,
  bool? precise,
  bool? always,
  bool? notifications,
  bool? battery,
}) =>
    ReliabilityStatus(
      locationServiceOn: serviceOn ?? s.locationServiceOn,
      locationGranted: granted ?? s.locationGranted,
      locationAlways: always ?? s.locationAlways,
      preciseLocation: precise ?? s.preciseLocation,
      notificationsGranted: notifications ?? s.notificationsGranted,
      batteryUnrestricted: battery ?? s.batteryUnrestricted,
    );

/// Make [phone] the phone the app sees until the end of the test.
PermissionsFake usePhone(PermissionsFake phone) {
  Permissions.fake = phone;
  addTearDown(() => Permissions.fake = null);
  return phone;
}

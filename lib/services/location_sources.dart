import 'dart:io' show Platform;

import 'package:fl_location/fl_location.dart' as fl;
import 'package:geolocator/geolocator.dart' as geo;
import 'package:raw_gnss/raw_gnss.dart';

import '../core/gnss_fix.dart';
import 'recorder.dart';

/// Android, inside the recording service: Google's fused provider at high
/// accuracy, at most one fix per second, only after moving 5 m. It needs no
/// Activity, so it keeps working when the UI is gone.
Stream<RawFix> androidServiceLocationSource() {
  return fl.FlLocation.getLocationStream(
    accuracy: fl.LocationAccuracy.navigation,
    interval: 1000,
    distanceFilter: 5,
  ).map((l) => RawFix(
        t: l.millisecondsSinceEpoch.round(),
        lat: l.latitude,
        lon: l.longitude,
        alt: l.altitude,
        speed: l.speed,
        heading: l.heading,
        accuracy: l.accuracy,
        speedAccuracy: l.speedAccuracy,
      ));
}

/// Android, inside the recording service: the satellite receiver's own fixes
/// (`LocationManager`'s GPS provider through the `raw_gnss` plugin), one a
/// second whether moving or not. Kept beside the recording to compare with
/// the fused fixes above; it needs no Activity either.
Stream<GnssFix> androidRawGnssSource() => RawGnss.fixes()
    .map((m) => GnssFix.fromPlatform(m, receivedAt: DateTime.now().millisecondsSinceEpoch))
    .where((f) => f != null)
    .cast<GnssFix>();

/// iOS: standard background location updates.
Stream<RawFix> appleLocationSource() {
  final settings = geo.AppleSettings(
    accuracy: geo.LocationAccuracy.best,
    activityType: geo.ActivityType.fitness,
    distanceFilter: 5,
    pauseLocationUpdatesAutomatically: false,
    showBackgroundLocationIndicator: true,
    allowBackgroundLocationUpdates: true,
  );
  return geo.Geolocator.getPositionStream(locationSettings: settings).map((pos) => RawFix(
        t: pos.timestamp.millisecondsSinceEpoch,
        lat: pos.latitude,
        lon: pos.longitude,
        alt: pos.altitude,
        speed: pos.speed,
        heading: pos.heading,
        accuracy: pos.accuracy,
      ));
}

/// While directions are on screen and nothing is recording: the position at
/// a walking pace of updates (about every 4 s, after 10 m), in the
/// foreground only, with the permission the app already has. Asks for none:
/// without it the stream simply ends.
Stream<RawFix> foregroundLocationSource() async* {
  final perm = await geo.Geolocator.checkPermission();
  if (perm != geo.LocationPermission.whileInUse && perm != geo.LocationPermission.always) return;
  if (!await geo.Geolocator.isLocationServiceEnabled()) return;
  final geo.LocationSettings settings = Platform.isAndroid
      ? geo.AndroidSettings(
          accuracy: geo.LocationAccuracy.high,
          distanceFilter: 10,
          intervalDuration: const Duration(seconds: 4),
        )
      : geo.AppleSettings(
          accuracy: geo.LocationAccuracy.high,
          activityType: geo.ActivityType.fitness,
          distanceFilter: 10,
          pauseLocationUpdatesAutomatically: true,
          allowBackgroundLocationUpdates: false,
          showBackgroundLocationIndicator: false,
        );
  yield* geo.Geolocator.getPositionStream(locationSettings: settings).map((pos) => RawFix(
        t: pos.timestamp.millisecondsSinceEpoch,
        lat: pos.latitude,
        lon: pos.longitude,
        alt: pos.altitude,
        speed: pos.speed,
        heading: pos.heading,
        accuracy: pos.accuracy,
      ));
}

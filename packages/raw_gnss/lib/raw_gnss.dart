import 'package:flutter/services.dart';

/// Android's satellite receiver by itself: the fixes of `LocationManager`'s
/// `gps` provider, about one a second, moving or not. Google's fused
/// provider is not involved.
///
/// Android only. It asks for no permission: without fine location
/// (`PERMISSION_DENIED`), with location switched off (`LOCATION_OFF`) or on a
/// phone without a receiver (`NO_GPS_PROVIDER`) the stream gives one error
/// and ends; listening again tries again.
abstract final class RawGnss {
  static const EventChannel _channel = EventChannel('com.maxkendall.raw_gnss/fixes');

  /// One map per fix. Always there: `t` (the fix's own time, UTC ms, by
  /// the satellites), `elapsedMs` (ms since boot when it was computed),
  /// `clockT` (that moment by the phone's clock, UTC ms), `lat`, `lon`,
  /// `provider`. Only when the receiver reported them: `alt` (m above the
  /// WGS84 ellipsoid), `acc`, `vAcc`, `speed`, `speedAcc`, `bearing`,
  /// `bearingAcc`, `mslAlt`, `mslAcc` (Android 14 and later), `sats`
  /// (satellites used), `cn0Mean`, `cn0Max` (signal strength, dB-Hz).
  static Stream<Map<Object?, Object?>> fixes() =>
      _channel.receiveBroadcastStream().where((e) => e is Map).cast<Map<Object?, Object?>>();

  static const MethodChannel _buzz = MethodChannel('com.maxkendall.raw_gnss/buzz');

  /// Buzz the phone: [pattern] is a wait, then on and off in turn, in
  /// milliseconds, each burst at full strength where the motor allows.
  /// Held back by the phone's silent mode, like a notification's buzz.
  /// Whether the motor was asked; never throws.
  static Future<bool> buzz(List<int> pattern) async {
    try {
      return await _buzz.invokeMethod<bool>('buzz', {'pattern': pattern}) ?? false;
    } catch (_) {
      return false;
    }
  }
}

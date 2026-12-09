import 'package:flutter/services.dart';

/// Android's satellite receiver by itself: the fixes of `LocationManager`'s
/// `gps` provider, about one a second, moving or not. Google's fused
/// provider, which the recording uses, is not involved.
///
/// Android only. It asks for no permission: without fine location the
/// stream gives one error and ends.
abstract final class RawGnss {
  static const EventChannel _channel = EventChannel('com.maxkendall.raw_gnss/fixes');

  /// One map per fix. Always there: `t` (the fix's own time, UTC ms),
  /// `elapsedMs` (ms since boot when it was computed), `lat`, `lon`,
  /// `provider`. Only when the receiver reported them: `alt` (m above the
  /// WGS84 ellipsoid), `acc`, `vAcc`, `speed`, `speedAcc`, `bearing`,
  /// `bearingAcc`, `mslAlt`, `mslAcc` (Android 14 and later), `sats`
  /// (satellites used), `cn0Mean`, `cn0Max` (signal strength, dB-Hz).
  static Stream<Map<Object?, Object?>> fixes() =>
      _channel.receiveBroadcastStream().where((e) => e is Map).cast<Map<Object?, Object?>>();
}

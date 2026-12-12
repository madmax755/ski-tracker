/// Where a [GnssFix] came from.
abstract class GnssSource {
  /// Android's satellite receiver by itself (`LocationManager`'s GPS provider).
  static const gps = 'gps';

  /// Google's fused provider, as it handed the fix to the recorder: before
  /// the recorder filtered it or corrected its altitude. Only in what was
  /// kept while recordings were still made of its fixes.
  static const fused = 'fused';
}

/// A location exactly as a platform source delivered it. Nothing is filtered
/// or corrected, and what the source did not report is null, never 0.
class GnssFix {
  /// [GnssSource.gps] or [GnssSource.fused].
  final String source;

  /// The fix's own time, epoch milliseconds (UTC): for the receiver, the
  /// satellites' time.
  final int t;

  /// That moment by the phone's clock (epoch ms), where the platform side
  /// works it out.
  final int? clockTime;

  /// When it reached the recorder, by the phone's clock (epoch ms).
  final int receivedAt;
  final double lat;
  final double lon;

  /// Metres above the WGS84 ellipsoid, as Android reports height.
  final double? alt;

  /// Horizontal accuracy, metres.
  final double? accuracy;

  /// Vertical accuracy, metres.
  final double? verticalAccuracy;

  /// Metres per second, and how sure the receiver is of it.
  final double? speed;
  final double? speedAccuracy;

  /// Course over ground in degrees, and how sure the receiver is of it.
  final double? bearing;
  final double? bearingAccuracy;

  /// Metres above mean sea level where the platform works that out itself
  /// (Android 14 and later), and its accuracy.
  final double? mslAlt;
  final double? mslAccuracy;

  /// Satellites used in the fix.
  final int? satellites;

  /// Signal strength of the satellites used, dB-Hz: their mean and the best.
  final int? cn0Mean;
  final int? cn0Max;

  /// Milliseconds since the phone booted when the fix was computed.
  final int? elapsedMs;

  /// The platform's own name for the provider.
  final String? provider;

  const GnssFix({
    required this.source,
    required this.t,
    this.clockTime,
    required this.receivedAt,
    required this.lat,
    required this.lon,
    this.alt,
    this.accuracy,
    this.verticalAccuracy,
    this.speed,
    this.speedAccuracy,
    this.bearing,
    this.bearingAccuracy,
    this.mslAlt,
    this.mslAccuracy,
    this.satellites,
    this.cn0Mean,
    this.cn0Max,
    this.elapsedMs,
    this.provider,
  });

  /// A fix of the `raw_gnss` plugin (see `RawGnss.fixes`), or null when the
  /// map has no time or position.
  static GnssFix? fromPlatform(Map<Object?, Object?> m, {required int receivedAt}) {
    final t = m['t'], lat = m['lat'], lon = m['lon'];
    if (t is! num || lat is! num || lon is! num) return null;
    if (!lat.isFinite || !lon.isFinite) return null;
    final provider = m['provider'];
    return GnssFix(
      source: GnssSource.gps,
      t: t.toInt(),
      clockTime: _whole(m['clockT']),
      receivedAt: receivedAt,
      lat: lat.toDouble(),
      lon: lon.toDouble(),
      alt: _real(m['alt']),
      accuracy: _real(m['acc']),
      verticalAccuracy: _real(m['vAcc']),
      speed: _real(m['speed']),
      speedAccuracy: _real(m['speedAcc']),
      bearing: _real(m['bearing']),
      bearingAccuracy: _real(m['bearingAcc']),
      mslAlt: _real(m['mslAlt']),
      mslAccuracy: _real(m['mslAcc']),
      satellites: _whole(m['sats']),
      cn0Mean: _whole(m['cn0Mean']),
      cn0Max: _whole(m['cn0Max']),
      elapsedMs: _whole(m['elapsedMs']),
      provider: provider is String ? provider : null,
    );
  }

  static double? _real(Object? v) => v is num && v.isFinite ? v.toDouble() : null;

  static int? _whole(Object? v) => v is num && v.isFinite ? v.toInt() : null;
}

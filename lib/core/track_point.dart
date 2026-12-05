/// A single GPS fix. Pure Dart, no Flutter imports anywhere under lib/core.
class TrackPoint {
  /// Epoch milliseconds (UTC).
  final int t;
  final double lat;
  final double lon;

  /// Altitude in metres (as close to mean sea level as the platform gives us).
  final double alt;

  /// Ground speed in m/s from the receiver (Doppler). Negative when unknown.
  final double speed;

  /// Estimated horizontal accuracy in metres. Negative when unknown.
  final double accuracy;

  /// Course over ground in degrees. Negative when unknown.
  final double heading;

  /// Barometric pressure in hPa at the time of the fix. Negative when unknown
  /// (no barometer, or recorded before pressure was captured).
  final double pressure;

  const TrackPoint({
    required this.t,
    required this.lat,
    required this.lon,
    required this.alt,
    this.speed = -1,
    this.accuracy = -1,
    this.heading = -1,
    this.pressure = -1,
  });

  DateTime get time => DateTime.fromMillisecondsSinceEpoch(t, isUtc: true);

  @override
  String toString() => 'TrackPoint($t, $lat, $lon, alt=$alt, v=$speed)';
}

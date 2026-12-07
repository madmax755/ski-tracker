import '../../core/format.dart' as format;
import '../../core/friends/whereabouts.dart' as where;

/// How far a friend or a place is, in the unit the user chose: "350 m",
/// "1.2 km"; with miles "90 yd", "380 yd", "0.8 mi". A short way keeps a short
/// unit, as nobody walks "0.2 mi".
String friendDistance(double metres) {
  if (!format.useMiles) return where.formatDistance(metres);
  if (!metres.isFinite || metres < 0) return '?';
  final yd = metres / 0.9144;
  if (yd < 100) return '${yd.round()} yd';
  if (yd < 440) return '${(yd / 10).round() * 10} yd';
  final mi = metres / 1609.344;
  return mi < 9.95 ? '${mi.toStringAsFixed(1)} mi' : '${mi.round()} mi';
}

/// Within this, a person is at the meet-up point rather than on the way.
const double arrivedWithinM = 100;

/// Spaces that a line may not break at: "1.2 km", "40 s ago" stay whole.
String keepTogether(String s) => s.replaceAll(' ', ' ');

extension RelativeText on where.RelativePosition {
  /// [distanceM] in the user's unit.
  String get away => friendDistance(distanceM);

  /// "1.2 km north-east"; "Right here" within 15 m.
  String get awayWord => distanceM < 15 ? 'Right here' : '$away $compassWord';

  /// "350 m north-east, 120 m above you", in the user's unit.
  String get sentence {
    final alt = altitudeText;
    if (distanceM < 15) return alt == null || altitudeDiffM!.abs() < 10 ? 'Right here' : 'Right here, $alt';
    return alt == null ? '$away $compassWord' : '$away $compassWord, $alt';
  }
}

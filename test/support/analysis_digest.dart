import 'dart:convert';

import 'package:skitracker/core/motion_classifier.dart';

/// A fingerprint of everything a classification produced: every altitude and
/// speed to the last bit, every segment, the totals. Equal fingerprints mean
/// the same analysis.
String analysisDigest(TrackAnalysis a) {
  final b = StringBuffer()
    ..writeAll(a.altitude, ',')
    ..write('|')
    ..writeAll(a.speed, ',')
    ..write('|');
  for (final s in a.segments) {
    b.write('${s.type.name},${s.startIndex},${s.endIndex},${s.distanceM},${s.verticalDropM},${s.verticalGainM},'
        '${s.maxSpeed},${s.movingMs},${s.name};');
  }
  b
    ..write('|')
    ..write(jsonEncode(a.stats.toJson()))
    ..write('|${a.tailVertRate},${a.tailSpeed}');
  // FNV-1a, 64 bits.
  int h = 0xcbf29ce484222325;
  for (final c in utf8.encode(b.toString())) {
    h ^= c;
    h *= 0x100000001b3;
  }
  return '${a.points.length}:${h.toUnsigned(64).toRadixString(16)}';
}

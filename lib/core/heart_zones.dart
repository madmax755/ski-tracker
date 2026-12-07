/// Heart-rate zones: how hard the heart worked, and for how long (pure Dart).
library;

import 'heart_rate.dart';

/// The five standard zones, as shares of the maximum heart rate. Below the
/// first is resting.
enum HeartZone {
  easy('Easy', 0.5),
  steady('Steady', 0.6),
  hard('Hard', 0.7),
  veryHard('Very hard', 0.8),
  max('Max', 0.9);

  final String label;

  /// Share of the maximum where this zone starts.
  final double from;
  const HeartZone(this.label, this.from);

  /// Lowest beats per minute in this zone, for a [maxBpm].
  int lowBpm(int maxBpm) => (from * maxBpm).round();

  /// "111–129" for a [maxBpm]; the top zone goes up to the maximum.
  String range(int maxBpm) {
    final next = index + 1 < values.length ? values[index + 1].lowBpm(maxBpm) - 1 : maxBpm;
    return '${lowBpm(maxBpm)}–$next';
  }

  /// The zone [bpm] is in, or null below the first (resting).
  static HeartZone? of(int bpm, int maxBpm) {
    for (final z in values.reversed) {
      if (bpm >= z.lowBpm(maxBpm)) return z;
    }
    return null;
  }
}

/// The usual estimate of the maximum heart rate from age.
int estimatedMaxHeartRate(int age) => 220 - age;

/// Time spent in each zone over a stretch.
class ZoneTimes {
  /// Milliseconds in each [HeartZone], by index.
  final List<int> ms;

  /// Milliseconds below the first zone.
  final int restingMs;

  /// Highest zone any sample reached; null when none reached one.
  final HeartZone? top;

  const ZoneTimes(this.ms, this.restingMs, this.top);

  static const ZoneTimes none = ZoneTimes([0, 0, 0, 0, 0], 0, null);

  int of(HeartZone z) => ms[z.index];

  /// Time in the zones, resting left out.
  int get zonedMs => ms.fold(0, (a, b) => a + b);

  /// All the time the watch accounted for.
  int get totalMs => zonedMs + restingMs;

  bool get isEmpty => totalMs == 0;

  /// The zone with the most time; null with none.
  HeartZone? get mostly {
    HeartZone? best;
    for (final z in HeartZone.values) {
      if (of(z) > 0 && (best == null || of(z) > of(best))) best = z;
    }
    return best;
  }
}

/// A reading counts until the next one, but never for longer than this: past
/// it the watch was off or out of touch, and the gap is not counted.
const int zoneSampleCapMs = 3 * 60 * 1000;

/// Time in each zone from [fromMs] to [toMs] for a maximum of [maxBpm]. Each
/// reading holds until the next (at most [capMs]), clipped to the stretch, so
/// a reading just before it counts for the part that falls inside.
ZoneTimes zoneTimes(HeartSeries s, int fromMs, int toMs, int maxBpm, {int capMs = zoneSampleCapMs}) {
  if (s.isEmpty || toMs <= fromMs || maxBpm <= 0) return ZoneTimes.none;
  final ms = List<int>.filled(HeartZone.values.length, 0);
  int resting = 0;
  HeartZone? top;
  final t = s.t, bpm = s.bpm;
  for (int i = 0; i < t.length; i++) {
    if (t[i] >= toMs) break;
    // The last reading has nothing after it to say how long it held.
    if (i + 1 >= t.length) break;
    final end = t[i + 1] - t[i] > capMs ? t[i] + capMs : t[i + 1];
    if (end <= fromMs) continue;
    final held = (end < toMs ? end : toMs) - (t[i] > fromMs ? t[i] : fromMs);
    if (held <= 0) continue;
    final z = HeartZone.of(bpm[i], maxBpm);
    if (z == null) {
      resting += held;
    } else {
      ms[z.index] += held;
    }
  }
  // The top zone is what a reading inside the stretch showed, the last one too.
  for (int i = 0; i < t.length && t[i] <= toMs; i++) {
    if (t[i] < fromMs) continue;
    final z = HeartZone.of(bpm[i], maxBpm);
    if (z != null && (top == null || z.index > top.index)) top = z;
  }
  return ZoneTimes(List.unmodifiable(ms), resting, top);
}

/// Heart rate from a watch, lined up with a recorded day (pure Dart).
library;

/// Beats per minute over a stretch of time, sorted by time.
class HeartSeries {
  /// Times (ms since the epoch) and beats per minute, same length, ascending.
  final List<int> t;
  final List<int> bpm;

  const HeartSeries._(this.t, this.bpm);

  static const HeartSeries empty = HeartSeries._([], []);

  /// From samples in any order; impossible values and repeats are dropped.
  factory HeartSeries.of(Iterable<(int t, num bpm)> samples) {
    final list = [for (final s in samples) if (s.$2 >= 25 && s.$2 <= 240) (s.$1, s.$2.round())]
      ..sort((a, b) => a.$1.compareTo(b.$1));
    final t = <int>[], bpm = <int>[];
    for (final s in list) {
      if (t.isNotEmpty && t.last == s.$1) continue;
      t.add(s.$1);
      bpm.add(s.$2);
    }
    return HeartSeries._(t, bpm);
  }

  bool get isEmpty => t.isEmpty;
  int get length => t.length;

  /// Index of the first sample at or after [time].
  int _lowerBound(int time) {
    int lo = 0, hi = t.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (t[mid] < time) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// The heart rate at [time]: between the two samples around it when both
  /// are within [reachMs]. Before the first, after the last, or beside a
  /// longer silence, a single sample speaks only for [edgeMs] around itself:
  /// held any longer it drew a flat line over minutes the watch had not
  /// reported yet. Null otherwise.
  int? at(int time, {int reachMs = 3 * 60 * 1000, int edgeMs = 30 * 1000}) {
    if (t.isEmpty) return null;
    final i = _lowerBound(time);
    final after = i < t.length ? i : null, before = i > 0 ? i - 1 : null;
    final da = after == null ? null : t[after] - time, db = before == null ? null : time - t[before];
    if (da != null && db != null && da <= reachMs && db <= reachMs) {
      final span = da + db;
      return span == 0 ? bpm[after!] : (bpm[before!] + (bpm[after!] - bpm[before]) * db / span).round();
    }
    final edge = edgeMs < reachMs ? edgeMs : reachMs;
    if (da != null && da <= edge) return bpm[after!];
    if (db != null && db <= edge) return bpm[before!];
    return null;
  }

  /// When the watch last said anything; null with nothing.
  int? get lastTime => t.isEmpty ? null : t.last;

  /// Average and highest heart rate from [from] to [to]; null with no sample.
  ({int avg, int max, int samples})? between(int from, int to) {
    int sum = 0, n = 0, hi = 0;
    for (int i = _lowerBound(from); i < t.length && t[i] <= to; i++) {
      sum += bpm[i];
      n++;
      if (bpm[i] > hi) hi = bpm[i];
    }
    if (n == 0) return null;
    return (avg: (sum / n).round(), max: hi, samples: n);
  }

  Map<String, dynamic> toJson() => {'t': t, 'b': bpm};

  static HeartSeries fromJson(Object? j) {
    if (j is! Map) return empty;
    final t = j['t'], b = j['b'];
    if (t is! List || b is! List || t.length != b.length) return empty;
    return HeartSeries.of([
      for (int i = 0; i < t.length; i++)
        if (t[i] is num && b[i] is num) ((t[i] as num).toInt(), b[i] as num),
    ]);
  }
}

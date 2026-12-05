/// Pairs barometer readings with GPS fixes.
///
/// Readings arrive about once a second and are stamped with the phone's clock
/// on arrival. A fix carries its own time, which can be seconds old when the
/// OS delivers fixes late or in a batch, and comes from a clock that may not
/// agree with the phone's. So the usual lag between the two is learnt from the
/// fixes themselves, and each fix gets the reading taken when the fix was,
/// not the one that happens to be newest when it arrives.
class PressureTrack {
  /// A reading further than this from the fix is not attached.
  static const int maxAgeMs = 3000;

  /// Readings are kept this long, to serve fixes that arrive late.
  static const int keepMs = 150000;

  /// Anything outside this range (hPa) is a sensor glitch, not weather or
  /// altitude: 300 hPa is 9000 m up, 1100 is below the Dead Sea on a fine day.
  static const double minHpa = 300;
  static const double maxHpa = 1100;

  /// How long a learnt lag is trusted before a newer one replaces it.
  static const int _lagWindowMs = 120000;

  final List<int> _times = [];
  final List<double> _values = [];

  // The two smallest (arrival - fix time) of the current window, and the
  // usual one of the window before.
  int? _lagLowest;
  int? _lagSecond;
  int? _lagBefore;
  int _lagWindowStart = 0;

  int get length => _times.length;

  /// Arrival time of the newest reading, or null.
  int? get lastReadingAt => _times.isEmpty ? null : _times.last;

  /// A reading of [hPa] arrived at [arrivalMs] (phone clock).
  void addReading(int arrivalMs, double hPa) {
    if (!hPa.isFinite || hPa < minHpa || hPa > maxHpa) return;
    if (_times.isNotEmpty && arrivalMs < _times.last) {
      // The phone's clock was set back: what is stored no longer lines up.
      _times.clear();
      _values.clear();
    }
    _times.add(arrivalMs);
    _values.add(hPa);
    if (arrivalMs - _times.first > keepMs + 30000) {
      int drop = 0;
      while (drop < _times.length && arrivalMs - _times[drop] > keepMs) {
        drop++;
      }
      _times.removeRange(0, drop);
      _values.removeRange(0, drop);
    }
  }

  /// Pressure for a fix timed [fixT] that arrived at [arrivalMs], or -1 when
  /// no reading is close enough.
  double pressureFor({required int fixT, required int arrivalMs}) {
    final lag = arrivalMs - fixT;
    if (arrivalMs - _lagWindowStart > _lagWindowMs || arrivalMs < _lagWindowStart) {
      _lagBefore = _lagSecond ?? _lagLowest;
      _lagLowest = null;
      _lagSecond = null;
      _lagWindowStart = arrivalMs;
    }
    // The usual lag is the second smallest seen, so that one fix with a wild
    // timestamp cannot shift the pairing of all the others.
    final lowest = _lagLowest;
    final second = _lagSecond;
    if (lowest == null) {
      _lagLowest = lag;
    } else if (lag < lowest) {
      _lagSecond = lowest;
      _lagLowest = lag;
    } else if (second == null || lag < second) {
      _lagSecond = lag;
    }
    final now = _lagSecond ?? _lagLowest!;
    final before = _lagBefore;
    // Until one window has passed there is nothing to compare with, and the
    // smallest has to do: a late batch right at the start must not pass for
    // prompt delivery.
    final usual = before == null ? _lagLowest! : (before < now ? before : now);
    // How much later than usual this fix arrived is how old it really is.
    final late = lag > usual ? lag - usual : 0;
    return _nearest(arrivalMs - late);
  }

  double _nearest(int t) {
    if (_times.isEmpty) return -1;
    // First reading at or after t.
    int lo = 0, hi = _times.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_times[mid] < t) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    int best = -1;
    int bestGap = maxAgeMs + 1;
    for (final i in [lo - 1, lo]) {
      if (i < 0 || i >= _times.length) continue;
      final gap = (_times[i] - t).abs();
      if (gap < bestGap) {
        bestGap = gap;
        best = i;
      }
    }
    return best < 0 ? -1 : _values[best];
  }

  void clear() {
    _times.clear();
    _values.clear();
    _lagLowest = null;
    _lagSecond = null;
    _lagBefore = null;
    _lagWindowStart = 0;
  }
}

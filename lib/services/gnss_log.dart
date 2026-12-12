import 'dart:async';

import '../core/gnss_fix.dart';
import '../data/database.dart';
import 'diagnostics.dart' show formatSpan;

/// Starts the satellite receiver's own fixes (Android's GPS provider, not the
/// fused one). Called again after an error or a long silence.
typedef RawGnssSource = Stream<GnssFix> Function();

/// Keeps the satellite receiver's own fixes beside a recording, so they can
/// be compared with the fused fixes the recording is made of, and hands each
/// one on ([onFix]) for the recorder to take its altitude from.
///
/// A passenger of the recording: nothing here may disturb it. Whatever goes
/// wrong (no such plugin, no permission, a stream that dies or goes quiet, a
/// write that fails) is reported once through [onStatus] and otherwise
/// ignored. No method throws.
class GnssLog {
  final AppDatabase db;
  final RawGnssSource source;

  /// Called with a short text when the receiver starts delivering, fails,
  /// goes quiet or comes back. Never called per fix.
  final void Function(String status)? onStatus;

  /// Called with each fix of the receiver as it arrives.
  final void Function(GnssFix fix)? onFix;

  /// How long after a failure the stream is started again, the first few
  /// times and from then on.
  final Duration retryAfter;
  final Duration slowRetryAfter;

  /// Silence longer than this is reported; while it lasts, the stream is
  /// started afresh every [restartAfter].
  final Duration quietAfter;
  final Duration restartAfter;

  /// How often silence is looked for.
  final Duration checkEvery;

  GnssLog(
    this.db,
    this.source, {
    this.onStatus,
    this.onFix,
    this.retryAfter = const Duration(seconds: 30),
    this.slowRetryAfter = const Duration(minutes: 5),
    this.quietAfter = const Duration(minutes: 2),
    this.restartAfter = const Duration(minutes: 5),
    this.checkEvery = const Duration(seconds: 30),
  });

  static const int _quickRetries = 3;

  /// After this many writes in a row have failed, the table is not there to
  /// write to: stop trying for this recorder.
  static const int _maxWriteFailuresInARow = 20;

  StreamSubscription<GnssFix>? _sub;
  Timer? _retryTimer;
  Timer? _watchTimer;
  int? _sessionId;
  bool _running = false;
  bool _delivering = false;
  bool _quiet = false;
  bool _gaveUp = false;
  int _retries = 0;
  int _writeFailuresInARow = 0;
  DateTime _listeningSince = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _lastFixAt;

  /// Receiver fixes written by this log, and writes that failed.
  int stored = 0;
  int failed = 0;

  /// Fused fixes written as they were delivered (see [keep]).
  int fusedStored = 0;

  bool get isRunning => _running;

  /// Begin keeping fixes beside recording [sessionId].
  void start(int sessionId) {
    if (_running) return;
    try {
      _running = true;
      _sessionId = sessionId;
      _retries = 0;
      _writeFailuresInARow = 0;
      _delivering = false;
      _quiet = false;
      _gaveUp = false;
      _lastFixAt = null;
      _listen();
      _watchTimer = Timer.periodic(checkEvery, (_) => _watch());
    } catch (e) {
      _report('could not be started: $e');
    }
  }

  void _listen() {
    _listeningSince = DateTime.now();
    // The plugin makes a platform call of its own that nothing awaits; the
    // zone catches it if it fails (no such plugin in this engine).
    runZonedGuarded(() {
      _sub = source().listen(
        _onFix,
        onError: (Object e) => _failed('$e'),
        onDone: () => _failed('stream ended'),
        cancelOnError: true,
      );
    }, (e, _) => _failed('$e'));
  }

  void _onFix(GnssFix fix) {
    if (!_running) return;
    try {
      final now = DateTime.now();
      final last = _lastFixAt;
      if (_quiet) {
        _quiet = false;
        _report('delivering again${last == null ? '' : ' after ${formatSpan(now.difference(last).inMilliseconds)}'}');
      } else if (!_delivering) {
        final accuracy = fix.accuracy;
        _report('working, first fix${accuracy == null ? '' : ' at ${accuracy.round()} m accuracy'}');
      }
      _delivering = true;
      // Working again: a later failure gets its quick retries afresh.
      _retries = 0;
      _lastFixAt = now;
    } catch (_) {
      // Bookkeeping only: the fix is still kept.
    }
    try {
      onFix?.call(fix);
    } catch (_) {
      // A listener's trouble is not the log's.
    }
    keep(fix);
  }

  /// Write [fix] beside the recording. Also takes the fused fixes as they
  /// reach the recorder, so both sources sit in one table.
  void keep(GnssFix fix) {
    final sid = _sessionId;
    if (!_running || sid == null) return;
    try {
      final raw = fix.source == GnssSource.gps;
      // Without waiting, like the points of the recording: sqflite queues it.
      unawaited(db.insertGnssFix(sid, fix).then((_) {
        _writeFailuresInARow = 0;
        if (raw) {
          stored++;
        } else {
          fusedStored++;
        }
      }, onError: _writeFailed));
    } catch (e) {
      _writeFailed(e);
    }
  }

  void _writeFailed(Object e) {
    failed++;
    if (failed == 1) _report('fixes cannot be saved: $e');
    if (++_writeFailuresInARow >= _maxWriteFailuresInARow && _running) {
      _gaveUp = true;
      _report('given up: $_writeFailuresInARow fixes in a row could not be saved');
      unawaited(stop());
    }
  }

  void _failed(String why) {
    if (!_running) return;
    try {
      final sub = _sub;
      _sub = null;
      _delivering = false;
      if (sub != null) unawaited(sub.cancel().catchError((Object _) {}));
      if (_retryTimer?.isActive ?? false) return;
      _retries++;
      if (_retries == 1) {
        _report('unavailable: $why');
      } else if (_retries == _quickRetries + 1) {
        _report('still unavailable, now tried every ${formatSpan(slowRetryAfter.inMilliseconds)}: $why');
      }
      _retryTimer = Timer(_retries <= _quickRetries ? retryAfter : slowRetryAfter, () {
        if (_running && _sub == null) _listen();
      });
    } catch (_) {
      // Left as it is: the recording does not depend on it.
    }
  }

  /// A receiver that has gone quiet is reported once. Indoors or in a
  /// gondola that is how it should be; in case the request itself was lost,
  /// it is made again now and then.
  void _watch() {
    if (!_running || _sub == null) return;
    try {
      final now = DateTime.now();
      final last = _lastFixAt;
      final since = now.difference(last ?? _listeningSince);
      if (!_quiet && since >= quietAfter && !since.isNegative) {
        _quiet = true;
        _report(last == null
            ? 'no fix ${formatSpan(since.inMilliseconds)} after starting'
            : 'no fix for ${formatSpan(since.inMilliseconds)}');
      }
      if (_quiet && now.difference(_listeningSince) >= restartAfter) unawaited(_restart());
    } catch (_) {
      // Looked at again at the next check.
    }
  }

  Future<void> _restart() async {
    final sub = _sub;
    _sub = null;
    // Counted from now, so that a slow cancel is not followed by another.
    _listeningSince = DateTime.now();
    try {
      await sub?.cancel();
    } catch (_) {
      // Nothing to clean up if the platform side is already gone.
    }
    try {
      if (_running && _sub == null && !(_retryTimer?.isActive ?? false)) _listen();
    } catch (_) {
      // The next check tries again.
    }
  }

  void _report(String status) {
    try {
      onStatus?.call(status);
    } catch (_) {
      // A listener's trouble is not the log's.
    }
  }

  /// The counters in words, for the diagnostics log.
  String get summary {
    final b = StringBuffer('$stored raw GPS fixes stored');
    final last = _lastFixAt;
    if (last != null) b.write(', the last ${formatSpan(DateTime.now().difference(last).inMilliseconds)} ago');
    if (fusedStored > 0) b.write(', $fusedStored fused fixes kept as delivered');
    if (failed > 0) b.write(', $failed COULD NOT BE SAVED');
    if (_gaveUp) b.write(', given up');
    return b.toString();
  }

  Future<void> stop() async {
    _running = false;
    _retryTimer?.cancel();
    _watchTimer?.cancel();
    final sub = _sub;
    _sub = null;
    try {
      await sub?.cancel();
    } catch (_) {
      // Nothing to clean up if the platform side is already gone.
    }
  }
}

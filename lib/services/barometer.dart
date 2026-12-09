import 'dart:async';

import 'package:sensors_plus/sensors_plus.dart';

import '../core/pressure_track.dart';

/// Starts the platform barometer: pressure in hPa, about once a second.
/// The stream fails when the phone has no barometer (or, on iOS, when Motion
/// access was refused).
typedef PressureSource = Stream<double> Function();

/// Android: the pressure sensor through SensorManager, which needs no
/// permission and no Activity. iOS: CMAltimeter (asks for Motion & Fitness).
Stream<double> platformPressureSource() =>
    barometerEventStream(samplingPeriod: const Duration(seconds: 1)).map((e) => e.pressure);

/// Keeps the recent barometer readings of a recording.
///
/// Pressure is a bonus on top of the GPS track: whatever goes wrong here is
/// reported through [onStatus] and otherwise ignored, and fixes are then
/// simply stored without a pressure.
class BarometerSampler {
  final PressureSource source;

  /// Called with a short text when the barometer starts delivering, fails or
  /// goes quiet. Never called per reading.
  final void Function(String status)? onStatus;

  BarometerSampler(this.source, {this.onStatus});

  static const int _maxRetries = 3;

  final PressureTrack track = PressureTrack();
  StreamSubscription<double>? _sub;
  Timer? _retryTimer;
  Timer? _silenceTimer;
  bool _running = false;
  bool _delivering = false;
  int _retries = 0;

  /// Whether at least one reading has arrived since [start].
  bool get isDelivering => _delivering;

  void start() {
    if (_running) return;
    _running = true;
    _retries = 0;
    _delivering = false;
    _listen();
    _silenceTimer = Timer(const Duration(seconds: 20), () {
      if (_running && !_delivering) _report('no readings after 20 s');
    });
  }

  void _listen() {
    // The plugin makes a platform call of its own that nothing awaits; the
    // zone catches it if it fails (no such plugin in this engine).
    runZonedGuarded(() {
      _sub = source().listen(
        _onReading,
        onError: (Object e) => _failed('$e'),
        onDone: () => _failed('stream ended'),
        cancelOnError: true,
      );
    }, (e, _) => _failed('$e'));
  }

  void _onReading(double hPa) {
    if (!_running) return;
    track.addReading(DateTime.now().millisecondsSinceEpoch, hPa);
    // Working again: a later failure gets its retries afresh, so that three
    // hiccups over a long day do not end the barometer for the day.
    _retries = 0;
    if (!_delivering && track.length > 0) {
      _delivering = true;
      _report('working, first reading ${hPa.toStringAsFixed(1)} hPa');
    }
  }

  void _failed(String why) {
    if (!_running) return;
    final sub = _sub;
    _sub = null;
    if (sub != null) unawaited(sub.cancel().catchError((Object _) {}));
    if (_retryTimer?.isActive ?? false) return;
    if (_retries >= _maxRetries) {
      _report('unavailable, given up: $why');
      return;
    }
    _retries++;
    if (_retries == 1) _report('unavailable: $why');
    _retryTimer = Timer(const Duration(seconds: 30), () {
      if (_running) _listen();
    });
  }

  void _report(String status) {
    try {
      onStatus?.call(status);
    } catch (_) {
      // A listener's trouble is not the barometer's.
    }
  }

  /// Pressure for a fix timed [fixT] arriving now, or -1.
  double pressureFor(int fixT) {
    if (!_delivering) return -1;
    return track.pressureFor(fixT: fixT, arrivalMs: DateTime.now().millisecondsSinceEpoch);
  }

  Future<void> stop() async {
    _running = false;
    _retryTimer?.cancel();
    _silenceTimer?.cancel();
    final sub = _sub;
    _sub = null;
    try {
      await sub?.cancel();
    } catch (_) {
      // Nothing to clean up if the platform side is already gone.
    }
    track.clear();
  }
}

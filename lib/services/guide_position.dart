import 'dart:async';

import 'package:flutter/foundation.dart';

import 'recorder.dart';

/// Where I am for directions when nothing is recording: a modest stream of
/// positions, only while directions want it, the app is in front and the
/// recorder is not running (whose fixes are used instead). Stops the moment
/// any of that changes. Never asks for a permission; without one the
/// source ends and directions say the position is not known.
class GuidePosition extends ChangeNotifier {
  /// Opens the stream; null: no positions here (tests, unsupported phones).
  final Stream<RawFix> Function()? source;
  final DateTime Function() clock;

  /// With the stream open this long and no usable fix, [slow] is set: the
  /// screen stops saying "finding" and says what to check.
  final Duration noFixWithin;
  GuidePosition({this.source, this.clock = DateTime.now, this.noFixWithin = const Duration(seconds: 45)});

  RawFix? fix;

  /// Listening, but nothing usable came within [noFixWithin].
  bool slow = false;
  Timer? _slowTimer;

  /// When [fix] came in, by [clock].
  DateTime? at;

  bool _wanted = false, _foreground = true, _recording = false;
  StreamSubscription<RawFix>? _sub;

  /// The stream is open.
  bool get running => _sub != null;

  /// Directions are shown (an overview or guidance).
  set wanted(bool v) => _set(() => _wanted = v);

  /// The app is on screen (not in the background, not the screen off).
  set foreground(bool v) => _set(() => _foreground = v);

  /// The recorder is running: its fixes are used, this stream is not needed.
  set recording(bool v) => _set(() => _recording = v);

  /// Try the stream again (a permission was just given, say).
  void lookAgain() => _sync();

  void _set(void Function() change) {
    change();
    _sync();
  }

  void _sync() {
    final run = _wanted && _foreground && !_recording && source != null;
    if (run && _sub == null) {
      try {
        _sub = source!().listen(_onFix, onError: (Object _) => _close(), onDone: _close, cancelOnError: true);
        _slowTimer?.cancel();
        _slowTimer = Timer(noFixWithin, () {
          if (_sub == null) return;
          slow = true;
          notifyListeners();
        });
      } catch (_) {
        _sub = null;
      }
    } else if (!run && _sub != null) {
      _close();
    }
  }

  /// Let go of the stream now (and until wanted again).
  Future<void> pause() async {
    final s = _sub;
    _sub = null;
    _stopTimer();
    await s?.cancel();
  }

  void _close() {
    final s = _sub;
    _sub = null;
    _stopTimer();
    s?.cancel();
    // Listeners hear that nothing is being looked for any more (a stream
    // ended for want of a permission, say).
    if (s != null) notifyListeners();
  }

  void _stopTimer() {
    _slowTimer?.cancel();
    _slowTimer = null;
    slow = false;
  }

  void _onFix(RawFix f) {
    // Fixes worse than this are no help on a piste (and on iOS the first
    // ones often are).
    if (f.accuracy > 80) return;
    _slowTimer?.cancel();
    slow = false;
    fix = f;
    at = clock();
    notifyListeners();
  }

  @override
  void dispose() {
    final s = _sub;
    _sub = null;
    _stopTimer();
    s?.cancel();
    super.dispose();
  }
}

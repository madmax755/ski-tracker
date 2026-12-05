import 'dart:async';

import 'package:flutter/services.dart';

/// Haptic vocabulary. Call by meaning, not by strength, so the whole app
/// buzzes the same way for the same thing. Uses the platform's own feedback
/// (no plugin); on devices without a suitable motor these do nothing.
abstract final class Haptics {
  /// Switch off everywhere (a future setting; tests).
  static bool enabled = true;

  /// A selection moved: tab change, toggle, picking a row.
  static void tick() => _fire(HapticFeedback.selectionClick);

  /// A button went down.
  static void press() => _fire(HapticFeedback.lightImpact);

  /// Something started or was committed: START, joining a group.
  static void confirm() => _fire(HapticFeedback.mediumImpact);

  /// A weighty action completed: hold-to-stop, delete.
  static void heavy() => _fire(HapticFeedback.heavyImpact);

  /// Refused or not enough: a hold released too early, a blocked action.
  static void reject() => _fire(HapticFeedback.selectionClick);

  /// The day changed state while you were not looking (boarded a lift, a run
  /// began): two beats, so it reads differently from a button press.
  static void transition() {
    _fire(HapticFeedback.mediumImpact);
    Timer(const Duration(milliseconds: 140), () => _fire(HapticFeedback.mediumImpact));
  }

  static void _fire(Future<void> Function() feedback) {
    if (!enabled) return;
    // No motor, no platform channel (tests): never the caller's problem.
    feedback().catchError((Object _) {});
  }
}

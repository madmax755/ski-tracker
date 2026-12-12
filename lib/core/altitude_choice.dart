import 'gnss_fix.dart';

/// Chooses, fix by fix, whose height a recording keeps that has two sources
/// of it: Google's fused provider, which Android recordings used to be made
/// of, and the satellite receiver itself. Recordings are made of the
/// receiver's fixes now; this is what mends the ones stored before, from the
/// fixes kept beside them (`mendStuckAltitudes`).
///
/// The fused height is believed until this phone shows that it cannot be.
/// The fault it is caught by: on some phones the fused provider hands out a
/// height it worked out earlier, the very same number fix after fix, while
/// the skier and the receiver's height go up or down the mountain; then it
/// jumps to another one. A fused height that is still exactly the same
/// number after the receiver's has moved [movedM] is one proof, and that fix
/// takes the receiver's height. After [proofsNeeded] of them the fused height
/// is not used again in this recording: each fix takes the height the
/// receiver gave for that same moment.
///
/// A phone whose fused height behaves keeps it: nothing changes there.
class AltitudeChoice {
  /// A receiver fix that reached the recorder this long before the fused one
  /// is the same moment: the fused provider passes the receiver's fix on
  /// within milliseconds.
  final int freshMs;

  /// How far the receiver's height must have moved, while the fused height
  /// stayed the very same number, for that to count as proof; the two must
  /// be this far apart by then as well. A fused height in whole metres may
  /// repeat honestly on the flat: the receiver's does not move this far there.
  final double movedM;

  /// Proofs before the fused height is given up for the recording.
  final int proofsNeeded;

  /// With the fused height given up and the receiver quiet (a building, a
  /// tunnel), its last height stands for this long before the fused one is
  /// taken again for want of anything better.
  final int holdMs;

  /// A receiver height less sure of itself than this is not used.
  final double maxVerticalAccuracyM;

  AltitudeChoice({
    this.freshMs = 1500,
    this.movedM = 8,
    this.proofsNeeded = 3,
    this.holdMs = 120000,
    this.maxVerticalAccuracyM = 25,
  });

  double? _receiverAlt;
  int _receiverAt = 0;
  double? _lastFusedAlt;

  /// The receiver's height when the fused one took its present value.
  double? _receiverAltThen;
  int _proofs = 0;
  bool _givenUp = false;
  bool _newlyGivenUp = false;

  /// Heights taken from the receiver, and from the fused provider, so far.
  int fromReceiver = 0;
  int fromFused = 0;

  /// Whether the fused height has been given up for this recording.
  bool get fusedGivenUp => _givenUp;

  /// How often the fused height was caught repeating itself.
  int get proofs => _proofs;

  /// True once, right after the fused height was given up: for the log.
  bool takeNews() {
    final news = _newlyGivenUp;
    _newlyGivenUp = false;
    return news;
  }

  /// A fix of the satellite receiver, as it reached the recorder.
  void receiver(GnssFix fix) {
    final alt = fix.alt;
    if (alt == null || !alt.isFinite) return;
    final sure = fix.verticalAccuracy;
    if (sure != null && sure > maxVerticalAccuracyM) return;
    _receiverAlt = alt;
    _receiverAt = fix.receivedAt;
  }

  /// The receiver is no longer listened to: what it said last is forgotten.
  void receiverGone() {
    _receiverAlt = null;
    _receiverAltThen = null;
  }

  /// The height to keep for a fused fix that has just arrived, [receivedAt]
  /// by the phone's clock, with the height [fusedAlt] (metres above the
  /// ellipsoid; not finite or exactly 0 where the provider gave none).
  double pick(double fusedAlt, {required int receivedAt}) {
    final given = fusedAlt.isFinite && fusedAlt != 0;
    final receiverAlt = _receiverAlt;
    final age = receivedAt - _receiverAt;
    final fresh = receiverAlt != null && age >= 0 && age <= freshMs;
    final now = fresh ? receiverAlt : null;

    bool frozen = false;
    if (given) {
      if (fusedAlt != _lastFusedAlt) {
        _lastFusedAlt = fusedAlt;
        _receiverAltThen = now;
      } else if (now != null) {
        final then = _receiverAltThen ??= now;
        frozen = (now - then).abs() >= movedM && (now - fusedAlt).abs() >= movedM;
        if (frozen && !_givenUp && ++_proofs >= proofsNeeded) {
          _givenUp = true;
          _newlyGivenUp = true;
        }
      }
    }

    if (now != null && (_givenUp || frozen || !given)) {
      fromReceiver++;
      return now;
    }
    // Given up and the receiver quiet: its last height, for a while.
    if (_givenUp && receiverAlt != null && age >= 0 && age <= holdMs) {
      fromReceiver++;
      return receiverAlt;
    }
    fromFused++;
    return fusedAlt;
  }

  /// The counters in words, for the diagnostics log; null while there has
  /// been no second source to choose from.
  String? get summary {
    if (fromReceiver == 0 && _proofs == 0) return null;
    final total = fromReceiver + fromFused;
    return _givenUp
        ? 'altitude from the GPS receiver for $fromReceiver of $total fixes (fused altitude given up)'
        : 'altitude from the GPS receiver for $fromReceiver of $total fixes (fused altitude caught stuck $_proofs times)';
  }
}

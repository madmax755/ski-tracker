// Whose altitude a recording keeps on a phone with two sources of it.
import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/altitude_choice.dart';
import 'package:skitracker/core/gnss_fix.dart';

void main() {
  const t0 = 1797064440000;

  /// The receiver's fix of second [i], reaching the recorder 10 ms before
  /// the fused one of that second.
  GnssFix receiver(int i, double alt, {double? verticalAccuracy = 2.5}) => GnssFix(
    source: GnssSource.gps,
    t: t0 + i * 1000,
    receivedAt: t0 + i * 1000 - 10,
    lat: 45.3,
    lon: 6.5,
    alt: alt,
    verticalAccuracy: verticalAccuracy,
  );

  /// Second [i]: the receiver says [receiverAlt] (null: nothing from it),
  /// the fused provider [fusedAlt]. The altitude kept.
  double second(AltitudeChoice c, int i, double fusedAlt, double? receiverAlt) {
    if (receiverAlt != null) c.receiver(receiver(i, receiverAlt));
    return c.pick(fusedAlt, receivedAt: t0 + i * 1000);
  }

  test('a fused altitude that moves is kept, whatever the receiver says', () {
    final c = AltitudeChoice();
    for (int i = 0; i < 600; i++) {
      // Down a run, the two 30 m apart all the way.
      expect(second(c, i, 2500.0 - i * 4, 2530.0 - i * 4), 2500.0 - i * 4);
    }
    expect(c.fusedGivenUp, isFalse);
    expect(c.proofs, 0);
    expect(c.fromFused, 600);
    expect(c.fromReceiver, 0);
    expect(c.takeNews(), isFalse);
    expect(c.summary, isNull);
  });

  test('without a receiver the fused altitude is all there is', () {
    final c = AltitudeChoice();
    for (int i = 0; i < 50; i++) {
      expect(second(c, i, 1783.5, null), 1783.5);
    }
    expect(c.fusedGivenUp, isFalse);
    expect(c.summary, isNull);
  });

  test('stuck while the receiver climbs: the receiver is taken, and after three such fixes for good', () {
    final c = AltitudeChoice();
    // Both agree at the bottom of the lift.
    expect(second(c, 0, 1786.2, 1786.2), 1786.2);
    // The fused altitude then stays on that very number; the lift climbs 2.5 m a second.
    expect(second(c, 1, 1786.2, 1788.7), 1786.2);
    expect(second(c, 2, 1786.2, 1791.2), 1786.2);
    expect(second(c, 3, 1786.2, 1793.7), 1786.2);
    expect(c.proofs, 0);
    // 8 m on, it is proof: this fix is the receiver's.
    expect(second(c, 4, 1786.2, 1796.2), 1796.2);
    expect(c.proofs, 1);
    expect(c.fusedGivenUp, isFalse);
    expect(second(c, 5, 1786.2, 1798.7), 1798.7);
    expect(c.takeNews(), isFalse);
    expect(second(c, 6, 1786.2, 1801.2), 1801.2);
    expect(c.fusedGivenUp, isTrue);
    // Said once.
    expect(c.takeNews(), isTrue);
    expect(c.takeNews(), isFalse);

    // From here on the receiver, also when the fused altitude moves again
    // or jumps to another old number.
    expect(second(c, 7, 1803.7, 1803.7), 1803.7);
    expect(second(c, 8, 2886.7, 1806.2), 1806.2);
    expect(second(c, 9, 2886.7, 1808.7), 1808.7);
    expect(c.fromReceiver, 6);
    expect(c.fromFused, 4);
    expect(c.summary, 'altitude from the GPS receiver for 6 of 10 fixes (fused altitude given up)');
  });

  test('the fused altitude coming unstuck before the third proof is believed again', () {
    final c = AltitudeChoice();
    second(c, 0, 2000, 2000);
    for (int i = 1; i <= 3; i++) {
      second(c, i, 2000, 2000.0 + i * 3);
    }
    // 9 m on: one proof, and the receiver's altitude for that fix.
    expect(c.proofs, 1);
    expect(c.fromReceiver, 1);
    // It moves again, and is taken again.
    expect(second(c, 4, 2012, 2012.5), 2012);
    expect(second(c, 5, 2015, 2015.5), 2015);
    expect(c.fusedGivenUp, isFalse);
    expect(c.summary, 'altitude from the GPS receiver for 1 of 6 fixes (fused altitude caught stuck 1 times)');
  });

  test('a fused altitude in whole metres that repeats on the flat is not stuck', () {
    final c = AltitudeChoice();
    for (int i = 0; i < 300; i++) {
      // The receiver wanders a few metres around a level it is 6 m off.
      final wander = [0.0, 1.5, 3.0, 4.5, 3.0, 1.5, 0.0, -1.5, -3.0, -1.5][i % 10];
      expect(second(c, i, 1850, 1856 + wander), 1850);
    }
    expect(c.proofs, 0);
  });

  test('standing still, both altitudes repeating, proves nothing', () {
    final c = AltitudeChoice();
    for (int i = 0; i < 300; i++) {
      expect(second(c, i, 2886.7, 2845.2), 2886.7);
    }
    expect(c.proofs, 0);
  });

  test('a receiver fix that is not of this moment does not count', () {
    final c = AltitudeChoice();
    c.receiver(receiver(0, 2000));
    // Two seconds old by the time each fused fix arrives.
    for (int i = 0; i < 20; i++) {
      c.receiver(receiver(i, 2000.0 + i * 10));
      expect(c.pick(1786.2, receivedAt: t0 + i * 1000 + 2000), 1786.2);
    }
    expect(c.proofs, 0);
    // Nor one from the future (a clock set back).
    c.receiver(receiver(100, 2500));
    expect(c.pick(1786.2, receivedAt: t0 + 99000), 1786.2);
  });

  test('a receiver unsure of its altitude is not used', () {
    final c = AltitudeChoice();
    for (int i = 0; i < 20; i++) {
      c.receiver(receiver(i, 2000.0 + i * 10, verticalAccuracy: 60));
      expect(c.pick(1786.2, receivedAt: t0 + i * 1000), 1786.2);
    }
    expect(c.proofs, 0);
    // One that does not say how sure it is, is.
    for (int i = 20; i < 30; i++) {
      c.receiver(receiver(i, 2000.0 + i * 10, verticalAccuracy: null));
      c.pick(1786.2, receivedAt: t0 + i * 1000);
    }
    expect(c.fusedGivenUp, isTrue);
  });

  test('given up and the receiver quiet: its last altitude for two minutes, then the fused one again', () {
    final c = AltitudeChoice();
    second(c, 0, 2000, 2000);
    for (int i = 1; i <= 6; i++) {
      second(c, i, 2000, 2000.0 + i * 3);
    }
    expect(c.fusedGivenUp, isTrue);
    // Into the lift station: nothing more from the receiver.
    expect(second(c, 10, 2000, null), 2018);
    expect(second(c, 100, 1783.5, null), 2018);
    expect(second(c, 125, 1783.5, null), 2018);
    expect(second(c, 126, 1783.5, null), 1783.5);
    // Out again.
    expect(second(c, 200, 1783.5, 2031), 2031);
  });

  test('no altitude from the fused provider: the receiver\'s of that moment', () {
    final c = AltitudeChoice();
    expect(second(c, 0, 0, 2000), 2000);
    expect(second(c, 1, double.nan, 2003), 2003);
    // And nothing to take it from: as it came.
    expect(second(c, 5, 0, null), 0);
    expect(c.fusedGivenUp, isFalse);
  });

  test('the receiver switched off: what it said last is forgotten', () {
    final c = AltitudeChoice();
    second(c, 0, 2000, 2000);
    for (int i = 1; i <= 6; i++) {
      second(c, i, 2000, 2000.0 + i * 3);
    }
    expect(c.fusedGivenUp, isTrue);
    c.receiverGone();
    expect(second(c, 7, 2000, null), 2000);
  });
}

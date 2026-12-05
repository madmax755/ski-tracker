import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/pressure_track.dart';

void main() {
  // Phone-clock milliseconds; readings arrive once a second, falling 0.1 hPa
  // each (a lift going up).
  const start = 1700000000000;
  double at(int second) => 800 - second * 0.1;

  PressureTrack filled(int seconds) {
    final t = PressureTrack();
    for (int s = 0; s <= seconds; s++) {
      t.addReading(start + s * 1000, at(s));
    }
    return t;
  }

  test('a fix delivered promptly gets the newest reading', () {
    final t = filled(10);
    expect(t.pressureFor(fixT: start + 9700, arrivalMs: start + 10200), closeTo(at(10), 1e-9));
  });

  test('no reading within 3 s means no pressure', () {
    final t = filled(10);
    expect(t.pressureFor(fixT: start + 12400, arrivalMs: start + 12900), closeTo(at(10), 1e-9));
    expect(t.pressureFor(fixT: start + 13600, arrivalMs: start + 14100), -1);
    expect(PressureTrack().pressureFor(fixT: start, arrivalMs: start), -1);
  });

  test('fixes delivered late in a batch get the readings from when they were taken', () {
    final t = filled(60);
    // Normal delivery first: fixes arrive 400 ms after their own time.
    expect(t.pressureFor(fixT: start + 20000, arrivalMs: start + 20400), closeTo(at(20), 1e-9));
    // Then the OS holds fixes back and hands over 30 s worth at once.
    for (int s = 31; s <= 60; s++) {
      expect(t.pressureFor(fixT: start + s * 1000, arrivalMs: start + 60400), closeTo(at(s), 1e-9), reason: 'fix $s');
    }
  });

  test('a GPS clock that disagrees with the phone clock does not shift the pairing', () {
    final t = PressureTrack();
    // The fix times run 7 s ahead of the phone's clock all along.
    for (int s = 0; s <= 40; s++) {
      t.addReading(start + s * 1000, at(s));
      final p = t.pressureFor(fixT: start + s * 1000 + 7000, arrivalMs: start + s * 1000 + 300);
      expect(p, closeTo(at(s), 1e-9), reason: 'fix $s');
    }
    // ...and 7 s behind.
    final u = PressureTrack();
    for (int s = 0; s <= 40; s++) {
      u.addReading(start + s * 1000, at(s));
      expect(u.pressureFor(fixT: start + s * 1000 - 7000, arrivalMs: start + s * 1000 + 300), closeTo(at(s), 1e-9));
    }
  });

  test('a fix older than everything kept gets nothing', () {
    final t = filled(400);
    expect(t.pressureFor(fixT: start + 400000, arrivalMs: start + 400100), closeTo(at(400), 1e-9));
    // 300 s late: its reading was dropped long ago.
    expect(t.pressureFor(fixT: start + 100000, arrivalMs: start + 400100), -1);
    // 100 s late: still there.
    expect(t.pressureFor(fixT: start + 300000, arrivalMs: start + 400100), closeTo(at(300), 1e-9));
  });

  test('glitches are ignored and memory stays bounded', () {
    final t = PressureTrack();
    for (final bad in [double.nan, double.infinity, -1.0, 0.0, 299.9, 1100.1, 5000.0]) {
      t.addReading(start, bad);
    }
    expect(t.length, 0);
    // Six hours at 5 readings a second.
    for (int i = 0; i < 6 * 3600 * 5; i++) {
      t.addReading(start + i * 200, 750);
    }
    expect(t.length, lessThanOrEqualTo((PressureTrack.keepMs + 31000) ~/ 200 + 1));
    expect(t.lastReadingAt, start + (6 * 3600 * 5 - 1) * 200);
  });

  test('the phone clock being set back drops readings that no longer line up', () {
    final t = filled(30);
    t.addReading(start - 3600000, 790);
    expect(t.length, 1);
    expect(t.pressureFor(fixT: start - 3600000, arrivalMs: start - 3600000 + 200), 790);
  });
}

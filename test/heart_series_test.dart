import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/heart_rate.dart';

void main() {
  // A sample every 10 s for two minutes, then nothing (the watch has not
  // synced the rest), and one lone sample much later.
  final series = HeartSeries.of([
    for (int s = 0; s <= 120; s += 10) (s * 1000, 100 + s ~/ 10),
    (900 * 1000, 140),
  ]);

  test('between samples: the line from one to the next', () {
    expect(series.at(55000), closeTo(105.5, 0.6));
    expect(series.at(120000), 112);
  });

  test('after the last sample nothing is made up: no flat line over minutes', () {
    expect(series.at(120000 + 20000), 112, reason: 'a sample speaks for the seconds around it');
    expect(series.at(120000 + 60000), isNull);
    expect(series.at(120000 + 170000), isNull);
    expect(series.at(-60000), isNull);
  });

  test('a lone sample does not spread either', () {
    expect(series.at(900000 - 10000), 140);
    expect(series.at(900000 - 100000), isNull);
    expect(series.lastTime, 900000);
    expect(HeartSeries.empty.lastTime, isNull);
  });
}

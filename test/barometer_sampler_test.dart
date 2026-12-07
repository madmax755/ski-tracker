import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/services/barometer.dart';

void main() {
  testWidgets('a barometer that hiccups now and then over a long day is never given up', (tester) async {
    final statuses = <String>[];
    final streams = <StreamController<double>>[];
    final b = BarometerSampler(() {
      final c = StreamController<double>();
      streams.add(c);
      return c.stream;
    }, onStatus: statuses.add);
    b.start();
    for (int hiccup = 0; hiccup < 6; hiccup++) {
      streams.last.add(800);
      await tester.pump();
      expect(b.track.length, greaterThan(0));
      streams.last.addError(Exception('sensor hiccup'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 31));
    }
    expect(streams, hasLength(7));
    expect(statuses.where((s) => s.contains('given up')), isEmpty);
    unawaited(b.stop());
    await tester.pump();
  });

  testWidgets('one that never delivers is given up after three tries', (tester) async {
    final statuses = <String>[];
    int listens = 0;
    final b = BarometerSampler(() {
      listens++;
      return Stream<double>.error(Exception('NO_SENSOR'));
    }, onStatus: statuses.add);
    b.start();
    for (int i = 0; i < 6; i++) {
      await tester.pump();
      await tester.pump(const Duration(seconds: 31));
    }
    expect(listens, 4);
    expect(statuses.last, contains('given up'));
    unawaited(b.stop());
    await tester.pump();
  });
}

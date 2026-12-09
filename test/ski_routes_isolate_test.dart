import 'dart:async';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/ui/friends/meetup_eta.dart';

import 'support/piste_fixture.dart';

void main() {
  // On the phone the piste map is hundreds of ways and screens are listening:
  // the graph must still arrive from the other isolate.
  test('a large piste map becomes a graph while something unsendable listens', () async {
    final ways = fixtureWays();
    expect(ways.length, greaterThan(SkiRoutes.buildNowUpTo));
    final index = PisteIndex(ways);
    final routes = SkiRoutes();
    final port = ReceivePort();
    final built = Completer<void>();
    void listener() {
      port.hashCode;
      if (!built.isCompleted) built.complete();
    }

    routes.addListener(listener);
    addTearDown(() {
      routes.removeListener(listener);
      port.close();
    });
    final sw = Stopwatch()..start();
    expect(routes.graphFor(index), isNull);
    await built.future.timeout(const Duration(seconds: 20));
    expect(routes.graphFor(index), isNotNull);
    // ignore: avoid_print
    print('graph of ${ways.length} ways in ${sw.elapsedMilliseconds} ms');
  });
}

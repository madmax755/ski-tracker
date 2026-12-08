import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/friends/api.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/core/geo.dart';
import 'package:skitracker/core/lift_lines.dart';
import 'package:skitracker/core/lift_speeds.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/ski_route.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/services/lift_speeds.dart';

import 'support/piste_fixture.dart';

/// A ride of [way] from its first point at [speed] m/s, a fix a second,
/// standing still for [stopS] seconds a third of the way up.
List<TrackPoint> ride(MapWay way, double speed, {int stopS = 0}) {
  final c = way.coords;
  final cum = <double>[0];
  for (int k = 0; k + 1 < way.pointCount; k++) {
    cum.add(cum.last + haversine(c[2 * k], c[2 * k + 1], c[2 * k + 2], c[2 * k + 3]));
  }
  final out = <TrackPoint>[];
  var t = 1000000, m = 0.0, stopped = 0;
  while (m < cum.last) {
    int k = 0;
    while (k + 2 < cum.length && cum[k + 1] < m) {
      k++;
    }
    final f = ((m - cum[k]) / (cum[k + 1] - cum[k])).clamp(0.0, 1.0);
    out.add(TrackPoint(
      t: t,
      lat: c[2 * k] + f * (c[2 * k + 2] - c[2 * k]),
      lon: c[2 * k + 1] + f * (c[2 * k + 3] - c[2 * k + 1]),
      alt: 1800 + m * 0.3,
      speed: speed,
      accuracy: 6,
    ));
    t += 1000;
    if (m > cum.last / 3 && stopped < stopS) {
      stopped++;
    } else {
      m += speed;
    }
  }
  return out;
}

class FakeLifts implements LiftSpeedApi {
  final posted = <({int wayId, double speed})>[];
  var fetches = 0, fail = false;
  Map<int, ({double v, int n})> answer = {};
  int? askedSince;

  @override
  Future<void> postLiftSpeeds(GroupCredentials c, List<({int wayId, double speed})> rides) async {
    if (fail) throw Exception('offline');
    posted.addAll(rides);
  }

  @override
  Future<({int serverTime, Map<int, ({double v, int n})> lifts})> getLiftSpeeds(GroupCredentials c, {int since = 0}) async {
    if (fail) throw Exception('offline');
    fetches++;
    askedSince = since;
    return (serverTime: 777, lifts: answer);
  }
}

const creds = GroupCredentials(
    serverUrl: 'https://x.test', code: 'ABCD2345', groupName: 'g', groupToken: 't', memberId: 'm', memberSecret: 's');

void main() {
  final ways = fixtureWays();
  final lines = LiftLines(ways);
  final lift = lines.ways.reduce((a, b) => _len(a) > _len(b) ? a : b);

  tearDown(() => learnedLiftSpeeds = const {});

  test('a ride gives the speed the lift runs at, a stop on the way left out', () {
    for (final v in [2.6, 5.4]) {
      final pts = ride(lift, v, stopS: 90);
      final alt = [for (final p in pts) p.alt];
      final got = measureLiftRide(lines, pts, alt, 0, pts.length - 1);
      expect(got.map((r) => r.wayId), contains(lift.id));
      expect(got.firstWhere((r) => r.wayId == lift.id).speed, closeTo(v, 0.15));
    }
  });

  test('too little of a line says nothing', () {
    final pts = ride(lift, 5).take(40).toList();
    expect(measureLiftRide(lines, pts, [for (final p in pts) p.alt], 0, pts.length - 1), isEmpty);
  });

  test('the book: everyone\'s rides before my own, mine before a single stranger\'s; kept across a restart', () {
    var book = const LiftSpeedBook().withRides([(wayId: 1, speed: 4.0), (wayId: 1, speed: 4.4), (wayId: 2, speed: 3.0)], 5000);
    book = book.copy(shared: {1: (v: 5.0, n: 1), 2: (v: 2.5, n: 6), 3: (v: 6.0, n: 1)});
    expect(book.speeds, {1: closeTo(4.2, 1e-9), 2: 2.5, 3: 6.0});
    final again = LiftSpeedBook.decode(book.encode());
    expect(again.speeds, book.speeds);
    expect(again.pending.length, 3);
    expect(again.learnedTo, 5000);
    expect(LiftSpeedBook.decode('nonsense').speeds, isEmpty);
  });

  test('routes reckon with the learned speed, within what the kind of lift can do', () {
    final kind = liftSpeed(lift.detail);
    expect(liftSpeedOf(lift), kind);
    learnedLiftSpeeds = {lift.id: kind * 1.3};
    expect(liftSpeedOf(lift), closeTo(kind * 1.3, 1e-9));
    learnedLiftSpeeds = {lift.id: kind * 9};
    expect(liftSpeedOf(lift), kind * 2);
  });

  test('rides wait until they can be sent; the server is asked only now and then', () async {
    String? saved;
    var now = DateTime(2026, 12, 8, 16);
    final l = LiftSpeedLearner(save: (j) async => saved = j, clock: () => now);
    await l.book.let((b) async => l.book = b.withRides([(wayId: 9, speed: 4.2)], 1));
    final api = FakeLifts()..fail = true;
    await l.syncWith(api, creds);
    expect(l.book.pending.length, 1);
    api
      ..fail = false
      ..answer = {9: (v: 4.3, n: 4)};
    // Just failed: not at once again, but what waits still goes.
    await l.syncWith(api, creds);
    expect(api.posted, [(wayId: 9, speed: 4.2)]);
    expect(l.book.pending, isEmpty);
    expect(api.fetches, 1);
    expect(learnedLiftSpeeds[9], 4.3);
    expect(LiftSpeedBook.decode(saved).since, 777);
    await l.syncWith(api, creds);
    expect(api.fetches, 1);
    now = now.add(const Duration(hours: 7));
    await l.syncWith(api, creds);
    expect(api.fetches, 2);
    expect(api.askedSince, 777);
  });
}

double _len(MapWay w) {
  var s = 0.0;
  for (int k = 0; k + 1 < w.pointCount; k++) {
    s += haversine(w.coords[2 * k], w.coords[2 * k + 1], w.coords[2 * k + 2], w.coords[2 * k + 3]);
  }
  return s;
}

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/heart_rate.dart';
import 'package:skitracker/services/health_service.dart';

class FakeBackend implements HealthBackend {
  bool there = true, allow = true, fail = false;
  List<(int, num)> samples = [];
  int asked = 0;
  final written = <SkiWorkout>[];

  @override
  Future<bool> available() async => there;
  @override
  Future<bool> requestAccess() async => allow;
  @override
  Future<List<(int, num)>> heartRate(DateTime from, DateTime to) async {
    asked++;
    if (fail) throw StateError('no access');
    return [
      for (final s in samples)
        if (s.$1 >= from.millisecondsSinceEpoch && s.$1 <= to.millisecondsSinceEpoch) s,
    ];
  }

  @override
  Future<bool> writeWorkout(SkiWorkout w) async {
    written.add(w);
    return true;
  }
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 80));

void main() {
  group('HeartSeries', () {
    test('sorts, drops nonsense and repeats', () {
      final s = HeartSeries.of([(3000, 120), (1000, 90), (2000, 0), (3000, 130), (4000, 400)]);
      expect(s.t, [1000, 3000]);
      expect(s.bpm, [90, 120]);
    });

    test('reads between samples, and nothing far from any', () {
      final s = HeartSeries.of([(0, 100), (60000, 160)]);
      expect(s.at(30000), 130);
      expect(s.at(0), 100);
      expect(s.at(90000), 160);
      expect(s.at(60000 + 4 * 60000), isNull);
      expect(HeartSeries.empty.at(5), isNull);
    });

    test('average and highest over a stretch', () {
      final s = HeartSeries.of([(0, 100), (1000, 140), (2000, 180), (9000, 60)]);
      final r = s.between(0, 2000)!;
      expect(r.avg, 140);
      expect(r.max, 180);
      expect(r.samples, 3);
      expect(s.between(3000, 8000), isNull);
    });

    test('survives its own JSON, and bad JSON', () {
      final s = HeartSeries.of([(0, 100), (1000, 140)]);
      final back = HeartSeries.fromJson(s.toJson());
      expect(back.t, s.t);
      expect(back.bpm, s.bpm);
      expect(HeartSeries.fromJson('x').isEmpty, isTrue);
      expect(HeartSeries.fromJson({'t': [1], 'b': []}).isEmpty, isTrue);
    });
  });

  group('HealthService', () {
    late Directory dir;
    late FakeBackend backend;
    late DateTime now;
    final day = dayKey(DateTime(2026, 12, 5));
    final noon = DateTime(2026, 12, 5, 12).millisecondsSinceEpoch;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('health_test');
      backend = FakeBackend()..samples = [(noon, 110), (noon + 60000, 150)];
      now = DateTime(2026, 12, 5, 16);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    HealthService make({bool enabled = true}) =>
        HealthService(dir, backend: backend, now: () => now, enabled: enabled);

    test('asks nobody while switched off', () async {
      final h = make(enabled: false);
      expect(h.dayOf(day).isEmpty, isTrue);
      expect(h.at(noon), isNull);
      expect(await h.writeWorkouts([SkiWorkout(id: 'a', startMs: 0, endMs: 3600000, distanceM: 1)]), 0);
      await settle();
      expect(backend.asked, 0);
      expect(backend.written, isEmpty);
    });

    test('loads a day when asked and tells its listeners', () async {
      final h = make();
      int told = 0;
      h.addListener(() => told++);
      expect(h.dayOf(day).isEmpty, isTrue);
      await settle();
      expect(told, greaterThan(0));
      expect(h.at(noon + 30000), 130);
      expect(h.between(noon, noon + 60000)!.max, 150);
      // Asked once; not again within minutes.
      h.dayOf(day);
      await settle();
      expect(backend.asked, 1);
      // Later the same day, the watch may have synced more.
      now = now.add(const Duration(minutes: 6));
      backend.samples.add((noon + 120000, 170));
      h.dayOf(day);
      await settle();
      expect(backend.asked, 2);
      expect(h.at(noon + 120000), 170);
    });

    test('keeps a day on disk and leaves a settled day alone', () async {
      final a = make();
      a.dayOf(day);
      await settle();
      now = DateTime(2026, 12, 20);
      backend.samples = [];
      final b = make();
      b.dayOf(day);
      await settle();
      // Old answer was from the day itself, so one more look is due...
      expect(b.at(noon), 110, reason: 'an emptier answer does not wipe the day');
      final asked = backend.asked;
      now = now.add(const Duration(minutes: 6));
      b.dayOf(day);
      await settle();
      expect(backend.asked, asked, reason: 'looked once after the day settled; never again');
    });

    test('a failing health store costs nothing', () async {
      backend.fail = true;
      final h = make();
      h.dayOf(day);
      await settle();
      expect(h.at(noon), isNull);
    });

    test('connect explains itself', () async {
      final h = make();
      expect(await h.connect(), isTrue);
      expect(h.problem, isNull);
      backend.allow = false;
      expect(await h.connect(), isFalse);
      expect(h.problem, contains('Access'));
      backend.there = false;
      expect(await h.connect(), isFalse);
      expect(h.problem, isNotNull);
    });

    test('writes each recording once, again only when it has grown', () async {
      final h = make();
      const hour = 3600000;
      const w = SkiWorkout(id: 'ski-1', startMs: 0, endMs: hour, distanceM: 5000);
      const blip = SkiWorkout(id: 'ski-2', startMs: 0, endMs: 60000, distanceM: 5);
      expect(await h.writeWorkouts([w, blip]), 1);
      expect(await h.writeWorkouts([w]), 0);
      // A fresh service remembers.
      expect(await make().writeWorkouts([w]), 0);
      const grown = SkiWorkout(id: 'ski-1', startMs: 0, endMs: 2 * hour, distanceM: 9000);
      expect(await h.writeWorkouts([grown]), 1);
      expect(backend.written.length, 2);
    });
  });
}

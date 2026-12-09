import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/geo.dart';
import 'package:skitracker/core/piste_chain.dart';
import 'package:skitracker/core/pistes.dart';

import 'support/piste_fixture.dart';

/// Places in metres east and north of a point in Les Menuires.
const _lat0 = 45.32, _lon0 = 6.54;
const _mPerDegLat = 111320.0;
final _mPerDegLon = 111320.0 * 0.70337; // cos(45.32°)

List<double> _line(List<(double, double)> pts) => [
      for (final (e, n) in pts) ...[_lat0 + n / _mPerDegLat, _lon0 + e / _mPerDegLon],
    ];

int _id = 1;

MapWay _piste(List<(double, double)> pts, {String name = 'Bettex', Difficulty detail = Difficulty.easy, int? id}) =>
    Piste(id: id ?? _id++, name: name, difficulty: detail, coords: _line(pts));

List<int> _ids(PisteChain c) => [for (final p in c.pieces) p.way.id];

void main() {
  test('the points of a chain in its order, a reversed piece walked backwards, shared points once', () {
    final a = _piste([(0, 1000), (0, 600)]);
    final b = _piste([(50, 300), (20, 450), (0, 600)]); // drawn uphill
    final c = _piste([(50, 300), (50, 0)]);
    final chain = chainThrough(a, [a, b, c]);
    expect(chain.pieces[1].reversed, isTrue);
    expect(chainCoords(chain), _line([(0, 1000), (0, 600), (20, 450), (50, 300), (50, 0)]));
  });

  group('joining the pieces of one piste', () {
    test('pieces end to end make one chain, whichever is tapped', () {
      final a = _piste([(0, 1000), (0, 600)]);
      final b = _piste([(0, 600), (50, 300)]);
      final c = _piste([(50, 300), (50, 0)]);
      final all = [c, a, b];
      for (final tapped in all) {
        final chain = chainThrough(tapped, all);
        expect(_ids(chain), [a.id, b.id, c.id]);
        expect(chain.pieces.every((p) => !p.reversed), isTrue);
        expect(chain.lengthM, closeTo(400 + 304.1 + 300, 1));
      }
      final chain = chainThrough(b, all);
      expect(chain.startLat, a.coords[0]);
      expect(chain.endLat, c.coords[2]);
      expect(chain.endsMeet, isFalse);
    });

    test('ends a few metres apart still join; ends far apart do not', () {
      final a = _piste([(0, 1000), (0, 600)]);
      final near = _piste([(8, 594), (0, 300)]);
      final far = _piste([(0, 560), (0, 300)]);
      expect(_ids(chainThrough(a, [a, near])), [a.id, near.id]);
      expect(_ids(chainThrough(a, [a, far])), [a.id]);
    });

    test('a piece drawn the wrong way round is walked backwards', () {
      final a = _piste([(0, 1000), (0, 600)]);
      final b = _piste([(10, 300), (0, 600)]); // drawn uphill
      final c = _piste([(10, 300), (10, 0)]);
      final chain = chainThrough(c, [a, b, c]);
      expect(_ids(chain), [a.id, b.id, c.id]);
      expect([for (final p in chain.pieces) p.reversed], [false, true, false]);
      expect(chain.startLat, a.coords[0]);
      expect(chain.endLat, c.coords[2]);
      // The chain runs the way most of it is drawn.
      final mostlyUp = chainThrough(a, [
        _piste([(0, 600), (0, 1000)], id: a.id),
        b,
        _piste([(10, 0), (10, 300)], id: c.id),
      ]);
      expect(mostlyUp.pieces.first.way.id, c.id);
      expect(mostlyUp.pieces.first.reversed, isFalse);
    });

    test('two variants meeting at the bottom are not one up-and-down piste', () {
      // A V: both drawn down into the same point, nothing below.
      final left = _piste([(-300, 600), (0, 0)]);
      final right = _piste([(300, 600), (0, 0)]);
      expect(_ids(chainThrough(left, [left, right])), [left.id]);
      // Variants that fork at the top and part.
      final l = _piste([(0, 600), (-300, 0)]);
      final r = _piste([(0, 600), (300, 0)]);
      expect(_ids(chainThrough(r, [l, r])), [r.id]);
    });

    test('at a branch the longest way on through the tapped piece is taken', () {
      // Two variants join and carry on as one.
      final long = _piste([(-400, 1000), (0, 500)]);
      final short = _piste([(200, 700), (0, 500)]);
      final stem = _piste([(0, 500), (0, 0)]);
      final all = [long, short, stem];
      expect(_ids(chainThrough(short, all)), [short.id, stem.id]);
      expect(_ids(chainThrough(long, all)), [long.id, stem.id]);
      expect(_ids(chainThrough(stem, all)), [long.id, stem.id]);
      // A reversed piece at a branch is not trusted: the chain stops there.
      final reversedStem = _piste([(0, 0), (0, 500)]);
      expect(_ids(chainThrough(short, [long, short, reversedStem])), [short.id]);
    });

    test('a variant that leaves and rejoins part-way along takes the rest of the main line', () {
      final main = _piste([(0, 1000), (0, 800), (0, 600), (0, 400), (0, 200), (0, 0)]);
      final bypass = _piste([(0, 800), (150, 600), (0, 400)]);
      final chain = chainThrough(bypass, [main, bypass]);
      expect(_ids(chain), [main.id, bypass.id, main.id]);
      expect([for (final p in chain.pieces) (p.first, p.last)], [(0, 1), (0, 2), (3, 5)]);
      expect(chain.lengthM, closeTo(200 + 2 * 250 + 400, 1));
      expect(chain.startLat, main.coords[0]);
      expect(chain.endLat, main.coords[main.coords.length - 2]);
      // Tapping the main line gives the main line, whole.
      final whole = chainThrough(main, [main, bypass]);
      expect(_ids(whole), [main.id]);
      expect(whole.pieces.single.isWhole, isTrue);
      expect(whole.lengthM, closeTo(1000, 1));
    });

    test('a loop is walked once round, never forever', () {
      final a = _piste([(0, 0), (500, 0)]);
      final b = _piste([(500, 0), (250, 400)]);
      final c = _piste([(250, 400), (0, 0)]);
      final chain = chainThrough(a, [a, b, c]);
      expect(chain.pieces.length, 2);
      expect(_ids(chain).toSet().length, 2);
      expect(chain.lengthM, lessThan(500 + 2 * 471.7));
      // A piece whose ends meet is a chain of itself, with no top or bottom.
      final ring = _piste([(0, 0), (100, 100), (200, 0), (5, 5)]);
      final alone = chainThrough(ring, [ring, a]);
      expect(_ids(alone), [ring.id]);
      expect(alone.endsMeet, isTrue);
    });

    test('only pieces of the same piste: name, colour, kind', () {
      final a = _piste([(0, 1000), (0, 600)], name: 'Le Bettex');
      final sameName = _piste([(0, 600), (0, 300)], name: 'BETTEX');
      final otherColour = _piste([(0, 300), (0, 0)], name: 'Bettex', detail: Difficulty.intermediate);
      final otherName = _piste([(0, 1400), (0, 1000)], name: 'Gentianes');
      final lift = Lift(id: _id++, name: 'Bettex', type: LiftType.chairLift, coords: _line([(0, 0), (0, 1000)]));
      final unnamed = _piste([(0, 300), (0, 0)], name: '');
      final all = [a, sameName, otherColour, otherName, lift, unnamed];
      expect(_ids(chainThrough(a, all)), [a.id, sameName.id]);
      // Without a name a piece is only itself.
      expect(_ids(chainThrough(unnamed, all)), [unnamed.id]);
      expect(chainThrough(unnamed, all).lengthM, closeTo(300, 1));
      // A lift is one line already.
      expect(_ids(chainThrough(lift, all)), [lift.id]);
      expect(chainThrough(lift, all).lengthM, closeTo(1000, 1));
    });

    test('a groomed area is not a line and is not joined', () {
      final area = _piste([(0, 0), (100, 0), (100, 100), (0, 100), (0, 0)]);
      expect(area.isArea, isTrue);
      final line = _piste([(0, 0), (0, -300)]);
      expect(_ids(chainThrough(line, [line, area])), [line.id]);
      expect(_ids(chainThrough(area, [line, area])), [area.id]);
    });

    test('a tangle of one name answers at once', () {
      // A 12 x 12 grid of 264 pieces, all called the same.
      final ways = <MapWay>[];
      for (int i = 0; i < 12; i++) {
        for (int j = 0; j < 11; j++) {
          ways.add(_piste([(i * 100.0, j * 100.0), (i * 100.0, j * 100.0 + 100)]));
          ways.add(_piste([(j * 100.0, i * 100.0), (j * 100.0 + 100, i * 100.0)]));
        }
      }
      final sw = Stopwatch()..start();
      final chain = chainThrough(ways[50], ways);
      expect(sw.elapsedMilliseconds, lessThan(1000));
      expect(chain.pieces.length, greaterThan(1));
      expect(_ids(chain).toSet().length, chain.pieces.length);
    });
  });

  group('real pistes', () {
    final index = PisteIndex(fixtureWays());

    test('Bettex, cut into ten pieces, is 2.9 km from any of them', () {
      final chains = PisteChains.of(index);
      final pieces = index.ways.where((w) => w is Piste && w.name == 'Bettex' && w.difficulty == Difficulty.easy);
      final long = [for (final w in pieces) if (chains.chainFor(w).pieces.length > 1) w];
      expect(long.length, greaterThanOrEqualTo(9));
      for (final w in long) {
        final c = chains.chainFor(w);
        expect(c.lengthM, closeTo(2861, 20));
        expect(c.pieces.any((p) => identical(p.way, w)), isTrue);
      }
    });

    test('every piece of every piste chains up quickly, and the answer is kept', () {
      final chains = PisteChains.of(index);
      final sw = Stopwatch()..start();
      for (final w in index.ways) {
        final c = chains.chainFor(w);
        expect(c.lengthM, greaterThanOrEqualTo(polylineLengthM(w.coords) - 0.01));
        // No piece of a way is walked twice.
        final seen = <(int, int)>{};
        for (final p in c.pieces) {
          for (int i = p.first; i < p.last; i++) {
            expect(seen.add((p.way.id, i)), isTrue, reason: '$c');
          }
        }
        // Each piece starts where the last one ended.
        for (int i = 1; i < c.pieces.length; i++) {
          expect(groundDistanceM(c.pieces[i - 1].endLat, c.pieces[i - 1].endLon, c.pieces[i].startLat, c.pieces[i].startLon),
              lessThanOrEqualTo(2 * chainJoinM), reason: '$c');
        }
      }
      expect(sw.elapsedMilliseconds, lessThan(3000));
      final w = index.ways.firstWhere((w) => w.name == 'Bettex' && w is Piste);
      expect(identical(chains.chainFor(w), chains.chainFor(w)), isTrue);
      expect(identical(PisteChains.of(index), chains), isTrue);
      expect(identical(PisteChains.of(PisteIndex(index.ways)), chains), isFalse);
    });
  });
}

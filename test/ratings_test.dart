import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/services/ratings.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('ratings_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('rated by name and place, kept across starts, removable', () async {
    final r = RatingsService(dir);
    await r.load();
    expect(r.starsFor('Jerusalem', 45.36, 6.50), isNull);
    await r.rate('Jerusalem', 45.36, 6.50, 5);
    await r.rate('Bd de la Tête', 45.32, 6.53, 3);
    // Another spelling, elsewhere on the same piste.
    expect(r.starsFor('JERUSALEM', 45.37, 6.51), 5);
    expect(r.starsFor('Boulevard Tête', 45.32, 6.53), 3);
    // The same name in another resort is another piste.
    expect(r.starsFor('Jerusalem', 46.9, 10.2), isNull);
    await r.rate('Jerusalem', 46.9, 10.2, 2);
    expect(r.starsFor('Jerusalem', 45.36, 6.50), 5);
    expect(r.all.map((e) => e.stars), [5, 3, 2]);

    final again = RatingsService(dir);
    await again.load();
    expect(again.starsFor('Jerusalem', 45.36, 6.50), 5);
    await again.rate('Jerusalem', 45.36, 6.50, 4);
    expect(again.starsFor('Jerusalem', 45.36, 6.50), 4);
    await again.rate('Jerusalem', 45.36, 6.50, 0);
    expect(again.starsFor('Jerusalem', 45.36, 6.50), isNull);
    expect(again.starsFor('Jerusalem', 46.9, 10.2), 2);
  });

  test('a damaged file is an empty start, not a crash', () async {
    File('${dir.path}/piste_ratings.json').writeAsStringSync('{"ratings":[{"n":3},{"n":"x","s":9,"lat":1,"lon":1}, 7');
    final r = RatingsService(dir);
    await r.load();
    expect(r.isEmpty, isTrue);
    File('${dir.path}/piste_ratings.json').writeAsStringSync('{"ratings":[{"n":3},{"n":"x","s":9,"lat":1,"lon":1},{"n":"Ok","s":4,"lat":1,"lon":1}]}');
    final r2 = RatingsService(dir);
    await r2.load();
    expect(r2.all.single.name, 'Ok');
  });
}

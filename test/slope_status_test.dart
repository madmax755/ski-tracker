import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/slope_status.dart';
import 'package:skitracker/services/slope_status_service.dart';

import 'support/piste_fixture.dart';

// Real answers of both sources for Les Menuires, 6 December 2026 (the page cut
// down to its status section, drawings removed).
final _api = File('test/fixtures/open_piste_les_menuires.json').readAsStringSync();
final _page = File('test/fixtures/l3v_les_menuires.html').readAsStringSync();

SlopeStatus _s(String name, SlopeState state, SlopeSource source, int at,
        {bool lift = true, String area = 'les-menuires', String detail = '', String? opens, String? closes}) =>
    SlopeStatus(
        name: name, isLift: lift, state: state, area: area, checkedAt: at, source: source, detail: detail, opens: opens, closes: closes);

void main() {
  const t = 1796565600000; // 2026-12-06 14:00 UTC

  test('names are compared by what two spellings share', () {
    expect(slopeNameKey('Bd de la Tête'), slopeNameKey('Boulevard Tête'));
    expect(slopeNameKey('TSD BECCA'), slopeNameKey('Becca'));
    expect(slopeNameKey('Sources.'), 'sources');
    expect(slopeNameKey("Télécabine de la Pointe de la Masse"), slopeNameKey('POINTE DE LA MASSE'));
    expect(slopeNameKey('Bruyères 1'), isNot(slopeNameKey('Bruyères 2')));
    expect(slopeNameKey('St Martin 1'), slopeNameKey('Saint Martin 1'));
  });

  test('the open-piste answer: lifts and downhill pistes, hours, grooming', () {
    final r = parseOpenPiste(_api, 'les-menuires', t + 600000);
    expect(r.where((e) => e.isLift).length, 30);
    expect(r.where((e) => !e.isLift).length, 86, reason: 'sledge runs and walks are left out');
    final croisette = r.firstWhere((e) => e.name == 'CROISETTE');
    expect(croisette.state, SlopeState.open);
    expect((croisette.opens, croisette.closes), ('08:55', '16:45'));
    // The source's own check time, never later than when we asked.
    expect(croisette.checkedAt, lessThanOrEqualTo(t + 600000));
    expect(r.firstWhere((e) => e.name == 'MASSE' && e.isLift).state, SlopeState.offSeason);
    expect(r.firstWhere((e) => e.name == 'Bouquetin').groomed, isTrue);
    expect(r.firstWhere((e) => e.name == 'Masse' && !e.isLift).detail, 'black');
  });

  test('the resort page: lifts and alpine pistes, state from the tag colour', () {
    final r = parseResortPage(_page, 'les-menuires', t);
    expect(r.where((e) => e.isLift).length, 31);
    expect(r.where((e) => !e.isLift).length, 89);
    final croisette = r.firstWhere((e) => e.name == 'CROISETTE');
    expect(croisette.state, SlopeState.open);
    expect((croisette.opens, croisette.closes), ('08:55', '16:45'));
    expect(r.firstWhere((e) => e.name == 'BIOLLEY 1').state, SlopeState.offSeason);
    expect(r.map((e) => e.state).toSet(), containsAll([SlopeState.open, SlopeState.scheduled, SlopeState.offSeason]));
  });

  test('anything else from either source gives nothing, and never throws', () {
    for (final junk in ['', 'null', '[]', '{"lifts":7}', '<html></html>', '{"lifts":[{"name":3},{"name":"x","status":"??"}]}']) {
      expect(parseOpenPiste(junk, 'a', t), isEmpty);
      expect(parseResortPage(junk, 'a', t), isEmpty);
    }
  });

  group('merging', () {
    test('the source that checked last decides; the resort page on a tie', () {
      SlopeState merged(int apiAt, int pageAt) => mergeSlopeStatus([
            _s('Becca', SlopeState.open, SlopeSource.openPiste, apiAt, detail: 'detachable_chairlift', opens: '09:15'),
            _s('BECCA', SlopeState.closed, SlopeSource.resortPage, pageAt, closes: '16:25'),
          ]).single.state;
      expect(merged(t, t), SlopeState.closed);
      expect(merged(t, t - 5 * 60000), SlopeState.closed, reason: 'minutes apart is the same moment');
      expect(merged(t, t - 3600000), SlopeState.open, reason: 'an hour-old page loses to a fresh report');
      expect(merged(t - 3600000, t), SlopeState.closed);
    });

    test('hours and type are filled in from the other source', () {
      final m = mergeSlopeStatus([
        _s('Becca', SlopeState.open, SlopeSource.openPiste, t, detail: 'detachable_chairlift', opens: '09:15'),
        _s('BECCA', SlopeState.closed, SlopeSource.resortPage, t, closes: '16:25'),
      ]).single;
      expect((m.opens, m.closes, m.detail), ('09:15', '16:25', 'detachable_chairlift'));
    });

    test('one source alone is believed; the same name in another valley is another lift', () {
      final m = mergeSlopeStatus([
        _s('Stade', SlopeState.open, SlopeSource.openPiste, t),
        _s('Stade', SlopeState.closed, SlopeSource.resortPage, t, area: 'meribel'),
      ]);
      expect(m.length, 2);
    });

    test('two of one name: the page speaks for both only when it says the same of both', () {
      List<SlopeStatus> run(SlopeState a, SlopeState b) => mergeSlopeStatus([
            _s('REBERTY', SlopeState.offSeason, SlopeSource.openPiste, t - 3600000, detail: 'detachable_chairlift'),
            _s('REBERTY', SlopeState.offSeason, SlopeSource.openPiste, t - 3600000, detail: 'magic_carpet'),
            _s('REBERTY', a, SlopeSource.resortPage, t),
            _s('REBERTY', b, SlopeSource.resortPage, t),
          ]);
      expect(run(SlopeState.open, SlopeState.open).map((e) => e.state), [SlopeState.open, SlopeState.open]);
      // Which is the chairlift? The page does not say: keep what is told apart.
      expect(run(SlopeState.open, SlopeState.closed).map((e) => e.state), [SlopeState.offSeason, SlopeState.offSeason]);
      // One still agrees with the page; the other is then the one that changed.
      expect(run(SlopeState.open, SlopeState.offSeason).map((e) => e.state).toSet(), {SlopeState.open, SlopeState.offSeason});
    });

    test('a lift only the page lists, beside a namesake the other source knows (real case: Preyerand)', () {
      final board = SlopeBoard(mergeSlopeStatus([
        ...parseOpenPiste(_api, 'les-menuires', t),
        ...parseResortPage(_page, 'les-menuires', t),
      ]));
      final ways = fixtureWays().where((w) => w.kind == MapWayKind.lift && w.name == 'Preyerand').toList();
      expect({for (final w in ways) w.detail: board.forWay(w)?.state},
          {'cable_car': SlopeState.open, 'magic_carpet': SlopeState.offSeason});
    });

    test('the real answers of both sources agree almost everywhere', () {
      final api = parseOpenPiste(_api, 'les-menuires', t), page = parseResortPage(_page, 'les-menuires', t);
      final board = SlopeBoard(mergeSlopeStatus([...api, ...page]));
      expect(board.liftsOpen, inInclusiveRange(13, 17));
      expect(board.pistesOpen, greaterThan(25));
      expect(board.checkedAt, t);
    });
  });

  group('on the map', () {
    final ways = fixtureWays();
    final board = SlopeBoard(mergeSlopeStatus([
      ...parseOpenPiste(_api, 'les-menuires', t),
      ...parseResortPage(_page, 'les-menuires', t),
    ]));

    MapWay way(String name, MapWayKind kind) => ways.firstWhere((w) => w.name == name && w.kind == kind);

    test('most named lifts and pistes of Les Menuires on the real map get a status', () {
      // Names the Les Menuires sources know at all: the fixture also holds
      // Val Thorens and the Méribel side, which are other pages.
      bool here(MapWay w) => w.name.isNotEmpty && w.coords[0] > 45.30 && w.coords[0] < 45.345 && w.coords[1] < 6.56;
      final lifts = ways.where((w) => w.kind == MapWayKind.lift && here(w)).toList();
      final pistes = ways.where((w) => w.kind == MapWayKind.piste && here(w)).toList();
      final liftsFound = lifts.where((w) => board.forWay(w) != null).length;
      final pistesFound = pistes.where((w) => board.forWay(w) != null).length;
      final missing = {for (final w in [...lifts, ...pistes]) if (board.forWay(w) == null) '${w.kind.name}:${w.name}'};
      // ignore: avoid_print
      print('lifts $liftsFound/${lifts.length}, pistes $pistesFound/${pistes.length}; without: ${missing.take(60).join(', ')}');
      expect(liftsFound / lifts.length, greaterThan(0.6));
      expect(pistesFound / pistes.length, greaterThan(0.6));
    });

    test('a way without a name, or far from the ski area, has no status', () {
      final w = ways.firstWhere((w) => w.kind == MapWayKind.lift && board.forWay(w) != null);
      expect(board.forWay(MapWay(id: 1, kind: w.kind, name: '', detail: w.detail, coords: w.coords)), isNull);
      expect(
          board.forWay(MapWay(id: 2, kind: w.kind, name: w.name, detail: w.detail, coords: const [47.1, 11.6, 47.11, 11.61])),
          isNull);
      expect(SlopeBoard.empty.forWay(w), isNull);
    });

    test('the line on the card', () {
      SlopeStatus s(SlopeState st, {bool? groomed}) => SlopeStatus(
          name: 'x', isLift: true, state: st, area: 'a', checkedAt: t, source: SlopeSource.resortPage,
          opens: '09:05', closes: '16:25', groomed: groomed);
      expect(slopeStatusLine(s(SlopeState.open), nowMinutes: 14 * 60), 'Open · closes 16:25');
      expect(slopeStatusLine(s(SlopeState.open, groomed: true), nowMinutes: 14 * 60), 'Open · closes 16:25 · groomed');
      expect(slopeStatusLine(s(SlopeState.open), nowMinutes: 17 * 60), 'Closed for the day at 16:25');
      expect(slopeStatusLine(s(SlopeState.open), nowMinutes: 8 * 60), 'Opens 09:05 · closes 16:25');
      expect(slopeStatusLine(s(SlopeState.scheduled), nowMinutes: 8 * 60), 'Not open yet · due 09:05');
      expect(slopeStatusLine(s(SlopeState.closed)), 'Closed today · usually 09:05–16:25');
      expect(slopeStatusLine(s(SlopeState.offSeason)), 'Closed for the season');
      // 14:00 UTC in December is 15:00 in the Alps; in July it is 16:00.
      expect(resortMinutesNow(DateTime.utc(2026, 12, 6, 14)), 15 * 60);
      expect(resortMinutesNow(DateTime.utc(2026, 7, 6, 14)), 16 * 60);
    });

    test('status is keyed by name: Croisette is open, with its hours', () {
      final names = ways.where((w) => w.kind == MapWayKind.lift).map((w) => w.name).toSet();
      final croisette = names.firstWhere((n) => slopeNameKey(n) == 'croisette', orElse: () => '');
      if (croisette.isEmpty) return; // not in this extract
      final s = board.forWay(way(croisette, MapWayKind.lift))!;
      expect(s.state, SlopeState.open);
      expect(s.closes, '16:45');
    });
  });

  group('service', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('slope_status_test'));
    tearDown(() => dir.deleteSync(recursive: true));

    http.Client client({bool api = true, bool page = true, List<String>? log}) => MockClient((req) async {
          log?.add(req.url.toString());
          expect(req.headers['User-Agent'], SlopeStatusService.userAgent);
          final menuires = req.url.path.endsWith('les-menuires');
          if (req.url.host.contains('open-piste')) {
            return api && menuires
                ? http.Response(_api, 200, headers: {'content-type': 'application/json; charset=utf-8'})
                : http.Response('', 503);
          }
          return page && menuires ? http.Response(_page, 200, headers: {'content-type': 'text/html; charset=utf-8'}) : http.Response('', 500);
        });

    test('asks both sources, merges, caches; the next start shows it without network', () async {
      var now = DateTime.now();
      final log = <String>[];
      final s = SlopeStatusService(dir, client: client(log: log), now: () => now);
      expect(s.board.isEmpty, isTrue);
      await s.refresh();
      expect(log.where((u) => u.contains('open-piste')).length, 8);
      expect(log.where((u) => u.contains('les3vallees')).length, 4);
      expect(s.board.liftsOpen, greaterThan(10));
      // Nothing is due yet.
      log.clear();
      await s.refresh();
      expect(log, isEmpty);
      // Ten minutes on the pages are due, open-piste is not.
      now = now.add(const Duration(minutes: 11));
      await s.refresh();
      expect(log.every((u) => u.contains('les3vallees')), isTrue);
      expect(log.length, 4);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final again = SlopeStatusService(dir, client: MockClient((_) async => throw const SocketException('offline')), now: () => now);
      await again.load();
      expect(again.board.liftsOpen, s.board.liftsOpen);
      // Hours later the cache is no longer shown as fact.
      now = now.add(const Duration(hours: 4));
      expect(again.board.isEmpty, isTrue);
    });

    test('one source down: the other still answers; both down: what we had stays', () async {
      var now = DateTime.now();
      final onlyPage = SlopeStatusService(dir, client: client(api: false), now: () => now);
      await onlyPage.refresh();
      expect(onlyPage.board.liftsOpen, greaterThan(10));
      final before = onlyPage.board.entries.length;
      await Future<void>.delayed(const Duration(milliseconds: 100)); // the cache is written
      onlyPage.dispose();

      final down = SlopeStatusService(dir, client: client(api: false, page: false), now: () => now);
      await down.load();
      now = now.add(const Duration(minutes: 50));
      await down.refresh();
      expect(down.board.entries.length, before);
    });

    test('switched off: no request, no board', () async {
      final log = <String>[];
      final s = SlopeStatusService(dir, client: client(log: log), enabled: false);
      await s.refresh(force: true);
      expect(log, isEmpty);
      expect(s.board.isEmpty, isTrue);
    });
  });
}

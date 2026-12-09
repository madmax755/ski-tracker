import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/route_guide.dart';
import 'package:skitracker/core/route_places.dart';
import 'package:skitracker/core/ski_route.dart';
import 'package:skitracker/core/slope_status.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/services/guide_position.dart';
import 'package:skitracker/services/recorder.dart';
import 'package:skitracker/ui/friends/friend_view.dart';
import 'package:skitracker/ui/friends/meetup_eta.dart';
import 'package:skitracker/ui/map/directions.dart';
import 'package:skitracker/ui/map/map_style.dart';
import 'package:skitracker/ui/map/route_panel.dart';
import 'package:skitracker/ui/map/route_strips.dart';
import 'package:skitracker/ui/map/route_words.dart';
import 'package:skitracker/ui/map/slope_view.dart';
import 'package:skitracker/ui/map/where_to.dart';
import 'package:skitracker/ui/theme.dart';

import 'shots/support.dart';
import 'support/piste_fixture.dart';
import 'support/app_host.dart';

// Directions beyond a tapped lift: to friends, the meet-up point and home;
// picked up again after a restart; and the warning to head home in time.
// Les Menuires at 15:50 on 6 December, with that day's lift report.

const _menuires = LatLng(45.3215, 6.5375);

void main() {
  late ShotApp s;
  late DateTime now;

  void at(double lat, double lon) {
    s.tracking
      ..lastFix = TrackPoint(t: now.millisecondsSinceEpoch, lat: lat, lon: lon, alt: 1800)
      ..lastFixAccuracy = 5
      ..lastFixAt = now
      ..poke();
  }

  Future<void> makeApp(WidgetTester tester, {int statusAgeMin = 0}) async {
    s = await makeShotApp(tester, group: shotCreds);
    await MapPrefs.instance.reset();
    s.app.pistes.setRegionForTesting('fixture', fixtureWays(), fixtureBounds);
    SkiGraph.of(s.app.pistes.index!);
    final t = DateTime.now().millisecondsSinceEpoch - statusAgeMin * 60000;
    s.app.slopeStatus.setForTesting([
      ...parseOpenPiste(File('test/fixtures/open_piste_les_menuires.json').readAsStringSync(), 'les-menuires', t),
      ...parseResortPage(File('test/fixtures/l3v_les_menuires.html').readAsStringSync(), 'les-menuires', t),
    ]);
    // The resort's clock (CET) keeps time with the phone's.
    SlopeClock.override = () => DateTime.utc(2026, 12, 6, 14, 50).add(now.difference(DateTime(2026, 12, 6, 15, 50)));
    addTearDown(() => SlopeClock.override = null);
    now = DateTime(2026, 12, 6, 15, 50);
    at(_menuires.latitude, _menuires.longitude);
  }

  DirectionsController controller() {
    final c = DirectionsController(testApp, clock: () => now);
    addTearDown(c.dispose);
    return c;
  }

  MapWay way(String name, MapWayKind kind) =>
      s.app.pistes.index!.ways.firstWhere((w) => w.name == name && w.kind == kind);

  LatLng bottomOf(String lift) {
    final w = way(lift, MapWayKind.lift);
    return LatLng(w.coords[0], w.coords[1]);
  }

  void friendAt(LatLng p, {int ageMs = 20000}) {
    final t = now.millisecondsSinceEpoch;
    s.app.friends.engine.members = [
      GroupMember(id: 'me', name: 'Max', lastSeen: t, position: SharedPosition(t: t, lat: 45.32, lon: 6.54, alt: 2000)),
      GroupMember(
          id: 'sam',
          name: 'Samantha',
          // Server time: the fake server's clock stood at 0 at the last sync.
          lastSeen: -ageMs,
          position: SharedPosition(t: t - ageMs, lat: p.latitude, lon: p.longitude, alt: 2000)),
    ];
    s.app.friends.engine.lastSyncAt = DateTime.now();
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    s.app.friends.notifyListeners();
  }

  group('to a friend', () {
    testWidgets('the way follows them, every so often, and says how old their position is', (tester) async {
      await makeApp(tester);
      final c = controller();
      final first = bottomOf('Plein Sud');
      friendAt(first);
      expect(c.directionsToFriend(s.app.friends.engine.members[1]), isTrue);
      expect(c.phase, DirectionsPhase.overview);
      expect(c.destination!.kind, DestinationKind.friend);
      expect(c.destination!.lat, first.latitude);
      expect(c.destinationAgeMs, isNotNull);
      expect(c.destinationStale, isFalse);
      // A friend is not a place to keep among the recent ones.
      expect(s.app.settings.routeRecents, isEmpty);

      // They moved a few hundred metres: followed, but not more often than
      // every half minute.
      final moved = bottomOf('Mont de la Chambre');
      final rev = c.revision;
      friendAt(moved);
      expect(c.destination!.lat, first.latitude);
      expect(c.revision, rev);
      now = now.add(followEvery);
      at(_menuires.latitude, _menuires.longitude);
      friendAt(moved);
      expect(c.destination!.lat, moved.latitude);
      expect(c.revision, greaterThan(rev));
    });

    testWidgets('a friend long unheard of is said to be where they were', (tester) async {
      await makeApp(tester);
      final c = controller();
      friendAt(bottomOf('Plein Sud'), ageMs: 40 * 60000);
      c.directionsToFriend(s.app.friends.engine.members[1]);
      expect(c.destinationStale, isTrue);
    });

    testWidgets('no position shared: no directions', (tester) async {
      await makeApp(tester);
      final c = controller();
      expect(c.directionsToFriend(const GroupMember(id: 'x', name: 'X')), isFalse);
      expect(c.phase, DirectionsPhase.none);
    });
  });

  group('to the meet-up point', () {
    testWidgets('same way and time as the meet-up card says, following it when moved', (tester) async {
      await makeApp(tester);
      final c = controller();
      final p = bottomOf('Plein Sud');
      s.app.friends.engine.meetup = MeetPoint(lat: p.latitude, lon: p.longitude, label: 'Plein Sud', expiresAt: 1 << 50);
      expect(c.directionsToMeetup(), isTrue);
      expect(c.destination!.kind, DestinationKind.meetup);
      expect(c.destination!.name, 'Plein Sud');
      final eta = meetupEta(s.app, s.app.friends.engine.meetup!, lat: _menuires.latitude, lon: _menuires.longitude, now: now)!;
      expect(c.route!.seconds, closeTo(eta.route.seconds, 1));

      // Prefer the easiest way: both agree again.
      await s.app.settings.setRouteEasy(true);
      final easy = meetupEta(s.app, s.app.friends.engine.meetup!, lat: _menuires.latitude, lon: _menuires.longitude, now: now)!;
      expect(c.route!.seconds, closeTo(easy.route.seconds, 1));

      final q = bottomOf('Mont de la Chambre');
      s.app.friends.engine.meetup = MeetPoint(lat: q.latitude, lon: q.longitude, label: 'Chambre', expiresAt: 1 << 50);
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      s.app.friends.notifyListeners();
      expect(c.destination!.lat, q.latitude);
      expect(c.destination!.name, 'Chambre');
    });

    testWidgets('no meet-up point: nothing', (tester) async {
      await makeApp(tester);
      expect(controller().directionsToMeetup(), isFalse);
    });
  });

  group('home and recent places', () {
    testWidgets('a pin saved as home is one tap away later', (tester) async {
      await makeApp(tester);
      final c = controller();
      final p = bottomOf('Plein Sud');
      c.pin(p);
      expect(s.app.settings.routeRecents, isEmpty);
      await c.saveAsHome();
      expect(s.app.settings.home!.name, 'Home');
      expect(s.app.settings.home!.lat, p.latitude);
      c.clear();
      expect(c.directionsHome(), isTrue);
      expect(c.destination!.kind, DestinationKind.home);
      expect(c.phase, DirectionsPhase.overview);
      await s.app.settings.setHome(null);
      expect(c.directionsHome(), isFalse);
    });

    testWidgets('lifts gone to are kept, newest first', (tester) async {
      await makeApp(tester);
      final c = controller();
      c.directionsToWay(way('Plein Sud', MapWayKind.lift));
      c.directionsToWay(way('Mont de la Chambre', MapWayKind.lift));
      c.directionsToWay(way('Plein Sud', MapWayKind.lift));
      await tester.pump();
      expect([for (final p in s.app.settings.routeRecents) p.name],
          ['Plein Sud chairlift', startsWith('Mont de la Chambre')]);
    });

    testWidgets('a lift\'s top station is a place of its own', (tester) async {
      await makeApp(tester);
      final w = way('Plein Sud', MapWayKind.lift);
      final top = destinationOf(w, index: testApp.pistes.index, top: true)!;
      expect(top.kind, DestinationKind.liftTop);
      expect(top.lat, w.coords[w.coords.length - 2]);
      expect(destinationOf(w, index: testApp.pistes.index)!.lat, w.coords[0]);
    });

    testWidgets('Avoid blacks changed in Settings reaches an open overview', (tester) async {
      await makeApp(tester);
      final c = controller();
      c.directionsToWay(way('Plein Sud', MapWayKind.lift));
      await s.app.settings.setRouteAvoidBlack(true);
      expect(c.avoidBlack, isTrue);
      c.setAvoidBlack(false);
      expect(s.app.settings.routeAvoidBlack, isFalse);
    });
  });

  group('after a restart', () {
    testWidgets('guidance going on is offered again, once', (tester) async {
      await makeApp(tester);
      final c = controller();
      c.directionsToWay(way('Plein Sud', MapWayKind.lift));
      expect(c.start(), isNull);
      expect(s.app.settings.routeResume, isNotNull);

      // The app is killed; a new one starts a while later.
      now = now.add(const Duration(minutes: 40));
      final next = controller();
      expect(next.resumeOffer!.name, 'Plein Sud chairlift');
      at(_menuires.latitude, _menuires.longitude);
      next.resume();
      expect(next.resumeOffer, isNull);
      expect(next.phase, DirectionsPhase.overview);
      expect(next.destination!.name, 'Plein Sud chairlift');
    });

    testWidgets('no thanks forgets it; so does ending guidance', (tester) async {
      await makeApp(tester);
      final c = controller();
      c.directionsToWay(way('Plein Sud', MapWayKind.lift));
      c.start();
      final next = controller();
      next.dismissResume();
      expect(s.app.settings.routeResume, isNull);
      expect(controller().resumeOffer, isNull);

      c.start();
      expect(s.app.settings.routeResume, isNotNull);
      c.endGuidance();
      expect(s.app.settings.routeResume, isNull);
    });

    testWidgets('hours later, or from a damaged setting: nothing offered', (tester) async {
      await makeApp(tester);
      await s.app.settings.setRouteResume(jsonEncode({
        ...Destination(45.3, 6.5, 'Home', kind: DestinationKind.home).toJson(),
        'at': now.subtract(resumeFor + const Duration(minutes: 1)).millisecondsSinceEpoch,
      }));
      expect(controller().resumeOffer, isNull);
      expect(s.app.settings.routeResume, isNull);
      await s.app.settings.setRouteResume('{not json');
      expect(controller().resumeOffer, isNull);
    });

    testWidgets('the offer on screen, and Resume', (tester) async {
      await makeApp(tester);
      await s.app.settings.setRouteResume(jsonEncode({
        ...Destination(bottomOf('Plein Sud').latitude, bottomOf('Plein Sud').longitude, 'Home',
                kind: DestinationKind.home)
            .toJson(),
        'at': now.subtract(const Duration(minutes: 5)).millisecondsSinceEpoch,
      }));
      final c = controller();
      var shown = false;
      await tester.pumpWidget(inApp(MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: c,
            builder: (_, _) => ResumeDirections(controller: c, onResumed: () => shown = true),
          ),
        ),
      )));
      expect(find.text('Resume directions to Home?'), findsOneWidget);
      await tester.tap(find.text('Resume'));
      await tester.pump();
      expect(shown, isTrue);
      expect(c.destination!.kind, DestinationKind.home);
      expect(find.text('Resume directions to Home?'), findsNothing);
    });
  });

  group('heading home in time', () {
    Future<DirectionsController> recordingWithHome(WidgetTester tester, {int statusAgeMin = 0}) async {
      await makeApp(tester, statusAgeMin: statusAgeMin);
      final p = bottomOf('Plein Sud');
      await s.app.settings.setHome(SavedPlace(p.latitude, p.longitude, 'Home'));
      s.tracking.rec = true;
      at(_menuires.latitude, _menuires.longitude);
      return controller();
    }

    Future<void> pumpBanner(WidgetTester tester, DirectionsController c) => tester.pumpWidget(inApp(MaterialApp(
          theme: buildTheme(),
          home: Scaffold(body: HomeLeaveByBanner(controller: c, onTap: () {})),
        )));

    testWidgets('quiet within half an hour, firmer within ten minutes', (tester) async {
      final c = await recordingWithHome(tester);
      final leave = c.homeLeaveBy!;
      expect(leave.closes, isNotEmpty);
      now = leave.at.subtract(const Duration(minutes: 40));
      at(_menuires.latitude, _menuires.longitude);
      await pumpBanner(tester, c);
      expect(find.textContaining('Head home'), findsNothing);
      now = leave.at.subtract(const Duration(minutes: 20));
      at(_menuires.latitude, _menuires.longitude);
      await pumpBanner(tester, c);
      expect(find.text('Head home by ${DateFormat('HH:mm').format(leave.at)}'), findsOneWidget);
      expect(find.textContaining('unofficial'), findsOneWidget);
      expect(find.byIcon(Icons.schedule_rounded), findsOneWidget);
      now = leave.at.subtract(const Duration(minutes: 5));
      at(_menuires.latitude, _menuires.longitude);
      await pumpBanner(tester, c);
      expect(find.byIcon(Icons.directions_run_rounded), findsOneWidget);
      now = leave.at;
      at(_menuires.latitude, _menuires.longitude);
      await pumpBanner(tester, c);
      expect(find.text('Head home now'), findsOneWidget);
    });

    testWidgets('only from a fresh lift report, while recording, away from home', (tester) async {
      final stale = await recordingWithHome(tester, statusAgeMin: 120);
      expect(stale.homeLeaveBy, isNull);
    });

    testWidgets('not while nothing records', (tester) async {
      final c = await recordingWithHome(tester);
      s.tracking.rec = false;
      s.tracking.poke();
      expect(c.homeLeaveBy, isNull);
    });

    testWidgets('nothing at home', (tester) async {
      final c = await recordingWithHome(tester);
      final h = s.app.settings.home!;
      at(h.lat, h.lon);
      now = now.add(const Duration(minutes: 2));
      at(h.lat, h.lon);
      expect(c.homeLeaveBy, isNull);
    });
  });

  group('on the way', () {
    testWidgets('the Track tab strip says the next step and opens the map', (tester) async {
      await makeApp(tester);
      final c = controller();
      c.directionsToWay(way('Plein Sud', MapWayKind.lift));
      c.start();
      var opened = false;
      await tester.pumpWidget(inApp(MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: c,
            builder: (_, _) => GuidanceStrip(controller: c, onTap: () => opened = true),
          ),
        ),
      )));
      expect(find.textContaining(RegExp(r'arrive.\d\d:\d\d')), findsOneWidget);
      await tester.tap(find.byType(GuidanceStrip));
      expect(opened, isTrue);
      c.clear();
      await tester.pump();
      expect(find.textContaining('arrive'), findsNothing);
    });

    testWidgets('time to spare counts only the lifts still ahead', (tester) async {
      await makeApp(tester);
      final c = controller();
      c.directionsToWay(way('Plein Sud', MapWayKind.lift));
      expect(c.spareAhead(), isNull, reason: 'not guiding yet');
      c.start();
      final first = c.spareAhead()!;
      expect(first.lift.name, 'Mont de la Chambre');
      // Matches the overview's "leave by" at the start.
      expect(first.at.difference(c.leaveByOf(c.route!)!.at).inMinutes.abs(), lessThanOrEqualTo(1));
      // Halfway up Mont de la Chambre: nothing ahead closes before the end.
      final r = c.route!;
      final k = r.steps.lastIndexWhere((st) => st.isLift);
      final path = r.steps[k].path;
      final mid = path.length ~/ 4 * 2;
      now = now.add(const Duration(minutes: 12));
      at(path[mid], path[mid + 1]);
      expect(c.progress!.step, k);
      expect(c.spareAhead(), isNull);
    });

    testWidgets('riding a lift: stay on, then get off at the top', (tester) async {
      await makeApp(tester);
      final c = controller();
      c.directionsToWay(way('Plein Sud', MapWayKind.lift));
      final r = c.route!;
      final i = r.steps.indexWhere((st) => st.isLift);
      expect(i, greaterThanOrEqualTo(0));
      final len = r.stepEndM(i) - r.stepStartM[i];
      RouteProgress along(double f) => RouteProgress(
            step: i,
            alongM: r.stepStartM[i] + len * f,
            offM: 0,
            remainingS: 600,
          );
      final mid = guidanceWords(r, along(0.5), 'Plein Sud');
      expect(mid.now, startsWith('Stay on'));
      final end = guidanceWords(r, along(0.97), 'Plein Sud');
      expect(end.now, anyOf(startsWith('Get off at the top'), startsWith('Stay on')));
    });
  });

  group('nothing waits for ever', () {
    /// Waits in real time until [done], at most [limit].
    Future<void> until(WidgetTester tester, bool Function() done, {Duration limit = const Duration(seconds: 30)}) async {
      final sw = Stopwatch()..start();
      while (!done() && sw.elapsed < limit) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
    }

    testWidgets('a whole resort\'s piste map: read in another isolate, then the way', (tester) async {
      await makeApp(tester);
      final c = controller();
      // A new download: its graph is not built yet, and there are far more
      // ways than are built on the spot.
      s.app.pistes.setRegionForTesting('fixture', fixtureWays(), fixtureBounds);
      final index = s.app.pistes.index!;
      expect(index.ways.length, greaterThan(SkiRoutes.buildNowUpTo));
      expect(SkiGraph.isBuilt(index), isFalse);
      c.directionsToWay(way('Plein Sud', MapWayKind.lift));
      expect(c.problem, RouteProblem.building);
      await until(tester, () => c.problem != RouteProblem.building);
      expect(c.problem, isNull);
      expect(c.route, isNotNull);
    });

    testWidgets('a piste map that cannot be read says so instead of "reading…"', (tester) async {
      await makeApp(tester);
      final c = controller();
      // A new download that turns out damaged.
      SkiRoutes.failBuildsForTesting = true;
      addTearDown(() => SkiRoutes.failBuildsForTesting = false);
      s.app.pistes.setRegionForTesting('fixture', fixtureWays(), fixtureBounds);
      c.directionsTo(const LatLng(45.31, 6.51), name: 'There');
      expect(c.problem, RouteProblem.building);
      await until(tester, () => c.problem != RouteProblem.building);
      expect(c.problem, RouteProblem.unreadable);
    });

    test('no fix for a while: no longer "finding", and found again with the next fix', () async {
      final ctl = StreamController<RawFix>.broadcast();
      final g = GuidePosition(source: () => ctl.stream, noFixWithin: const Duration(milliseconds: 60));
      var heard = 0;
      g.addListener(() => heard++);
      g.wanted = true;
      expect(g.slow, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(g.slow, isTrue);
      expect(heard, 1);
      ctl.add(const RawFix(lat: 45.3, lon: 6.5, alt: 2000, accuracy: 8, speed: 0, heading: 0, t: 0));
      await Future<void>.delayed(Duration.zero);
      expect(g.slow, isFalse);
      expect(g.fix, isNotNull);
      g.dispose();
      await ctl.close();
    });

    testWidgets('looking for my position: "finding", then what to check', (tester) async {
      await makeApp(tester);
      s.tracking.lastFix = null;
      s.tracking.lastFixAt = null;
      final ctl = StreamController<RawFix>.broadcast();
      addTearDown(ctl.close);
      final c = DirectionsController(testApp, clock: () => now, positions: () => ctl.stream);
      addTearDown(c.dispose);
      c.directionsToWay(way('Plein Sud', MapWayKind.lift));
      expect(c.problem, RouteProblem.noPosition);
      expect(c.findingPosition, isTrue);
      await tester.pumpWidget(inApp(MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: ListenableBuilder(listenable: c, builder: (_, _) => DirectionsPanel(controller: c, onStep: (_) {})),
        ),
      )));
      expect(find.text('Finding where you are…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 46));
      expect(c.findingPosition, isFalse);
      expect(find.text('No position yet'), findsOneWidget);
      // A fix: the way.
      ctl.add(RawFix(lat: _menuires.latitude, lon: _menuires.longitude, alt: 1800, accuracy: 8, speed: 0, heading: 0, t: 0));
      await tester.pump();
      expect(c.problem, isNull);
      expect(c.route, isNotNull);
      c.clear();
    });
  });

  group('position without recording', () {
    test('listens only while wanted, in front, and not recording', () async {
      var opened = 0;
      final ctl = StreamController<RawFix>.broadcast();
      final g = GuidePosition(source: () {
        opened++;
        return ctl.stream;
      });
      expect(g.running, isFalse);
      g.wanted = true;
      expect(g.running, isTrue);
      expect(opened, 1);
      ctl.add(const RawFix(lat: 45.3, lon: 6.5, alt: 2000, accuracy: 8, speed: 0, heading: 0, t: 0));
      await Future<void>.delayed(Duration.zero);
      expect(g.fix!.lat, 45.3);
      // Too rough to be of use.
      ctl.add(const RawFix(lat: 46, lon: 6.5, alt: 2000, accuracy: 300, speed: 0, heading: 0, t: 1));
      await Future<void>.delayed(Duration.zero);
      expect(g.fix!.lat, 45.3);
      g.foreground = false;
      expect(g.running, isFalse);
      g.foreground = true;
      expect(g.running, isTrue);
      g.recording = true;
      expect(g.running, isFalse);
      g.recording = false;
      expect(g.running, isTrue);
      await g.pause();
      expect(g.running, isFalse);
      g.wanted = false;
      g.wanted = true;
      expect(g.running, isTrue);
      expect(opened, 4);
      g.dispose();
      await ctl.close();
    });

    test('a source that ends (no permission) leaves it off', () async {
      final g = GuidePosition(source: () => const Stream<RawFix>.empty());
      g.wanted = true;
      await Future<void>.delayed(Duration.zero);
      expect(g.running, isFalse);
      expect(g.fix, isNull);
      g.dispose();
    });
  });

  group('where to', () {
    testWidgets('home, recent places, lift tops and villages to pick from', (tester) async {
      await makeApp(tester);
      s.app.pistes.setRegionForTesting('fixture', fixtureWays(), fixtureBounds,
          places: const [MapPlace('La Croisette', PlaceKind.village, 45.3215, 6.5375)]);
      final p = bottomOf('Plein Sud');
      await s.app.settings.setHome(SavedPlace(p.latitude, p.longitude, 'Home'));
      await s.app.settings.addRouteRecent(const SavedPlace(45.31, 6.53, 'Chalet du Bois', kind: 'food'));
      await tester.pumpWidget(inApp(MaterialApp(
        theme: buildTheme(),
        home: WhereToScreen(
          index: s.app.pistes.index!,
          me: MyPosition(_menuires.latitude, _menuires.longitude),
        ),
      )));
      await tester.pump();
      expect(find.text('Home'), findsWidgets);
      expect(find.text('Chalet du Bois'), findsOneWidget);
      expect(find.text('La Croisette'), findsWidgets);
      await tester.enterText(find.byType(TextField), 'plein');
      await tester.pump();
      expect(find.textContaining('Plein Sud'), findsWidgets);
    });

    test('distances are to the point the way goes to', () {
      final w = Lift(
          id: 1, name: 'Up', type: LiftType.gondola, coords: const [45.30, 6.50, 45.32, 6.52]);
      final index = PisteIndex([w]);
      final places = whereToPlaces(index, me: const MyPosition(45.30, 6.50), places: const []);
      final bottom = places.firstWhere((p) => !p.isTop);
      final top = places.firstWhere((p) => p.isTop);
      expect(bottom.distanceM, lessThan(5));
      expect(top.distanceM, greaterThan(2000));
    });
  });
}

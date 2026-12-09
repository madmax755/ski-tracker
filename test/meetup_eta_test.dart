import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/core/friends/whereabouts.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/ski_route.dart';
import 'package:skitracker/ui/friends/meetup_arrivals.dart';
import 'package:skitracker/ui/friends/meetup_eta.dart';
import 'package:skitracker/ui/friends/meetup_panel.dart';
import 'package:skitracker/ui/friends_screen.dart';
import 'package:skitracker/ui/theme.dart';

import 'shots/friends_fixture.dart';
import 'support/piste_fixture.dart';
import 'support/app_host.dart';

const _roc = Lift(id: 1, name: 'Roc 1', type: LiftType.gondola, coords: [0, 0, 0.01, 0.01]);
const _biolley = Piste(id: 2, name: 'Biolley', difficulty: Difficulty.easy, coords: [0.01, 0.01, 0, 0.02]);

/// 25 minutes: the gondola up, then a blue.
SkiRoute route({double seconds = 1500, List<LateLift> late = const []}) => SkiRoute(
      seconds,
      [
        RouteLeg(LegKind.walk, null, 60, 50),
        RouteLeg(LegKind.lift, _roc, seconds - 360, 1500),
        RouteLeg(LegKind.piste, _biolley, 300, 1000),
      ],
      lateLifts: late,
    );

final _now = DateTime(2026, 2, 10, 16, 0);

MeetupEta eta({int? meetInMin, double seconds = 1500, List<LateLift> late = const []}) => MeetupEta(
      route(seconds: seconds, late: late),
      now: _now,
      meetAt: meetInMin == null ? null : _now.add(Duration(minutes: meetInMin)),
    );

void main() {
  group('what is said', () {
    test('minutes: to the minute up to 15, then to the nearest 5', () {
      expect(etaMinutes(20), 1);
      expect(etaMinutes(7.4 * 60), 7);
      expect(etaMinutes(14.6 * 60), 15);
      expect(etaMinutes(16 * 60), 15);
      expect(etaMinutes(23 * 60), 25);
      expect(etaMinutes(27.4 * 60), 25);
      expect(etaText(23 * 60), '25 min');
      expect(etaText(62 * 60), '1 h 00');
      expect(etaText(83 * 60), '1 h 25');
    });

    test('on time, tight, late, against the time to meet', () {
      final calm = eta(meetInMin: 60);
      expect(calm.tone, EtaTone.calm);
      expect(calm.leaveBy, DateTime(2026, 2, 10, 16, 35));
      expect(calm.headline, 'Leave by 16:35');
      expect(calm.detail, '25 min by piste and lift · on time');

      // Six minutes to spare on 25: less than the quarter the estimate may be off.
      final tight = eta(meetInMin: 31);
      expect(tight.tone, EtaTone.tight);
      expect(tight.headline, 'Leave by 16:06');
      expect(tight.detail, '25 min by piste and lift · tight');
      expect(eta(meetInMin: 26).headline, 'Leave now');

      final late = eta(meetInMin: 15);
      expect(late.tone, EtaTone.late);
      expect(late.headline, 'About 10 min late');
      expect(late.detail, 'Leave now to be there at 16:25');

      final none = eta();
      expect(none.tone, isNull);
      expect(none.leaveBy, isNull);
      expect(none.headline, 'About 25 min to get there');
      expect(none.detail, 'By piste and lift');

      // The time has come and gone: no "leave by" in the past.
      final passed = eta(meetInMin: -5);
      expect(passed.tone, isNull);
      expect(passed.leaveBy, isNull);
      expect(passed.detail, 'Leave now to be there at 16:25');
    });

    test('how: lifts, skis or feet', () {
      expect(eta().how, 'by piste and lift');
      MeetupEta only(List<RouteLeg> legs) => MeetupEta(SkiRoute(600, legs), now: _now);
      expect(only(const [RouteLeg(LegKind.piste, _biolley, 600, 2000)]).how, 'on skis');
      expect(only(const [RouteLeg(LegKind.walk, null, 600, 300)]).how, 'on foot');
    });

    test('a lift that closes first is said plainly', () {
      final e = eta(meetInMin: 60, late: const [LateLift(_roc, '16:20')]);
      expect(e.closingWarning, 'Roc 1 closes 16:20, before you would reach it');
      expect(e.spoken, contains('Roc 1 closes 16:20'));
      expect(eta(meetInMin: 60).closingWarning, isNull);
    });
  });

  group('the meet-up card', () {
    const meetup = MeetPoint(lat: 45.332, lon: 6.556, label: 'Top of Roc 1', setByName: 'Sam', setAt: 0, expiresAt: 0);
    const rel = RelativePosition(distanceM: 1800, bearingDeg: 45);

    Future<void> pump(WidgetTester tester, Widget child, {Size size = const Size(412, 892)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(inApp(MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child)),
      )));
    }

    Widget panel({MeetupEta? e, List<Arrival> arrivals = const [], RelativePosition? relative = rel}) => MeetupPanel(
          meetup: meetup,
          relative: relative,
          eta: e,
          arrivals: arrivals,
          onShowOnMap: () {},
          onChange: () {},
          onClear: () {},
        );

    testWidgets('answers "will I make it" when there is a way', (tester) async {
      await pump(tester, panel(e: eta(meetInMin: 60)));
      expect(find.text('Leave by 16:35'), findsOneWidget);
      expect(find.text('25 min by piste and lift · on time'), findsOneWidget);
      expect(find.textContaining('Roc\u00A01\u00A0gondola', findRichText: true), findsOneWidget);
      expect(find.textContaining('Biolley', findRichText: true), findsOneWidget);
      // The straight-line distance stays, as before.
      expect(find.text('north-east'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Leave by 16:35, about 25 minutes by piste and lift, on time')), findsOneWidget);
    });

    testWidgets('late and tight in their colours, and the closing lift', (tester) async {
      Color colorOf(String text) => tester.widget<Text>(find.text(text)).style!.color!;
      await pump(tester, panel(e: eta(meetInMin: 15)));
      expect(find.text('About 10 min late'), findsOneWidget);
      expect(colorOf('Leave now to be there at 16:25'), etaColor(EtaTone.late));
      await pump(tester, panel(e: eta(meetInMin: 31)));
      expect(colorOf('25 min by piste and lift · tight'), etaColor(EtaTone.tight));
      await pump(tester, panel(e: eta(meetInMin: 60, late: const [LateLift(_roc, '16:20')])));
      expect(find.text('Roc 1 closes 16:20, before you would reach it'), findsOneWidget);
    });

    testWidgets('without a way, or already there: only what was shown before', (tester) async {
      await pump(tester, panel());
      expect(find.byType(MeetupVerdict), findsNothing);
      expect(find.text('north-east'), findsOneWidget);
      await pump(tester, panel(e: eta(meetInMin: 60), relative: const RelativePosition(distanceM: 60, bearingDeg: 0)));
      expect(find.byType(MeetupVerdict), findsNothing);
      await pump(tester, panel(e: eta(meetInMin: 60), relative: null));
      expect(find.byType(MeetupVerdict), findsNothing);
    });

    testWidgets('each of the group with their time, coloured by whether they make it', (tester) async {
      final arrivals = [
        Arrival(name: 'You', initials: 'MA', color: AppColors.accent, isMe: true, distanceM: 1800, eta: eta(meetInMin: 60)),
        Arrival(name: 'Priya', initials: 'PR', color: AppColors.skiing, distanceM: 1900, eta: eta(meetInMin: 15)),
        const Arrival(name: 'Tom', initials: 'TB', color: AppColors.idle, distanceM: 2400, stale: true),
      ];
      await pump(tester, panel(e: eta(meetInMin: 60), arrivals: arrivals));
      // Mine is said by the verdict above: the chips are the others'.
      expect(find.textContaining('25\u00A0min', findRichText: true), findsOneWidget);
      expect(
          find.bySemanticsLabel(RegExp('Nobody is there yet. Priya: 1.9 km, about 25 minutes, late. '
              'Tom \\(old position\\): 2.4 km')),
          findsOneWidget);
    });

    testWidgets('a 320 dp phone with large text: every state lays out', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final arrivals = [
        Arrival(name: 'You', initials: 'MA', color: AppColors.accent, isMe: true, distanceM: 1800, eta: eta(meetInMin: 60)),
        Arrival(name: 'Priya', initials: 'PR', color: AppColors.skiing, distanceM: 12500, eta: eta(meetInMin: 15, seconds: 5000)),
      ];
      for (final e in [
        eta(meetInMin: 60),
        eta(meetInMin: 31),
        eta(meetInMin: 15, seconds: 7000),
        eta(),
        eta(meetInMin: 60, late: const [LateLift(_roc, '16:20')]),
      ]) {
        await pump(tester, panel(e: e, arrivals: arrivals), size: const Size(320, 568));
        expect(tester.takeException(), isNull, reason: e.headline);
      }
    });
  });

  group('on the Friends screen', () {
    Future<void> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: Scaffold(body: FriendsScreen(onShowOnMap: (_) {})))));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('with the piste map: when to leave, for me and the others', (tester) async {
      final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew(), meetup: crewMeetup()), fonts: false);
      final index = PisteIndex(fixtureWays());
      SkiGraph.of(index);
      a.app.pistes.index = index;
      await pump(tester);
      expect(tester.takeException(), isNull);
      // Me on Les 4 Vents, meeting at the top of Roc 1 in 25 minutes: the
      // gondola up, about 15 minutes, in good time.
      expect(find.textContaining('Leave by'), findsOneWidget);
      expect(find.textContaining('on time'), findsOneWidget);
      expect(find.textContaining('Roc\u00A01\u00A0gondola', findRichText: true), findsOneWidget);
      // Times for the live ones (mine is the verdict), none for Tom's old
      // position.
      expect(find.textContaining(RegExp('km · \\d+\u00A0min'), findRichText: true), findsNWidgets(2));
    });

    testWidgets('without the piste map: distances only, no made-up time', (tester) async {
      await makeFriendsApp(tester, server: FakeFriendServer(members: crew(), meetup: crewMeetup()), fonts: false, pistes: false);
      await pump(tester);
      expect(find.byType(MeetupVerdict), findsNothing);
      expect(find.textContaining('Leave'), findsNothing);
      expect(find.text('north-east'), findsOneWidget);
      expect(find.textContaining(RegExp('km · \\d+\u00A0min'), findRichText: true), findsNothing);
    });
  });

  group('the graph behind it', () {
    test('a large map is built away from the screen, then the listeners hear', () async {
      final index = PisteIndex(fixtureWays());
      var heard = 0;
      void listener() => heard++;
      SkiRoutes.instance.addListener(listener);
      addTearDown(() => SkiRoutes.instance.removeListener(listener));
      expect(SkiRoutes.instance.graphFor(index), isNull);
      // Asking again while it builds starts nothing new.
      expect(SkiRoutes.instance.graphFor(index), isNull);
      for (var i = 0; i < 200 && heard == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(heard, 1);
      final g = SkiRoutes.instance.graphFor(index)!;
      expect(g.nodeCount, greaterThan(10000));
      // A route asked twice for the same places is worked out once.
      final r = SkiRoutes.instance.route(g, fromLat: 45.3200, fromLon: 6.5400, toLat: 45.3320, toLon: 6.5560);
      expect(r, isNotNull);
      expect(identical(SkiRoutes.instance.route(g, fromLat: 45.32001, fromLon: 6.54001, toLat: 45.3320, toLon: 6.5560), r),
          isTrue);
      expect(SkiRoutes.instance.graphFor(null), isNull);
    });
  });
}

import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/ui/friends/friend_map_layers.dart';
import 'package:skitracker/ui/friends/map_bar.dart';
import 'package:skitracker/ui/friends/meetup_editor.dart';
import 'package:skitracker/ui/friends_screen.dart';
import 'package:skitracker/ui/map/map_style.dart';
import 'package:skitracker/ui/theme.dart';
import 'package:skitracker/ui/widgets.dart';

import 'shots/friends_fixture.dart';
import 'support/app_host.dart';

/// Storage that answers only when told to: the map cannot be built until its
/// saved view has been read, as on a slow phone right after launch.
class _SlowStore extends InMemorySharedPreferencesStore {
  _SlowStore() : super.empty();
  final ready = Completer<void>();

  @override
  Future<Map<String, Object>> getAll() async {
    await ready.future;
    return super.getAll();
  }

  @override
  Future<Map<String, Object>> getAllWithParameters(GetAllParameters parameters) async {
    await ready.future;
    return super.getAllWithParameters(parameters);
  }
}

/// From the Friends tab into the Map tab, through the real shell.
void main() {
  Future<void> frames(WidgetTester tester, [int n = 3]) async {
    await tester.pump();
    for (var i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  /// Let a request to the pretend server finish and the screens catch up.
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await frames(tester);
    await frames(tester);
  }

  Future<FriendsShotApp> open(WidgetTester tester, {MeetPoint? meetup, bool mapReady = true}) async {
    tester.view.physicalSize = const Size(412, 892);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew(), meetup: meetup));
    if (mapReady) await MapPrefs.instance.reset();
    await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: const HomeShell())));
    await frames(tester);
    await tester.tap(find.text('Friends'));
    await frames(tester);
    return a;
  }

  /// Scroll the Friends tab until [what] is on screen.
  Future<void> reveal(WidgetTester tester, Finder what, {bool up = false}) async {
    await tester.scrollUntilVisible(
      what,
      up ? -120 : 120,
      scrollable: find.descendant(of: find.byType(FriendsScreen), matching: find.byType(Scrollable)).first,
    );
    await frames(tester);
  }

  MapFriendsBar bar(WidgetTester tester) => tester.widget<MapFriendsBar>(find.byType(MapFriendsBar));
  MapCamera camera(WidgetTester tester) =>
      tester.widget<FlutterMap>(find.byType(FlutterMap, skipOffstage: false)).mapController!.camera;
  LatLng where(String id) {
    final p = crew().firstWhere((m) => m.id == id).position!;
    return LatLng(p.lat, p.lon);
  }

  /// How far [p] is drawn from the middle of the map, in pixels.
  Offset off(WidgetTester tester, LatLng p) {
    final c = camera(tester);
    return c.latLngToScreenOffset(p) - c.nonRotatedSize.center(Offset.zero);
  }

  /// [p] is in the middle of the map, or the little above it where a friend
  /// is put so that their label has room.
  Matcher centred({bool raised = false}) => isA<Offset>()
      .having((o) => o.dx.abs(), 'sideways', lessThan(3))
      .having((o) => o.dy, 'down', raised ? inInclusiveRange(-40, -30) : inInclusiveRange(-3, 3));

  testWidgets('a friend\'s row opens the map on them, selected and centred', (tester) async {
    await open(tester);
    // The map tab is alive behind the others, but not on screen.
    expect(find.byType(MapFriendsBar), findsNothing);
    expect(off(tester, where('priya')), isNot(centred(raised: true)));

    await reveal(tester, find.byKey(const ValueKey('priya')));
    await tester.tap(find.byKey(const ValueKey('priya')));
    await frames(tester);

    expect(find.byType(MapFriendsBar), findsOneWidget);
    expect(bar(tester).selectedId, 'priya');
    expect(bar(tester).meetupSelected, isFalse);
    expect(off(tester, where('priya')), centred(raised: true));
    expect(camera(tester).zoom, greaterThanOrEqualTo(15));
    // Their full label is on the map.
    expect(find.bySemanticsLabel(RegExp('^Priya')), findsWidgets);

    // Another friend from the row of chips: same thing, other person.
    await tester.tap(find.descendant(of: find.byType(MapFriendsBar), matching: find.text('Jo')));
    await frames(tester);
    expect(bar(tester).selectedId, 'jo');
    expect(off(tester, where('jo')), centred(raised: true));

    // The one who went quiet: an age says "ago", on the chip, so it is not
    // read as a time to get there.
    expect(find.descendant(of: find.byType(MapFriendsBar), matching: find.text('12\u00A0min\u00A0ago')), findsOneWidget);

    // A tap on the bare map lets go of them.
    await tester.tapAt(const Offset(40, 500));
    await frames(tester);
    expect(bar(tester).selectedId, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('asked for before the map can move: shown as soon as it can', (tester) async {
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew()));
    tester.view.physicalSize = const Size(412, 892);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The settings are loaded; the map's own saved view is still being read.
    final store = _SlowStore();
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = store;
    addTearDown(() {
      if (!store.ready.isCompleted) store.ready.complete();
    });
    unawaited(MapPrefs.instance.reset());

    await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: const HomeShell())));
    await frames(tester);
    expect(MapPrefs.instance.loaded, isFalse);
    await tester.tap(find.text('Friends'));
    await frames(tester);
    await reveal(tester, find.byKey(const ValueKey('sam')));
    await tester.tap(find.byKey(const ValueKey('sam')));
    await frames(tester);

    // On the Map tab, nothing to move yet, and no complaint.
    expect(find.byType(MapFriendsBar), findsOneWidget);
    expect(find.byType(FlutterMap), findsNothing);
    expect(bar(tester).selectedId, isNull);
    expect(tester.takeException(), isNull);

    store.ready.complete();
    await frames(tester);
    await frames(tester);
    expect(find.byType(FlutterMap), findsOneWidget);
    expect(bar(tester).selectedId, 'sam');
    expect(off(tester, where('sam')), centred(raised: true));
    expect(a.engine.members, isNotEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('meet where a friend is, then find the point on the map and clear it there', (tester) async {
    final a = await open(tester);
    await reveal(tester, find.byKey(const ValueKey('priya')));
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('priya')), matching: find.byTooltip('Details')));
    await frames(tester);
    await tester.tap(find.text('Meet where Priya is'));
    await frames(tester);
    await frames(tester);
    expect(find.byType(MeetupEditorScreen), findsOneWidget);
    await tester.tap(find.text('Set meet-up'));
    await settle(tester);
    final spot = LatLng(a.server.meetup!.lat, a.server.meetup!.lon);
    expect(const Distance().as(LengthUnit.Meter, spot, where('priya')), lessThan(5));

    // Back on the Friends tab the point leads the list; from there to the map.
    expect(find.byType(MeetupEditorScreen), findsNothing);
    // Directions there lead the card; the map is the button beside them.
    await reveal(tester, find.byTooltip('Show on map'), up: true);
    expect(find.text('Directions'), findsOneWidget);
    await tester.tap(find.byTooltip('Show on map'));
    await frames(tester);
    expect(find.byType(MapFriendsBar), findsOneWidget);
    expect(bar(tester).meetup, isNotNull);
    expect(bar(tester).meetupSelected, isTrue);
    expect(bar(tester).selectedId, isNull);
    expect(off(tester, spot), centred());
    expect(find.byType(MeetupPin), findsOneWidget);

    // The pin: who, when, how far, and the two things to do about it.
    await tester.tap(find.byType(MeetupPin));
    await frames(tester);
    expect(find.text('From you'), findsOneWidget);
    expect(find.textContaining('Set by'), findsOneWidget);
    expect(find.text('Change'), findsOneWidget);
    await tester.tap(find.text('Clear'));
    await frames(tester);
    expect(find.text('Clear the meet-up point?'), findsOneWidget);
    await tester.tap(find.text('Clear').last);
    await settle(tester);
    expect(a.server.meetup, isNull);
    expect(find.byType(MeetupPin), findsNothing);
    expect(bar(tester).meetup, isNull);
    expect(bar(tester).meetupSelected, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a meet-up point set by someone else: from its card to the map', (tester) async {
    await open(tester, meetup: crewMeetup());
    await reveal(tester, find.byTooltip('Show on map'));
    await tester.tap(find.byTooltip('Show on map'));
    await frames(tester);
    final m = crewMeetup();
    expect(bar(tester).meetupSelected, isTrue);
    expect(off(tester, LatLng(m.lat, m.lon)), centred());

    // Its chip in the top row does the same from anywhere on the map.
    await tester.tap(find.descendant(of: find.byType(MapFriendsBar), matching: find.text('Priya')));
    await frames(tester);
    expect(bar(tester).meetupSelected, isFalse);
    await tester.tap(find.descendant(of: find.byType(MapFriendsBar), matching: find.text('Top of Roc 1')));
    await frames(tester);
    expect(bar(tester).meetupSelected, isTrue);
    expect(bar(tester).selectedId, isNull);
    expect(off(tester, LatLng(m.lat, m.lon)), centred());
    expect(tester.takeException(), isNull);
  });

  testWidgets('a friend who has not shared a position cannot be shown or met', (tester) async {
    await open(tester);
    // Their row leads to what is known about them, not to an empty map.
    await reveal(tester, find.byKey(const ValueKey('alex')));
    await tester.tap(find.byKey(const ValueKey('alex')));
    await frames(tester);
    expect(find.byType(MapFriendsBar), findsNothing);
    expect(find.text('Has not shared a position yet'), findsOneWidget);
    expect(tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Directions to Alex')).onPressed, isNull);
    expect(tester.widget<SecondaryButton>(find.widgetWithText(SecondaryButton, 'Show on map')).onPressed, isNull);
    expect(tester.widget<SecondaryButton>(find.widgetWithText(SecondaryButton, 'Meet where Alex is')).onPressed, isNull);
    Navigator.of(tester.element(find.text('Has not shared a position yet'))).pop();
    await frames(tester);

    // On the map their chip says why nothing moves.
    await tester.tap(find.text('Map'));
    await frames(tester);
    final before = camera(tester).center;
    final chip = find.descendant(of: find.byType(MapFriendsBar), matching: find.text('Alex'));
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await frames(tester);
    expect(find.text('Alex has not shared a position yet'), findsOneWidget);
    expect(bar(tester).selectedId, isNull);
    expect(camera(tester).center, before);
    expect(tester.takeException(), isNull);
  });
}

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/services/tile_cache.dart';
import 'package:skitracker/ui/friends/friend_map_layers.dart';
import 'package:skitracker/ui/friends/map_point_picker.dart';
import 'package:skitracker/ui/friends/meetup_editor.dart';
import 'package:skitracker/ui/friends/place_search.dart';
import 'package:skitracker/ui/friends/friend_view.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/ski_route.dart';
import 'package:skitracker/ui/friends/meetup_sheet.dart';
import 'package:skitracker/ui/friends_screen.dart';

import '../support/piste_fixture.dart';
import 'friends_fixture.dart';
import 'support.dart';

const _small = Size(320, 568);

/// The whole page in one picture: a phone as tall as the content.
const _tall = Size(412, 2100);

Widget _screen() => Scaffold(body: FriendsScreen(onShowOnMap: (_) {}));

void _largeText(WidgetTester tester) {
  tester.platformDispatcher.textScaleFactorTestValue = 1.3;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void main() {
  testWidgets('friends: no group', (tester) async {
    shotPhone(tester);
    await makeShotApp(tester);
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('Friends'));
    await shot(tester, 'friends_empty');
  }, skip: skipShots != null);

  testWidgets('friends: no group, small phone with large text', (tester) async {
    shotPhone(tester, size: _small);
    _largeText(tester);
    await makeShotApp(tester);
    await pumpShot(tester, _screen());
    await shot(tester, 'friends_empty_small');
  }, skip: skipShots != null);

  testWidgets('friends: in a group', (tester) async {
    shotPhone(tester);
    await makeFriendsApp(tester, server: FakeFriendServer(members: crew(), meetup: crewMeetup()));
    await pumpShot(tester, const HomeShell());
    await tester.tap(find.text('Friends'));
    await shot(tester, 'friends');
    await tester.drag(find.byType(ListView).last, const Offset(0, -620));
    await shot(tester, 'friends_scrolled');
  }, skip: skipShots != null);

  testWidgets('friends: the whole page', (tester) async {
    shotPhone(tester, size: _tall);
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew(), meetup: crewMeetup()));
    await pumpShot(tester, _screen());
    await shot(tester, 'friends_page');

    // My own status up, and the board on another number.
    await tester.tap(find.text('Lunch'));
    await syncFriends(tester, a);
    await tester.ensureVisible(find.text('Top speed'));
    await tester.tap(find.text('Top speed'));
    await shot(tester, 'friends_page_status');
  }, skip: skipShots != null);

  testWidgets('friends: small phone with large text', (tester) async {
    shotPhone(tester, size: _small);
    _largeText(tester);
    await makeFriendsApp(tester, server: FakeFriendServer(members: crew(), meetup: crewMeetup()));
    await pumpShot(tester, _screen());
    await shot(tester, 'friends_small');
    await tester.drag(find.byType(ListView), const Offset(0, -480));
    await shot(tester, 'friends_small_2');
    await tester.drag(find.byType(ListView), const Offset(0, -480));
    await shot(tester, 'friends_small_3');
  }, skip: skipShots != null);

  testWidgets('friends: small phone, whole page', (tester) async {
    shotPhone(tester, size: const Size(320, 2700));
    _largeText(tester);
    await makeFriendsApp(tester, server: FakeFriendServer(members: crew(), meetup: crewMeetup()));
    await pumpShot(tester, _screen());
    await shot(tester, 'friends_small_page');
  }, skip: skipShots != null);

  testWidgets('friends: twelve people', (tester) async {
    shotPhone(tester, size: const Size(412, 2700));
    await makeFriendsApp(tester, server: FakeFriendServer(members: bigCrew()));
    await pumpShot(tester, _screen());
    await shot(tester, 'friends_twelve');
  }, skip: skipShots != null);

  testWidgets('friends: connection states', (tester) async {
    shotPhone(tester, size: const Size(412, 1300));

    // An older server: no meet-up, no status, no invite link, no stats.
    await makeFriendsApp(tester,
        server: FakeFriendServer(members: [
          for (final m in crew())
            GroupMember(id: m.id, name: m.name, lastSeen: m.lastSeen, activity: m.activity, battery: m.battery, position: m.position),
        ], features: const {}));
    await pumpShot(tester, _screen());
    await shot(tester, 'friends_old_server');
  }, skip: skipShots != null);

  testWidgets('friends: out of signal', (tester) async {
    shotPhone(tester, size: const Size(412, 1300));
    // After a good sync, with positions waiting to go out.
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew(), meetup: crewMeetup()));
    await pumpShot(tester, _screen());
    a.server.offline = true;
    a.shot.tracking
      ..sharePending = 3
      ..poke();
    await syncFriends(tester, a);
    await shot(tester, 'friends_offline');
  }, skip: skipShots != null);

  testWidgets('friends: removed, connecting, alone', (tester) async {
    shotPhone(tester, size: const Size(412, 1100));
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew(), meetup: crewMeetup()));
    await pumpShot(tester, _screen());
    a.engine.membershipLost = true;
    a.shot.tracking.poke();
    await shot(tester, 'friends_removed');
  }, skip: skipShots != null);

  testWidgets('friends: out of signal and removed, small phone with large text', (tester) async {
    shotPhone(tester, size: _small);
    _largeText(tester);
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew()));
    await pumpShot(tester, _screen());
    a.server.offline = true;
    a.shot.tracking
      ..sharePending = 1
      ..poke();
    await syncFriends(tester, a);
    await shot(tester, 'friends_offline_small');
    a.engine.membershipLost = true;
    a.shot.tracking.poke();
    await shot(tester, 'friends_removed_small');
  }, skip: skipShots != null);

  testWidgets('friends: first sync pending', (tester) async {
    shotPhone(tester, size: const Size(412, 892));
    await makeFriendsApp(tester, server: FakeFriendServer(members: crew()), sync: false, recording: false);
    await pumpShot(tester, _screen());
    await shot(tester, 'friends_connecting');
  }, skip: skipShots != null);

  testWidgets('friends: just me in a new group', (tester) async {
    shotPhone(tester, size: const Size(412, 892));
    await makeFriendsApp(tester, server: FakeFriendServer(members: [crew().first]), recording: false);
    await pumpShot(tester, _screen());
    await shot(tester, 'friends_alone');
  }, skip: skipShots != null);

  testWidgets('friends: sheets', (tester) async {
    shotPhone(tester);
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew(), meetup: crewMeetup()));
    await pumpShot(tester, _screen());

    await tester.tap(find.byTooltip('Invite friends'));
    await shot(tester, 'friends_invite');
    await tester.tapAt(const Offset(200, 20));
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.byTooltip('Details').first);
    await shot(tester, 'friends_member');
    await tester.tapAt(const Offset(200, 20));
    await tester.pump(const Duration(milliseconds: 500));

    await tester.ensureVisible(find.text('Custom'));
    await tester.tap(find.text('Custom'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField), 'Coffee at the Bruyères mid-station');
    await shot(tester, 'friends_status_custom');
    expect(a.engine.me, isNotNull);
  }, skip: skipShots != null);

  testWidgets('friends: join and create sheets', (tester) async {
    shotPhone(tester);
    await makeFriendsApp(tester, server: FakeFriendServer(members: const []), group: null, displayName: '');
    await pumpShot(tester, _screen());
    await tester.tap(find.text('Join with a code'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField).last,
        'Join my ski group "Menuires crew" on Fall Line: Ski Tracker: https://ski-tracker.maxkendall.com/j/7KQ2-M4XD');
    await shot(tester, 'friends_join');
    await tester.tapAt(const Offset(200, 20));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Create a group'));
    await shot(tester, 'friends_create');
  }, skip: skipShots != null);

  testWidgets('meet-up: editor, search, map picker', (tester) async {
    shotPhone(tester);
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew()));
    await pumpShot(tester, const MeetupEditorScreen(pickerZoom: 14));
    await shot(tester, 'meetup_editor_empty');
    await tester.tap(find.text('Where I am now'));
    await tester.tap(find.text('In 30 min'));
    await shot(tester, 'meetup_editor');

    await pumpShot(tester, PlaceSearchScreen(index: a.app.pistes.index!, me: const MyPosition(myLat, myLon, myAlt)));
    await shot(tester, 'meetup_search');
    await tester.enterText(find.byType(TextField), 'tele');
    await shot(tester, 'meetup_search_typed');

    await pumpShot(tester, const MapPointPickerScreen.pick(initial: LatLng(45.3240, 6.5390), title: 'Roc 1', zoom: 14));
    await shot(tester, 'meetup_picker');
    await pumpShot(
        tester,
        // Keyed: a new screen, as in the app, not the picker's state reused.
        const MapPointPickerScreen.show(
            key: ValueKey('look'),
            initial: LatLng(45.3320, 6.5560),
            title: 'Meet-up point',
            caption: 'Top of Roc 1 · 12:30',
            zoom: 14));
    await shot(tester, 'meetup_on_map');
  }, skip: skipShots != null);

  testWidgets('meet-up: editor on a small phone with large text', (tester) async {
    shotPhone(tester, size: _small);
    _largeText(tester);
    await makeFriendsApp(tester, server: FakeFriendServer(members: crew()));
    await pumpShot(tester, const MeetupEditorScreen(pickerZoom: 14));
    await tester.tap(find.text('Where I am now'));
    await shot(tester, 'meetup_editor_small');
  }, skip: skipShots != null);

  testWidgets('map layers: trails, discs, a crowd, the meet-up point', (tester) async {
    shotPhone(tester);
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: bigCrew(), meetup: crewMeetup()));
    final engine = a.engine;

    Widget map({String? selected, double zoom = 14, LatLng centre = const LatLng(45.3235, 6.5420), EdgeInsets keepClear = EdgeInsets.zero}) =>
        Scaffold(
          body: FlutterMap(
            key: ValueKey('$zoom $centre'),
            options: MapOptions(initialCenter: centre, initialZoom: zoom),
            children: [
              TileLayer(
                urlTemplate: a.app.settings.baseTileUrl,
                tileProvider: CachedTileProvider(a.app.tiles, 'base'),
                maxNativeZoom: 14,
              ),
              ...friendMapLayers(
                members: engine.members,
                ages: friendAges(engine.members, engine.lastSeenAgeMs),
                myId: 'me',
                pistes: a.app.pistes.index,
                selectedId: selected,
                meetup: engine.meetup,
                myPosition: const LatLng(myLat, myLon),
                myAltitude: myAlt,
                statusOf: engine.statusOf,
                onTap: (_) {},
                keepClear: keepClear,
              ),
            ],
          ),
        );

    await pumpShot(tester, map());
    await shot(tester, 'map_friends');
    await pumpShot(tester, map(selected: 'sam'));
    await shot(tester, 'map_friends_selected');
    await pumpShot(tester, map(selected: 'jo', zoom: 16, centre: const LatLng(45.3320, 6.5560)));
    await shot(tester, 'map_friends_crowd');
    // The crowd low on the screen, a legend under it: the label goes above.
    await pumpShot(tester,
        map(selected: 'jo', zoom: 16, centre: const LatLng(45.3345, 6.5560), keepClear: const EdgeInsets.only(bottom: 160)));
    await shot(tester, 'map_friends_crowd_low');
  }, skip: skipShots != null);

  group('meet-up: will I make it', () {
    // The real piste map of Les Menuires and Val Thorens, the group set to
    // meet at the top of Roc 1 at [minutes] from now.
    Future<FriendsShotApp> app(WidgetTester tester, {int? minutes}) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final m = crewMeetup(now: now);
      final a = await makeFriendsApp(tester,
          server: FakeFriendServer(
            members: crew(now: now),
            meetup: MeetPoint(
              lat: m.lat,
              lon: m.lon,
              label: m.label,
              time: minutes == null ? null : now + minutes * 60000,
              setById: m.setById,
              setByName: m.setByName,
              setAt: m.setAt,
              expiresAt: m.expiresAt,
            ),
          ));
      final index = PisteIndex(fixtureWays());
      SkiGraph.of(index);
      a.app.pistes.index = index;
      return a;
    }

    for (final (name, minutes) in [('calm', 60), ('tight', 18), ('late', 10), ('no_time', null)]) {
      testWidgets('friends: on time or not ($name)', (tester) async {
        shotPhone(tester);
        await app(tester, minutes: minutes);
        await pumpShot(tester, _screen());
        await shot(tester, 'meetup_eta_$name');
      }, skip: skipShots != null);
    }

    testWidgets('friends: on time or not, small phone with large text', (tester) async {
      shotPhone(tester, size: _small);
      _largeText(tester);
      await app(tester, minutes: 33);
      await pumpShot(tester, _screen());
      await shot(tester, 'meetup_eta_small');
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await shot(tester, 'meetup_eta_small_2');
    }, skip: skipShots != null);

    testWidgets('map: the meet-up sheet', (tester) async {
      shotPhone(tester);
      await app(tester, minutes: 60);
      await pumpShot(
          tester,
          Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () => showMeetupSheet(context, me: () => const MyPosition(myLat, myLon, myAlt)),
                  child: const Text('open'),
                ),
              ),
            ),
          ));
      await tester.tap(find.text('open'));
      await tester.pump(const Duration(milliseconds: 400));
      await shot(tester, 'meetup_eta_sheet');
    }, skip: skipShots != null);
  });
}

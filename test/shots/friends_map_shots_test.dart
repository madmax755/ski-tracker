import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/ui/friends/map_bar.dart';
import 'package:skitracker/ui/map/map_style.dart';

import '../support/piste_fixture.dart';
import 'friends_fixture.dart';
import 'support.dart';

/// The Map tab with a group on it, over the real piste data of Les Menuires.
const _menuires = LatLng(45.3215, 6.5375);

Future<FriendsShotApp> _app(
  WidgetTester tester, {
  required List<GroupMember> members,
  MeetPoint? meetup,
  MapStyle style = MapStyle.night,
}) async {
  final a = await makeFriendsApp(tester, server: FakeFriendServer(members: members, meetup: meetup), pistes: false);
  await MapPrefs.instance.reset();
  MapPrefs.instance
    ..style = style
    ..lastCenter = _menuires
    ..lastZoom = 14;
  a.app.pistes.setRegionForTesting('fixture', fixtureWays(), fixtureBounds);
  return a;
}

Future<void> _snap(WidgetTester tester, String name) async {
  await settleShot(tester);
  await settleShot(tester);
  await shot(tester, name);
}

Future<void> _openMap(WidgetTester tester) async {
  await pumpShot(tester, const HomeShell());
  await tester.tap(find.text('Map'));
  await settleShot(tester);
}

Finder _chip(String text) => find.descendant(of: find.byType(MapFriendsBar), matching: find.text(text));

void main() {
  for (final style in [MapStyle.night, MapStyle.snow]) {
    testWidgets('map with a group: everyone, one selected, the meet-up (${style.name})', (tester) async {
      shotPhone(tester);
      final a = await _app(tester, members: crew(), meetup: crewMeetup(), style: style);
      // My own day behind it, so friends' trails are seen against my track.
      a.shot.tracking
        ..day = syntheticDayAnalysis()
        ..poke();
      await _openMap(tester);
      await _snap(tester, 'map_group_${style.name}');

      await tester.tap(find.byTooltip('Show everyone'));
      await _snap(tester, 'map_group_everyone_${style.name}');

      // A live friend from the chip row: centred, with the full label.
      await tester.tap(_chip('Priya'));
      await _snap(tester, 'map_group_selected_${style.name}');

      // The one who went quiet.
      await tester.ensureVisible(_chip('Tom'));
      await tester.tap(_chip('Tom'));
      await _snap(tester, 'map_group_stale_${style.name}');

      // The meet-up point from its chip, then its pin.
      await tester.ensureVisible(_chip('Top of Roc 1'));
      await tester.tap(_chip('Top of Roc 1'));
      await _snap(tester, 'map_group_meetup_${style.name}');
      await tester.tap(find.bySemanticsLabel(RegExp('^Meet-up point: Top of Roc 1 ·')));
      await _snap(tester, 'map_group_meetup_sheet_${style.name}');
    }, skip: skipShots != null);
  }

  testWidgets('map with a group: twelve friends on a small phone', (tester) async {
    shotPhone(tester, size: const Size(320, 568));
    await _app(tester, members: bigCrew(), meetup: crewMeetup());
    await _openMap(tester);
    await _snap(tester, 'map_group_twelve_320');
    await tester.tap(find.byTooltip('Show everyone'));
    await _snap(tester, 'map_group_twelve_320_everyone');
    // One of the crowd at the restaurant.
    await tester.ensureVisible(_chip('Jo'));
    await tester.tap(_chip('Jo'));
    await _snap(tester, 'map_group_twelve_320_crowd');
  }, skip: skipShots != null);

  testWidgets('map with a group: one friend, nobody sharing, out of signal', (tester) async {
    shotPhone(tester, size: const Size(320, 568));
    final one = await _app(tester, members: [crew()[0], crew()[3]]);
    await _openMap(tester);
    await _snap(tester, 'map_group_one_320');

    one.server
      ..members = [
        crew()[0],
        const GroupMember(id: 'alex', name: 'Alex'),
        const GroupMember(id: 'sam', name: 'Samantha'),
      ]
      ..meetup = crewMeetup(withTime: false);
    await syncFriends(tester, one);
    await _snap(tester, 'map_group_nobody_sharing_320');
    await tester.tap(_chip('Alex'));
    await _snap(tester, 'map_group_nobody_sharing_320_tapped');

    one.server.offline = true;
    await syncFriends(tester, one);
    await _snap(tester, 'map_group_offline_320');
  }, skip: skipShots != null);
}

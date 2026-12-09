import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/friends/api.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/ui/friends/friend_map_layers.dart';
import 'package:skitracker/ui/friends/invite_sheet.dart';
import 'package:skitracker/ui/friends/meetup_editor.dart';
import 'package:skitracker/ui/friends_screen.dart';
import 'package:skitracker/ui/theme.dart';
import 'package:skitracker/ui/widgets.dart';

import 'shots/friends_fixture.dart';
import 'support/app_host.dart';

/// The Friends screens against a pretend server: the sync engine is the real
/// one, so features, ages, statuses and the meet-up point arrive as they do
/// in the app.
void main() {
  Future<void> pump(WidgetTester tester, Widget home, {Size size = const Size(412, 892)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: home)));
    await frames(tester);
  }

  /// Let a request to the pretend server finish (it does real file work for
  /// the position queue) and the screen catch up.
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await frames(tester);
    await frames(tester);
  }

  Widget screen({void Function(String)? onShowOnMap, VoidCallback? onShowMeetupOnMap}) => Scaffold(
        body: FriendsScreen(onShowOnMap: onShowOnMap ?? (_) {}, onShowMeetupOnMap: onShowMeetupOnMap),
      );

  double top(WidgetTester tester, String text) => tester.getTopLeft(find.text(text)).dy;

  testWidgets('the group at a glance: meet-up, me, friends in useful order', (tester) async {
    final shown = <String>[];
    var meetupShown = 0;
    await makeFriendsApp(tester, server: FakeFriendServer(members: crew(), meetup: crewMeetup()), fonts: false);
    await pump(tester, screen(onShowOnMap: shown.add, onShowMeetupOnMap: () => meetupShown++),
        size: const Size(412, 2400));
    expect(tester.takeException(), isNull);

    expect(find.text('Menuires crew'), findsOneWidget);
    expect(find.textContaining('Live'), findsWidgets);
    expect(find.text('Offline'), findsNothing);
    expect(find.text('Top of Roc 1'), findsOneWidget);
    expect(find.textContaining('Set by Samantha'), findsOneWidget);
    // When and how far as read-outs, then how far each of the others is:
    // Jo waits at the lift top, the rest are on their way.
    expect(find.text('in\u00A025\u00A0min'), findsOneWidget);
    expect(find.text('north-east'), findsOneWidget);
    expect(find.text('THE GROUP'), findsOneWidget);
    expect(find.text('1 THERE'), findsOneWidget);
    expect(find.text('there'), findsOneWidget);
    expect(find.text('Max (you)'), findsWidgets);
    expect(find.text('3 OF 5 LIVE'), findsOneWidget);

    // Near and live first, the one who went quiet and the one who never
    // shared last.
    final order = ['Priya', 'Samantha', 'Jo', 'Tom Baker', 'Alex'];
    final rows = find.ancestor(of: find.text('Skiing Jerusalem (red)'), matching: find.byType(ListView));
    expect(rows, findsOneWidget);
    double rowTop(String name) => tester
        .getTopLeft(find.descendant(of: find.byKey(ValueKey(_idOf(name))), matching: find.text(name)))
        .dy;
    for (var i = 1; i < order.length; i++) {
      expect(rowTop(order[i - 1]), lessThan(rowTop(order[i])), reason: '${order[i - 1]} before ${order[i]}');
    }
    expect(find.text('Skiing Jerusalem (red)'), findsOneWidget);
    expect(find.text('On Masse 1'), findsOneWidget);
    expect(find.text('Lunch at Chalet 2000'), findsOneWidget);
    expect(find.text('Last seen 12\u00A0min\u00A0ago'), findsOneWidget);
    expect(find.text('No position shared yet'), findsOneWidget);
    expect(find.text('15%'), findsOneWidget, reason: 'only the low battery is shown');
    expect(find.text('71%'), findsNothing);

    // A row goes to the map; the meet-up point too.
    await tester.tap(find.byKey(const ValueKey('priya')));
    expect(shown, ['priya']);
    await tester.tap(find.text('Show on map'));
    expect(meetupShown, 1);

    // Today's board, switchable.
    expect(top(tester, 'TODAY'), greaterThan(rowTop('Alex')));
    expect(find.text('3,480'), findsOneWidget);
    // Everyone below the leader with how far behind they are; a tie with
    // me shows the same gap.
    expect(find.text('\u2212360\u00A0m'), findsNWidgets(2));
    expect(find.text('\u2212830\u00A0m'), findsOneWidget);
    await tester.ensureVisible(find.text('Top speed'));
    await tester.tap(find.text('Top speed'));
    await frames(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('81.9'), findsOneWidget);
    expect(find.textContaining('Not recording today'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a quick status takes one tap, shows its time left and can be cleared', (tester) async {
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew()), fonts: false);
    await pump(tester, screen());
    MemberStatus? mine() => a.server.members.firstWhere((m) => m.id == 'me').status;

    await tester.tap(find.text('Lunch'));
    await settle(tester);
    expect(mine()?.text, 'Lunch');
    // The two clock readings can fall a millisecond apart.
    expect(mine()!.expiresAt - mine()!.setAt, closeTo(60 * 60000, 5));
    expect(find.textContaining('1 h left', findRichText: true), findsOneWidget);

    await tester.tap(find.byTooltip('Clear my status'));
    await settle(tester);
    expect(mine(), isNull);
    expect(find.byTooltip('Clear my status'), findsNothing);

    // A failure is said in words and leaves nothing half-set.
    a.server.offline = true;
    await tester.tap(find.text('Lunch'));
    await settle(tester);
    expect(mine(), isNull);
    expect(find.textContaining('No connection'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a custom status with its own duration', (tester) async {
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew()), fonts: false);
    await pump(tester, screen());
    await tester.ensureVisible(find.text('Custom'));
    await tester.tap(find.text('Custom'));
    await frames(tester);
    await tester.enterText(find.byType(TextField), 'Coffee at the mid-station');
    await tester.tap(find.text('2 hours'));
    await tester.pump();
    await tester.tap(find.text('Post status'));
    await settle(tester);
    final status = a.server.members.firstWhere((m) => m.id == 'me').status;
    expect(status?.text, 'Coffee at the mid-station');
    expect(status!.expiresAt - status.setAt, 120 * 60000);
    expect(find.text('Post status'), findsNothing, reason: 'the sheet closes');
    expect(tester.takeException(), isNull);
  });

  testWidgets('setting and clearing the meet-up point', (tester) async {
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew()), fonts: false);
    await pump(tester, screen());
    expect(find.text('MEET-UP'), findsNothing);

    await tester.tap(find.text('Set a meet-up point'));
    await frames(tester);
    expect(find.byType(MeetupEditorScreen), findsOneWidget);
    expect(find.text('Choose a place first'), findsOneWidget);
    await tester.tap(find.text('Where I am now'));
    await frames(tester);
    await tester.tap(find.text('In 30 min'));
    await frames(tester);
    await tester.tap(find.text('Set meet-up'));
    await settle(tester);

    final m = a.server.meetup;
    expect(m, isNotNull);
    expect(m!.lat, closeTo(myLat, 1e-6));
    expect(m.lon, closeTo(myLon, 1e-6));
    final inMin = (m.time! - DateTime.now().millisecondsSinceEpoch) / 60000;
    expect(inMin, inInclusiveRange(29, 36), reason: 'half an hour, rounded up to five minutes');
    expect(DateTime.fromMillisecondsSinceEpoch(m.time!).minute % 5, 0);
    expect(find.byType(MeetupEditorScreen), findsNothing);
    expect(find.text('MEET-UP'), findsOneWidget);
    expect(find.textContaining('Set by you'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear the meet-up point'));
    await frames(tester);
    await tester.tap(find.text('Clear'));
    await settle(tester);
    expect(a.server.meetup, isNull);
    expect(find.text('MEET-UP'), findsNothing);
    expect(find.text('Set a meet-up point'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an older server: fewer features, no error', (tester) async {
    final members = [
      for (final m in crew())
        GroupMember(id: m.id, name: m.name, lastSeen: m.lastSeen, activity: m.activity, battery: m.battery, position: m.position),
    ];
    await makeFriendsApp(tester, server: FakeFriendServer(members: members, features: const {}), fonts: false);
    await pump(tester, screen(), size: const Size(412, 1600));
    expect(find.text('Priya'), findsOneWidget);
    expect(find.textContaining('Live'), findsWidgets);
    expect(find.text('Offline'), findsNothing);
    expect(find.text('TELL THE GROUP'), findsNothing);
    expect(find.text('Set a meet-up point'), findsNothing);
    expect(find.text('TODAY'), findsNothing);
    expect(find.text('Share the join code'), findsOneWidget);
    expect(find.textContaining('older version'), findsOneWidget);

    // Inviting still works, by code.
    await tester.tap(find.byTooltip('Invite friends'));
    await frames(tester);
    expect(find.byType(QrView), findsNothing);
    expect(find.text('7KQ2-M4XD'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renaming the group: the sheet, its checks, and the new name everywhere', (tester) async {
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew()), fonts: false);
    await pump(tester, screen(), size: const Size(412, 2400));
    expect(find.text('Menuires crew'), findsOneWidget);

    await tester.tap(find.text('Rename group'));
    await frames(tester);
    final field = find.byType(TextField);
    expect(tester.widget<TextField>(field).controller!.text, 'Menuires crew', reason: 'starts from the current name');

    // Blank: said in words, nothing sent.
    await tester.enterText(field, '   ');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.textContaining('Enter a name first'), findsOneWidget);
    expect(a.server.groupName, 'Menuires crew');

    // A failure is said in words and changes nothing.
    await tester.enterText(field, 'Val Thorens 2027');
    a.server.failNext = const ApiException(400, 'bad_group_name', 'groupName must be a non-empty string');
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(find.textContaining('40 characters at most'), findsOneWidget);
    expect(a.app.settings.group!.groupName, 'Menuires crew');

    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(a.server.groupName, 'Val Thorens 2027');
    expect(find.text('Save'), findsNothing, reason: 'the sheet closes');
    expect(find.text('Val Thorens 2027'), findsOneWidget);
    expect(find.text('Menuires crew'), findsNothing);
    // Kept with the membership, so the other screens and texts follow it.
    expect(a.app.settings.group!.groupName, 'Val Thorens 2027');
    expect(a.app.friends.inviteText, contains('Val Thorens 2027'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('renamed by someone else: shown after the next sync, nothing to do here', (tester) async {
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew()), fonts: false);
    await pump(tester, screen());
    expect(find.text('Menuires crew'), findsOneWidget);
    a.server.groupName = 'Chez Sam';
    await syncFriends(tester, a);
    expect(find.text('Chez Sam'), findsOneWidget);
    expect(find.text('Menuires crew'), findsNothing);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    expect(a.app.settings.group!.groupName, 'Chez Sam');
    expect(a.app.settings.group!.code, '7KQ2-M4XD');
    expect(tester.takeException(), isNull);
  });

  testWidgets('renaming the group needs a server that does it and a connection', (tester) async {
    final a = await makeFriendsApp(tester,
        server: FakeFriendServer(members: crew(), features: allFeatures.difference({ServerFeature.groupName})), fonts: false);
    await pump(tester, screen(), size: const Size(412, 2400));
    expect(find.text('Your group\'s server cannot rename groups yet.'), findsOneWidget);
    await tester.tap(find.text('Rename group'));
    await frames(tester);
    expect(find.text('Save'), findsNothing, reason: 'nothing to open');

    a.server.features = allFeatures;
    await syncFriends(tester, a);
    expect(find.text('A new name for everyone in the group'), findsOneWidget);

    a.server.offline = true;
    await syncFriends(tester, a);
    expect(find.textContaining('Needs a connection'), findsOneWidget);
    await tester.tap(find.text('Rename group'));
    await frames(tester);
    expect(find.text('Save'), findsNothing);
    expect(a.server.groupName, 'Menuires crew');
    expect(tester.takeException(), isNull);
  });

  testWidgets('inviting: a QR code of the link, the code, share and copy', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await makeFriendsApp(tester, server: FakeFriendServer(members: crew()), fonts: false);
    await pump(tester, screen());
    await tester.tap(find.byTooltip('Invite friends'));
    await frames(tester);
    final qr = tester.widget<QrView>(find.byType(QrView));
    expect(qr.data, endsWith('/j/7KQ2-M4XD'));
    expect(find.text('Share invitation'), findsOneWidget);
    await tester.tap(find.text('Copy link'));
    await frames(tester);
    expect(copied.single, qr.data);
    expect(tester.takeException(), isNull);
  });

  testWidgets('out of signal: last update, what is waiting, a way to retry', (tester) async {
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew(), meetup: crewMeetup()), fonts: false);
    await pump(tester, screen());
    a.server.offline = true;
    a.shot.tracking
      ..sharePending = 3
      ..poke();
    await syncFriends(tester, a);
    expect(find.text('Offline'), findsOneWidget);
    expect(find.textContaining('Your last 3 positions will go out'), findsOneWidget);
    expect(find.textContaining('Last update'), findsOneWidget);
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('Priya'), 100, scrollable: list);
    expect(find.text('Priya'), findsOneWidget, reason: 'the last picture stays');
    await tester.scrollUntilVisible(find.text('Menuires crew'), -100, scrollable: list);

    a.server.offline = false;
    await tester.tap(find.text('Retry'));
    await settle(tester);
    expect(find.text('Offline'), findsNothing);
    expect(find.textContaining('Live'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('before the first sync: connecting, not an error', (tester) async {
    await makeFriendsApp(tester, server: FakeFriendServer(members: crew()), sync: false, fonts: false);
    await pump(tester, screen());
    expect(find.text('Connecting…'), findsOneWidget);
    expect(find.text('Looking for your group…'), findsOneWidget);
    expect(find.text('Offline'), findsNothing);
    expect(find.text('7KQ2-M4XD'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dropped from the group: said plainly, with a way back', (tester) async {
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew(), meetup: crewMeetup()), fonts: false);
    await pump(tester, screen());
    a.engine.membershipLost = true;
    a.shot.tracking.poke();
    await frames(tester);
    expect(find.text('You are no longer in this group'), findsOneWidget);
    expect(find.text('Join again'), findsOneWidget);
    expect(find.text('Offline'), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.text('TELL THE GROUP'), findsNothing);
    expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.delete_outline)).onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('alone in a new group: the next step is to invite', (tester) async {
    await makeFriendsApp(tester, server: FakeFriendServer(members: [crew().first]), fonts: false);
    await pump(tester, screen());
    expect(find.text('Just you so far'), findsOneWidget);
    await tester.tap(find.widgetWithText(InkWell, 'Invite friends').first);
    await frames(tester);
    expect(find.byType(QrView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('details of a friend, and meeting where they are', (tester) async {
    final shown = <String>[];
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew()), fonts: false);
    await pump(tester, screen(onShowOnMap: shown.add));
    await tester.ensureVisible(find.byKey(const ValueKey('priya')));
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('priya')), matching: find.byTooltip('Details')));
    await frames(tester);
    expect(find.text('From you'), findsOneWidget);
    expect(find.text('Phone battery'), findsOneWidget);
    expect(find.text('Meet where Priya is'), findsOneWidget);

    await tester.tap(find.text('Meet where Priya is'));
    await frames(tester);
    await frames(tester);
    expect(find.byType(MeetupEditorScreen), findsOneWidget);
    expect(find.textContaining('Where Priya is now'), findsOneWidget);
    await tester.tap(find.text('Set meet-up'));
    await settle(tester);
    expect(a.server.meetup!.lat, closeTo(45.3218, 1e-6));
    expect(shown, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('joining: a pasted invitation is understood', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        return {'text': 'Join my ski group "Menuires crew" on Fall Line: Ski Tracker: https://ski-tracker.maxkendall.com/j/7KQ2-M4XD'};
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await makeFriendsApp(tester, server: FakeFriendServer(members: const []), group: null, fonts: false);
    await pump(tester, screen());
    expect(find.text('Create a group'), findsOneWidget);
    await tester.ensureVisible(find.text('Join with a code'));
    await tester.tap(find.text('Join with a code'));
    await frames(tester);
    final field = tester.widget<TextField>(find.byType(TextField).last);
    expect(field.decoration!.hintText, 'Code or invite link');
    expect(field.maxLength, greaterThanOrEqualTo(300));

    await tester.tap(find.text('Paste'));
    await frames(tester);
    await frames(tester);
    expect(find.text('7KQ2-M4XD'), findsOneWidget, reason: 'the code found in the pasted message');

    PrimaryButton join() => tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Join group'));
    expect(join().onPressed, isNotNull);

    // Nothing to join in this text: the button waits for a code.
    await tester.enterText(find.byType(TextField).last, 'see you at the lift');
    await frames(tester);
    expect(find.text('7KQ2-M4XD'), findsNothing);
    expect(join().onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a 320 dp phone with large text: every state lays out', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final long = [
      ...crew(),
      GroupMember(
          id: 'long',
          name: 'Maximilian von Hohenzollern-Sigmaringen',
          lastSeen: DateTime.now().millisecondsSinceEpoch - 30000,
          activity: Activity.skiing,
          battery: 4,
          position: SharedPosition(t: DateTime.now().millisecondsSinceEpoch - 30000, lat: 45.3322, lon: 6.5562, alt: 2705),
          status: MemberStatus(
              text: 'Waiting at the very top of the gondola for everyone else',
              setAt: DateTime.now().millisecondsSinceEpoch,
              expiresAt: DateTime.now().millisecondsSinceEpoch + 600000)),
    ];
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: long, meetup: crewMeetup()), fonts: false);
    await pump(tester, screen(), size: const Size(320, 568));
    expect(tester.takeException(), isNull);
    final list = find.byType(ListView);
    for (var i = 0; i < 12; i++) {
      await tester.drag(list, const Offset(0, -400));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull, reason: 'after scrolling ${(i + 1) * 400} px');
    }

    a.server.offline = true;
    await syncFriends(tester, a);
    await tester.drag(list, const Offset(0, 6000));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Offline'), findsOneWidget);
    expect(tester.takeException(), isNull);

    a.engine.membershipLost = true;
    a.shot.tracking.poke();
    await frames(tester);
    expect(tester.takeException(), isNull);

    await pump(tester, const MeetupEditorScreen(), size: const Size(320, 568));
    await tester.tap(find.text('Where I am now'));
    await frames(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('map layers draw in a plain map and report taps', (tester) async {
    final a = await makeFriendsApp(tester, server: FakeFriendServer(members: crew(), meetup: crewMeetup()), fonts: false);
    final engine = a.engine;
    final tapped = <String>[];
    var meetupTapped = 0;

    Widget map({String? selected}) => Scaffold(
          body: FlutterMap(
            options: const MapOptions(initialCenter: LatLng(45.3235, 6.5420), initialZoom: 14),
            children: friendMapLayers(
              members: engine.members,
              ages: friendAges(engine.members, engine.lastSeenAgeMs),
              myId: 'me',
              pistes: a.app.pistes.index,
              selectedId: selected,
              meetup: engine.meetup,
              myPosition: const LatLng(myLat, myLon),
              myAltitude: myAlt,
              statusOf: engine.statusOf,
              onTap: (m) => tapped.add(m.id),
              onMeetupTap: () => meetupTapped++,
            ),
          ),
        );

    await pump(tester, map());
    expect(tester.takeException(), isNull);
    expect(find.byType(PolylineLayer), findsOneWidget);
    expect(find.byType(FriendMarkersLayer), findsOneWidget);
    expect(find.text('PR'), findsOneWidget);
    expect(find.text('MA'), findsNothing, reason: 'my own marker is the map\'s business');
    expect(find.textContaining('Top of Roc 1'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Priya')), findsOneWidget);

    await tester.tap(find.text('PR'));
    expect(tapped, ['priya']);
    await tester.tap(find.textContaining('Top of Roc 1'));
    expect(meetupTapped, 1);

    // Selected: the label says what they are doing and how far away.
    await pump(tester, map(selected: 'priya'));
    expect(find.text('Skiing Jerusalem (red)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

/// A few frames: enough for a route or sheet to finish coming in (the first
/// frame after a tap only starts its animation).
Future<void> frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

String _idOf(String name) => switch (name) {
      'Priya' => 'priya',
      'Samantha' => 'sam',
      'Jo' => 'jo',
      'Tom Baker' => 'tom',
      _ => 'alex',
    };

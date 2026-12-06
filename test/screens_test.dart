import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/main.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/services/friends_service.dart';
import 'package:skitracker/services/piste_service.dart';
import 'package:skitracker/services/tile_cache.dart';
import 'package:skitracker/services/tracking_service.dart';
import 'package:skitracker/ui/friends_screen.dart';
import 'package:skitracker/ui/settings_screen.dart';
import 'package:skitracker/ui/setup_screen.dart';
import 'package:skitracker/ui/theme.dart';
import 'package:skitracker/ui/track_screen.dart';

/// Builds the app's services with no plugins behind them (plugin calls fail
/// with MissingPluginException, which the app must tolerate) and checks that
/// every screen builds and lays out on a small and a large phone.
void main() {
  late Directory dir;

  Future<App> makeApp(WidgetTester tester, {GroupCredentials? group}) async {
    SharedPreferences.setMockInitialValues({});
    late App app;
    await tester.runAsync(() async {
      final settings = AppSettings();
      await settings.load();
      await settings.setDisplayName('Max');
      if (group != null) await settings.setGroup(group);
      final db = AppDatabase();
      final tracking = TrackingService(db, settings);
      final friends = FriendsService(settings, tracking);
      final tiles = TileStore(Directory('${dir.path}/tiles'));
      app = App.forTesting(settings, db, tracking, friends, tiles, AreaDownloader(tiles), PisteService(dir));
      await friends.init(dir);
    });
    addTearDown(() => app.friends.dispose());
    return app;
  }

  Future<void> pump(WidgetTester tester, Widget child, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: Scaffold(body: child)));
    await tester.pump(const Duration(milliseconds: 200));
  }

  setUp(() => dir = Directory.systemTemp.createTempSync('ski-ui-test-'));
  tearDown(() => dir.deleteSync(recursive: true));

  const sizes = [Size(320, 568), Size(412, 915)];
  const creds = GroupCredentials(
    serverUrl: 'http://127.0.0.1:9',
    code: '7KQ2-M4XD',
    groupName: 'Menuires crew',
    groupToken: 't',
    memberId: 'me',
    memberSecret: 's',
  );

  for (final size in sizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('track screen builds ($label)', (tester) async {
      await makeApp(tester);
      await pump(tester, const TrackScreen(), size);
      expect(tester.takeException(), isNull);
      expect(find.text('START'), findsOneWidget);
      expect(find.text('READY'), findsOneWidget);
      expect(find.text('TODAY'), findsOneWidget);
      expect(find.text('Nothing recorded yet today'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('friends screen without and with a group ($label)', (tester) async {
      final app = await makeApp(tester);
      await pump(tester, FriendsScreen(onShowOnMap: (_) {}), size);
      expect(tester.takeException(), isNull);
      final page = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text('Create a group'), 100, scrollable: page);
      expect(find.text('Create a group'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Join with a code'), 100, scrollable: page);
      expect(find.text('Join with a code'), findsOneWidget);

      await tester.runAsync(() async {
        await app.settings.setGroup(creds);
        await app.friends.engine.setCredentials(creds);
      });
      app.friends.engine.members = const [
        GroupMember(id: 'me', name: 'Max', lastSeen: 1000, state: 'skiing', battery: 80,
            position: SharedPosition(t: 1000, lat: 45.32, lon: 6.54, alt: 2104)),
        GroupMember(id: 'sam', name: 'Samantha with a very long display name', lastSeen: 900, state: 'lift',
            battery: 15, position: SharedPosition(t: 900, lat: 45.33, lon: 6.55, alt: 2500)),
        GroupMember(id: 'new', name: 'Alex'),
      ];
      app.friends.notifyListeners();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(find.text('Menuires crew'), findsOneWidget);
      expect(find.text('Max (you)'), findsOneWidget);
      // Nothing has been heard from the server yet: that is "connecting"
      // until a request has actually failed, and "offline" after.
      final failed = app.friends.engine.consecutiveFailures > 0;
      expect(find.text('Connecting…'), failed ? findsNothing : findsOneWidget);
      expect(find.text('Offline'), failed ? findsOneWidget : findsNothing);
      final list = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text('Alex'), 100, scrollable: list);
      expect(tester.takeException(), isNull);
      expect(find.text('FRIENDS'), findsOneWidget);
      expect(find.text('Samantha with a very long display name'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('7KQ2-M4XD'), 100, scrollable: list);
      expect(tester.takeException(), isNull);
      expect(find.text('Leave group', skipOffstage: false), findsOneWidget);
    });

    testWidgets('settings and setup screens build ($label)', (tester) async {
      await makeApp(tester);
      await pump(tester, const SettingsScreen(), size);
      expect(tester.takeException(), isNull);
      expect(find.text('https://ski-tracker.maxkendall.com', skipOffstage: false), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Download Three Valleys for offline'), 100);
      expect(tester.takeException(), isNull);

      await pump(tester, const SetupScreen(), size);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Background recording'), findsOneWidget);
    });
  }

  testWidgets('home shell: all five tabs build and switch', (tester) async {
    await makeApp(tester, group: creds);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: const HomeShell()));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    for (final tab in ['Map', 'Friends', 'Settings', 'Track']) {
      await tester.tap(find.text(tab));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull, reason: 'tab $tab');
    }
    expect(find.text('START'), findsOneWidget);
  });
}

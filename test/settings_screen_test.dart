import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/core/lift_alert.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/offline_regions.dart';
import 'package:skitracker/services/piste_service.dart';
import 'package:skitracker/services/tile_cache.dart';
import 'package:skitracker/core/tile_math.dart';
import 'package:skitracker/ui/offline_maps_screen.dart';
import 'package:skitracker/ui/onboarding/onboarding_screen.dart';
import 'package:skitracker/ui/settings/about.dart';
import 'package:skitracker/ui/settings/advanced_screen.dart';
import 'package:skitracker/ui/settings/haptics_setting.dart';
import 'package:skitracker/ui/settings/lift_alerts.dart';
import 'package:skitracker/ui/settings/offline_maps_row.dart';
import 'package:skitracker/ui/settings/setting_rows.dart';
import 'package:skitracker/ui/settings_screen.dart';
import 'package:skitracker/ui/setup_screen.dart';
import 'package:skitracker/ui/widgets.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_phone.dart';
import 'support/settings_app.dart';

const _creds = GroupCredentials(
  serverUrl: 'http://127.0.0.1:9',
  code: '7KQ2-M4XD',
  groupName: 'Menuires crew',
  groupToken: 't',
  memberId: 'me',
  memberSecret: 's',
);

void main() {
  setUp(() => PackageInfo.setMockInitialValues(
      appName: 'Fall Line',
      packageName: 'app',
      version: '1.2.3',
      buildNumber: '45',
      buildSignature: '',
      installerStore: null));
  tearDown(() => Haptics.enabled = true);

  Finder switchOf(String title) =>
      find.descendant(of: find.widgetWithText(SwitchRow, title), matching: find.byType(Switch));

  /// Type [text] into the dialog that is open and press its OK.
  Future<void> answer(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.tap(find.text('OK'));
    await settle(tester);
  }

  Future<TestApp> open(WidgetTester tester,
      {Map<String, Object> prefs = const {},
      AppDatabase? db,
      GroupCredentials? group,
      bool notificationsAllowed = true}) async {
    usePhoneSize(tester);
    final app =
        await makeTestApp(tester, prefs: prefs, db: db, group: group, notificationsAllowed: notificationsAllowed);
    usePhone(fakePhone(manufacturer: 'Google'));
    return app;
  }

  group('settings', () {
    testWidgets('every group and row is there, in order', (tester) async {
      await open(tester, prefs: {'displayName': 'Max'});
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      const expected = [
        'RECORDING', 'Background recording', 'Vibration',
        'ON THE LIFT', 'Nearly at the top', 'Chime as well', 'Try it',
        'FRIENDS', 'Name', 'Share my position', 'No group yet',
        'MAP', 'Offline maps',
        'DIRECTIONS', 'Prefer the easiest way', 'Avoid blacks', 'Tick at each step', 'Home',
        'LIFTS AND WEATHER', 'Open lifts and pistes', 'Mountain weather',
        'UNITS AND HEIGHTS', 'Miles and mph', 'Altitude',
        'HEALTH', 'Health Connect',
        'STRAVA', 'Strava',
        'YOUR DATA', 'Export all days', 'Share diagnostics',
        'ABOUT', 'Fall Line: Ski Tracker', 'How it works', 'What leaves this phone', 'Map and data credits', 'Open-source licences',
        'Advanced',
      ];
      double last = double.negativeInfinity;
      final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
      for (final text in expected) {
        await reveal(tester, find.text(text));
        final y = tester.getTopLeft(find.text(text).first).dy + list.position.pixels;
        expect(y, greaterThan(last), reason: '$text comes after what is listed before it');
        last = y;
      }
      expect(tester.takeException(), isNull);
      expect(find.text('Version 1.2.3 (45) · No account needed, no adverts'), findsOneWidget);
      // The developer's knobs are not on this page any more.
      expect(find.textContaining('https://'), findsNothing);
      // Saving maps has its own screen now, and the piste overlay lives in
      // the map's layers sheet: neither is repeated here.
      for (final gone in ['Download Three Valleys for offline', 'Piste and lift names', 'Delete offline map', 'Piste overlay']) {
        expect(find.text(gone, skipOffstage: false), findsNothing, reason: gone);
      }
    });

    testWidgets('directions: the way preferred, home and recent places', (tester) async {
      final app = await open(tester, prefs: {
        'route.home': '{"lat":45.3,"lon":6.5,"name":"Home"}',
        'route.recents': '[{"lat":45.31,"lon":6.53,"name":"Chalet du Bois"}]',
      });
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      for (final (title, read) in [
        ('Prefer the easiest way', () => app.settings.routeEasy),
        ('Avoid blacks', () => app.settings.routeAvoidBlack),
      ]) {
        expect(read(), isFalse);
        await reveal(tester, switchOf(title));
        await tester.tap(switchOf(title));
        await settle(tester);
        expect(read(), isTrue, reason: title);
      }
      expect(app.settings.routeStepHaptics, isTrue);
      await reveal(tester, switchOf('Tick at each step'));
      await tester.tap(switchOf('Tick at each step'));
      await settle(tester);
      expect(app.settings.routeStepHaptics, isFalse);

      await reveal(tester, find.text('Recent places'));
      expect(find.text('1 kept on this phone for Where to?'), findsOneWidget);
      await tester.tap(find.text('Clear'));
      await settle(tester);
      expect(app.settings.routeRecents, isEmpty);
      expect(find.text('Recent places'), findsNothing);

      await reveal(tester, find.byTooltip('Forget home'));
      await tester.tap(find.byTooltip('Forget home'));
      await settle(tester);
      expect(find.text('Forget home?'), findsOneWidget);
      await tester.tap(find.text('Forget'));
      await settle(tester);
      expect(app.settings.home, isNull);
      expect(find.textContaining('Save as home'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('name: shown, and changing it renames you for friends too', (tester) async {
      final app = await open(tester, prefs: {'displayName': 'Max'});
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      await reveal(tester, find.text('Name'));
      expect(find.text('Max'), findsOneWidget);
      await tester.tap(find.text('Name'));
      await settle(tester);
      expect(find.text('Your name'), findsOneWidget);
      await answer(tester, 'Maxine');
      expect(app.friends.renames, ['Maxine']);
      expect(app.settings.displayName, 'Maxine');
      expect(find.text('Maxine'), findsOneWidget);

      // An empty answer changes nothing.
      await tester.tap(find.text('Name'));
      await settle(tester);
      await answer(tester, '');
      expect(app.friends.renames, ['Maxine']);
    });

    testWidgets('background recording row shows the checklist verdict and opens the checklist', (tester) async {
      final app = await open(tester);
      final phone = usePhone(fakePhone(manufacturer: 'Google', battery: false, notifications: false));
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      final status = find.byKey(const ValueKey('checklist-status'));
      expect(tester.widget<Text>(status).data, '2 things to fix');

      await tester.tap(find.text('Background recording'));
      await settle(tester);
      expect(find.byType(SetupScreen), findsOneWidget);
      expect(find.text('NOT READY YET'), findsOneWidget);
      // Fixed while in there: the row says so on the way back.
      phone.status = withStatus(phone.status, battery: true, notifications: true);
      await tester.pageBack();
      await settle(tester);
      expect(find.byType(SetupScreen), findsNothing);
      expect(tester.widget<Text>(status).data, 'Ready');

      // Fixed in the system's settings while the app was in the background.
      phone.status = withStatus(phone.status, granted: false);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(tester.widget<Text>(status).data, '1 thing to fix');
      expect(app.settings.setupConfirmed, isEmpty);
    });

    testWidgets('the verdict counts the by-hand steps of this phone', (tester) async {
      final app = await open(tester);
      usePhone(fakePhone(manufacturer: 'OnePlus'));
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      final status = find.byKey(const ValueKey('checklist-status'));
      expect(tester.widget<Text>(status).data, '2 settings to check');
      await tester.runAsync(() async {
        await app.settings.setSetupConfirmed('background-activity', true);
        await app.settings.setSetupConfirmed('lock-recents', true);
      });
      await tester.pump();
      expect(tester.widget<Text>(status).data, 'Ready');
    });

    testWidgets('altitude: explained in a sheet that leads to the fixed value in Advanced', (tester) async {
      final app = await open(tester);
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      await reveal(tester, find.text('Altitude'));
      await tester.ensureVisible(find.text('Altitude'));
      await settle(tester);
      await tester.tap(find.text('Altitude'));
      await settle(tester);
      expect(find.text('Automatic'), findsOneWidget);
      await tester.tap(find.text('Set a fixed value in Advanced'));
      await settle(tester);
      expect(find.byType(AdvancedSettingsScreen), findsOneWidget);
      await tester.pageBack();
      await settle(tester);

      await tester.runAsync(() => app.settings.setGeoidOffset(51));
      await tester.pump();
      expect(find.text('51 m is subtracted from every GPS height'), findsOneWidget);
      await tester.tap(find.text('Altitude'));
      await settle(tester);
      expect(find.text('Fixed · 51 m'), findsOneWidget);
      await tester.tap(find.text('Back to automatic'));
      await settle(tester);
      expect(app.settings.geoidOffsetIsManual, isFalse);
      expect((await SharedPreferences.getInstance()).containsKey('geoidOffsetM'), isFalse);
    });

    testWidgets('share my position: the switch asks the friends service', (tester) async {
      final app = await open(tester);
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      await reveal(tester, switchOf('Share my position'));
      expect(tester.widget<Switch>(switchOf('Share my position')).value, isTrue);
      await tester.tap(switchOf('Share my position'));
      await settle(tester);
      expect(app.friends.sharing, [false]);
      expect(app.settings.sharingEnabled, isFalse);
      // The whole row is the target, not only the switch.
      await reveal(tester, find.text('Share my position'));
      await tester.tap(find.text('Share my position'));
      await settle(tester);
      expect(app.friends.sharing, [false, true]);
      expect((await SharedPreferences.getInstance()).getBool('sharingEnabled'), isTrue);
    });

    testWidgets('the group row names the group and goes to the Friends tab', (tester) async {
      await open(tester, group: _creds);
      int opened = 0;
      await pumpScreen(tester, SettingsScreen(onOpenFriends: () => opened++), inScaffold: true);
      await reveal(tester, find.text('Menuires crew'));
      expect(find.text('No group yet'), findsNothing);
      await tester.tap(find.text('Menuires crew'));
      await settle(tester);
      expect(opened, 1);
    });

    testWidgets('offline maps: one row that says what is saved and opens the offline maps screen', (tester) async {
      final app = await open(tester);
      // Two saved areas, one of them with a tile on the phone.
      final here = OfflineRegion(
          id: 'a',
          name: 'Les Menuires',
          bounds: const GeoBounds(south: 45.30, west: 6.50, north: 45.34, east: 6.56),
          minZoom: 6,
          maxZoom: 12,
          terrain: false,
          createdAt: 1,
          complete: true,
          baseUrl: defaultBaseTileUrl);
      final there = OfflineRegion(
          id: 'b',
          name: 'Zermatt',
          bounds: const GeoBounds(south: 45.98, west: 7.70, north: 46.02, east: 7.78),
          minZoom: 6,
          maxZoom: 12,
          terrain: false,
          createdAt: 2,
          complete: true,
          baseUrl: defaultBaseTileUrl);
      File('${app.dir.path}/offline_regions.json')
          .writeAsStringSync(jsonEncode({'v': 1, 'regions': [here.toJson(), there.toJson()]}));
      final tile = here.tiles()[baseLayerName]!.last;
      app.app.tiles.fileFor(baseLayerName, tile.z, tile.x, tile.y)
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(List.filled(4096, 1));

      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      await reveal(tester, find.text('Offline maps'));
      await settleFiles(tester, rounds: 150);
      expect(find.text('2 areas saved · 4 kB'), findsOneWidget);

      await tester.tap(find.text('Offline maps'));
      await settle(tester);
      expect(find.byType(OfflineMapsScreen), findsOneWidget);
      expect(OfflineRegions.of(app.app).regions.map((r) => r.name), ['Zermatt', 'Les Menuires']);
      await tester.runAsync(() => OfflineRegions.of(app.app).delete(OfflineRegions.of(app.app).regions.first));
      await tester.pageBack();
      await settleFiles(tester, rounds: 150);
      expect(find.byType(OfflineMapsScreen), findsNothing);
      expect(find.textContaining('1 area saved'), findsOneWidget);
    });

    testWidgets('offline maps: nothing saved yet', (tester) async {
      await open(tester);
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      await reveal(tester, find.text('Offline maps'));
      await settleFiles(tester, rounds: 150);
      expect(find.text('Nothing saved yet'), findsOneWidget);
    });

    test('what the offline maps row says', () {
      expect(offlineMapsSummary(areas: 0), 'Nothing saved yet');
      expect(offlineMapsSummary(areas: 0, bytes: 0), 'Nothing saved yet');
      expect(offlineMapsSummary(areas: 1), '1 area saved');
      expect(offlineMapsSummary(areas: 1, bytes: 12 * 1048576), '1 area saved · 12.0 MB');
      expect(offlineMapsSummary(areas: 2, bytes: 48 * 1048576 + 300000), '2 areas saved · 48.3 MB');
      expect(offlineMapsSummary(areas: 3, bytes: 0), '3 areas saved');
      expect(offlineMapsSummary(areas: 2, bytes: 5, downloading: true), 'Saving an area now');
    });

    testWidgets('mountain weather: the switch is stored, and says what it sends', (tester) async {
      final app = await open(tester);
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      await reveal(tester, switchOf('Mountain weather'));
      expect(find.textContaining("Sends Open\u2011Meteo the ski area's position, to about 1 km."), findsOneWidget);
      expect(tester.widget<Switch>(switchOf('Mountain weather')).value, isTrue);
      await tester.tap(switchOf('Mountain weather'));
      await settle(tester);
      expect(app.settings.weatherEnabled, isFalse);
      expect((await SharedPreferences.getInstance()).getBool('weatherEnabled'), isFalse);
      expect(tester.widget<Switch>(switchOf('Mountain weather')).value, isFalse);
      await tester.tap(switchOf('Mountain weather'));
      await settle(tester);
      expect(app.settings.weatherEnabled, isTrue);
    });

    testWidgets('health: its own group says what it does and that nothing leaves the phone', (tester) async {
      final app = await open(tester);
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      await reveal(tester, switchOf('Health Connect'));
      expect(find.textContaining('once the watch\'s own app has synced'), findsOneWidget);
      expect(find.textContaining('saved there as a workout'), findsOneWidget);
      expect(find.textContaining('nothing is sent anywhere'), findsOneWidget);
      // No health store on this phone: it says why and stays off.
      await tester.tap(switchOf('Health Connect'));
      await settle(tester);
      expect(app.settings.healthEnabled, isFalse);
      expect(find.byType(SnackBar), findsOneWidget);
      // Switching off needs nothing from the phone.
      await tester.runAsync(() => app.settings.setHealthEnabled(true));
      await tester.pump();
      expect(tester.widget<Switch>(switchOf('Health Connect')).value, isTrue);
      await tester.tap(switchOf('Health Connect'));
      await settle(tester);
      expect(app.settings.healthEnabled, isFalse);
    });

    testWidgets('vibration: the switch turns haptics off and on, and is stored', (tester) async {
      final app = await open(tester);
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      await reveal(tester, switchOf('Vibration'));
      expect(tester.widget<Switch>(switchOf('Vibration')).value, isTrue);
      expect(Haptics.enabled, isTrue);
      await tester.tap(switchOf('Vibration'));
      await settle(tester);
      expect(Haptics.enabled, isFalse);
      expect(app.settings.hapticsEnabled, isFalse);
      expect((await SharedPreferences.getInstance()).getBool('hapticsEnabled'), isFalse);
      expect(tester.widget<Switch>(switchOf('Vibration')).value, isFalse);
      // The step tick goes through Vibration: it shows off, and cannot be
      // switched, until Vibration is back on.
      await reveal(tester, switchOf('Tick at each step'));
      expect(tester.widget<Switch>(switchOf('Tick at each step')).onChanged, isNull);
      expect(find.text('Needs Vibration, under Recording'), findsOneWidget);
      await reveal(tester, switchOf('Vibration'), up: true);
      await tester.ensureVisible(switchOf('Vibration'));
      await settle(tester);
      await tester.tap(switchOf('Vibration'));
      await settle(tester);
      expect(Haptics.enabled, isTrue);
      expect((await SharedPreferences.getInstance()).getBool('hapticsEnabled'), isTrue);
    });

    testWidgets('nearly at the top: on from the start without the chime, both switches stored', (tester) async {
      final app = await open(tester);
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      await reveal(tester, switchOf('Chime as well'));
      expect(tester.widget<Switch>(switchOf('Nearly at the top')).value, isTrue);
      expect(tester.widget<Switch>(switchOf('Chime as well')).value, isFalse);
      expect(find.textContaining('short sharp buzzes'), findsOneWidget);

      await tester.tap(switchOf('Chime as well'));
      await settle(tester);
      expect(app.settings.liftAlertChime, isTrue);
      expect((await SharedPreferences.getInstance()).getBool('lift.alertChime'), isTrue);
      expect(tester.widget<Switch>(switchOf('Chime as well')).value, isTrue);

      // Off: the chime shows off and cannot be switched, and there is
      // nothing to try.
      await reveal(tester, switchOf('Nearly at the top'), up: true);
      await tester.tap(switchOf('Nearly at the top'));
      await settle(tester);
      expect(app.settings.liftAlerts, isFalse);
      expect((await SharedPreferences.getInstance()).getBool('lift.alerts'), isFalse);
      expect(tester.widget<Switch>(switchOf('Chime as well')).value, isFalse);
      expect(tester.widget<Switch>(switchOf('Chime as well')).onChanged, isNull);
      expect(find.text('Try it'), findsNothing);
      expect(app.liftNotifier.asked, 0);

      // On again asks the phone, and the chime is as it was left.
      await reveal(tester, switchOf('Nearly at the top'), up: true);
      await tester.tap(switchOf('Nearly at the top'));
      await settle(tester);
      expect(app.settings.liftAlerts, isTrue);
      expect(app.liftNotifier.asked, 1);
      expect(tester.widget<Switch>(switchOf('Chime as well')).value, isTrue);
      expect(find.text('Try it'), findsOneWidget);

      // A fresh start reads both back.
      final again = AppSettings();
      await tester.runAsync(again.load);
      expect(again.liftAlerts, isTrue);
      expect(again.liftAlertChime, isTrue);
    });

    testWidgets('nearly at the top: half a minute out unless chosen otherwise, and try it gives what is chosen',
        (tester) async {
      final app = await open(tester);
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      expect(app.settings.liftAlertTiming, LiftAlertTiming.halfMinute);
      await reveal(tester, find.text('Try it'));
      await tester.tap(find.text('Try it'));
      await settle(tester);
      expect([for (final s in app.liftNotifier.shown) s.alert], [LiftAlert.halfMinute]);

      await reveal(tester, find.text('1 min'), up: true);
      await tester.tap(find.text('1 min'));
      await settle(tester);
      expect(app.settings.liftAlertTiming, LiftAlertTiming.minute);
      expect((await SharedPreferences.getInstance()).getString('lift.alertTiming'), 'minute');
      app.liftNotifier.shown.clear();
      await reveal(tester, find.text('Try it'));
      await tester.tap(find.text('Try it'));
      await settle(tester);
      expect([for (final s in app.liftNotifier.shown) s.alert], [LiftAlert.minute]);

      // A fresh start reads it back; something unknown is half a minute.
      final again = AppSettings();
      await tester.runAsync(again.load);
      expect(again.liftAlertTiming, LiftAlertTiming.minute);
      expect(LiftAlertTiming.named('sooner'), LiftAlertTiming.halfMinute);
      expect(tester.takeException(), isNull);
    });

    testWidgets('nearly at the top: try it gives both warnings, the second a few seconds on', (tester) async {
      final app = await open(tester, prefs: {'lift.alertChime': true, 'lift.alertTiming': 'both'});
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      await reveal(tester, find.text('Try it'));
      await tester.tap(find.text('Try it'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(app.liftNotifier.asked, 1);
      expect([for (final s in app.liftNotifier.shown) s.alert], [LiftAlert.minute]);
      expect(app.liftNotifier.shown.single.title, '1 minute to the top');
      expect(app.liftNotifier.shown.single.chime, isTrue);
      // A second tap meanwhile does not start it over.
      await tester.tap(find.text('Try it'));
      await tester.pump(LiftAlertsGroup.tryGap);
      await tester.pump(const Duration(milliseconds: 100));
      expect([for (final s in app.liftNotifier.shown) s.alert], [LiftAlert.minute, LiftAlert.halfMinute]);
      expect(app.liftNotifier.shown.last.title, '30 seconds to the top');
      await settle(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('nearly at the top: with notifications off for the app the row says so, and nothing is shown',
        (tester) async {
      final app = await open(tester, notificationsAllowed: false);
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      await reveal(tester, find.text('Try it'));
      expect(find.text("Notifications are off for Fall Line: allow them in the phone's settings"), findsOneWidget);
      await tester.tap(find.text('Try it'));
      await settle(tester);
      expect(app.liftNotifier.shown, isEmpty);
      expect(find.text('Notifications are off for Fall Line, so this cannot reach you.'), findsOneWidget);
      // Allowed in the system's settings meanwhile: seen on coming back.
      app.liftNotifier.permitted = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(find.textContaining('short sharp buzzes'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('about: the introduction can be read again, credits and licences open', (tester) async {
      final app = await open(tester, prefs: {'displayName': 'Max', 'onboardingSeen': true});
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      await reveal(tester, find.text('How it works'));
      await tester.tap(find.text('How it works'));
      await settle(tester);
      expect(find.byType(OnboardingScreen), findsOneWidget);
      await tester.tap(find.text('Skip'));
      await settle(tester);
      expect(find.byType(OnboardingScreen), findsNothing);
      expect(app.settings.displayName, 'Max', reason: 'reading it again changes nothing');

      await reveal(tester, find.text('What leaves this phone'));
      await tester.tap(find.text('What leaves this phone'));
      await settle(tester);
      // Host names as they are written, not in capitals.
      expect(find.textContaining('api.open-meteo.com', findRichText: true), findsOneWidget);
      expect(find.textContaining('tile.openstreetmap.org', findRichText: true), findsOneWidget);
      expect(find.text('You are not in a group: nothing is sent.'), findsOneWidget);
      // Health data, and the way worked out for directions.
      expect(find.text('STAYS ON THIS PHONE'), findsNWidgets(2));
      expect(find.text('Directions'), findsOneWidget);
      await tester.tapAt(const Offset(200, 20));
      await settle(tester);

      await reveal(tester, find.text('Map and data credits'));
      await tester.tap(find.text('Map and data credits'));
      await settle(tester);
      expect(find.textContaining('OpenStreetMap contributors'), findsWidgets);
      expect(find.textContaining('Open-Meteo'), findsWidgets);
      await tester.tapAt(const Offset(200, 20));
      await settle(tester);

      await reveal(tester, find.text('Open-source licences'));
      await tester.tap(find.text('Open-source licences'));
      await settle(tester);
      expect(find.byType(LicensePage), findsOneWidget);
    });

    test('credits name everyone whose data the app uses', () {
      final credits = dataCredits(baseTileUrl: defaultBaseTileUrl);
      final all = credits.map((c) => '${c.use} ${c.credit} ${c.detail}').join(' ');
      for (final name in ['OpenStreetMap contributors', 'OpenSnowMap', 'Overpass', 'Mapzen', 'AWS', 'Open-Meteo', 'CC BY 4.0', 'EGM96']) {
        expect(all, contains(name));
      }
      // Another map source is not credited to OpenStreetMap.
      final custom = dataCredits(baseTileUrl: 'https://tiles.example.org/{z}/{x}/{y}.png');
      expect(custom.first.credit, isNot(contains('OpenStreetMap')));
      expect(custom.first.detail, contains('tiles.example.org'));
    });

    group('what leaves this phone', () {
      Future<AppSettings> load(Map<String, Object> prefs) async {
        SharedPreferences.setMockInitialValues(prefs);
        final s = AppSettings();
        await s.load();
        return s;
      }

      test('names every server the code talks to', () async {
        final listed = dataFlows(await load({})).expand((f) => f.hosts).toSet();
        expect(listed, containsAll([
          'tile.openstreetmap.org',
          's3.amazonaws.com',
          'tiles.opensnowmap.org',
          'api.open-meteo.com',
          Uri.parse(defaultServerUrl).host,
          for (final url in PisteService.overpassEndpoints) Uri.parse(url).host,
        ]));

        // Every web address written anywhere in the app's code is either on
        // the list or known not to be fetched.
        const notFetched = {
          // XML namespaces of the GPX format.
          'www.topografix.com', 'www.w3.org', 'www.garmin.com',
        };
        final address = RegExp(r"https?://([a-z0-9-]+(?:\.[a-z0-9-]+)+)");
        final built = RegExp(r"Uri\.https?\(\s*'([^']+)'");
        final found = <String, String>{};
        for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
          if (!f.path.endsWith('.dart')) continue;
          final code = f.readAsStringSync();
          for (final m in [...address.allMatches(code), ...built.allMatches(code)]) {
            found[m.group(1)!] = f.path;
          }
        }
        expect(found.keys, contains(weatherHost), reason: 'the weather request is built for this host');
        for (final e in found.entries) {
          if (notFetched.contains(e.key)) continue;
          expect(listed, contains(e.key), reason: '${e.key} (in ${e.value}) is not in "What leaves this phone"');
        }
      });

      test('the health store is listed last, as staying on the phone', () async {
        final s = await load({});
        final health = dataFlows(s).last;
        expect(health.purpose, 'Health Connect');
        expect(health.hosts, isEmpty);
        expect(health.tells, contains('Heart rate is read'));
        expect(health.tells, contains('written to it as a workout'));
        expect(health.off, 'Switched off in Settings: nothing is read or written.');
        await s.setHealthEnabled(true);
        expect(dataFlows(s).last.off, 'Switch off "Health Connect" in Settings.');
        expect(dataCredits(baseTileUrl: defaultBaseTileUrl).map((c) => c.credit), contains('Health Connect'));
      });

      test('follows the settings: own servers, weather off, group and sharing', () async {
        final own = dataFlows(await load({
          'serverUrl': 'https://ski.example.org',
          'baseTileUrl': 'https://tiles.example.org/{z}/{x}/{y}.png',
          'weatherEnabled': false,
        }));
        expect(own.first.hosts, ['tiles.example.org']);
        DataFlow friends(List<DataFlow> flows) => flows.singleWhere((f) => f.purpose == 'Friends');
        expect(friends(own).hosts, ['ski.example.org']);
        expect(friends(own).off, 'You are not in a group: nothing is sent.');
        final weather = own.singleWhere((f) => f.purpose == 'Mountain weather');
        expect(weather.off, 'Switched off in Settings: nothing is sent.');
        expect(weather.tells, contains('rounded to about 1 km'));

        final s = await load({});
        await s.setGroup(_creds);
        expect(friends(dataFlows(s)).off, contains('Switch off "Share my position"'));
        await s.setSharingEnabled(false);
        expect(friends(dataFlows(s)).off, 'Sharing is switched off: your position is not sent.');
        expect(dataFlows(s).singleWhere((f) => f.purpose == 'Mountain weather').off, contains('Switch off'));
      });
    });

    for (final scale in [1.0, 1.3]) {
      testWidgets('fits a small phone, text scale $scale', (tester) async {
        usePhoneSize(tester, size: const Size(320, 568), textScale: scale);
        final app = await makeTestApp(tester,
            prefs: {'displayName': 'A skier with quite a long name', 'geoidOffsetM': 51.0}, group: _creds);
        usePhone(fakePhone(manufacturer: 'OnePlus', battery: false, notifications: false));
        await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
        expect(tester.takeException(), isNull);
        for (int i = 0; i < 26; i++) {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -350));
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeException(), isNull, reason: 'after scroll $i');
        }
        expect(find.text('Advanced'), findsOneWidget);
        for (final sheet in ['What leaves this phone', 'Map and data credits']) {
          await reveal(tester, find.text(sheet), up: true);
          await tester.tap(find.text(sheet));
          await settle(tester);
          expect(tester.takeException(), isNull, reason: sheet);
          await tester.drag(find.byType(Scrollable).last, const Offset(0, -600));
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeException(), isNull, reason: sheet);
          await tester.tapAt(const Offset(160, 10));
          await settle(tester);
        }
        await reveal(tester, find.text('Advanced'));
        await tester.tap(find.text('Advanced'));
        await settle(tester);
        expect(tester.takeException(), isNull);
        for (int i = 0; i < 5; i++) {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -350));
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeException(), isNull, reason: 'advanced, after scroll $i');
        }
        expect(app.settings.geoidOffsetM, 51);
      });
    }
  });

  group('your data', () {
    late Directory dir;
    late AppDatabase db;

    Future<void> openDb(WidgetTester tester, {int points = 0}) async {
      sqfliteFfiInit();
      dir = Directory.systemTemp.createTempSync('ski-settings-data-');
      db = AppDatabase();
      await tester.runAsync(() async {
        await db.open(factory: databaseFactoryFfi, path: p.join(dir.path, 'ski_tracker.db'));
        if (points == 0) return;
        final start = DateTime(2026, 12, 4, 9).millisecondsSinceEpoch;
        final sid = await db.createSession(start);
        for (int i = 0; i < points; i++) {
          await db.insertPoint(
              sid,
              TrackPoint(
                  t: start + i * 1000, lat: 45.3 + i * 0.0001, lon: 6.58, alt: 2800.0 - i, speed: 11, accuracy: 5, heading: 180));
        }
        await db.endSession(sid, start + points * 1000);
      });
      addTearDown(() async {
        await tester.runAsync(db.close);
        dir.deleteSync(recursive: true);
      });
    }

    testWidgets('export all days hands one zip to the share sheet', (tester) async {
      await openDb(tester, points: 30);
      final app = await open(tester, db: db);
      final out = Directory('${app.dir.path}/tmp')..createSync();
      final shared = mockTempDirAndShare(tester, out);
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      await reveal(tester, find.text('Export all days'));
      expect(find.text('One zip with a GPX track of every recorded day'), findsOneWidget);
      await tester.tap(find.text('Export all days'));
      await tester.pump();
      expect(find.text('Preparing…'), findsOneWidget);
      await settleFilesUntil(tester, () => shared.isNotEmpty);
      expect(shared, hasLength(1));
      final args = (shared.single.arguments as Map).cast<String, Object?>();
      expect(args['subject'], 'Fall Line: Ski Tracker: 1 recorded day');
      expect((args['paths'] as List).single, matches(RegExp(r'ski-tracker-export-.*\.zip$')));
      expect(File((args['paths'] as List).single as String).existsSync(), isTrue);
      // Back to rest, ready for another go.
      expect(find.text('One zip with a GPX track of every recorded day'), findsOneWidget);
    });

    testWidgets('export with nothing recorded says so and shares nothing', (tester) async {
      await openDb(tester);
      final app = await open(tester, db: db);
      final shared = mockTempDirAndShare(tester, Directory('${app.dir.path}/tmp')..createSync());
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      await reveal(tester, find.text('Export all days'));
      await tester.tap(find.text('Export all days'));
      await tester.pump();
      await settleFiles(tester, rounds: 20);
      expect(find.text('No recorded days yet.'), findsOneWidget);
      expect(shared, isEmpty);
    });

    testWidgets('share diagnostics hands the log to the share sheet', (tester) async {
      await openDb(tester, points: 5);
      final app = await open(tester, db: db);
      final out = Directory('${app.dir.path}/tmp')..createSync();
      final shared = mockTempDirAndShare(tester, out);
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      await reveal(tester, find.text('Share diagnostics'));
      await tester.tap(find.text('Share diagnostics'));
      await tester.pump();
      await settleFilesUntil(tester, () => shared.isNotEmpty);
      expect(shared, hasLength(1));
      final args = (shared.single.arguments as Map).cast<String, Object?>();
      expect(args['subject'], 'Fall Line: Ski Tracker diagnostics');
      final file = File((args['paths'] as List).single as String);
      expect(file.path, matches(RegExp(r'ski-tracker-diagnostics-.*\.txt$')));
      expect(file.readAsStringSync(), contains('Stored: 1 days, 5 points'));
    });

    testWidgets('a failed export says why and leaves the row usable', (tester) async {
      // No database behind it at all.
      final app = await open(tester);
      final shared = mockTempDirAndShare(tester, Directory('${app.dir.path}/tmp')..createSync());
      await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
      await reveal(tester, find.text('Export all days'));
      await tester.tap(find.text('Export all days'));
      await tester.pump();
      await settleFiles(tester, rounds: 20);
      expect(find.textContaining('Could not export'), findsOneWidget);
      expect(shared, isEmpty);
      expect(find.text('One zip with a GPX track of every recorded day'), findsOneWidget);
    });
  });

  group('advanced', () {
    const custom = {
      'displayName': 'Max',
      'serverUrl': 'https://ski.example.org',
      'baseTileUrl': 'https://tiles.example.org/{z}/{x}/{y}.png',
      'geoidOffsetM': 48.0,
    };

    Finder reset(String title) => find.descendant(
        of: find.widgetWithText(AdvancedSetting, title), matching: find.widgetWithText(SecondaryButton, 'Reset to default'));

    bool resetEnabled(WidgetTester tester, String title) =>
        tester.widget<SecondaryButton>(reset(title)).onPressed != null;

    Finder change(String title) =>
        find.descendant(of: find.widgetWithText(AdvancedSetting, title), matching: find.text('Change'));

    /// Whether the card of [title] is marked CHANGED (rather than DEFAULT).
    Future<bool> changed(WidgetTester tester, String title) async {
      await reveal(tester, find.widgetWithText(AdvancedSetting, title));
      final card = find.widgetWithText(AdvancedSetting, title);
      final isChanged = find.descendant(of: card, matching: find.text('CHANGED')).evaluate().isNotEmpty;
      final isDefault = find.descendant(of: card, matching: find.text('DEFAULT')).evaluate().isNotEmpty;
      expect(isChanged, isNot(isDefault), reason: '$title is marked one way or the other');
      return isChanged;
    }

    const titles = ['Friends server', 'Base map source', 'Altitude correction'];

    testWidgets('shows the defaults as defaults, with nothing to reset', (tester) async {
      await open(tester);
      await pumpScreen(tester, const AdvancedSettingsScreen());
      expect(find.text(defaultServerUrl), findsOneWidget);
      expect(find.text(defaultBaseTileUrl), findsOneWidget);
      for (final title in titles) {
        expect(await changed(tester, title), isFalse, reason: title);
        await reveal(tester, reset(title));
        expect(resetEnabled(tester, title), isFalse, reason: title);
        // Three buttons with the same words: each says what it resets.
        expect(find.bySemanticsLabel('Reset $title to default'), findsOneWidget);
      }
      expect(find.text('Automatic'), findsOneWidget);
    });

    testWidgets('each changed setting can be put back to its default', (tester) async {
      final app = await open(tester, prefs: custom);
      await pumpScreen(tester, const AdvancedSettingsScreen());
      expect(find.text('https://ski.example.org'), findsOneWidget);
      for (final title in titles) {
        expect(await changed(tester, title), isTrue, reason: title);
      }

      await reveal(tester, reset('Friends server'));
      expect(resetEnabled(tester, 'Friends server'), isTrue);
      await tester.tap(reset('Friends server'));
      await settle(tester);
      expect(app.settings.serverUrl, defaultServerUrl);
      expect(find.text(defaultServerUrl), findsOneWidget);
      expect(find.text('Friends server is back to the default.'), findsOneWidget);
      expect(await changed(tester, 'Friends server'), isFalse);

      await reveal(tester, reset('Base map source'));
      await tester.tap(reset('Base map source'));
      await settle(tester);
      expect(app.settings.baseTileUrl, defaultBaseTileUrl);
      // Let the message at the bottom go away: it covers the last card.
      for (int i = 0; i < 8; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.byType(SnackBar), findsNothing);

      await reveal(tester, reset('Altitude correction'));
      expect(find.text('48 m subtracted'), findsOneWidget);
      await tester.tap(reset('Altitude correction'));
      await settle(tester);
      expect(app.settings.geoidOffsetIsManual, isFalse);
      expect(find.text('Automatic'), findsOneWidget);
      for (final title in titles) {
        expect(await changed(tester, title), isFalse, reason: title);
      }

      // What is stored is what a fresh load reads as the defaults; nothing
      // else was touched.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('serverUrl'), defaultServerUrl);
      expect(prefs.getString('baseTileUrl'), defaultBaseTileUrl);
      expect(prefs.containsKey('geoidOffsetM'), isFalse);
      expect(prefs.getString('displayName'), 'Max');
    });

    testWidgets('server and map source can be changed, and nonsense is refused', (tester) async {
      final app = await open(tester);
      await pumpScreen(tester, const AdvancedSettingsScreen());
      await tester.tap(change('Friends server'));
      await settle(tester);
      expect(find.text('Server URL'), findsOneWidget);
      await answer(tester, 'my server');
      expect(app.settings.serverUrl, defaultServerUrl);
      expect(find.textContaining('That is not a web address'), findsOneWidget);
      await tester.tap(change('Friends server'));
      await settle(tester);
      await answer(tester, 'https://ski.example.org');
      expect(app.settings.serverUrl, 'https://ski.example.org');
      expect(await changed(tester, 'Friends server'), isTrue);

      await reveal(tester, change('Base map source'));
      await tester.tap(change('Base map source'));
      await settle(tester);
      expect(find.text('Tile URL ({z}/{x}/{y})'), findsOneWidget);
      await answer(tester, 'https://tiles.example.org/map.png');
      expect(app.settings.baseTileUrl, defaultBaseTileUrl);
      await reveal(tester, change('Base map source'));
      await tester.tap(change('Base map source'));
      await settle(tester);
      await answer(tester, 'https://tiles.example.org/{z}/{x}/{y}.png');
      expect(app.settings.baseTileUrl, 'https://tiles.example.org/{z}/{x}/{y}.png');
    });

    testWidgets('altitude: a fixed value is stored, nonsense is refused, empty is automatic', (tester) async {
      final app = await open(tester);
      await pumpScreen(tester, const AdvancedSettingsScreen());
      Future<void> type(String text) async {
        await reveal(tester, change('Altitude correction'));
        await tester.tap(change('Altitude correction'));
        await settle(tester);
        expect(find.text('Metres to subtract'), findsOneWidget);
        await answer(tester, text);
      }

      await type('51');
      expect((app.settings.geoidOffsetIsManual, app.settings.geoidOffsetM), (true, 51));
      expect((await SharedPreferences.getInstance()).getDouble('geoidOffsetM'), 51);
      await type('5000');
      expect(app.settings.geoidOffsetM, 51);
      expect(find.text('Enter a number between -200 and 200.'), findsOneWidget);
      await type('fifty');
      expect(app.settings.geoidOffsetM, 51);
      await type('47,5');
      expect(app.settings.geoidOffsetM, 47.5);
      await type('');
      expect(app.settings.geoidOffsetIsManual, isFalse);
    });

    testWidgets('in a group the server cannot be changed or reset', (tester) async {
      final app = await open(tester, prefs: {'serverUrl': 'https://ski.example.org'}, group: _creds);
      await pumpScreen(tester, const AdvancedSettingsScreen());
      expect(find.textContaining('Leave the group to change it'), findsOneWidget);
      await tester.tap(change('Friends server'));
      await settle(tester);
      expect(find.text('Server URL'), findsNothing);
      expect(find.text('Leave the group before changing the server.'), findsOneWidget);
      await tester.tap(reset('Friends server'));
      await settle(tester);
      expect(app.settings.serverUrl, 'https://ski.example.org');
    });

    test('what counts as a web address and as a tile address', () {
      expect(AdvancedSettingsScreen.looksLikeWebAddress('https://ski.example.org'), isTrue);
      expect(AdvancedSettingsScreen.looksLikeWebAddress('http://192.168.1.20:8080'), isTrue);
      expect(AdvancedSettingsScreen.looksLikeWebAddress('ski.example.org'), isFalse);
      expect(AdvancedSettingsScreen.looksLikeWebAddress('ftp://ski.example.org'), isFalse);
      expect(AdvancedSettingsScreen.looksLikeTileUrl(defaultBaseTileUrl), isTrue);
      expect(AdvancedSettingsScreen.looksLikeTileUrl('https://tiles.example.org/{z}/{x}.png'), isFalse);
      expect(AdvancedSettingsScreen.looksLikeTileUrl('{z}/{x}/{y}'), isFalse);
    });
  });

  group('settings that are stored', () {
    Future<AppSettings> load(Map<String, Object> prefs) async {
      SharedPreferences.setMockInitialValues(prefs);
      final s = AppSettings();
      await s.load();
      return s;
    }

    test('new settings have safe defaults and leave existing ones alone', () async {
      final s = await load({
        'displayName': 'Max',
        'serverUrl': 'https://ski.example.org',
        'sharingEnabled': false,
        'geoidOffsetM': 48.0,
        'baseTileUrl': 'https://tiles.example.org/{z}/{x}/{y}.png',
        'showPisteOverlay': false,
        'setupSeen': true,
        'weatherEnabled': false,
      });
      expect(s.displayName, 'Max');
      expect(s.serverUrl, 'https://ski.example.org');
      expect(s.sharingEnabled, isFalse);
      expect((s.geoidOffsetIsManual, s.geoidOffsetM), (true, 48));
      expect(s.baseTileUrl, 'https://tiles.example.org/{z}/{x}/{y}.png');
      expect(s.showPisteOverlay, isFalse);
      expect(s.setupSeen, isTrue);
      expect(s.weatherEnabled, isFalse);
      // The additions.
      expect(s.hapticsEnabled, isTrue);
      expect(s.onboardingSeen, isNull);
      expect(s.setupConfirmed, isEmpty);
      expect(s.hadStoredValues, isTrue);
      // Loading wrote nothing.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), {
        'displayName', 'serverUrl', 'sharingEnabled', 'geoidOffsetM', 'baseTileUrl', 'showPisteOverlay', 'setupSeen',
        'weatherEnabled',
      });
    });

    test('the new settings are written under their own keys only', () async {
      final s = await load({'displayName': 'Max'});
      await s.setHapticsEnabled(false);
      await s.setOnboardingSeen(true);
      await s.setSetupConfirmed('lock-recents', true);
      await s.setSetupConfirmed('autostart', true);
      await s.setSetupConfirmed('lock-recents', false);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), {'displayName', 'hapticsEnabled', 'onboardingSeen', 'setupConfirmed'});
      expect(prefs.getString('displayName'), 'Max');
      final again = AppSettings();
      await again.load();
      expect(again.hapticsEnabled, isFalse);
      expect(again.onboardingSeen, isTrue);
      expect(again.setupConfirmed, {'autostart'});
    });

    test('the stored vibration choice is applied at startup and followed afterwards', () async {
      final off = await load({'hapticsEnabled': false});
      Haptics.enabled = true;
      bindHapticsSetting(off);
      expect(Haptics.enabled, isFalse);
      await off.setHapticsEnabled(true);
      expect(Haptics.enabled, isTrue);

      // Other settings (as in the next test, or after a restart) take over.
      final fresh = await load({});
      await off.setHapticsEnabled(false);
      bindHapticsSetting(fresh);
      expect(Haptics.enabled, isTrue);
      await off.setHapticsEnabled(false);
      expect(Haptics.enabled, isTrue, reason: 'the old settings are no longer listened to');
      await setHapticsEnabled(fresh, false);
      expect((Haptics.enabled, fresh.hapticsEnabled), (false, false));
    });
  });
}

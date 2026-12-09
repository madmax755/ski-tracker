// "Record raw GPS as well" in Settings → Advanced: Android only, on unless
// switched off, and the recorder hears of a change.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/services/friends_service.dart';
import 'package:skitracker/services/piste_service.dart';
import 'package:skitracker/services/recorder_link.dart';
import 'package:skitracker/services/tile_cache.dart';
import 'package:skitracker/services/tracking_service.dart';
import 'package:skitracker/ui/settings/advanced_screen.dart';
import 'package:skitracker/ui/settings/setting_rows.dart';

import 'support/app_host.dart';
import 'support/settings_app.dart';

/// A recorder in another isolate, as far as Settings can tell: it counts how
/// often it was told to read the settings again.
class _Link extends RecorderLink {
  int told = 0;

  @override
  Future<bool> isRunning() async => true;
  @override
  Future<String?> start() async => null;
  @override
  Future<void> stop() async {}
  @override
  Future<void> settingsChanged() async => told++;
}

void main() {
  const title = 'Record raw GPS as well';

  Finder theSwitch() => find.descendant(of: find.widgetWithText(SwitchRow, title), matching: find.byType(Switch));

  Future<(App, _Link)> open(WidgetTester tester, {Map<String, Object> prefs = const {}}) async {
    usePhoneSize(tester);
    SharedPreferences.setMockInitialValues(prefs);
    final dir = Directory.systemTemp.createTempSync('ski-raw-gps-test-');
    final link = _Link();
    late App app;
    await tester.runAsync(() async {
      final settings = AppSettings();
      await settings.load();
      final db = AppDatabase();
      final tracking = TrackingService(db, settings, link: link);
      final friends = FriendsService(settings, tracking);
      final tiles = TileStore(Directory('${dir.path}/tiles'));
      app = useApp(App.forTesting(settings, db, tracking, friends, tiles, AreaDownloader(tiles), PisteService(dir)));
      await friends.init(dir);
    });
    addTearDown(() {
      app.friends.dispose();
      dir.deleteSync(recursive: true);
    });
    await pumpScreen(tester, const AdvancedSettingsScreen());
    return (app, link);
  }

  testWidgets('Android: on unless switched off, said in one line, and the recorder is told of a change', (tester) async {
    final (app, link) = await open(tester);
    await reveal(tester, theSwitch());
    expect(app.settings.recordRawGps, isTrue);
    expect(tester.widget<Switch>(theSwitch()).value, isTrue);
    expect(find.textContaining('Export GPS comparison'), findsOneWidget);

    await tester.tap(theSwitch());
    await settle(tester);
    expect(app.settings.recordRawGps, isFalse);
    expect(tester.widget<Switch>(theSwitch()).value, isFalse);
    expect((await SharedPreferences.getInstance()).getBool('gnss.recordRaw'), isFalse);
    expect(link.told, 1);

    await tester.tap(theSwitch());
    await settle(tester);
    expect(app.settings.recordRawGps, isTrue);
    expect(link.told, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Android: shown as it was left', (tester) async {
    final (app, _) = await open(tester, prefs: {'gnss.recordRaw': false});
    await reveal(tester, theSwitch());
    expect(app.settings.recordRawGps, isFalse);
    expect(tester.widget<Switch>(theSwitch()).value, isFalse);
  });

  testWidgets('iPhone: there is one source of fixes and nothing to switch', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await open(tester);
      await reveal(tester, find.text('Altitude correction'));
      expect(find.text(title), findsNothing);
      expect(find.byType(SwitchRow), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  group('stored', () {
    Future<AppSettings> load(Map<String, Object> prefs) async {
      SharedPreferences.setMockInitialValues(prefs);
      final s = AppSettings();
      await s.load();
      return s;
    }

    test('on for an install that never saw the switch, whatever else it has stored', () async {
      expect((await load({})).recordRawGps, isTrue);
      final s = await load({'displayName': 'Max', 'sharingEnabled': false, 'lift.alerts': false});
      expect(s.recordRawGps, isTrue);
      expect([s.displayName, s.sharingEnabled, s.liftAlerts], ['Max', false, false]);
    });

    test('a change is kept, and read by the recorder\'s own copy of the settings', () async {
      final app = await load({});
      // The recording service loads its own, in its own isolate.
      final service = AppSettings();
      await service.load();
      expect(service.recordRawGps, isTrue);
      await app.setRecordRawGps(false);
      await service.reload();
      expect(service.recordRawGps, isFalse);
      await app.setRecordRawGps(true);
      await service.reload();
      expect(service.recordRawGps, isTrue);
      expect((await SharedPreferences.getInstance()).getBool('gnss.recordRaw'), isTrue);
    });
  });
}

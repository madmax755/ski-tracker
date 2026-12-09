// The app's services for the Settings, checklist and onboarding tests: no
// plugins, optional stored settings, and services that record what was asked
// of them.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/account_service.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/services/friends_service.dart';
import 'package:skitracker/services/piste_service.dart';
import 'package:skitracker/services/strava.dart';
import 'package:skitracker/services/tile_cache.dart';
import 'package:skitracker/services/tracking_service.dart';
import 'package:skitracker/ui/theme.dart';

import 'lift_notifier.dart';
import 'app_host.dart';

/// Friends that record what Settings asked for, on top of the real thing.
class SpyFriends extends FriendsService {
  SpyFriends(super.settings, super.tracking);
  final List<String> renames = [];
  final List<bool> sharing = [];
  @override
  Future<void> renameSelf(String name) {
    renames.add(name);
    return super.renameSelf(name);
  }

  @override
  Future<void> setSharing(bool enabled) {
    sharing.add(enabled);
    return super.setSharing(enabled);
  }
}

class TestApp {
  final App app;
  final Directory dir;
  TestApp(this.app, this.dir);

  AppSettings get settings => app.settings;
  SpyFriends get friends => app.friends as SpyFriends;
  FakeLiftNotifier get liftNotifier => app.liftNotifier as FakeLiftNotifier;
}

/// Build the services. [prefs] is what is already stored on the "phone";
/// [db] replaces the never-opened database (pass an open one to have days).
Future<TestApp> makeTestApp(
  WidgetTester tester, {
  Map<String, Object> prefs = const {},
  AppDatabase? db,
  GroupCredentials? group,
  StravaService Function(AppSettings settings)? strava,
  AccountService Function(AppSettings settings, AppDatabase db)? account,
  bool notificationsAllowed = true,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final dir = Directory.systemTemp.createTempSync('ski-settings-test-');
  late App app;
  await tester.runAsync(() async {
    final settings = AppSettings();
    await settings.load();
    if (group != null) await settings.setGroup(group);
    final database = db ?? AppDatabase();
    final tracking = TrackingService(database, settings);
    final friends = SpyFriends(settings, tracking);
    final tiles = TileStore(Directory('${dir.path}/tiles'));
    app = useApp(App.forTesting(settings, database, tracking, friends, tiles, AreaDownloader(tiles), PisteService(dir),
        strava: strava?.call(settings), account: account?.call(settings, database), liftNotifier: FakeLiftNotifier(permitted: notificationsAllowed)));
    await friends.init(dir);
  });
  addTearDown(() {
    app.friends.dispose();
    app.account.dispose();
    dir.deleteSync(recursive: true);
  });
  return TestApp(app, dir);
}

/// A phone of [size] dp with the given text scale.
void usePhoneSize(WidgetTester tester, {Size size = const Size(412, 892), double textScale = 1}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

/// Pump [home] in the app theme; [inScaffold] for tab bodies that expect the
/// shell's Scaffold around them.
Future<void> pumpScreen(WidgetTester tester, Widget home, {bool inScaffold = false}) async {
  await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: inScaffold ? Scaffold(body: home) : home)));
  await settle(tester);
}

/// Let plugin-free async work (status checks, file listings) finish, then
/// finish the animations it set off.
Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
}

/// Scroll the screen's list until [finder] has been built and is on screen.
/// Lists build lazily, so a row far away does not exist until it is scrolled
/// to. Looks further down first ([up]: further up first), then the other way.
Future<void> reveal(WidgetTester tester, Finder finder, {bool up = false}) async {
  final list = find.byType(Scrollable).first;
  for (final step in up ? const [200.0, -200.0] : const [-200.0, 200.0]) {
    for (int i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
      await tester.drag(list, Offset(0, step));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }
  expect(finder, findsWidgets);
  await tester.ensureVisible(finder.first);
  await tester.pump(const Duration(milliseconds: 400));
}

/// Like [settle], for work that reads or writes real files. Each file
/// operation finishes in real time, off the test's fake clock, and the code
/// waiting for it only carries on at the next pump: so many short rounds.
Future<void> settleFiles(WidgetTester tester, {int rounds = 12}) async {
  for (int i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 700));
}

/// Like [settleFiles], but keeps pumping until [done] is true or [timeout] elapses.
/// Use this when waiting for a share sheet or file that is built off the fake clock.
Future<void> settleFilesUntil(
  WidgetTester tester,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final end = DateTime.now().add(timeout);
  while (!done()) {
    if (DateTime.now().isAfter(end)) break;
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 200));
}

/// Answer `getTemporaryDirectory` with [dir] and record what is handed to the
/// share sheet. Returns the list the share calls are added to.
List<MethodCall> mockTempDirAndShare(WidgetTester tester, Directory dir) {
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const share = MethodChannel('dev.fluttercommunity.plus/share');
  final shared = <MethodCall>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(paths, (call) async => call.method == 'getTemporaryDirectory' ? dir.path : null);
  messenger.setMockMethodCallHandler(share, (call) async {
    shared.add(call);
    return 'dev.fluttercommunity.plus/share/unavailable';
  });
  addTearDown(() {
    messenger.setMockMethodCallHandler(paths, null);
    messenger.setMockMethodCallHandler(share, null);
  });
  return shared;
}

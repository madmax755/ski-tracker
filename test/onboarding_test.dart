import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/permissions.dart';
import 'package:skitracker/ui/onboarding/onboarding_gate.dart';
import 'package:skitracker/ui/onboarding/onboarding_screen.dart';
import 'package:skitracker/ui/setup_screen.dart';
import 'package:skitracker/ui/theme.dart';
import 'package:skitracker/ui/widgets.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_phone.dart';
import 'support/settings_app.dart';
import 'support/app_host.dart';

/// Stands in for the app's shell: counts how often its state is created.
class _Shell extends StatefulWidget {
  const _Shell();
  static int created = 0;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  @override
  void initState() {
    super.initState();
    _Shell.created++;
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: Text('THE APP')));
}

void main() {
  final next = find.byKey(const ValueKey('onboarding-next'));
  const titles = [
    'Fall Line',
    'What should friends call you?',
    'What the app needs, and why',
    'Keep recording in your pocket',
  ];

  setUp(() => _Shell.created = 0);
  tearDown(() => Haptics.enabled = true);

  /// A database file as on a phone: empty, or with [sessions] recordings.
  Future<AppDatabase> openDb(WidgetTester tester, {int sessions = 0}) async {
    sqfliteFfiInit();
    final dir = Directory.systemTemp.createTempSync('ski-onboarding-');
    final db = AppDatabase();
    await tester.runAsync(() async {
      await db.open(factory: databaseFactoryFfi, path: p.join(dir.path, 'ski_tracker.db'));
      for (int i = 0; i < sessions; i++) {
        final id = await db.createSession(1000 + i);
        await db.endSession(id, 2000 + i);
      }
    });
    addTearDown(() async {
      await tester.runAsync(db.close);
      dir.deleteSync(recursive: true);
    });
    return db;
  }

  /// Start the app as the phone would, with [prefs] stored and [db] behind it.
  Future<TestApp> launch(WidgetTester tester,
      {Map<String, Object> prefs = const {}, AppDatabase? db, PermissionsFake? phone}) async {
    usePhoneSize(tester);
    final app = await makeTestApp(tester, prefs: prefs, db: db);
    usePhone(phone ?? fakePhone(manufacturer: 'OnePlus', granted: false, notifications: false, battery: false));
    await tester.pumpWidget(inApp(MaterialApp(theme: buildTheme(), home: const OnboardingGate(child: _Shell()))));
    return app;
  }

  Future<bool?> storedFlag() async => (await SharedPreferences.getInstance()).getBool('onboardingSeen');

  group('who sees the introduction', () {
    testWidgets('a brand-new install does', (tester) async {
      await launch(tester, db: await openDb(tester));
      await settleFiles(tester);
      expect(find.byType(OnboardingScreen), findsOneWidget);
      expect(find.text(titles[0]), findsOneWidget);
      expect(find.text('THE APP'), findsNothing);
      expect(_Shell.created, 0, reason: 'the app itself is not built behind the introduction');
      expect(await storedFlag(), isFalse, reason: 'decided: new, and not seen yet');
    });

    testWidgets('someone with stored settings never does, from the first frame on', (tester) async {
      // What the owner's phone has: settings from before the flag existed,
      // and here not even a database that answers.
      await launch(tester, prefs: {'displayName': 'Max', 'setupSeen': true, 'sharingEnabled': true});
      expect(find.text('THE APP'), findsOneWidget, reason: 'no waiting, no spinner');
      expect(find.byType(OnboardingScreen), findsNothing);
      await settleFiles(tester);
      expect(find.byType(OnboardingScreen), findsNothing);
      expect(_Shell.created, 1);
      expect(await storedFlag(), isTrue, reason: 'written down, so it is never asked again');
      // Nothing else was touched.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), {'displayName', 'setupSeen', 'sharingEnabled', 'onboardingSeen'});
      expect(prefs.getString('displayName'), 'Max');
    });

    for (final key in ['displayName', 'group', 'serverUrl', 'geoidOffsetM', 'setupSeen', 'map.style', 'hapticsEnabled']) {
      testWidgets('any stored setting means "not new" ($key)', (tester) async {
        final Object value = switch (key) {
          'geoidOffsetM' => 48.0,
          'setupSeen' || 'hapticsEnabled' => true,
          _ => 'something',
        };
        await launch(tester, prefs: {key: value}, db: await openDb(tester));
        expect(find.text('THE APP'), findsOneWidget);
        await settleFiles(tester);
        expect(find.byType(OnboardingScreen), findsNothing);
        expect(await storedFlag(), isTrue);
      });
    }

    testWidgets('someone with recorded days never does, even with no settings stored', (tester) async {
      await launch(tester, db: await openDb(tester, sessions: 2));
      // Only the database can tell here: until it has, nothing is shown.
      expect(find.byType(OnboardingScreen), findsNothing);
      await settleFiles(tester);
      expect(find.byType(OnboardingScreen), findsNothing);
      expect(find.text('THE APP'), findsOneWidget);
      expect(_Shell.created, 1);
      expect(await storedFlag(), isTrue);
    });

    testWidgets('when the database cannot be read the answer is "not new"', (tester) async {
      await launch(tester); // a database that was never opened
      await settleFiles(tester);
      expect(find.byType(OnboardingScreen), findsNothing);
      expect(find.text('THE APP'), findsOneWidget);
      expect(await storedFlag(), isTrue);
    });

    testWidgets('once seen, never again', (tester) async {
      await launch(tester, prefs: {'onboardingSeen': true}, db: await openDb(tester));
      expect(find.text('THE APP'), findsOneWidget);
      await settleFiles(tester);
      expect(find.byType(OnboardingScreen), findsNothing);
    });

    testWidgets('closed half-way through, it comes back at the next start', (tester) async {
      final db = await openDb(tester);
      await launch(tester, db: db);
      await settleFiles(tester);
      await tester.tap(next);
      await settle(tester);
      await tester.enterText(find.byType(TextField), 'Max');
      await tester.tap(next);
      await settle(tester);
      expect(find.text(titles[2]), findsOneWidget);
      // The app is closed here. What is stored by now:
      final stored = await SharedPreferences.getInstance();
      expect(stored.getBool('onboardingSeen'), isFalse);
      expect(stored.getString('displayName'), 'Max');
      final carried = {for (final k in stored.getKeys()) k: stored.get(k)!};

      await tester.pumpWidget(inApp(const SizedBox()));
      await launch(tester, prefs: carried, db: db);
      await settleFiles(tester);
      expect(find.byType(OnboardingScreen), findsOneWidget, reason: 'a name was stored, but the flag decides');
      expect(_Shell.created, 0);
    });

    test('decided from settings alone whenever possible', () async {
      Future<AppSettings> load(Map<String, Object> prefs) async {
        SharedPreferences.setMockInitialValues(prefs);
        final s = AppSettings();
        await s.load();
        return s;
      }

      expect(OnboardingGate.decideFromSettings(await load({})), isNull, reason: 'only the database can tell');
      expect(OnboardingGate.decideFromSettings(await load({'displayName': 'Max'})), isFalse);
      expect(OnboardingGate.decideFromSettings(await load({'onboardingSeen': true})), isFalse);
      expect(OnboardingGate.decideFromSettings(await load({'onboardingSeen': false})), isTrue);
      expect(OnboardingGate.decideFromSettings(await load({'onboardingSeen': false, 'displayName': 'Max'})), isTrue);
      expect(OnboardingGate.decideFromSettings(await load({'onboardingSeen': true, 'displayName': 'Max'})), isFalse);
    });

    testWidgets('the stored vibration choice is applied as the app starts', (tester) async {
      Haptics.enabled = true;
      await launch(tester, prefs: {'displayName': 'Max', 'hapticsEnabled': false});
      expect(Haptics.enabled, isFalse);
    });
  });

  group('the introduction', () {
    testWidgets('can be skipped from the first page: the app opens and the flag is stored', (tester) async {
      final app = await launch(tester, db: await openDb(tester));
      await settleFiles(tester);
      await tester.tap(find.text('Skip'));
      await settle(tester);
      expect(find.byType(OnboardingScreen), findsNothing);
      expect(find.text('THE APP'), findsOneWidget);
      expect(_Shell.created, 1);
      expect(await storedFlag(), isTrue);
      expect(app.settings.onboardingSeen, isTrue);
      expect(app.friends.renames, isEmpty);
      expect(Permissions.fake!.performed, isEmpty, reason: 'skipping asks the phone for nothing');
    });

    testWidgets('four pages, a name on the way, and it ends in the app', (tester) async {
      final app = await launch(tester, db: await openDb(tester));
      await settleFiles(tester);
      expect(find.text(titles[0]), findsOneWidget);
      expect(find.text('Get started'), findsOneWidget);
      expect(find.byTooltip('Back'), findsNothing);
      await tester.tap(next);
      await settle(tester);

      expect(find.text(titles[1]), findsOneWidget);
      await tester.enterText(find.byType(TextField), '  Max ');
      await tester.tap(next);
      await settle(tester);
      expect(app.friends.renames, ['Max']);
      expect(app.settings.displayName, 'Max');

      // Nothing has been asked of the phone before its page explains why.
      expect(find.text(titles[2]), findsOneWidget);
      expect(Permissions.fake!.performed, isEmpty);
      expect(find.text('Not now'), findsOneWidget);
      await tester.tap(next);
      await settle(tester);

      expect(find.text(titles[3]), findsOneWidget);
      expect(find.text('Skip'), findsNothing, reason: 'the last page has one way out');
      expect(find.text('Finish without it'), findsOneWidget);
      expect(await storedFlag(), isFalse);
      await tester.tap(next);
      await settle(tester);
      expect(find.byType(OnboardingScreen), findsNothing);
      expect(find.text('THE APP'), findsOneWidget);
      expect(_Shell.created, 1);
      expect(await storedFlag(), isTrue);
      expect(app.friends.renames, ['Max'], reason: 'saved once');
    });

    testWidgets('no name is fine', (tester) async {
      final app = await launch(tester, db: await openDb(tester));
      await settleFiles(tester);
      for (int i = 0; i < 4; i++) {
        await tester.tap(next);
        await settle(tester);
      }
      expect(find.text('THE APP'), findsOneWidget);
      expect(app.friends.renames, isEmpty);
      expect(app.settings.displayName, '');
    });

    testWidgets('permissions are asked one at a time, each from its own button', (tester) async {
      final phone = fakePhone(manufacturer: 'OnePlus', granted: false, notifications: false, battery: false);
      phone.onPerform = (action) => phone.status = switch (action) {
            FixAction.requestLocation => withStatus(phone.status, granted: true),
            FixAction.requestNotifications => withStatus(phone.status, notifications: true),
            FixAction.requestBatteryExemption => withStatus(phone.status, battery: true),
            _ => phone.status,
          };
      await launch(tester, db: await openDb(tester), phone: phone);
      await settleFiles(tester);
      await tester.tap(next);
      await settle(tester);
      await tester.tap(next);
      await settle(tester);

      expect(find.text(titles[2]), findsOneWidget);
      await tester.tap(find.widgetWithText(PrimaryButton, 'Allow location'));
      await settle(tester);
      expect(phone.performed, [FixAction.requestLocation]);
      expect(find.text('Not now'), findsOneWidget, reason: 'notifications are still open');
      await tester.ensureVisible(find.text('Allow notifications'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Allow notifications'));
      await settle(tester);
      expect(phone.performed, [FixAction.requestLocation, FixAction.requestNotifications]);
      expect(find.text('Continue'), findsOneWidget, reason: 'nothing left to ask on this page');
      await tester.tap(next);
      await settle(tester);

      expect(find.text(titles[3]), findsOneWidget);
      await tester.tap(find.text('Turn off for Fall Line'));
      await settle(tester);
      expect(phone.performed.last, FixAction.requestBatteryExemption);
      // Two by-hand settings are still open: not called ready.
      expect(find.text('Ready to ski'), findsNothing);
      expect(find.text('Done'), findsOneWidget);
      // The by-hand settings of this make of phone are one tap away.
      await tester.ensureVisible(find.text('Open the checklist'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Open the checklist'));
      await settle(tester);
      expect(find.byType(SetupScreen), findsOneWidget);
      expect(find.text('2 settings to check'), findsOneWidget);
      await tester.pageBack();
      await settle(tester);
      await tester.tap(next);
      await settle(tester);
      expect(find.text('THE APP'), findsOneWidget);
    });

    testWidgets('back goes one page back, and what was allowed elsewhere is seen on return', (tester) async {
      final phone = fakePhone(manufacturer: 'Google', granted: false);
      await launch(tester, db: await openDb(tester), phone: phone);
      await settleFiles(tester);
      await tester.tap(next);
      await settle(tester);
      await tester.tap(next);
      await settle(tester);
      expect(find.text(titles[2]), findsOneWidget);
      expect(find.text('Not now'), findsOneWidget);
      // Allowed in the system's settings, then back to the app.
      phone.status = withStatus(phone.status, granted: true);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(find.text('Continue'), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await settle(tester);
      expect(find.text(titles[1]), findsOneWidget);
      // The phone's own back button does the same, and never leaves half-way.
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.text(titles[0]), findsOneWidget);
      expect(find.byType(OnboardingScreen), findsOneWidget);
    });

    for (final (label, phone) in [
      ('OnePlus, nothing allowed', fakePhone(manufacturer: 'OnePlus', serviceOn: false, granted: false, notifications: false, battery: false)),
      ('Xiaomi, all allowed', fakePhone(manufacturer: 'Xiaomi')),
      ('iPhone', fakePhone(ios: true, granted: false)),
    ]) {
      testWidgets('every page fits a small phone with large text ($label)', (tester) async {
        usePhoneSize(tester, size: const Size(320, 568), textScale: 1.3);
        await makeTestApp(tester);
        usePhone(phone);
        await pumpScreen(tester, OnboardingScreen(onDone: () {}));
        for (int i = 0; i < OnboardingScreen.pageCount; i++) {
          expect(find.text(titles[i]), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'page ${i + 1}');
          final page = find.ancestor(of: find.text(titles[i]), matching: find.byType(SingleChildScrollView));
          for (int k = 0; k < 6; k++) {
            await tester.drag(page, const Offset(0, -300));
            await tester.pump(const Duration(milliseconds: 100));
            expect(tester.takeException(), isNull, reason: 'page ${i + 1}, scrolled');
          }
          if (i < OnboardingScreen.pageCount - 1) {
            await tester.tap(next);
            await settle(tester);
          }
        }
      });
    }
  });
}

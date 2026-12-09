// The account in Settings: hidden when the server has none, the row, signing
// in with a code, days restored with progress, signing out and deleting.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skitracker/core/account/day_file.dart';
import 'package:skitracker/core/account/models.dart';
import 'package:skitracker/core/day_import.dart';
import 'package:skitracker/core/gpx.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/data/database.dart';
import 'package:skitracker/services/account_service.dart';
import 'package:skitracker/ui/settings/about.dart';
import 'package:skitracker/ui/settings/account_row.dart';
import 'package:skitracker/ui/settings/account_screen.dart';
import 'package:skitracker/ui/settings_screen.dart';
import 'package:skitracker/ui/widgets.dart';

import 'support/fake_account_server.dart';
import 'support/fake_phone.dart';
import 'support/settings_app.dart';

const email = 'skier@example.com';

/// The recordings of [n] short ski days in January 2026, by day.
Map<int, List<TrackPoint>> someDays(int n) => {
      for (int d = 5; d < 5 + n; d++)
        20260100 + d: [
          for (int i = 0; i < 30; i++)
            TrackPoint(t: DateTime(2026, 1, d, 10).millisecondsSinceEpoch + i * 1000, lat: 45.3 + i * 1e-4, lon: 6.58, alt: 2500.0 - i, speed: 9),
        ],
    };

/// A database kept in a map: just what the backup reads and writes.
class BackupDb extends AppDatabase {
  final Map<int, List<TrackPoint>> days;
  BackupDb([Map<int, List<TrackPoint>>? days]) : days = {...?days};

  @override
  Future<List<DayRow>> listDays() async => [
        for (final day in days.keys.toList()..sort((a, b) => b.compareTo(a)))
          DayRow(day, days[day]!.length, days[day]!.first.t, days[day]!.last.t, null),
      ];
  @override
  Future<List<SessionTrack>> tracksForDay(int day) async => [if (days[day] case final pts?) SessionTrack(1, pts)];
  @override
  Future<Set<int>> openRecordingDays() async => const {};
  @override
  Future<Set<int>> recentlyDeletedDays() async => const {};
  @override
  Future<ImportWrite> importBackedUpDay(int day, List<List<TrackPoint>> recordings) async {
    days[day] = [for (final r in recordings) ...r];
    return ImportWrite({day: ImportDayStatus.ok}, sessions: recordings.length, points: days[day]!.length);
  }
}

void main() {
  late FakeAccountServer server;
  final today = DateTime.now();
  final at1604 = DateTime(today.year, today.month, today.day, 16, 4);

  setUp(() => server = FakeAccountServer());

  Future<TestApp> open(WidgetTester tester, {BackupDb? db, Size size = const Size(412, 892), double textScale = 1}) async {
    usePhoneSize(tester, size: size, textScale: textScale);
    final app = await makeTestApp(tester,
        prefs: {'serverUrl': FakeAccountServer.base},
        db: db ?? BackupDb(),
        account: (settings, db) => AccountService(settings, db, api: server.api, now: () => at1604));
    usePhone(fakePhone(manufacturer: 'Google'));
    return app;
  }

  /// Another phone of the same skier put [days] on the server before.
  Future<void> seed(WidgetTester tester, Map<int, List<TrackPoint>> days) => tester.runAsync(() async {
        final api = server.api;
        await api.requestCode(serverUrl: FakeAccountServer.base, email: email);
        final c = await api.signIn(serverUrl: FakeAccountServer.base, email: email, code: server.nextCode);
        for (final e in days.entries) {
          await api.putDay(c, e.key, packDayFile(buildGpx([GpxTrack('Recording 1', e.value)])));
        }
        server.log.clear();
        server.mails.clear();
      });

  /// Sign [app] in without the screens, and let the first backup finish.
  Future<void> signIn(WidgetTester tester, TestApp app) => tester.runAsync(() async {
        final account = app.app.account..engine.requestGap = Duration.zero;
        await account.check();
        await account.requestCode(email);
        await account.signIn(email, server.mails.last.$2);
        await account.syncNow();
      });

  Future<void> openAccount(WidgetTester tester) async {
    await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
    await reveal(tester, find.text('Account'));
    await tester.tap(find.text('Account'));
    await settle(tester);
    expect(find.byType(AccountScreen), findsOneWidget);
  }

  testWidgets('a server without accounts: no row, and nothing about accounts anywhere', (tester) async {
    server.accounts = false;
    final app = await open(tester);
    await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
    await reveal(tester, find.text('Export all days'));
    await settle(tester);
    expect(server.log, ['GET /api/account/config']);
    expect(find.text('Account'), findsNothing);
    expect(find.byType(AccountRow, skipOffstage: false), findsNothing);
    expect(find.textContaining('Your days are kept only on this phone. Export them now and then'), findsOneWidget);
    expect(find.textContaining('Sign in'), findsNothing);
    await reveal(tester, find.text('What leaves this phone'));
    await tester.tap(find.text('What leaves this phone'));
    await settle(tester);
    expect(find.text('No account, no adverts, no analytics. Recorded days stay on this phone until you export them.'), findsOneWidget);
    expect(find.text('Account and backup', skipOffstage: false), findsNothing);
    expect(dataFlows(app.settings, accounts: false).map((f) => f.purpose), isNot(contains('Account and backup')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('offered and signed out: the row says what it is for, and the data sheet what it would send', (tester) async {
    final app = await open(tester);
    await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
    await reveal(tester, find.text('Account'));
    final row = find.widgetWithText(ListRow, 'Account');
    expect(find.descendant(of: row, matching: find.text('Back up your days')), findsOneWidget);
    // First in YOUR DATA, above the export.
    await reveal(tester, find.text('Export all days'));
    expect(tester.getTopLeft(find.text('Account')).dy, lessThan(tester.getTopLeft(find.text('Export all days')).dy));
    expect(find.textContaining('Sign in to an account to back them up, or export them'), findsOneWidget);

    await reveal(tester, find.text('What leaves this phone'));
    await tester.tap(find.text('What leaves this phone'));
    await settle(tester);
    expect(find.textContaining('unless you export them, or sign in to an account to back them up'), findsOneWidget);
    final flow = dataFlows(app.settings).singleWhere((f) => f.purpose == 'Account and backup');
    expect(flow.hosts, ['ski.example.org']);
    expect(flow.tells, contains('Only if you sign in'));
    expect(flow.tells, contains('email address'));
    expect(flow.tells, contains('full track of every recorded day'));
    expect(flow.tells, contains('Heart rate is not part of it'));
    expect(flow.off, 'You are not signed in: nothing is sent.');
    // Nothing was sent by looking.
    expect(server.log, ['GET /api/account/config']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('signing in: an address, the code, what can go wrong, then the days come back', (tester) async {
    await seed(tester, someDays(14));
    final db = BackupDb();
    final app = await open(tester, db: db);
    await openAccount(tester);
    expect(find.text('Back up your days'), findsOneWidget);
    expect(find.textContaining('Signing in sends your email address to ski.example.org'), findsOneWidget);
    expect(find.textContaining('the days already on this phone included'), findsOneWidget);

    // Not an address yet: nothing to send.
    await tester.enterText(find.byType(TextField), 'skier@');
    await tester.pump();
    await tester.tap(find.text('Send me a code'));
    await settle(tester);
    expect(server.mails, isEmpty);

    // No signal.
    await tester.enterText(find.byType(TextField), ' $email ');
    await tester.pump();
    server.offline = true;
    await tester.tap(find.text('Send me a code'));
    await settle(tester);
    expect(find.text('No connection. Try again when you have signal.'), findsOneWidget);
    server.offline = false;
    // Asked too often.
    server.rateLimited = true;
    await tester.tap(find.text('Send me a code'));
    await settle(tester);
    expect(find.text('Too many tries. Wait a few minutes and try again.'), findsOneWidget);
    server.rateLimited = false;
    // The mail could not go out.
    server.mailFails = true;
    await tester.tap(find.text('Send me a code'));
    await settle(tester);
    expect(find.text('The email could not be sent. Try again in a moment.'), findsOneWidget);
    server.mailFails = false;

    await tester.tap(find.text('Send me a code'));
    await settle(tester);
    expect(server.mails.single.$1, email, reason: 'the address goes without the spaces typed around it');
    expect(find.text('A 6-digit code is on its way to $email. Type or paste it here.'), findsOneWidget);
    final code = tester.widget<TextField>(find.byType(TextField));
    expect(code.keyboardType, TextInputType.number);
    expect(code.autofillHints, contains(AutofillHints.oneTimeCode));

    // The wrong code, or one that has run out.
    await tester.enterText(find.byType(TextField), '111111');
    await settle(tester);
    expect(find.text('That code is wrong or has expired. Check it, or ask for a new one.'), findsOneWidget);
    expect(app.settings.account, isNull);
    // A new one, pasted as the email shows it: with a space in the middle.
    server.nextCode = '905613';
    await tester.tap(find.text('Send a new code'));
    await settle(tester);
    expect(server.mails.length, 2);
    await tester.enterText(find.byType(TextField), '905 613');

    // Signed in without another tap, and the days start coming back.
    bool sawProgress = false;
    for (int i = 0; i < 40 && app.app.account.busy || i < 2; i++) {
      await tester.pump(const Duration(milliseconds: 250));
      if (find.text('Restoring 14 days…').evaluate().isNotEmpty) {
        sawProgress = true;
        expect(find.byType(ProgressBar), findsOneWidget);
        expect(find.textContaining(' of 14'), findsOneWidget);
      }
    }
    await settle(tester);
    expect(sawProgress, isTrue, reason: 'the restore is shown while it runs');
    expect(app.settings.account!.email, email);
    expect(find.text('SIGNED IN AS'), findsOneWidget);
    expect(find.text(email), findsOneWidget);
    expect(find.text('14 of 14 days backed up'), findsOneWidget);
    expect(find.text('Last backed up today 16:04'), findsOneWidget);
    expect(db.days.keys, unorderedEquals(someDays(14).keys));
    expect(db.days[20260105]!.length, 30);
    expect(app.app.historyChanged.value, 1, reason: 'History reads its list again');
    expect(server.log.where((r) => r.startsWith('PUT')), isEmpty);

    // Back in Settings the row says the same.
    await tester.pageBack();
    await settle(tester);
    expect(find.text('$email\n14 of 14 days backed up · today 16:04'), findsOneWidget);
    expect(find.textContaining('Your days are on this phone and, backed up, on the app\'s server'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('signed in: the row, backing up by hand, signing out', (tester) async {
    final db = BackupDb(someDays(12));
    final app = await open(tester, db: db);
    await signIn(tester, app);
    expect(server.onlyDays.length, 12);
    await openAccount(tester);
    expect(find.text('12 of 12 days backed up'), findsOneWidget);
    expect(find.textContaining('Each finished day goes to ski.example.org'), findsOneWidget);

    // A new day, and no signal: said quietly, and nothing is lost.
    db.days.addAll({20260201: someDays(1).values.single});
    server.offline = true;
    app.app.account.engine.requestGap = Duration.zero;
    await tester.tap(find.text('Back up now'));
    await settle(tester);
    expect(find.text('No connection. The backup carries on by itself.'), findsOneWidget);
    expect(find.text('12 of 13 days backed up'), findsOneWidget);
    server.offline = false;
    await tester.tap(find.text('Back up now'));
    await settle(tester);
    expect(find.text('13 of 13 days backed up'), findsOneWidget);
    expect(find.textContaining('No connection'), findsNothing);
    expect(server.onlyDays.length, 13);

    // While a recording runs, the day's data sheet names the account.
    final flow = dataFlows(app.settings).singleWhere((f) => f.purpose == 'Account and backup');
    expect(flow.off, contains('Sign out under Account in Settings'));

    await tester.ensureVisible(find.text('Sign out'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Sign out'));
    await settle(tester);
    expect(find.text('Sign out?'), findsOneWidget);
    expect(find.textContaining('Your days stay on this phone, and the copies on the server stay too'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(app.settings.account, isNotNull);
    await tester.tap(find.text('Sign out'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
    await settle(tester);
    expect(app.settings.account, isNull);
    expect(find.text('Signed out. Your days are still on this phone.'), findsOneWidget);
    expect(find.text('Send me a code'), findsOneWidget, reason: 'back to the way in');
    expect(server.sessions, isEmpty);
    expect(server.onlyDays.length, 13);
    expect(db.days.length, 13);
    expect(tester.takeException(), isNull);
  });

  testWidgets('delete account: asks first, says what goes and what stays, and does it', (tester) async {
    final db = BackupDb(someDays(3));
    final app = await open(tester, db: db);
    await signIn(tester, app);
    await openAccount(tester);
    expect(find.text('Deletes the account and the copies on the server. The days on this phone stay.', skipOffstage: false), findsOneWidget);
    await tester.ensureVisible(find.text('Delete account'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Delete account'));
    await settle(tester);
    expect(find.text('Delete account?'), findsOneWidget);
    expect(
        find.text('The account and every day backed up on the server are deleted for good. The days on this phone stay.'),
        findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(server.days, isNotEmpty);

    // Without signal nothing is deleted, and the phone stays signed in.
    server.offline = true;
    await tester.tap(find.text('Delete account'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
    await settle(tester);
    expect(find.text('The account was not deleted. No connection. Try again when you have signal.'), findsOneWidget);
    expect(app.settings.account, isNotNull);
    server.offline = false;

    await tester.tap(find.text('Delete account'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
    await settle(tester);
    expect(app.settings.account, isNull);
    expect(server.days, isEmpty);
    expect(server.ids, isEmpty);
    expect(db.days.length, 3);
    expect(find.text('Account deleted. Your days are still on this phone.'), findsOneWidget);
    expect(find.text('Back up your days'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('signed out elsewhere: said on the row and on the screen, days untouched', (tester) async {
    final db = BackupDb(someDays(2));
    final app = await open(tester, db: db);
    await signIn(tester, app);
    server.sessions.clear();
    await tester.runAsync(app.app.account.syncNow);
    await pumpScreen(tester, const SettingsScreen(), inScaffold: true);
    await reveal(tester, find.text('Account'));
    expect(find.textContaining('You have been signed out'), findsOneWidget);
    await tester.tap(find.text('Account'));
    await settle(tester);
    expect(find.text('You have been signed out: the sign-in ended or the account was deleted. Your days are still on this phone.'),
        findsOneWidget);
    expect(find.text('Send me a code'), findsOneWidget);
    expect(db.days.length, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('recording: the backup waits and says so', (tester) async {
    final db = BackupDb(someDays(2));
    usePhoneSize(tester);
    bool recording = false;
    final app = await makeTestApp(tester,
        prefs: {'serverUrl': FakeAccountServer.base},
        db: db,
        account: (settings, db) => AccountService(settings, db, api: server.api, isRecording: () => recording, now: () => at1604));
    usePhone(fakePhone(manufacturer: 'Google'));
    await signIn(tester, app);
    recording = true;
    server.log.clear();
    await openAccount(tester);
    await tester.tap(find.text('Back up now'));
    await settle(tester);
    expect(find.text('Backs up when the recording is stopped'), findsOneWidget);
    expect(server.log, isEmpty);
    await tester.pageBack();
    await settle(tester);
    expect(find.text('$email\nBacks up when the recording is stopped'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('fits a small phone, text scale $scale', (tester) async {
      await seed(tester, someDays(2));
      final app = await open(tester, size: const Size(320, 568), textScale: scale);
      await openAccount(tester);
      expect(tester.takeException(), isNull);
      for (int i = 0; i < 4; i++) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull, reason: 'signed out, after scroll $i');
      }
      await reveal(tester, find.byType(TextField), up: true);
      await tester.enterText(find.byType(TextField), email);
      await tester.pump();
      await reveal(tester, find.text('Send me a code'));
      await tester.tap(find.text('Send me a code'));
      await settle(tester);
      expect(find.text('Send a new code'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'the code step');
      await reveal(tester, find.byType(TextField), up: true);
      await tester.enterText(find.byType(TextField), server.nextCode);
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: 'restoring, frame $i');
      }
      await settle(tester);
      expect(app.settings.account, isNotNull);
      for (int i = 0; i < 4; i++) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull, reason: 'signed in, after scroll $i');
      }
      expect(find.text('Delete account'), findsOneWidget);
      await tester.pageBack();
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'the row');
    });
  }

  test('the state models read what they wrote', () {
    const c = AccountCredentials(serverUrl: 'https://ski.example.org', accountId: 'acc-1', email: email, token: 't');
    expect(AccountCredentials.fromJson(c.toJson())!.email, email);
    expect(AccountConfig.fromJson(const {}).codeLength, 6);
    expect(isDayKey(20261209), isTrue);
    expect(isDayKey(20261309), isFalse);
    expect(isDayKey(2026129), isFalse);
  });
}

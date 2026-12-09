import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/account/api.dart';
import '../core/account/day_file.dart';
import '../core/account/models.dart';
import '../core/account/sync.dart';
import '../core/day_import.dart';
import '../core/track_point.dart';
import '../data/database.dart';
import '../data/settings.dart';
import 'export.dart';

/// What the backup is doing right now.
enum AccountActivity { idle, checking, backingUp, restoring }

/// Why a request about the account did not work, in words for the skier.
String accountProblemText(Object e) {
  if (e is! ApiException) return 'That did not work. Please try again.';
  return switch (e.code) {
    'bad_email' => 'That does not look like an email address.',
    'bad_code' => 'That code is wrong or has expired. Check it, or ask for a new one.',
    'rate_limited' => 'Too many tries. Wait a few minutes and try again.',
    'mail_failed' => 'The email could not be sent. Try again in a moment.',
    _ => e.status == null
        ? 'No connection. Try again when you have signal.'
        : 'The server could not do that (${e.status}). Try again in a moment.',
  };
}

Uint8List _pack((int day, List<SessionTrack> tracks) job) => packDayFile(dayGpx(job.$1, job.$2));

/// Null for what is not a day file (an exception may not cross isolates as
/// itself).
List<List<TrackPoint>>? _unpack(Uint8List bytes) {
  try {
    return unpackDayFile(bytes);
  } on FormatException {
    return null;
  }
}

/// The optional account: signing in with a code sent by email, and from then
/// on a copy of every finished day on the app's server, brought back on a
/// new phone.
///
/// Nothing here is needed to record, and nothing here can hold a recording
/// up: it runs in the UI's isolate only and never talks to the recorder. A
/// run reads whole days from the database and, restoring, writes them; the
/// recorder writes every fix to the same database (from its own isolate on
/// Android), so no run is made while a recording is running. It waits for
/// STOP, and one that is under way when START is pressed ends after the day
/// it is on.
///
/// Whether there are accounts at all is the server's choice, as with Strava:
/// a server without them answers 404 to the first question, and then
/// [available] stays false and the app shows nothing of this.
class AccountService extends ChangeNotifier implements SyncPhone {
  final AppSettings settings;
  final AppDatabase db;
  final AccountApi api;

  /// True while a recording is running.
  final bool Function() isRecording;
  final DateTime Function() _now;

  /// False: never asks the server, and stays unavailable unless an account is
  /// stored (widget tests).
  final bool online;

  /// What this phone is called in the account's sessions ("Android").
  final String? device;

  /// Build and unpack day files on a helper isolate, so megabytes of GPX do
  /// not freeze the screen. Off in tests, which run on one isolate; the app
  /// switches it on.
  bool packInBackground = false;

  /// Called after days were brought back from the server: History and Track
  /// read what is stored again.
  void Function()? onRestored;

  /// Runs nobody asked for (the app came to the front) are this far apart.
  static const Duration autoInterval = Duration(minutes: 5);

  /// How long after a day was deleted, restored or imported the server is
  /// told: long enough for an Undo to come first.
  Duration changeDelay = const Duration(seconds: 3);

  AccountService(
    this.settings,
    this.db, {
    AccountApi? api,
    bool Function()? isRecording,
    DateTime Function()? now,
    this.online = true,
    this.device,
  })  : api = api ?? HttpAccountApi(userAgent: 'SkiTracker/1.0 (com.maxkendall.skitracker)'),
        isRecording = isRecording ?? (() => false),
        _now = now ?? DateTime.now;

  late final AccountSyncEngine engine =
      AccountSyncEngine(api: api, phone: this, load: _state, save: _saveState, now: _now);

  AccountCredentials? get account => settings.account;
  bool get signedIn => account != null;

  // ---- whether the server has accounts ----

  bool? _offered;
  String? _checkedServer;
  bool _unreached = false;
  AccountConfig _config = const AccountConfig();

  /// Whether to show anything of accounts: signed in, or the server set in
  /// Settings is known to offer them.
  bool get available => signedIn || (_offered == true && _checkedServer == settings.serverUrl);

  /// Digits of the emailed code.
  int get codeLength => _config.codeLength;

  /// Ask the server whether it has accounts (once per server address, again
  /// after it could not be reached).
  Future<void> check() async {
    final server = settings.serverUrl;
    if (!online || (!_unreached && _checkedServer == server && _offered != null)) return;
    _checkedServer = server;
    _offered = null;
    try {
      final config = await api.config(server);
      _offered = config != null && config.signIn == 'email-code';
      if (config != null) _config = config;
      _unreached = false;
    } catch (_) {
      _offered = false;
      _unreached = true;
    }
    if (settings.serverUrl == server) notifyListeners();
  }

  // ---- state for the screens ----

  AccountActivity activity = AccountActivity.idle;

  /// Days done and to do in what [activity] says.
  int stepDone = 0;
  int stepTotal = 0;

  /// Why the last run left something undone, quietly: no signal on the
  /// mountain is not an error. Null when all is well.
  String? problem;

  /// Something the skier has to be told once: the sign-in ended.
  String? notice;

  /// A run is waiting for the recording to be stopped.
  bool waitingForRecording = false;

  /// Days stored on this phone, and how many of them the server has as they
  /// are now. Null until counted.
  int? daysStored;
  int? daysBackedUp;

  /// The days the server held at the last answer of this session.
  Set<int>? _remoteDays;

  /// When a run last ended with everything backed up.
  DateTime? get lastBackupAt {
    final at = _state().lastBackupAt;
    return !signedIn || at == null ? null : DateTime.fromMillisecondsSinceEpoch(at);
  }

  bool get busy => activity != AccountActivity.idle;

  AccountSyncState _state() {
    final a = account, s = settings.accountSync;
    return a != null && s.accountId == a.accountId ? s : AccountSyncState(accountId: a?.accountId ?? '');
  }

  /// A run that outlived its sign-in writes nothing.
  Future<void> _saveState(AccountSyncState state) async {
    if (account?.accountId == state.accountId) await settings.setAccountSync(state);
  }

  /// Count the stored days and the backed-up ones again (no network).
  Future<void> refreshCounts() async {
    if (!signedIn) {
      daysStored = daysBackedUp = null;
      return;
    }
    try {
      final local = (await localDays()).days;
      final uploaded = _state().uploaded;
      final remote = _remoteDays;
      daysStored = local.length;
      daysBackedUp = local.entries
          .where((e) => uploaded[e.key] == e.value && (remote == null || remote.contains(e.key)))
          .length;
    } catch (_) {
      // A database that cannot be read has nothing to count.
    }
    notifyListeners();
  }

  // ---- signing in and out ----

  /// Have a code sent to [email]. Throws an [ApiException] to show (see
  /// [accountProblemText]).
  Future<void> requestCode(String email) => api.requestCode(serverUrl: settings.serverUrl, email: email.trim());

  /// Sign in with the emailed [code], then back up and restore straight
  /// away. Throws an [ApiException] when the code is not accepted.
  Future<void> signIn(String email, String code) async {
    final c = await api.signIn(serverUrl: settings.serverUrl, email: email.trim(), code: code.trim(), device: device);
    notice = null;
    problem = null;
    _remoteDays = null;
    await settings.setAccountSync(AccountSyncState(accountId: c.accountId));
    await settings.setAccount(c);
    notifyListeners();
    unawaited(syncNow());
  }

  Future<void> _forget({String? notice}) async {
    _retry?.cancel();
    _soon?.cancel();
    await settings.setAccount(null);
    await settings.setAccountSync(const AccountSyncState());
    this.notice = notice;
    problem = null;
    waitingForRecording = false;
    daysStored = daysBackedUp = null;
    _remoteDays = null;
    engine
      ..consecutiveFailures = 0
      ..nextAttemptAt = null;
    notifyListeners();
  }

  /// Sign this phone out. The days stay here, and the server keeps its
  /// copies. The phone always forgets the account, reachable server or not.
  Future<void> signOut() async {
    final c = account;
    if (c == null) return;
    final pending = _state().deletes;
    await _forget();
    try {
      // What was deleted here and not yet there: last chance to say so.
      for (final day in pending) {
        await api.deleteDay(c, day);
      }
      await api.signOut(c);
    } catch (_) {
      // Offline: the session is left to run out on the server.
    }
  }

  /// Delete the account and every day the server holds for it. The days on
  /// this phone stay. Throws an [ApiException] when the server could not be
  /// told: then nothing was deleted and the phone stays signed in.
  Future<void> deleteAccount() async {
    final c = account;
    if (c == null) return;
    try {
      await api.deleteAccount(c);
    } on ApiException catch (e) {
      // Already gone is what was asked for.
      if (!e.isSignedOut) rethrow;
    }
    await _forget();
  }

  // ---- when a run happens ----

  DateTime? _lastAttemptAt;
  Timer? _retry;
  Timer? _soon;
  Future<void>? _syncing;

  /// The app has started: see whether there are accounts, and back up.
  Future<void> start() async {
    await check();
    await refreshCounts();
    await _auto();
  }

  /// The app came to the front.
  Future<void> appResumed() async {
    await check();
    await _auto();
  }

  Future<void> _auto() async {
    final last = _lastAttemptAt;
    if (last != null && _now().difference(last) < autoInterval) return;
    await _sync(asked: false);
  }

  /// A recording has just been stopped: the day is finished, send it.
  Future<void> recordingStopped() => _sync(asked: true);

  /// Days were deleted, restored or imported on this phone. Written down at
  /// once (a deletion must be remembered even if it is deleted for good the
  /// next moment), and told to the server shortly.
  Future<void> daysChanged() async {
    if (!signedIn || !online) return;
    await noteDeletions();
    _soon?.cancel();
    _soon = Timer(changeDelay, () => unawaited(_sync(asked: true)));
  }

  /// Remember which backed-up days were deleted here, while the recently
  /// deleted tables still say so. No network. Call before those tables are
  /// emptied.
  Future<void> noteDeletions() async {
    if (!signedIn) return;
    try {
      final local = await localDays();
      await _saveState(settleLocal(_state(), local));
    } catch (_) {
      // Noted at the next run instead.
    }
  }

  /// Back up and restore now, by hand.
  Future<void> syncNow() => _sync(asked: true);

  /// [asked]: by a tap or by something that happened, so not held back by
  /// the pause after a failure.
  Future<void> _sync({required bool asked}) {
    return _syncing ??= _syncOnce(asked: asked).whenComplete(() => _syncing = null);
  }

  Future<void> _syncOnce({required bool asked}) async {
    final c = account;
    if (c == null || !online) return;
    if (isRecording()) {
      if (!waitingForRecording) {
        waitingForRecording = true;
        notifyListeners();
      }
      return;
    }
    if (!asked && !engine.isDue) return;
    _retry?.cancel();
    _lastAttemptAt = _now();
    waitingForRecording = false;
    activity = AccountActivity.checking;
    stepDone = stepTotal = 0;
    notifyListeners();
    final result = await engine.run(
      c,
      pause: () => isRecording() || account?.token != c.token,
      onStep: (step, done, total) {
        activity = switch (step) {
          SyncStep.restoring => AccountActivity.restoring,
          SyncStep.uploading => AccountActivity.backingUp,
          _ => AccountActivity.checking,
        };
        stepDone = done;
        stepTotal = total;
        notifyListeners();
      },
    );
    activity = AccountActivity.idle;
    stepDone = stepTotal = 0;
    if (result.restored > 0) onRestored?.call();
    if (account?.token != c.token) {
      // Signed out while it ran: nothing of it is of interest any more.
      notifyListeners();
      return;
    }
    if (result.remoteDays != null) _remoteDays = result.remoteDays;
    switch (result.end) {
      case SyncEnd.signedOut:
        await _forget(
            notice: 'You have been signed out: the sign-in ended or the account was deleted. '
                'Your days are still on this phone.');
        return;
      case SyncEnd.failed:
        final error = result.error;
        problem = error == null
            ? 'The days on this phone could not be read. The backup tries again by itself.'
            : error.status == null
                ? 'No connection. The backup carries on by itself.'
                : error.status == 429
                    ? 'The server is busy. The backup carries on by itself.'
                    : 'The server had a problem (${error.status}). The backup carries on by itself.';
        final at = engine.nextAttemptAt;
        if (at != null) {
          final wait = at.difference(_now());
          _retry = Timer(wait.isNegative ? Duration.zero : wait, () => unawaited(_sync(asked: false)));
        }
      case SyncEnd.paused:
        waitingForRecording = isRecording();
      case SyncEnd.done:
        problem = _leftOver(result);
    }
    await refreshCounts();
  }

  static String _days(int n) => n == 1 ? '1 day' : '$n days';

  /// What a finished run could not back up, or null.
  static String? _leftOver(SyncResult r) {
    final parts = <String>[
      if (r.tooLarge.isNotEmpty) '${_days(r.tooLarge.length)} too large to back up.',
      if (r.noRoom.isNotEmpty)
        'The account is full${r.maxDays > 0 ? ' (${r.maxDays} days)' : ''}: ${_days(r.noRoom.length)} not backed up.',
      if (r.refused.isNotEmpty) '${_days(r.refused.length)} could not be backed up or restored.',
    ];
    return parts.isEmpty ? null : parts.join(' ');
  }

  // ---- the phone's side of a run ----

  @override
  Future<LocalDays> localDays() async => LocalDays(
        days: {
          for (final d in await db.listDays())
            d.day: dayFingerprint(points: d.pointCount, firstTime: d.firstTime, lastTime: d.lastTime),
        },
        open: await db.openRecordingDays(),
        recentlyDeleted: await db.recentlyDeletedDays(),
      );

  @override
  Future<DayFile?> packDay(int day) async {
    final tracks = await db.tracksForDay(day);
    final print = fingerprintOf([for (final t in tracks) t.points]);
    if (print == null) return null;
    final gz = packInBackground ? await compute(_pack, (day, tracks)) : _pack((day, tracks));
    return DayFile(gz, print);
  }

  @override
  Future<RestoreOutcome> restoreDay(int day, Uint8List gzip) async {
    final recordings = packInBackground ? await compute(_unpack, gzip) : _unpack(gzip);
    final print = recordings == null ? null : fingerprintOf(recordings);
    if (recordings == null || print == null || recordings.any((r) => r.any((p) => !fixBelongsToDay(day, p.t)))) {
      return const RestoreOutcome.unreadable();
    }
    // The one write of a run, and never next to the recorder's.
    if (isRecording()) return const RestoreOutcome.later();
    final write = await db.importBackedUpDay(day, recordings);
    return write.days[day] == ImportDayStatus.ok ? RestoreOutcome.stored(print) : const RestoreOutcome.later();
  }

  @override
  void dispose() {
    _retry?.cancel();
    _soon?.cancel();
    super.dispose();
  }
}

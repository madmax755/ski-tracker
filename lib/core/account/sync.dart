import 'dart:async';
import 'dart:typed_data';

import 'api.dart';
import 'models.dart';

/// What the phone has stored, as far as the backup needs to know.
class LocalDays {
  /// Every day with points, and its [dayFingerprint].
  final Map<int, String> days;

  /// Days a recording is still open on: not finished, so not backed up yet.
  final Set<int> open;

  /// Days something of which is in the recently deleted tables.
  final Set<int> recentlyDeleted;

  const LocalDays({this.days = const {}, this.open = const {}, this.recentlyDeleted = const {}});
}

/// What one run has to do. Days are newest first: the day just skied is the
/// one most worth having safe.
class SyncPlan {
  final List<int> upload;
  final List<int> download;

  /// Days to delete on the server.
  final List<int> delete;

  /// Deletions the server has already forgotten: nothing left to ask for.
  final List<int> forget;

  /// Days stored here that are over the server's size limit.
  final List<int> tooLarge;

  /// Days stored here that the account has no room for.
  final List<int> noRoom;

  const SyncPlan({
    this.upload = const [],
    this.download = const [],
    this.delete = const [],
    this.forget = const [],
    this.tooLarge = const [],
    this.noRoom = const [],
  });

  bool get isEmpty => upload.isEmpty && download.isEmpty && delete.isEmpty;
}

List<int> _newestFirst(Iterable<int> days) => days.toList()..sort((a, b) => b.compareTo(a));

/// Bring what is remembered in line with what is stored now. Needs no
/// network, so a deletion is written down even on the mountain.
///
/// A day this phone uploaded and no longer has was deleted here if the
/// recently deleted tables say so: its copy on the server is to be deleted
/// too ([AccountSyncState.deletes]; it stays there until that is done, even
/// after the day is deleted for good). Without such a trace nothing says the
/// user deleted it (a phone set up from a backup of its settings alone looks
/// like this), so the server's copy is left alone and the day is merely
/// forgotten: it is then restored like any other day the server has.
AccountSyncState settleLocal(AccountSyncState state, LocalDays local) {
  final uploaded = <int, String>{};
  final deletes = {...state.deletes};
  for (final e in state.uploaded.entries) {
    if (local.days.containsKey(e.key)) {
      uploaded[e.key] = e.value;
    } else if (local.recentlyDeleted.contains(e.key)) {
      deletes.add(e.key);
    }
  }
  // Restored from recently deleted: it is to stay, and goes up again.
  deletes.removeWhere(local.days.containsKey);
  final tooLarge = {
    for (final e in state.tooLarge.entries)
      if (local.days[e.key] == e.value) e.key: e.value,
  };
  return state.copyWith(uploaded: uploaded, deletes: deletes, tooLarge: tooLarge);
}

/// Decide what to send, fetch and delete. [state] has been through
/// [settleLocal] with the same [local].
///
///  * Up: a day stored here, with no recording still open on it, whose
///    fingerprint is not the one this phone last uploaded. What the server
///    holds plays no part, so two phones with the same day never take turns
///    overwriting each other.
///  * Down: a day the server lists that this phone has no points for at all,
///    unless it is in recently deleted here. What is stored here is never
///    replaced.
///  * Delete: a day deleted here after this phone had uploaded it.
SyncPlan planSync(AccountSyncState state, LocalDays local, AccountSnapshot remote) {
  final delete = <int>[], forget = <int>[];
  for (final day in state.deletes) {
    (remote.days.containsKey(day) ? delete : forget).add(day);
  }

  final upload = <int>[], tooLarge = <int>[], noRoom = <int>[];
  // New days fit while the account has room; a day the server already holds
  // is replaced, which takes none.
  int room = remote.maxDays <= 0 ? -1 : remote.maxDays - remote.days.length + delete.length;
  for (final day in _newestFirst(local.days.keys)) {
    final print = local.days[day]!;
    if (local.open.contains(day) || state.uploaded[day] == print) continue;
    if (state.tooLarge[day] == print && state.tooLargeCap == remote.maxDayBytes) {
      tooLarge.add(day);
    } else if (remote.days.containsKey(day) || room < 0) {
      upload.add(day);
    } else if (room > 0) {
      upload.add(day);
      room--;
    } else {
      noRoom.add(day);
    }
  }

  final download = <int>[
    for (final day in _newestFirst(remote.days.keys))
      if (!local.days.containsKey(day) &&
          !local.open.contains(day) &&
          !local.recentlyDeleted.contains(day) &&
          !state.deletes.contains(day) &&
          !(remote.days[day]!.sha256.isNotEmpty && state.unreadable[day] == remote.days[day]!.sha256))
        day,
  ];
  return SyncPlan(
    upload: upload,
    download: download,
    delete: _newestFirst(delete),
    forget: forget,
    tooLarge: tooLarge,
    noRoom: noRoom,
  );
}

/// A day packed for the server, with the fingerprint of exactly what is in it.
class DayFile {
  final Uint8List gzip;
  final String fingerprint;
  const DayFile(this.gzip, this.fingerprint);
}

/// What became of a downloaded day.
class RestoreOutcome {
  /// The fingerprint it is stored with now; null when nothing was stored.
  final String? fingerprint;

  /// Not stored, and not for good: something was in the way (a recording).
  final bool later;

  const RestoreOutcome.stored(String this.fingerprint) : later = false;

  /// The file holds nothing this phone can store.
  const RestoreOutcome.unreadable()
      : fingerprint = null,
        later = false;
  const RestoreOutcome.later()
      : fingerprint = null,
        later = true;
}

/// The phone's side of a run: its database and the day files.
abstract class SyncPhone {
  Future<LocalDays> localDays();

  /// [day] as the file to upload; null when it has no points (any more).
  Future<DayFile?> packDay(int day);

  /// Store a downloaded [day]. Only ever adds: a day that has points is left
  /// as it is.
  Future<RestoreOutcome> restoreDay(int day, Uint8List gzip);
}

enum SyncStep { checking, deleting, uploading, restoring }

/// How a run ended.
enum SyncEnd {
  /// Everything that could be done was done.
  done,

  /// Stopped to keep out of the way (a recording began, the account changed);
  /// the next run carries on.
  paused,

  /// The server could not be reached or had trouble: tried again later.
  failed,

  /// The session is gone (signed out elsewhere, account deleted).
  signedOut,
}

class SyncResult {
  final SyncEnd end;
  final int uploaded;
  final int restored;
  final int deleted;

  /// Days left on this phone only, and why.
  final List<int> tooLarge;
  final List<int> noRoom;

  /// Days a request was refused for with an answer that will not change.
  final List<int> refused;

  /// The days the server holds after this run; null when it was never asked.
  final Set<int>? remoteDays;
  final int maxDays;
  final ApiException? error;

  const SyncResult(
    this.end, {
    this.uploaded = 0,
    this.restored = 0,
    this.deleted = 0,
    this.tooLarge = const [],
    this.noRoom = const [],
    this.refused = const [],
    this.remoteDays,
    this.maxDays = 0,
    this.error,
  });
}

/// Backs days up to the account and brings back the ones this phone lacks.
///
/// Pure Dart: no timers, no plugins. The app calls [run] when it sees fit
/// (after a recording, when it comes to the front, by hand) and asks [isDue]
/// first for the runs nobody asked for.
///
/// A run is a list of small steps, each written down as soon as it is done
/// ([save]), so one that is cut off (no signal half-way up a mountain is the
/// usual case) loses nothing and the next carries on where it stopped. A
/// failure starts a backoff: 1 minute, doubling to an hour.
class AccountSyncEngine {
  final AccountApi api;
  final SyncPhone phone;

  /// The state as last saved, and where to save it.
  final AccountSyncState Function() load;
  final Future<void> Function(AccountSyncState state) save;
  final DateTime Function() _now;
  final Duration backoffBase;
  final Duration backoffMax;

  /// The pause between two day files, so that a first backup of a whole
  /// season stays far below what the server allows a phone per second.
  Duration requestGap;

  AccountSyncEngine({
    required this.api,
    required this.phone,
    required this.load,
    required this.save,
    DateTime Function()? now,
    this.backoffBase = const Duration(minutes: 1),
    this.backoffMax = const Duration(hours: 1),
    this.requestGap = const Duration(milliseconds: 400),
  }) : _now = now ?? DateTime.now;

  int consecutiveFailures = 0;

  /// Not before this, for runs nobody asked for.
  DateTime? nextAttemptAt;
  Future<SyncResult>? _running;

  bool get isRunning => _running != null;

  /// False while a failure's backoff lasts.
  bool get isDue => nextAttemptAt == null || !_now().isBefore(nextAttemptAt!);

  /// Do what there is to do. One run at a time: called while one is under
  /// way, this answers with that one.
  ///
  /// [pause] is asked before every step; true stops the run there.
  Future<SyncResult> run(
    AccountCredentials c, {
    bool Function()? pause,
    void Function(SyncStep step, int done, int total)? onStep,
  }) {
    return _running ??= _run(c, pause ?? () => false, onStep ?? (_, _, _) {}).whenComplete(() => _running = null);
  }

  void _failed() {
    consecutiveFailures++;
    final wait = backoffBase * (1 << (consecutiveFailures - 1).clamp(0, 16));
    nextAttemptAt = _now().add(wait > backoffMax ? backoffMax : wait);
  }

  Future<SyncResult> _run(AccountCredentials c, bool Function() pause, void Function(SyncStep, int, int) onStep) async {
    // Every change is made to the state as it is at that moment, not as it
    // was when the run began: the app may write a deletion down meanwhile.
    Future<void> change(AccountSyncState Function(AccountSyncState s) to) => save(to(load()));

    int uploaded = 0, restored = 0, deleted = 0;
    final tooLarge = <int>[], noRoom = <int>[], refused = <int>[];
    Set<int>? remoteDays;
    int maxDays = 0;
    SyncResult result(SyncEnd end, [ApiException? error]) => SyncResult(end,
        uploaded: uploaded,
        restored: restored,
        deleted: deleted,
        tooLarge: tooLarge,
        noRoom: noRoom,
        refused: refused,
        remoteDays: remoteDays,
        maxDays: maxDays,
        error: error);

    bool asked = false;
    Future<void> breathe() async {
      if (asked && requestGap > Duration.zero) await Future<void>.delayed(requestGap);
      asked = true;
    }

    /// What a failed request means for the run: null to carry on with the
    /// next day (the answer was about this one only).
    SyncResult? stop(ApiException e) {
      if (e.isSignedOut) return result(SyncEnd.signedOut, e);
      if (!e.isAccountTransient) return null;
      _failed();
      return result(SyncEnd.failed, e);
    }

    try {
      onStep(SyncStep.checking, 0, 0);
      // What was deleted here is written down before the server is asked
      // anything: it must not depend on there being signal.
      final local = await phone.localDays();
      await change((s) => settleLocal(s, local));
      if (pause()) return result(SyncEnd.paused);

      final AccountSnapshot remote;
      try {
        remote = await api.account(c);
      } on ApiException catch (e) {
        if (e.isSignedOut) return result(SyncEnd.signedOut, e);
        _failed();
        return result(SyncEnd.failed, e);
      }
      remoteDays = {...remote.days.keys};
      maxDays = remote.maxDays;
      if (load().tooLargeCap != remote.maxDayBytes) {
        // Another limit: what was too large may fit now.
        await change((s) => s.copyWith(tooLarge: const {}, tooLargeCap: remote.maxDayBytes));
      }
      final plan = planSync(load(), local, remote);
      tooLarge.addAll(plan.tooLarge);
      noRoom.addAll(plan.noRoom);
      if (plan.forget.isNotEmpty) await change((s) => s.copyWith(deletes: {...s.deletes}..removeAll(plan.forget)));

      for (int i = 0; i < plan.delete.length; i++) {
        if (pause()) return result(SyncEnd.paused);
        final day = plan.delete[i];
        onStep(SyncStep.deleting, i, plan.delete.length);
        await breathe();
        try {
          await api.deleteDay(c, day);
        } on ApiException catch (e) {
          // Already gone is as good as deleted.
          if (e.status != 404) {
            final end = stop(e);
            if (end != null) return end;
            refused.add(day);
            continue;
          }
        }
        deleted++;
        remoteDays.remove(day);
        await change((s) => s.copyWith(deletes: {...s.deletes}..remove(day)));
      }

      bool full = false;
      for (int i = 0; i < plan.upload.length; i++) {
        if (pause()) return result(SyncEnd.paused);
        final day = plan.upload[i];
        if (full) {
          if (!remoteDays.contains(day)) noRoom.add(day);
          continue;
        }
        onStep(SyncStep.uploading, i, plan.upload.length);
        final file = await phone.packDay(day);
        if (file == null) continue;
        Future<void> isTooLarge() async {
          tooLarge.add(day);
          await change((s) => s.copyWith(tooLarge: {...s.tooLarge, day: file.fingerprint}));
        }

        if (remote.maxDayBytes > 0 && file.gzip.length > remote.maxDayBytes) {
          await isTooLarge();
          continue;
        }
        await breathe();
        if (pause()) return result(SyncEnd.paused);
        try {
          await api.putDay(c, day, file.gzip);
        } on ApiException catch (e) {
          if (e.status == 413) {
            await isTooLarge();
            continue;
          }
          if (e.status == 409 && e.code == 'too_many_days') {
            full = true;
            noRoom.add(day);
            continue;
          }
          final end = stop(e);
          if (end != null) return end;
          refused.add(day);
          continue;
        }
        uploaded++;
        remoteDays.add(day);
        await change((s) => s.copyWith(uploaded: {...s.uploaded, day: file.fingerprint}));
      }

      for (int i = 0; i < plan.download.length; i++) {
        if (pause()) return result(SyncEnd.paused);
        final day = plan.download[i];
        onStep(SyncStep.restoring, i, plan.download.length);
        final Uint8List bytes;
        await breathe();
        try {
          bytes = await api.getDay(c, day);
        } on ApiException catch (e) {
          // Deleted from another phone meanwhile.
          if (e.status == 404) {
            remoteDays.remove(day);
            continue;
          }
          final end = stop(e);
          if (end != null) return end;
          refused.add(day);
          continue;
        }
        if (pause()) return result(SyncEnd.paused);
        final outcome = await phone.restoreDay(day, bytes);
        final print = outcome.fingerprint;
        if (print != null) {
          restored++;
          // As good as uploaded from here: it is what the server has.
          await change((s) => s.copyWith(uploaded: {...s.uploaded, day: print}));
        } else if (!outcome.later) {
          refused.add(day);
          await change((s) => s.copyWith(unreadable: {...s.unreadable, day: remote.days[day]!.sha256}));
        }
      }
      consecutiveFailures = 0;
      nextAttemptAt = null;
      await change((s) => s.copyWith(lastBackupAt: _now().millisecondsSinceEpoch));
      return result(SyncEnd.done);
    } on ApiException catch (e) {
      _failed();
      return result(SyncEnd.failed, e);
    } catch (_) {
      // The database or a file would not be read: nothing to tell the
      // server, and worth another try later.
      _failed();
      return result(SyncEnd.failed);
    }
  }
}

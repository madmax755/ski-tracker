import 'dart:async';
import 'dart:math' as math;

import 'api.dart';
import 'models.dart';
import 'position_queue.dart';

class SyncConfig {
  /// How often a position is shared while tracking.
  final Duration shareInterval;

  /// Sharing interval when the battery is below [lowBatteryPercent].
  final Duration lowBatteryShareInterval;
  final int lowBatteryPercent;

  /// How often the member list is refreshed when nothing is being posted.
  final Duration pollInterval;

  /// At most this many queued positions go out in one request (newest ones).
  final int maxSendBatch;

  /// Retry backoff after a failed request: base * 2^(failures-1), capped.
  final Duration backoffBase;
  final Duration backoffMax;

  /// Queued positions older than this are not worth sending (except the newest).
  final Duration maxQueuedAge;

  /// Hard floor between any two requests to the server, whatever triggered
  /// them. Keeps a phone orders of magnitude below the server's rate limit.
  final Duration minRequestGap;

  const SyncConfig({
    this.minRequestGap = const Duration(seconds: 3),
    this.shareInterval = const Duration(seconds: 20),
    this.lowBatteryShareInterval = const Duration(seconds: 60),
    this.lowBatteryPercent = 20,
    this.pollInterval = const Duration(seconds: 20),
    this.maxSendBatch = 5,
    this.backoffBase = const Duration(seconds: 5),
    this.backoffMax = const Duration(minutes: 5),
    this.maxQueuedAge = const Duration(minutes: 15),
  });
}

/// Shares our position with the group and keeps the member list fresh.
///
/// Pure Dart: it never touches GPS or timers itself. The app feeds it
///  * [onPosition] for every GPS fix of the tracking stream (it throttles), and
///  * [tick] every few seconds (retries, heartbeats while stationary, polling).
///
/// Offline behaviour: positions go into a persisted [PositionQueue]. A failed
/// request starts an exponential backoff; when a request finally succeeds only
/// the newest few queued positions are sent and everything older is dropped,
/// so coming back online never floods the server.
class FriendSyncEngine {
  final FriendsApi api;
  final PositionQueue queue;
  final SyncConfig config;
  final DateTime Function() _now;
  final math.Random _random;

  FriendSyncEngine({
    required this.api,
    required this.queue,
    this.config = const SyncConfig(),
    DateTime Function()? now,
    math.Random? random,
  })  : _now = now ?? DateTime.now,
        _random = random ?? math.Random();

  // ---- inputs set by the app ----
  GroupCredentials? _credentials;
  bool sharingEnabled = true;

  /// True while a recording is running (positions are only shared then).
  bool tracking = false;

  /// True while the map or friends screen is on screen.
  bool visible = false;

  /// False for an engine that only uploads (the recorder's): it never fetches
  /// the member list, the screens' own engine does that while they are open.
  bool pollEnabled = true;

  /// Latest battery level in percent, if known.
  int? batteryPercent;

  /// Supplies the current activity for heartbeats sent while stationary.
  String Function()? currentState;

  // ---- observable status ----
  List<GroupMember> members = const [];
  String? groupName;

  /// Local time of the last successful exchange with the server.
  DateTime? lastSyncAt;

  /// Local time of the last successful upload of our own position.
  DateTime? lastSharedAt;
  int consecutiveFailures = 0;
  String? lastError;

  /// Set when the server no longer knows us (purged / removed): re-join needed.
  bool membershipLost = false;
  DateTime? nextAttemptAt;

  int _serverTimeAtSync = 0;
  DateTime? _lastEnqueueAt;
  DateTime? _lastPollAt;
  SharedPosition? _lastFix;
  bool _busy = false;
  final _changes = StreamController<void>.broadcast();

  /// Fires whenever the status or member list changed.
  Stream<void> get changes => _changes.stream;

  GroupCredentials? get credentials => _credentials;
  bool get inGroup => _credentials != null;
  bool get online => inGroup && consecutiveFailures == 0 && lastSyncAt != null;
  bool get shouldShare => inGroup && sharingEnabled && tracking && !membershipLost;
  int get pendingCount => queue.length;

  Duration get currentShareInterval =>
      (batteryPercent != null && batteryPercent! < config.lowBatteryPercent)
          ? config.lowBatteryShareInterval
          : config.shareInterval;

  /// Milliseconds since [member] was last heard from, measured on the server's
  /// clock at the last sync plus the local time elapsed since.
  int? lastSeenAgeMs(GroupMember member) {
    final seen = member.lastSeen;
    final syncAt = lastSyncAt;
    if (seen == null || syncAt == null) return null;
    final age = (_serverTimeAtSync - seen) + _now().difference(syncAt).inMilliseconds;
    return age < 0 ? 0 : age;
  }

  /// Switch group (or leave with null). Clears anything queued for the old group.
  Future<void> setCredentials(GroupCredentials? c) async {
    final changed = c?.memberId != _credentials?.memberId || c?.code != _credentials?.code;
    _credentials = c;
    if (changed) {
      await queue.clear();
      members = const [];
      groupName = c?.groupName;
      lastSyncAt = null;
      lastSharedAt = null;
      lastError = null;
      consecutiveFailures = 0;
      nextAttemptAt = null;
      membershipLost = false;
      _lastEnqueueAt = null;
      _lastPollAt = null;
      _lastFix = null;
    }
    _notify();
  }

  /// Restore a previous session: load the persisted queue.
  Future<void> init(GroupCredentials? c) async {
    await queue.load();
    _credentials = c;
    groupName = c?.groupName;
    if (c == null) await queue.clear();
  }

  /// Turning sharing off also forgets anything not yet sent.
  Future<void> setSharingEnabled(bool enabled) async {
    sharingEnabled = enabled;
    if (!enabled) await queue.clear();
    _notify();
  }

  /// Feed a GPS fix from the tracking stream. Cheap to call for every fix.
  Future<void> onPosition(SharedPosition p) async {
    if (!shouldShare) return;
    _lastFix = p;
    final now = _now();
    if (_lastEnqueueAt != null && now.difference(_lastEnqueueAt!) < currentShareInterval) return;
    _lastEnqueueAt = now;
    await queue.add(p.copyWith(battery: batteryPercent));
    await _flush();
  }

  /// Call every few seconds while the app is alive.
  Future<void> tick() async {
    if (!inGroup || membershipLost) return;
    final now = _now();
    if (shouldShare) {
      // Standing still produces no GPS fixes (distance filter). Re-send the last
      // fix with the current state so friends see "idle, just now" rather than
      // a stale "skiing, 10 min ago".
      final fix = _lastFix;
      if (fix != null && _lastEnqueueAt != null && now.difference(_lastEnqueueAt!) >= currentShareInterval) {
        _lastEnqueueAt = now;
        await queue.add(fix.copyWith(state: currentState?.call() ?? fix.state, battery: batteryPercent));
      }
    } else if (!queue.isEmpty && !(inGroup && sharingEnabled)) {
      await queue.clear();
    }
    if (!queue.isEmpty) {
      await _flush();
      return;
    }
    if (pollEnabled && (visible || tracking) && (_lastPollAt == null || now.difference(_lastPollAt!) >= config.pollInterval)) {
      await _poll();
    }
  }

  /// User-initiated refresh: ignores the backoff timer.
  Future<void> syncNow() async {
    if (!inGroup || membershipLost) return;
    nextAttemptAt = null;
    if (!queue.isEmpty) {
      await _flush();
    } else {
      await _poll();
    }
  }

  bool _inBackoff() => nextAttemptAt != null && _now().isBefore(nextAttemptAt!);

  DateTime? _lastRequestAt;

  /// True (and the request is counted) unless one went out too recently.
  bool _mayRequestNow() {
    final now = _now();
    final last = _lastRequestAt;
    if (last != null && now.difference(last) < config.minRequestGap) return false;
    _lastRequestAt = now;
    return true;
  }

  /// True when the next fix handed to [onPosition] would be queued for sending.
  bool get shareDue =>
      shouldShare && (_lastEnqueueAt == null || _now().difference(_lastEnqueueAt!) >= currentShareInterval);

  Future<void> _flush() async {
    final c = _credentials;
    if (c == null || _busy || _inBackoff() || queue.isEmpty) return;
    if (!_mayRequestNow()) return; // the next tick sends it
    _busy = true;
    try {
      await queue.dropOlderThan(_now().subtract(config.maxQueuedAge).millisecondsSinceEpoch);
      final batch = queue.latest(config.maxSendBatch);
      try {
        final snap = await api.postPositions(c, batch);
        // Everything up to the newest fix we sent is now obsolete, including
        // older entries that were skipped.
        await queue.removeUpTo(batch.last.t);
        lastSharedAt = _now();
        _onSuccess(snap);
      } on ApiException catch (e) {
        if (!e.isTransient && !e.isMemberGone) {
          // The server rejected the data itself: retrying the same batch would
          // fail forever, so drop it.
          await queue.removeUpTo(batch.last.t);
        }
        await _onFailure(e);
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _poll() async {
    final c = _credentials;
    if (c == null || _busy || _inBackoff()) return;
    if (!_mayRequestNow()) return;
    _busy = true;
    _lastPollAt = _now();
    try {
      _onSuccess(await api.getMembers(c));
    } on ApiException catch (e) {
      await _onFailure(e);
    } finally {
      _busy = false;
    }
  }

  void _onSuccess(MembersSnapshot snap) {
    final now = _now();
    members = snap.members;
    if (snap.groupName != null) groupName = snap.groupName;
    _serverTimeAtSync = snap.serverTime;
    lastSyncAt = now;
    _lastPollAt = now;
    consecutiveFailures = 0;
    lastError = null;
    nextAttemptAt = null;
    _notify();
  }

  Future<void> _onFailure(ApiException e) async {
    lastError = e.toString();
    if (e.isMemberGone) {
      membershipLost = true;
      await queue.clear();
      _notify();
      return;
    }
    consecutiveFailures++;
    final exp = math.min(consecutiveFailures - 1, 16);
    var delayMs = config.backoffBase.inMilliseconds * (1 << exp);
    if (delayMs > config.backoffMax.inMilliseconds) delayMs = config.backoffMax.inMilliseconds;
    // +/-20% jitter so a group of phones regaining signal do not retry in step.
    delayMs = (delayMs * (0.8 + 0.4 * _random.nextDouble())).round();
    nextAttemptAt = _now().add(Duration(milliseconds: delayMs));
    _notify();
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  void dispose() {
    _changes.close();
  }
}

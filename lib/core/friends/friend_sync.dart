import 'dart:async';
import 'dart:math' as math;

import '../motion_classifier.dart';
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

  /// How much of each member's track is kept (the server keeps as much).
  final Duration trailWindow;

  /// Safety cap on trail points kept per member.
  final int maxTrailPoints;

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
    this.trailWindow = const Duration(minutes: 15),
    this.maxTrailPoints = 120,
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
///
/// Newer servers also do trails, day stats, a meet-up point and quick statuses
/// (see [FriendsApiV2]). Against an older server those are simply absent:
/// [supports] says no, [meetup] stays null and members carry no stats.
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
  Activity Function()? currentActivity;

  /// Called with our credentials under the group's new name when a sync
  /// shows that someone renamed the group: store them where they are kept.
  void Function(GroupCredentials c)? onCredentialsChanged;

  /// Supplies our day so far. When set, it is attached to every position post
  /// so the group can show a leaderboard. Return null to send none this time.
  SharedDayStats? Function()? currentStats;

  // ---- observable status ----
  /// The group, in joining order. While [visible], every member carries its
  /// [GroupMember.trail].
  List<GroupMember> members = const [];
  String? groupName;

  /// What the group's server can do, as of the last sync (see [ServerFeature]).
  /// Empty before the first sync and for a server that predates the list.
  Set<String> serverFeatures = const {};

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
  MeetPoint? _meetup;

  /// Recent track per member id, merged from what the server sent over time.
  final Map<String, List<TrailPoint>> _trails = {};

  /// Server time of the last answer that carried trails: the next request
  /// asks only for what arrived since.
  int? _trailsSyncedAt;

  /// Features the server turned out not to have although nothing said so.
  final Set<String> _unsupported = {};

  /// The server refused our day stats: stop sending them rather than lose positions.
  bool _statsRejected = false;

  /// Counts answers to user actions, to recognise a poll that was overtaken by one.
  int _actionEpoch = 0;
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

  /// The server's clock right now, estimated from the last sync. Null before
  /// the first sync. Use it to compare with server times such as
  /// [MeetPoint.expiresAt] (phone clocks can be wrong).
  int? get serverNowMs {
    final syncAt = lastSyncAt;
    if (syncAt == null) return null;
    return _serverTimeAtSync + _now().difference(syncAt).inMilliseconds;
  }

  /// True when the group's server offers [feature] (a [ServerFeature] name)
  /// and this engine can use it. False until the first sync has said so:
  /// screens should offer the feature only when this is true.
  bool supports(String feature) =>
      api is FriendsApiV2 && serverFeatures.contains(feature) && !_unsupported.contains(feature);

  /// The group's meeting point, or null when none is set (or it has expired).
  MeetPoint? get meetup {
    final m = _meetup;
    if (m == null) return null;
    final now = serverNowMs;
    return now != null && m.isExpired(now) ? null : m;
  }

  set meetup(MeetPoint? value) => _meetup = value;

  /// [member]'s quick status, or null when there is none (or it has expired).
  MemberStatus? statusOf(GroupMember member) {
    final s = member.status;
    if (s == null) return null;
    final now = serverNowMs;
    return now != null && s.isExpired(now) ? null : s;
  }

  /// The member that is us, once the list has been fetched.
  GroupMember? get me {
    final id = _credentials?.memberId;
    if (id == null) return null;
    for (final m in members) {
      if (m.id == id) return m;
    }
    return null;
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
      _meetup = null;
      serverFeatures = const {};
      _trails.clear();
      _trailsSyncedAt = null;
      _unsupported.clear();
      _statsRejected = false;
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
        await queue.add(fix.copyWith(activity: currentActivity?.call() ?? fix.activity, battery: batteryPercent));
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

  // ---- things the user does for the group ----
  //
  // Each is one request, made at once, and its answer refreshes the member
  // list. A failure is thrown to the caller as an [ApiException] to show to
  // the user; it never queues, retries or touches the sync status.

  /// Set the group's meeting point, replacing any other. [label] is a short
  /// place name (at most 40 characters are kept); [time] is when to meet (the
  /// server accepts up to 12 hours ahead).
  Future<void> setMeetup({required double lat, required double lon, String? label, DateTime? time}) => _act(
      ServerFeature.meetup,
      (a, c) => a.setMeetup(c, lat: lat, lon: lon, label: label, time: time?.millisecondsSinceEpoch));

  /// Remove the group's meeting point (any member may).
  Future<void> clearMeetup() => _act(ServerFeature.meetup, (a, c) => a.clearMeetup(c));

  /// Put up a quick status ("Lunch at Chalet 2000", at most 60 characters are
  /// kept). It disappears by itself after [ttl] (default 30 min, at most 4 h).
  Future<void> setStatus(String text, {Duration? ttl}) => _act(
      ServerFeature.status, (a, c) => a.setStatus(c, text, ttlMinutes: ttl?.inMinutes.clamp(1, 240)));

  Future<void> clearStatus() => _act(ServerFeature.status, (a, c) => a.clearStatus(c));

  /// Rename the group for everyone in it (at most 40 characters are kept).
  Future<void> renameGroup(String name) => _act(ServerFeature.groupName, (a, c) => a.renameGroup(c, name));

  Future<void> _act(
      String feature, Future<MembersSnapshot> Function(FriendsApiV2 api, GroupCredentials c) request) async {
    const tooOld = ApiException(null, 'unsupported', 'The group\'s server does not support this yet');
    final c = _credentials;
    final a = api;
    if (c == null) throw const ApiException(null, 'no_group', 'You are not in a group');
    if (membershipLost) throw const ApiException(403, 'member_gone', 'You are no longer in this group: join again');
    if (a is! FriendsApiV2 || _unsupported.contains(feature)) throw tooOld;
    _lastRequestAt = _now();
    final MembersSnapshot snap;
    try {
      snap = await request(a, c);
    } on ApiException catch (e) {
      if (e.isUnsupported) {
        // An older server: remember, so the screens stop offering it.
        _unsupported.add(feature);
        _notify();
        throw tooOld;
      }
      if (e.isMemberGone) {
        membershipLost = true;
        await queue.clear();
        _notify();
      }
      rethrow;
    }
    if (!_stillIn(c)) return; // left or switched group meanwhile
    _actionEpoch++;
    _onSuccess(snap);
  }

  /// True when an answer for [c] still concerns us: we have not left or
  /// switched group while the request was under way.
  bool _stillIn(GroupCredentials c) {
    final now = _credentials;
    return now != null && now.memberId == c.memberId && now.code == c.code && now.serverUrl == c.serverUrl;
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
      final a = api;
      final epoch = _actionEpoch;
      try {
        final snap = a is FriendsApiV2
            ? await a.postPositions(c, batch, stats: _statsToSend())
            : await a.postPositions(c, batch);
        if (!_stillIn(c)) return; // left or switched group meanwhile
        // Everything up to the newest fix we sent is now obsolete, including
        // older entries that were skipped.
        await queue.removeUpTo(batch.last.t);
        lastSharedAt = _now();
        _onSuccess(snap, overtaken: epoch != _actionEpoch);
      } on ApiException catch (e) {
        if (!_stillIn(c)) return;
        if (e.status == 400 && e.code == 'bad_stats') {
          // Our summary, not the positions, was refused: keep the positions
          // and send them again without it.
          _statsRejected = true;
        } else if (!e.isTransient && !e.isMemberGone) {
          // The server rejected the data itself: retrying the same batch would
          // fail forever, so drop it.
          await queue.removeUpTo(batch.last.t);
        }
        await _onFailure(e);
      } catch (e) {
        // An answer we cannot read (not ours to fix): back off like any other
        // failure instead of asking again at once.
        if (_stillIn(c)) await _onFailure(ApiException(null, 'bad_answer', '$e'));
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
    final a = api;
    final epoch = _actionEpoch;
    // Trails are only worth their bytes while somebody is looking at the map.
    final withTrails = visible && a is FriendsApiV2;
    try {
      // Not recording, and the group does not have our day as it stands:
      // the numbers go on their own, and the answer is the poll.
      final own = _statsAlone(c);
      if (own != null) {
        try {
          final snap = await (a as FriendsApiV2).putStats(c, own);
          if (!_stillIn(c)) return;
          _onSuccess(snap, overtaken: epoch != _actionEpoch);
          return;
        } on ApiException catch (e) {
          // Refused or unknown there: not again, and the poll goes ahead.
          if (e.isTransient || e.isMemberGone) rethrow;
          _unsupported.add(ServerFeature.statsAlone);
        }
      }
      final snap = withTrails
          ? await a.getMembers(c, trail: true, trailSince: _trailsSyncedAt)
          : await api.getMembers(c);
      if (!_stillIn(c)) return; // left or switched group meanwhile
      _onSuccess(snap, overtaken: epoch != _actionEpoch, withTrails: withTrails);
    } on ApiException catch (e) {
      if (_stillIn(c)) await _onFailure(e);
    } catch (e) {
      if (_stillIn(c)) await _onFailure(ApiException(null, 'bad_answer', '$e'));
    } finally {
      _busy = false;
    }
  }

  /// Our day's numbers when they should go without a position: not sharing
  /// positions now, something was skied today, and the last member list
  /// does not show it as it is.
  SharedDayStats? _statsAlone(GroupCredentials c) {
    if (tracking || membershipLost || !supports(ServerFeature.statsAlone)) return null;
    final own = _statsToSend();
    if (own == null || (own.runs ?? 0) <= 0) return null;
    final there = members.where((m) => m.id == c.memberId).firstOrNull?.stats;
    final same = there != null &&
        there.day == own.day &&
        there.runs == own.runs &&
        ((there.verticalM ?? 0) - (own.verticalM ?? 0)).abs() < 1 &&
        ((there.topSpeed ?? 0) - (own.topSpeed ?? 0)).abs() < 0.05;
    return same ? null : own;
  }

  SharedDayStats? _statsToSend() {
    if (_statsRejected) return null;
    try {
      return currentStats?.call();
    } catch (_) {
      return null; // a problem computing stats must never stop a position going out
    }
  }

  /// Fold the trail points of [snap] into what we already hold and forget
  /// what has aged out. Works for a whole trail and for "new since" alike.
  void _mergeTrails(MembersSnapshot snap) {
    final horizon = snap.serverTime - config.trailWindow.inMilliseconds;
    final present = <String>{};
    for (final m in snap.members) {
      present.add(m.id);
      final held = _trails[m.id];
      if (held == null && m.trail.isEmpty) continue;
      final byTime = <int, TrailPoint>{
        for (final p in held ?? const <TrailPoint>[]) p.t: p,
        for (final p in m.trail) p.t: p,
      };
      var merged = byTime.values.where((p) => p.t >= horizon).toList()..sort((a, b) => a.t.compareTo(b.t));
      if (merged.length > config.maxTrailPoints) merged = merged.sublist(merged.length - config.maxTrailPoints);
      if (merged.isEmpty) {
        _trails.remove(m.id);
      } else {
        _trails[m.id] = List.unmodifiable(merged);
      }
    }
    _trails.removeWhere((id, _) => !present.contains(id));
  }

  /// [overtaken]: the answer was requested before a user action completed, so
  /// its content may be older than what we show; it still proves we are online.
  /// [withTrails]: it was asked for trails, so the next request can ask for
  /// only what is newer.
  void _onSuccess(MembersSnapshot snap, {bool overtaken = false, bool withTrails = false}) {
    final now = _now();
    if (!overtaken) {
      _mergeTrails(snap);
      if (withTrails) _trailsSyncedAt = snap.serverTime;
      members = [for (final m in snap.members) m.withTrail(_trails[m.id] ?? const [])];
      _meetup = snap.meetup;
      serverFeatures = snap.features;
      if (snap.groupName != null) groupName = snap.groupName;
      _adoptGroupName(snap.groupName);
      _serverTimeAtSync = snap.serverTime;
      lastSyncAt = now;
    }
    _lastPollAt = now;
    consecutiveFailures = 0;
    lastError = null;
    nextAttemptAt = null;
    _notify();
  }

  /// Every answer carries the group's current name: keep it with our
  /// credentials, so a rename by anyone reaches every screen and text.
  void _adoptGroupName(String? name) {
    final c = _credentials;
    final n = name?.trim() ?? '';
    if (c == null || n.isEmpty || n == c.groupName) return;
    _credentials = c.withGroupName(n);
    onCredentialsChanged?.call(_credentials!);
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

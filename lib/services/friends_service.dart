import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/friends/api.dart';
import '../core/friends/friend_sync.dart';
import '../core/friends/invite.dart';
import '../core/friends/models.dart';
import '../core/friends/position_queue.dart';
import '../data/settings.dart';
import 'tracking_service.dart';

/// The screens' side of friend groups: membership and the member list.
///
/// Uploading our own position is the [Recorder]'s job (it has the GPS stream
/// and, on Android, outlives the UI). This service fetches the member list
/// (with trails) while the map or the Friends tab is on screen, and carries
/// out what the user does for the group: meet-up point, quick status, invite.
///
/// What the screens read lives on [engine]: `members` (each with `trail`,
/// `stats`, `status`), `meetup`, `statusOf`, `supports`, `serverNowMs`.
class FriendsService extends ChangeNotifier {
  final AppSettings settings;
  final TrackingService tracking;
  final HttpFriendsApi api = HttpFriendsApi(userAgent: 'SkiTracker/1.0 (com.maxkendall.skitracker)');

  late final FriendSyncEngine engine;
  Timer? _timer;
  StreamSubscription<void>? _changeSub;
  int _visibleCount = 0;
  bool _ticking = false;

  FriendsService(this.settings, this.tracking);

  /// [dir] holds this engine's (always empty) queue file.
  Future<void> init(Directory dir) async {
    engine = FriendSyncEngine(
      api: api,
      queue: PositionQueue(File(p.join(dir.path, 'friend_view_queue.json'))),
    );
    engine.sharingEnabled = settings.sharingEnabled;
    // After STOP and in the evening the day's final numbers go to the group
    // from here; while recording they ride with the recorder's positions.
    engine.currentStats = () {
      if (tracking.isRecording || !settings.sharingEnabled) return null;
      final stats = tracking.todayAnalysis.stats;
      return stats.isEmpty ? null : SharedDayStats.fromDayStats(stats, day: tracking.today);
    };
    await engine.init(settings.group);
    watchEngine();
    tracking.addListener(_onTrackingChanged);
    // One light timer drives polling and its retries.
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _tick());
  }

  /// Follow [engine]: the screens rebuild on its changes, and a new group
  /// name from the server is stored with the membership.
  void watchEngine() {
    engine.onCredentialsChanged = (c) => unawaited(_rememberGroupName(c));
    _changeSub?.cancel();
    _changeSub = engine.changes.listen((_) => notifyListeners());
  }

  /// Store [c] only while it is still the membership on file (not one left
  /// or switched from meanwhile).
  Future<void> _rememberGroupName(GroupCredentials c) async {
    final saved = settings.group;
    if (saved == null || saved.code != c.code || saved.memberId != c.memberId || saved.serverUrl != c.serverUrl) return;
    if (saved.groupName == c.groupName) return;
    await settings.setGroup(c);
  }

  bool get inGroup => engine.inGroup;
  GroupCredentials? get group => engine.credentials;

  /// Positions recorded but not yet delivered to the server.
  int get pendingCount => tracking.sharePending;

  int _lastPending = 0;

  void _onTrackingChanged() {
    if (tracking.shareMemberGone && !engine.membershipLost) {
      engine.membershipLost = true;
      notifyListeners();
    } else if (tracking.sharePending != _lastPending) {
      _lastPending = tracking.sharePending;
      notifyListeners();
    }
  }

  Future<void> _tick() async {
    if (_ticking || !engine.inGroup || !engine.visible) return;
    _ticking = true;
    try {
      await engine.tick();
    } catch (_) {
      // Never let a sync problem escape into the timer.
    } finally {
      _ticking = false;
    }
  }

  /// Screens showing friends call this in initState/dispose.
  void setVisible(bool visible) {
    _visibleCount += visible ? 1 : -1;
    if (_visibleCount < 0) _visibleCount = 0;
    engine.visible = _visibleCount > 0;
    if (visible) unawaited(_tick());
  }

  Future<void> refresh() async {
    try {
      await engine.syncNow();
    } catch (_) {
      // Offline: the engine keeps its own error for the screen and tries again.
    }
  }

  Future<void> createGroup(String groupName) async {
    final c = await api.createGroup(serverUrl: settings.serverUrl, name: settings.displayName, groupName: groupName);
    await _adopt(c);
  }

  /// Join with a code, or with anything that contains one: a pasted invite
  /// link or the whole invitation message.
  Future<void> joinGroup(String codeOrInvite) async {
    final code = extractInviteCode(codeOrInvite) ?? codeOrInvite;
    final c = await api.joinGroup(serverUrl: settings.serverUrl, code: code, name: settings.displayName);
    await _adopt(c);
  }

  // ---- inviting ----

  /// True once the group's server is known to serve the invite page.
  bool get canShareInviteLink => engine.supports(ServerFeature.invite);

  /// The invite link, or null when not in a group or the server has no invite
  /// page (then share the code).
  String? get inviteLink {
    final c = engine.credentials;
    return c != null && canShareInviteLink ? inviteUrl(c) : null;
  }

  /// Text for the share sheet: with the link when the server has the invite
  /// page, otherwise with just the code. Null when not in a group.
  String? get inviteText {
    final c = engine.credentials;
    return c == null ? null : inviteShareText(c, withLink: canShareInviteLink);
  }

  // ---- meet-up point and quick status ----
  //
  // Offer these only when `engine.supports(ServerFeature.meetup)` /
  // `engine.supports(ServerFeature.status)`. They throw an [ApiException]
  // (to show to the user) when the request fails; nothing is queued.

  /// Set the group's meeting point. [label]: a short place name; [time]: when.
  Future<void> setMeetup({required double lat, required double lon, String? label, DateTime? time}) =>
      engine.setMeetup(lat: lat, lon: lon, label: label, time: time);

  Future<void> clearMeetup() => engine.clearMeetup();

  /// Put up a quick status for the group; it disappears after [ttl] (30 min
  /// if not given).
  Future<void> setStatus(String text, {Duration? ttl}) => engine.setStatus(text, ttl: ttl);

  Future<void> clearStatus() => engine.clearStatus();

  // ---- the group's name ----

  /// Rename the group for everyone. Throws an [ApiException] (to show to the
  /// user) when it fails; the name stays as it was.
  Future<void> renameGroup(String name) => engine.renameGroup(name);

  Future<void> _adopt(GroupCredentials c) async {
    await settings.setGroup(c);
    await engine.setCredentials(c);
    await tracking.recorderSettingsChanged();
    await refresh();
  }

  /// Leave the group. The local membership is always forgotten, even when the
  /// server cannot be reached (it purges idle members itself after 3 days).
  Future<void> leaveGroup() async {
    final c = engine.credentials;
    if (c != null) {
      try {
        await api.leave(c);
      } catch (_) {
        // Offline: the group is left on this phone all the same.
      }
    }
    await settings.setGroup(null);
    await engine.setCredentials(null);
    await tracking.recorderSettingsChanged();
  }

  Future<void> setSharing(bool enabled) async {
    await settings.setSharingEnabled(enabled);
    await engine.setSharingEnabled(enabled);
    await tracking.recorderSettingsChanged();
  }

  Future<void> renameSelf(String name) async {
    await settings.setDisplayName(name);
    final c = engine.credentials;
    if (c != null && name.trim().isNotEmpty) {
      try {
        await api.rename(c, name.trim());
        await refresh();
      } catch (_) {
        // Offline: the name on the server stays as it was until re-joined.
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _changeSub?.cancel();
    tracking.removeListener(_onTrackingChanged);
    super.dispose();
  }
}

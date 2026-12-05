import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/friends/api.dart';
import '../core/friends/friend_sync.dart';
import '../core/friends/models.dart';
import '../core/friends/position_queue.dart';
import '../data/settings.dart';
import 'tracking_service.dart';

/// The screens' side of friend groups: membership and the member list.
///
/// Uploading our own position is the [Recorder]'s job (it has the GPS stream
/// and, on Android, outlives the UI). This service only reads: it fetches the
/// member list while the map or the Friends tab is on screen.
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
    await engine.init(settings.group);
    _changeSub = engine.changes.listen((_) => notifyListeners());
    tracking.addListener(_onTrackingChanged);
    // One light timer drives polling and its retries.
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _tick());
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
    } catch (_) {}
  }

  Future<void> createGroup(String groupName) async {
    final c = await api.createGroup(serverUrl: settings.serverUrl, name: settings.displayName, groupName: groupName);
    await _adopt(c);
  }

  Future<void> joinGroup(String code) async {
    final c = await api.joinGroup(serverUrl: settings.serverUrl, code: code, name: settings.displayName);
    await _adopt(c);
  }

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
      } catch (_) {}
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

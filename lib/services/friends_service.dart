import 'dart:async';
import 'dart:io';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/friends/api.dart';
import '../core/friends/friend_sync.dart';
import '../core/friends/models.dart';
import '../core/friends/position_queue.dart';
import '../core/track_point.dart';
import '../data/settings.dart';
import 'tracking_service.dart';

/// Glue between the tracking stream, the settings and [FriendSyncEngine].
///
/// It never starts GPS itself: positions come from the recording's stream.
class FriendsService extends ChangeNotifier {
  final AppSettings settings;
  final TrackingService tracking;
  final HttpFriendsApi api = HttpFriendsApi(userAgent: 'SkiTracker/1.0 (com.maxkendall.skitracker)');
  final Battery _battery = Battery();

  late final FriendSyncEngine engine;
  Timer? _timer;
  StreamSubscription<TrackPoint>? _fixSub;
  StreamSubscription<void>? _changeSub;
  int _visibleCount = 0;
  DateTime _lastBatteryRead = DateTime.fromMillisecondsSinceEpoch(0);
  bool _ticking = false;

  FriendsService(this.settings, this.tracking);

  Future<void> init() async {
    final dir = await getApplicationSupportDirectory();
    engine = FriendSyncEngine(
      api: api,
      queue: PositionQueue(File(p.join(dir.path, 'friend_queue.json'))),
    );
    engine.sharingEnabled = settings.sharingEnabled;
    engine.currentState = () => activityToWire(tracking.activity);
    await engine.init(settings.group);
    _changeSub = engine.changes.listen((_) => notifyListeners());
    _fixSub = tracking.fixes.listen(_onFix);
    tracking.addListener(_onTrackingChanged);
    _onTrackingChanged();
    // One light timer drives retries, heartbeats and polling.
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _tick());
  }

  bool get inGroup => engine.inGroup;
  GroupCredentials? get group => engine.credentials;

  void _onTrackingChanged() {
    engine.tracking = tracking.isRecording;
  }

  Future<void> _refreshBattery() async {
    if (DateTime.now().difference(_lastBatteryRead) < const Duration(seconds: 60)) return;
    _lastBatteryRead = DateTime.now();
    try {
      engine.batteryPercent = await _battery.batteryLevel;
    } catch (_) {
      // Unknown battery level just means the normal interval is used.
    }
  }

  void _onFix(TrackPoint pt) {
    if (!engine.shouldShare) return;
    final state = activityToWire(tracking.activity);
    unawaited(engine.onPosition(SharedPosition(
      t: pt.t,
      lat: pt.lat,
      lon: pt.lon,
      alt: pt.alt,
      speed: pt.speed >= 0 ? pt.speed : null,
      heading: pt.heading >= 0 ? pt.heading : null,
      accuracy: pt.accuracy >= 0 ? pt.accuracy : null,
      state: state,
    )).catchError((Object _) {}));
  }

  Future<void> _tick() async {
    if (_ticking || !engine.inGroup) return;
    if (!engine.tracking && !engine.visible && engine.pendingCount == 0) return;
    _ticking = true;
    try {
      await _refreshBattery();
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
  }

  Future<void> setSharing(bool enabled) async {
    await settings.setSharingEnabled(enabled);
    await engine.setSharingEnabled(enabled);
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
    _fixSub?.cancel();
    _changeSub?.cancel();
    tracking.removeListener(_onTrackingChanged);
    super.dispose();
  }
}

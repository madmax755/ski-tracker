// A pretend friend server and a small resort for rendering and testing the
// Friends screens: the sync engine runs for real against FakeFriendServer, so
// ages, features, statuses and the meet-up point behave as with a real one.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skitracker/core/friends/api.dart';
import 'package:skitracker/core/friends/friend_sync.dart';
import 'package:skitracker/core/friends/models.dart';
import 'package:skitracker/core/friends/position_queue.dart';
import 'package:skitracker/core/format.dart';
import 'package:skitracker/core/geo.dart';
import 'package:skitracker/core/motion_classifier.dart';
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/track_point.dart';
import 'package:skitracker/data/settings.dart';
import 'package:skitracker/services/app.dart';
import 'package:skitracker/services/friends_service.dart';
import 'package:skitracker/services/piste_service.dart';
import 'package:skitracker/services/tile_cache.dart';

import 'support.dart';

const allFeatures = {
  ServerFeature.trail,
  ServerFeature.stats,
  ServerFeature.meetup,
  ServerFeature.status,
  ServerFeature.invite,
  ServerFeature.groupName,
};

/// The server side of a group, in memory.
class FakeFriendServer implements FriendsApiV2 {
  List<GroupMember> members;
  MeetPoint? meetup;
  Set<String> features;
  String groupName;

  /// Every request fails as it does without signal.
  bool offline = false;

  /// The next user action fails with this.
  ApiException? failNext;
  final String myId;

  FakeFriendServer({
    required this.members,
    this.meetup,
    this.features = allFeatures,
    this.groupName = 'Menuires crew',
    this.myId = 'me',
  });

  int get now => DateTime.now().millisecondsSinceEpoch;

  MembersSnapshot _snap() {
    if (offline) throw const ApiException(null, 'offline', 'No connection');
    return MembersSnapshot(serverTime: now, groupName: groupName, members: members, meetup: meetup, features: features);
  }

  void _act(String feature) {
    final f = failNext;
    failNext = null;
    if (f != null) throw f;
    if (offline) throw const ApiException(null, 'offline', 'No connection');
    if (!features.contains(feature)) throw const ApiException(404, 'not_found', 'No such route');
  }

  void _replaceMe(GroupMember Function(GroupMember) change) {
    members = [for (final m in members) m.id == myId ? change(m) : m];
  }

  @override
  Future<MembersSnapshot> getMembers(GroupCredentials c, {bool trail = false, int? trailSince}) async => _snap();

  @override
  Future<MembersSnapshot> postPositions(GroupCredentials c, List<SharedPosition> positions, {SharedDayStats? stats}) async =>
      _snap();

  @override
  Future<MembersSnapshot> setMeetup(GroupCredentials c,
      {required double lat, required double lon, String? label, int? time}) async {
    _act(ServerFeature.meetup);
    final me = members.firstWhere((m) => m.id == myId);
    meetup = MeetPoint(
      lat: lat,
      lon: lon,
      label: label,
      time: time,
      setById: myId,
      setByName: me.name,
      setAt: now,
      expiresAt: now + 3 * 3600 * 1000,
    );
    return _snap();
  }

  @override
  Future<MembersSnapshot> clearMeetup(GroupCredentials c) async {
    _act(ServerFeature.meetup);
    meetup = null;
    return _snap();
  }

  @override
  Future<MembersSnapshot> setStatus(GroupCredentials c, String text, {int? ttlMinutes}) async {
    _act(ServerFeature.status);
    final status = MemberStatus(text: text, setAt: now, expiresAt: now + (ttlMinutes ?? 30) * 60000);
    _replaceMe((m) => GroupMember(
        id: m.id,
        name: m.name,
        lastSeen: m.lastSeen,
        activity: m.activity,
        battery: m.battery,
        position: m.position,
        stats: m.stats,
        status: status));
    return _snap();
  }

  @override
  Future<MembersSnapshot> clearStatus(GroupCredentials c) async {
    _act(ServerFeature.status);
    _replaceMe((m) => GroupMember(
        id: m.id, name: m.name, lastSeen: m.lastSeen, activity: m.activity, battery: m.battery, position: m.position, stats: m.stats));
    return _snap();
  }

  @override
  Future<MembersSnapshot> putStats(GroupCredentials c, SharedDayStats stats) async => _snap();

  @override
  Future<MembersSnapshot> renameGroup(GroupCredentials c, String name) async {
    _act(ServerFeature.groupName);
    groupName = name.trim();
    return _snap();
  }

  @override
  Future<GroupCredentials> createGroup({required String serverUrl, required String name, String? groupName}) =>
      throw UnimplementedError();
  @override
  Future<GroupCredentials> joinGroup({required String serverUrl, required String code, required String name}) =>
      throw UnimplementedError();
  @override
  Future<void> leave(GroupCredentials c) async {}
  @override
  Future<void> rename(GroupCredentials c, String name) async {}
}

/// A corner of Les Menuires, roughly: enough named lifts and pistes for
/// "where is everyone" to have something to say.
PisteIndex resortIndex() => PisteIndex(const [
      MapWay(id: 1, kind: MapWayKind.piste, name: 'Les 4 Vents', detail: 'intermediate',
          coords: [45.3290, 6.5480, 45.3240, 6.5430, 45.3200, 6.5400, 45.3160, 6.5385]),
      MapWay(id: 2, kind: MapWayKind.piste, name: 'Jerusalem', detail: 'intermediate',
          coords: [45.3230, 6.5330, 45.3215, 6.5365, 45.3195, 6.5395]),
      MapWay(id: 3, kind: MapWayKind.piste, name: 'Boulevard Cumin', detail: 'easy',
          coords: [45.3270, 6.5560, 45.3225, 6.5520, 45.3180, 6.5470]),
      MapWay(id: 4, kind: MapWayKind.piste, name: 'Léo Lacroix', detail: 'advanced',
          coords: [45.3110, 6.5180, 45.3140, 6.5250, 45.3165, 6.5330]),
      MapWay(id: 5, kind: MapWayKind.piste, name: 'La Violette', detail: 'novice',
          coords: [45.3255, 6.5395, 45.3240, 6.5380, 45.3225, 6.5372]),
      MapWay(id: 10, kind: MapWayKind.lift, name: 'Masse 1', detail: 'gondola', coords: [45.3170, 6.5340, 45.3090, 6.5210]),
      MapWay(id: 11, kind: MapWayKind.lift, name: 'Roc 1', detail: 'gondola', coords: [45.3240, 6.5390, 45.3320, 6.5560]),
      MapWay(id: 12, kind: MapWayKind.lift, name: 'Doron', detail: 'chair_lift', coords: [45.3150, 6.5390, 45.3105, 6.5460]),
      MapWay(id: 13, kind: MapWayKind.lift, name: 'Télésiège des Granges', detail: 'chair_lift',
          coords: [45.3285, 6.5290, 45.3340, 6.5230]),
    ]);

/// Where the fake "me" stands: on Les 4 Vents.
const myLat = 45.3200, myLon = 6.5400, myAlt = 2104.0;

/// A wiggly 15-minute track ending at ([lat], [lon]), coming from
/// [fromBearing] at about [speed] m/s.
List<TrailPoint> trailTo(double lat, double lon,
    {required int endT, required double fromBearing, double speed = 8, Activity activity = Activity.skiing, int minutes = 14}) {
  final out = <TrailPoint>[];
  var p = (lat: lat, lon: lon);
  final n = minutes * 3;
  for (var i = 0; i < n; i++) {
    out.add(TrailPoint(t: endT - i * 20000, lat: p.lat, lon: p.lon, activity: i > n * 0.6 && activity == Activity.skiing ? Activity.lift : activity));
    final wiggle = activity == Activity.skiing ? 35 * ((i % 6) < 3 ? 1 : -1) : 0;
    p = destination(p.lat, p.lon, fromBearing + wiggle, speed * 20);
  }
  return out.reversed.toList();
}

SharedDayStats statsToday({int runs = 0, double vertical = 0, double distance = 0, double topKmh = 0}) =>
    SharedDayStats(day: dayKey(DateTime.now()), runs: runs, verticalM: vertical, distanceM: distance, topSpeed: topKmh / 3.6);

/// The group as the screens are designed around: me skiing, a friend on a
/// lift with a low battery, one having lunch with a status up, one skiing
/// near me, one who went quiet 12 minutes ago and one who never shared.
List<GroupMember> crew({int? now}) {
  final t = now ?? DateTime.now().millisecondsSinceEpoch;
  GroupMember m(String id, String name, Activity activity, double lat, double lon, double alt, int ageS,
          {int? battery, SharedDayStats? stats, MemberStatus? status, List<TrailPoint> trail = const [], double? speed}) =>
      GroupMember(
        id: id,
        name: name,
        lastSeen: t - ageS * 1000,
        activity: activity,
        battery: battery,
        position: SharedPosition(t: t - ageS * 1000, lat: lat, lon: lon, alt: alt, activity: activity, speed: speed),
        stats: stats,
        status: status,
        trail: trail,
      );
  return [
    m('me', 'Max', Activity.skiing, myLat, myLon, myAlt, 5,
        battery: 80, stats: statsToday(runs: 6, vertical: 3120, distance: 18400, topKmh: 72.4)),
    m('sam', 'Samantha', Activity.lift, 45.3130, 6.5275, 2280, 40,
        battery: 15,
        speed: 5.5,
        stats: statsToday(runs: 7, vertical: 3480, distance: 19900, topKmh: 64.1),
        trail: trailTo(45.3130, 6.5275, endT: t - 40000, fromBearing: 50, speed: 5, activity: Activity.lift, minutes: 6)),
    m('jo', 'Jo', Activity.idle, 45.3322, 6.5562, 2710, 110,
        battery: 62,
        stats: statsToday(runs: 5, vertical: 2650, distance: 15200, topKmh: 81.9),
        status: MemberStatus(text: 'Lunch at Chalet 2000', setAt: t - 12 * 60000, expiresAt: t + 48 * 60000),
        trail: trailTo(45.3322, 6.5562, endT: t - 110000, fromBearing: 235, speed: 0.4, activity: Activity.idle, minutes: 12)),
    m('priya', 'Priya', Activity.skiing, 45.3218, 6.5360, 2190, 15,
        battery: 71,
        speed: 14.2,
        stats: statsToday(runs: 6, vertical: 3120, distance: 17100, topKmh: 58.0),
        trail: trailTo(45.3218, 6.5360, endT: t - 15000, fromBearing: 300, speed: 9)),
    m('tom', 'Tom Baker', Activity.lift, 45.3128, 6.5425, 2350, 12 * 60, battery: 44),
    const GroupMember(id: 'alex', name: 'Alex'),
  ];
}

/// Twelve people, several of them in one restaurant, some with long names.
List<GroupMember> bigCrew() {
  final base = crew();
  final t = DateTime.now().millisecondsSinceEpoch;
  GroupMember at(String id, String name, double bearing, double metres, Activity activity, int ageS, {int? battery}) {
    final p = destination(45.3322, 6.5562, bearing, metres);
    return GroupMember(
      id: id,
      name: name,
      lastSeen: t - ageS * 1000,
      activity: activity,
      battery: battery,
      position: SharedPosition(t: t - ageS * 1000, lat: p.lat, lon: p.lon, alt: 2705, activity: activity),
      stats: statsToday(runs: 3 + id.length % 4, vertical: 1500.0 + 210 * id.length, distance: 9000.0 + 800 * id.length, topKmh: 48.0 + 3 * id.length),
    );
  }

  return [
    ...base,
    at('m7', 'Maximilian von Hohenzollern-Sigmaringen', 20, 12, Activity.idle, 30),
    at('m8', 'Sara', 100, 18, Activity.idle, 55, battery: 9),
    at('m9', 'Sam', 190, 9, Activity.idle, 70),
    at('m10', 'Béatrice', 280, 22, Activity.idle, 20),
    at('m11', 'Oli', 330, 30, Activity.idle, 95),
    at('m12', 'Wojciech Szczęsny-Kowalski', 60, 900, Activity.skiing, 25),
  ];
}

MeetPoint crewMeetup({int? now, bool withTime = true}) {
  final t = now ?? DateTime.now().millisecondsSinceEpoch;
  return MeetPoint(
    lat: 45.3320,
    lon: 6.5560,
    label: 'Top of Roc 1',
    time: withTime ? t + 25 * 60000 : null,
    setById: 'sam',
    setByName: 'Samantha',
    setAt: t - 6 * 60000,
    expiresAt: t + 3 * 3600000,
  );
}

class FriendsShotApp {
  final ShotApp shot;
  final FakeFriendServer server;
  FriendsShotApp(this.shot, this.server);

  App get app => shot.app;
  FriendSyncEngine get engine => shot.app.friends.engine;
}

/// The app's services with the Friends side talking to [server] instead of
/// the network. With [group] the first sync has already happened.
Future<FriendsShotApp> makeFriendsApp(
  WidgetTester tester, {
  required FakeFriendServer server,
  GroupCredentials? group = shotCreds,
  bool sync = true,
  bool fonts = true,
  bool pistes = true,
  bool recording = true,
  String displayName = 'Max',
}) async {
  SharedPreferences.setMockInitialValues({});
  final dir = Directory.systemTemp.createTempSync('ski-friends-');
  late ShotApp out;
  await tester.runAsync(() async {
    if (fonts) await loadShotFonts();
    final settings = AppSettings();
    await settings.load();
    await settings.setDisplayName(displayName);
    if (group != null) await settings.setGroup(group);
    final db = FakeDb();
    final tracking = FakeTracking(db, settings);
    final friends = FriendsService(settings, tracking);
    // In place of FriendsService.init: the same engine, a pretend server.
    friends.engine = FriendSyncEngine(
      api: server,
      queue: PositionQueue(File('${dir.path}/friend_view_queue.json')),
      config: const SyncConfig(minRequestGap: Duration.zero),
    );
    friends.engine.sharingEnabled = settings.sharingEnabled;
    await friends.engine.init(settings.group);
    friends.watchEngine();
    final tiles = OfflineTiles(Directory(tileDir ?? '${dir.path}/tiles'));
    final pisteService = PisteService(dir);
    if (pistes) pisteService.index = resortIndex();
    final app = App.forTesting(settings, db, tracking, friends, tiles, AreaDownloader(tiles), pisteService);
    if (recording) {
      tracking
        ..rec = true
        ..lastFix = TrackPoint(t: DateTime.now().millisecondsSinceEpoch, lat: myLat, lon: myLon, alt: myAlt)
        ..lastFixAccuracy = 6
        ..lastFixAt = DateTime.now();
    }
    if (group != null && sync) await friends.engine.syncNow();
    out = ShotApp(app, tracking, db, tiles);
  });
  addTearDown(() {
    out.app.friends.dispose();
    dir.deleteSync(recursive: true);
  });
  return FriendsShotApp(out, server);
}

/// Run one engine sync (real file and timer work) and let the screen catch up.
Future<void> syncFriends(WidgetTester tester, FriendsShotApp a) async {
  await tester.runAsync(() => a.engine.syncNow());
  await tester.pump(const Duration(milliseconds: 300));
}

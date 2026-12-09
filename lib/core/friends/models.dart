import '../motion_classifier.dart';

/// What a member is doing, as the server calls it (`state`): null, not
/// known, is 'unknown' there.
String activityToWire(Activity? a) => switch (a) {
      Activity.idle => 'idle',
      Activity.skiing => 'skiing',
      Activity.lift => 'lift',
      null => 'unknown',
    };

/// Anything but the three known words (an older or newer server's, or not a
/// string at all) is null.
Activity? activityFromWire(Object? s) => switch (s) {
      'idle' => Activity.idle,
      'skiing' => Activity.skiing,
      'lift' => Activity.lift,
      _ => null,
    };

// Lenient readers for everything the server added after the first release: a
// field that is missing (older server) or has an unexpected shape (newer
// server) is simply absent, it never breaks reading the member list.
int? _int(Object? v) => v is num && v.isFinite ? v.round() : null;
double? _double(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
String? _text(Object? v) => v is String && v.isNotEmpty ? v : null;

/// A position as shared with the group.
class SharedPosition {
  final int t; // epoch ms of the GPS fix
  final double lat;
  final double lon;
  final double? alt;
  final double? speed;
  final double? heading;
  final double? accuracy;

  /// What they are doing; null when not known.
  final Activity? activity;
  final int? battery;

  const SharedPosition({
    required this.t,
    required this.lat,
    required this.lon,
    this.alt,
    this.speed,
    this.heading,
    this.accuracy,
    this.activity,
    this.battery,
  });

  SharedPosition copyWith({Activity? activity, int? battery}) => SharedPosition(
        t: t,
        lat: lat,
        lon: lon,
        alt: alt,
        speed: speed,
        heading: heading,
        accuracy: accuracy,
        activity: activity ?? this.activity,
        battery: battery ?? this.battery,
      );

  Map<String, dynamic> toJson() => {
        't': t,
        'lat': lat,
        'lon': lon,
        if (alt != null) 'alt': alt,
        if (speed != null) 'speed': speed,
        if (heading != null) 'heading': heading,
        if (accuracy != null) 'accuracy': accuracy,
        'state': activityToWire(activity),
        if (battery != null) 'battery': battery,
      };

  static SharedPosition? fromJson(Object? o) {
    if (o is! Map) return null;
    final t = o['t'], lat = o['lat'], lon = o['lon'];
    if (t is! num || lat is! num || lon is! num) return null;
    double? d(String k) => (o[k] as num?)?.toDouble();
    return SharedPosition(
      t: t.toInt(),
      lat: lat.toDouble(),
      lon: lon.toDouble(),
      alt: d('alt'),
      speed: d('speed'),
      heading: d('heading'),
      accuracy: d('accuracy'),
      activity: activityFromWire(o['state']),
      battery: (o['battery'] as num?)?.toInt(),
    );
  }
}

/// One point of a member's recent track (the server keeps 15 minutes).
class TrailPoint {
  final int t; // epoch ms of the GPS fix
  final double lat;
  final double lon;
  final Activity? activity;

  const TrailPoint({required this.t, required this.lat, required this.lon, this.activity});

  static TrailPoint? fromJson(Object? o) {
    if (o is! Map) return null;
    final t = _int(o['t']), lat = _double(o['lat']), lon = _double(o['lon']);
    if (t == null || lat == null || lon == null) return null;
    return TrailPoint(t: t, lat: lat, lon: lon, activity: activityFromWire(o['state']));
  }

  /// A list of points, oldest first; anything unreadable is skipped.
  static List<TrailPoint> listFromJson(Object? o) {
    if (o is! List) return const [];
    final out = <TrailPoint>[
      for (final e in o)
        if (fromJson(e) case final TrailPoint p) p,
    ];
    out.sort((a, b) => a.t.compareTo(b.t));
    return out;
  }
}

/// A member's day so far, shared for the group leaderboard.
class SharedDayStats {
  /// The local calendar day the numbers belong to, as yyyymmdd (see `dayKey`).
  final int day;
  final int? runs;

  /// Vertical metres skied (descent).
  final double? verticalM;

  /// Distance skied, metres.
  final double? distanceM;

  /// Top speed, m/s.
  final double? topSpeed;

  /// Server time (ms) at which the member sent these numbers; null on our own.
  final int? updatedAt;

  const SharedDayStats({required this.day, this.runs, this.verticalM, this.distanceM, this.topSpeed, this.updatedAt});

  /// The shareable part of a recording's [DayStats] for local day [day].
  factory SharedDayStats.fromDayStats(DayStats s, {required int day}) => SharedDayStats(
        day: day,
        runs: s.runCount,
        verticalM: s.verticalDescentM,
        distanceM: s.skiDistanceM,
        topSpeed: s.topSpeed,
      );

  /// What goes to the server. Values are forced into the ranges the server
  /// accepts, so odd numbers can never get a position post rejected.
  Map<String, dynamic> toJson() {
    num? clamp(num? v, num max) => v == null || !v.isFinite ? null : v.clamp(0, max);
    final r = clamp(runs, 999), v = clamp(verticalM, 200000), d = clamp(distanceM, 2000000), s = clamp(topSpeed, 200);
    return {
      'day': day,
      if (r != null) 'runs': r.round(),
      if (v != null) 'vertical': v.round(),
      if (d != null) 'distance': d.round(),
      if (s != null) 'topSpeed': (s * 100).round() / 100,
    };
  }

  static SharedDayStats? fromJson(Object? o) {
    if (o is! Map) return null;
    final day = _int(o['day']);
    if (day == null) return null;
    return SharedDayStats(
      day: day,
      runs: _int(o['runs']),
      verticalM: _double(o['vertical']),
      distanceM: _double(o['distance']),
      topSpeed: _double(o['topSpeed']),
      updatedAt: _int(o['at']),
    );
  }
}

/// A short message a member put up for the group ("Lunch at Chalet 2000").
class MemberStatus {
  final String text;

  /// Server times (ms): when it was set and when it stops being shown.
  final int setAt;
  final int expiresAt;

  const MemberStatus({required this.text, required this.setAt, required this.expiresAt});

  bool isExpired(int serverNowMs) => expiresAt <= serverNowMs;

  static MemberStatus? fromJson(Object? o) {
    if (o is! Map) return null;
    final text = _text(o['text']), expiresAt = _int(o['expiresAt']);
    if (text == null || expiresAt == null) return null;
    return MemberStatus(text: text, setAt: _int(o['at']) ?? 0, expiresAt: expiresAt);
  }
}

/// The group's meeting point. There is at most one; setting a new one replaces it.
class MeetPoint {
  final double lat;
  final double lon;

  /// Optional short name of the place ("Masse 1", "Chalet 2000").
  final String? label;

  /// Optional time to meet, epoch ms.
  final int? time;

  /// Who set it: member id (null if unknown) and display name.
  final String? setById;
  final String setByName;

  /// Server times (ms): when it was set and when the server forgets it.
  final int setAt;
  final int expiresAt;

  const MeetPoint({
    required this.lat,
    required this.lon,
    this.label,
    this.time,
    this.setById,
    this.setByName = '?',
    this.setAt = 0,
    required this.expiresAt,
  });

  bool isExpired(int serverNowMs) => expiresAt <= serverNowMs;

  DateTime? get timeLocal => time == null ? null : DateTime.fromMillisecondsSinceEpoch(time!);

  static MeetPoint? fromJson(Object? o) {
    if (o is! Map) return null;
    final lat = _double(o['lat']), lon = _double(o['lon']), expiresAt = _int(o['expiresAt']);
    if (lat == null || lon == null || expiresAt == null) return null;
    return MeetPoint(
      lat: lat,
      lon: lon,
      label: _text(o['label']),
      time: _int(o['time']),
      setById: _text(o['by']),
      setByName: _text(o['byName']) ?? '?',
      setAt: _int(o['at']) ?? 0,
      expiresAt: expiresAt,
    );
  }
}

/// Names of the optional things a server can do, as listed in
/// [MembersSnapshot.features]. A server from before that list existed can do
/// none of them (except [trail], which it always could).
abstract final class ServerFeature {
  static const trail = 'trail';
  static const stats = 'stats';
  static const meetup = 'meetup';
  static const status = 'status';
  static const invite = 'invite';

  /// Any member may rename the group.
  static const groupName = 'groupname';

  /// The day's numbers can be sent without a position.
  static const statsAlone = 'statsalone';

  /// Lift speeds learned from everyone's rides.
  static const liftSpeeds = 'liftspeeds';
}

/// A group member as returned by the server.
class GroupMember {
  final String id;
  final String name;

  /// Server time (ms) of the member's last post, or null if never.
  final int? lastSeen;

  /// What they were doing when last heard from; null when not known.
  final Activity? activity;
  final int? battery;
  final SharedPosition? position;

  /// The last 15 minutes of the member's track, oldest first. Empty unless
  /// trails were asked for (the sync engine does so while a screen is visible).
  final List<TrailPoint> trail;

  /// The member's day so far, if their app shares it.
  final SharedDayStats? stats;

  /// The member's quick status, if one is up. May have expired since the last
  /// sync: prefer `FriendSyncEngine.statusOf`.
  final MemberStatus? status;

  const GroupMember({
    required this.id,
    required this.name,
    this.lastSeen,
    this.activity,
    this.battery,
    this.position,
    this.trail = const [],
    this.stats,
    this.status,
  });

  GroupMember withTrail(List<TrailPoint> trail) => GroupMember(
        id: id,
        name: name,
        lastSeen: lastSeen,
        activity: activity,
        battery: battery,
        position: position,
        trail: trail,
        stats: stats,
        status: status,
      );

  static GroupMember? fromJson(Object? o) {
    if (o is! Map || o['id'] is! String) return null;
    return GroupMember(
      id: o['id'] as String,
      name: o['name'] as String? ?? '?',
      lastSeen: (o['lastSeen'] as num?)?.toInt(),
      activity: activityFromWire(o['state']),
      battery: (o['battery'] as num?)?.toInt(),
      position: SharedPosition.fromJson(o['position']),
      trail: TrailPoint.listFromJson(o['trail']),
      stats: SharedDayStats.fromJson(o['stats']),
      status: MemberStatus.fromJson(o['status']),
    );
  }
}

/// Snapshot of the group as seen by the server at [serverTime].
class MembersSnapshot {
  final int serverTime;
  final String? groupName;
  final List<GroupMember> members;

  /// The group's meeting point, if one is set.
  final MeetPoint? meetup;

  /// What the server can do (see [ServerFeature]). Empty for an older server.
  final Set<String> features;

  const MembersSnapshot({
    required this.serverTime,
    required this.members,
    this.groupName,
    this.meetup,
    this.features = const {},
  });

  static MembersSnapshot fromJson(Map<String, dynamic> j) => MembersSnapshot(
        serverTime: (j['serverTime'] as num?)?.toInt() ?? 0,
        groupName: (j['group'] is Map) ? (j['group'] as Map)['name'] as String? : null,
        members: [
          for (final m in (j['members'] as List? ?? const []))
            if (GroupMember.fromJson(m) case final GroupMember gm) gm,
        ],
        meetup: MeetPoint.fromJson(j['meetup']),
        features: {
          if (j['features'] case final List list)
            for (final f in list)
              if (f is String) f,
        },
      );
}

/// Everything needed to talk to the server for one group membership.
class GroupCredentials {
  final String serverUrl;
  final String code;
  final String groupName;
  final String groupToken;
  final String memberId;
  final String memberSecret;

  const GroupCredentials({
    required this.serverUrl,
    required this.code,
    required this.groupName,
    required this.groupToken,
    required this.memberId,
    required this.memberSecret,
  });

  /// The same membership under the group's new name.
  GroupCredentials withGroupName(String name) => GroupCredentials(
        serverUrl: serverUrl,
        code: code,
        groupName: name,
        groupToken: groupToken,
        memberId: memberId,
        memberSecret: memberSecret,
      );

  Map<String, dynamic> toJson() => {
        'serverUrl': serverUrl,
        'code': code,
        'groupName': groupName,
        'groupToken': groupToken,
        'memberId': memberId,
        'memberSecret': memberSecret,
      };

  static GroupCredentials? fromJson(Object? o) {
    if (o is! Map) return null;
    String? s(String k) => o[k] is String ? o[k] as String : null;
    final url = s('serverUrl'), code = s('code'), token = s('groupToken');
    final id = s('memberId'), secret = s('memberSecret');
    if (url == null || code == null || token == null || id == null || secret == null) return null;
    return GroupCredentials(
      serverUrl: url,
      code: code,
      groupName: s('groupName') ?? '',
      groupToken: token,
      memberId: id,
      memberSecret: secret,
    );
  }
}

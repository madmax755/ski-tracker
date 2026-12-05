import '../motion_classifier.dart';

String activityToWire(Activity a) => switch (a) {
      Activity.idle => 'idle',
      Activity.skiing => 'skiing',
      Activity.lift => 'lift',
    };

Activity? activityFromWire(String? s) => switch (s) {
      'idle' => Activity.idle,
      'skiing' => Activity.skiing,
      'lift' => Activity.lift,
      _ => null,
    };

/// A position as shared with the group.
class SharedPosition {
  final int t; // epoch ms of the GPS fix
  final double lat;
  final double lon;
  final double? alt;
  final double? speed;
  final double? heading;
  final double? accuracy;
  final String state; // idle | skiing | lift | unknown
  final int? battery;

  const SharedPosition({
    required this.t,
    required this.lat,
    required this.lon,
    this.alt,
    this.speed,
    this.heading,
    this.accuracy,
    this.state = 'unknown',
    this.battery,
  });

  SharedPosition copyWith({String? state, int? battery}) => SharedPosition(
        t: t,
        lat: lat,
        lon: lon,
        alt: alt,
        speed: speed,
        heading: heading,
        accuracy: accuracy,
        state: state ?? this.state,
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
        'state': state,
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
      state: o['state'] as String? ?? 'unknown',
      battery: (o['battery'] as num?)?.toInt(),
    );
  }
}

/// A group member as returned by the server.
class GroupMember {
  final String id;
  final String name;

  /// Server time (ms) of the member's last post, or null if never.
  final int? lastSeen;
  final String state;
  final int? battery;
  final SharedPosition? position;

  const GroupMember({
    required this.id,
    required this.name,
    this.lastSeen,
    this.state = 'unknown',
    this.battery,
    this.position,
  });

  static GroupMember? fromJson(Object? o) {
    if (o is! Map || o['id'] is! String) return null;
    return GroupMember(
      id: o['id'] as String,
      name: o['name'] as String? ?? '?',
      lastSeen: (o['lastSeen'] as num?)?.toInt(),
      state: o['state'] as String? ?? 'unknown',
      battery: (o['battery'] as num?)?.toInt(),
      position: SharedPosition.fromJson(o['position']),
    );
  }
}

/// Snapshot of the group as seen by the server at [serverTime].
class MembersSnapshot {
  final int serverTime;
  final String? groupName;
  final List<GroupMember> members;
  const MembersSnapshot({required this.serverTime, required this.members, this.groupName});

  static MembersSnapshot fromJson(Map<String, dynamic> j) => MembersSnapshot(
        serverTime: (j['serverTime'] as num?)?.toInt() ?? 0,
        groupName: (j['group'] is Map) ? (j['group'] as Map)['name'] as String? : null,
        members: [
          for (final m in (j['members'] as List? ?? const []))
            if (GroupMember.fromJson(m) case final GroupMember gm) gm,
        ],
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

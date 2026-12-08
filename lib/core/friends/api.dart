import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'models.dart';

/// Failure talking to the friend server.
class ApiException implements Exception {
  /// HTTP status, or null when the request never got an answer (offline, DNS,
  /// timeout, TLS...).
  final int? status;
  final String code;
  final String message;
  const ApiException(this.status, this.code, this.message);

  /// Worth retrying later: no connectivity, server trouble or rate limiting.
  bool get isTransient =>
      code != 'unsupported' && code != 'no_group' && (status == null || status! >= 500 || status == 429 || status == 408);

  /// The server no longer knows this member (purged after 3 idle days, or left).
  bool get isMemberGone => status == 403 && code == 'member_gone';

  /// The server has no such route: it is older than this app. Only meaningful
  /// for the calls of [FriendsApiV2]; it is a permanent answer, not worth a retry.
  bool get isUnsupported =>
      code == 'unsupported' ||
      (status == 404 && (code == 'not_found' || code == 'http_404')) ||
      (status == 405 && (code == 'method_not_allowed' || code == 'http_405')) ||
      status == 501;

  @override
  String toString() => status == null ? message : '$message (HTTP $status)';
}

/// The server operations the app needs. Abstract so the sync engine can be
/// tested without a network.
abstract class FriendsApi {
  Future<GroupCredentials> createGroup({required String serverUrl, required String name, String? groupName});
  Future<GroupCredentials> joinGroup({required String serverUrl, required String code, required String name});
  Future<MembersSnapshot> postPositions(GroupCredentials c, List<SharedPosition> positions);
  Future<MembersSnapshot> getMembers(GroupCredentials c);
  Future<void> rename(GroupCredentials c, String name);
  Future<void> leave(GroupCredentials c);
}

/// What the server learned after the first release: trails, day stats, the
/// meet-up point, quick statuses and renaming the group.
///
/// It is a separate interface so that [FriendsApi] (and every test double
/// written against it) stays as it was. The sync engine uses these calls when
/// its api implements this, and quietly does without when it does not.
///
/// Against an older server the first two behave exactly like their [FriendsApi]
/// versions (the extra arguments are ignored there); the others throw an
/// [ApiException] with [ApiException.isUnsupported] set.
abstract class FriendsApiV2 implements FriendsApi {
  /// [stats]: our day so far, stored by the server for the group leaderboard.
  @override
  Future<MembersSnapshot> postPositions(GroupCredentials c, List<SharedPosition> positions, {SharedDayStats? stats});

  /// With [trail] every member carries its recent track. [trailSince] (the
  /// [MembersSnapshot.serverTime] of the previous answer that had trails)
  /// limits that to the points the server received since.
  @override
  Future<MembersSnapshot> getMembers(GroupCredentials c, {bool trail = false, int? trailSince});

  /// Set the group's meeting point (replacing any other). [time]: epoch ms.
  Future<MembersSnapshot> setMeetup(
    GroupCredentials c, {
    required double lat,
    required double lon,
    String? label,
    int? time,
  });

  Future<MembersSnapshot> clearMeetup(GroupCredentials c);

  /// Put up a short status for the group. The server drops it after
  /// [ttlMinutes] (default 30, at most 240).
  Future<MembersSnapshot> setStatus(GroupCredentials c, String text, {int? ttlMinutes});

  Future<MembersSnapshot> clearStatus(GroupCredentials c);

  /// Rename the group (any member may). Everyone sees it on their next sync.
  Future<MembersSnapshot> renameGroup(GroupCredentials c, String name);

  /// Our day's numbers on their own, without a position (not recording).
  Future<MembersSnapshot> putStats(GroupCredentials c, SharedDayStats stats);
}

/// Lift speeds learned from recorded rides, kept by the server per lift.
abstract class LiftSpeedApi {
  /// Send rides: each the lift's way id and metres per second along it.
  Future<void> postLiftSpeeds(GroupCredentials c, List<({int wayId, double speed})> rides);

  /// By way id the speed over everyone's rides and their number; only the
  /// lifts changed since [since] (the server's clock of an earlier answer).
  Future<({int serverTime, Map<int, ({double v, int n})> lifts})> getLiftSpeeds(GroupCredentials c, {int since = 0});
}

String normaliseServerUrl(String url) {
  var u = url.trim();
  if (u.isEmpty) return u;
  if (!u.contains('://')) u = 'https://$u';
  while (u.endsWith('/')) {
    u = u.substring(0, u.length - 1);
  }
  return u;
}

class HttpFriendsApi implements FriendsApiV2, LiftSpeedApi {
  final http.Client _client;
  final Duration timeout;
  final String userAgent;

  HttpFriendsApi({http.Client? client, this.timeout = const Duration(seconds: 12), this.userAgent = 'SkiTracker/1.0'})
      : _client = client ?? http.Client();

  Future<Map<String, dynamic>> _send(
    String method,
    String url, {
    Map<String, dynamic>? body,
    String? groupToken,
    String? memberSecret,
  }) async {
    final Uri uri;
    try {
      uri = Uri.parse(url);
      if (!uri.hasScheme || uri.host.isEmpty) throw const FormatException('no host');
    } on FormatException {
      throw const ApiException(400, 'bad_url', 'The server address is not a valid URL');
    }
    final req = http.Request(method, uri);
    req.headers['User-Agent'] = userAgent;
    req.headers['Accept'] = 'application/json';
    if (groupToken != null) req.headers['Authorization'] = 'Bearer $groupToken';
    if (memberSecret != null) req.headers['X-Member-Secret'] = memberSecret;
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    final http.Response res;
    try {
      res = await http.Response.fromStream(await _client.send(req).timeout(timeout)).timeout(timeout);
    } on TimeoutException {
      throw const ApiException(null, 'timeout', 'No answer from the server (timeout)');
    } on SocketException catch (e) {
      throw ApiException(null, 'offline', 'No connection (${e.message})');
    } on http.ClientException catch (e) {
      throw ApiException(null, 'offline', 'No connection (${e.message})');
    } on HandshakeException {
      throw const ApiException(null, 'tls', 'Secure connection failed');
    } on IOException catch (e) {
      throw ApiException(null, 'offline', 'No connection ($e)');
    }
    Map<String, dynamic>? json;
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map<String, dynamic>) json = decoded;
    } catch (_) {
      json = null;
    }
    if (res.statusCode >= 200 && res.statusCode < 300 && json != null) return json;
    throw ApiException(
      res.statusCode,
      json?['error'] as String? ?? 'http_${res.statusCode}',
      json?['message'] as String? ?? 'Unexpected answer from the server',
    );
  }

  GroupCredentials _creds(String serverUrl, Map<String, dynamic> j) {
    final c = GroupCredentials.fromJson({...j, 'serverUrl': serverUrl});
    if (c == null) throw const ApiException(502, 'bad_response', 'The server sent an incomplete answer');
    return c;
  }

  String _groupUrl(GroupCredentials c) => '${c.serverUrl}/api/groups/${Uri.encodeComponent(c.code)}';

  @override
  Future<GroupCredentials> createGroup({required String serverUrl, required String name, String? groupName}) async {
    final base = normaliseServerUrl(serverUrl);
    final j = await _send('POST', '$base/api/groups', body: {
      'name': name,
      if (groupName != null && groupName.trim().isNotEmpty) 'groupName': groupName.trim(),
    });
    return _creds(base, j);
  }

  @override
  Future<GroupCredentials> joinGroup({required String serverUrl, required String code, required String name}) async {
    final base = normaliseServerUrl(serverUrl);
    final j = await _send('POST', '$base/api/groups/join', body: {'code': code, 'name': name});
    return _creds(base, j);
  }

  String _memberUrl(GroupCredentials c) => '${_groupUrl(c)}/members/${Uri.encodeComponent(c.memberId)}';

  /// A request made as this member; every such answer is a member list.
  Future<MembersSnapshot> _asMember(String method, GroupCredentials c, String tail, [Map<String, dynamic>? body]) async {
    final j = await _send(method, '${_memberUrl(c)}$tail',
        body: body, groupToken: c.groupToken, memberSecret: c.memberSecret);
    return MembersSnapshot.fromJson(j);
  }

  @override
  Future<MembersSnapshot> postPositions(GroupCredentials c, List<SharedPosition> positions, {SharedDayStats? stats}) =>
      _asMember('POST', c, '/positions', {
        'positions': [for (final p in positions) p.toJson()],
        if (stats != null) 'stats': stats.toJson(),
      });

  @override
  Future<MembersSnapshot> getMembers(GroupCredentials c, {bool trail = false, int? trailSince}) async {
    final query = !trail ? '' : (trailSince == null ? '?trail=1' : '?trail=1&trailSince=$trailSince');
    final j = await _send('GET', '${_groupUrl(c)}/members$query', groupToken: c.groupToken);
    return MembersSnapshot.fromJson(j);
  }

  @override
  Future<MembersSnapshot> setMeetup(
    GroupCredentials c, {
    required double lat,
    required double lon,
    String? label,
    int? time,
  }) =>
      _asMember('PUT', c, '/meetup', {
        'lat': lat,
        'lon': lon,
        if (label != null && label.trim().isNotEmpty) 'label': label.trim(),
        'time': ?time,
      });

  @override
  Future<MembersSnapshot> clearMeetup(GroupCredentials c) => _asMember('DELETE', c, '/meetup');

  @override
  Future<MembersSnapshot> setStatus(GroupCredentials c, String text, {int? ttlMinutes}) =>
      _asMember('PUT', c, '/status', {'text': text, 'ttlMin': ?ttlMinutes});

  @override
  Future<MembersSnapshot> clearStatus(GroupCredentials c) => _asMember('DELETE', c, '/status');

  @override
  Future<MembersSnapshot> renameGroup(GroupCredentials c, String name) =>
      _asMember('PUT', c, '/groupname', {'groupName': name.trim()});

  @override
  Future<MembersSnapshot> putStats(GroupCredentials c, SharedDayStats stats) =>
      _asMember('PUT', c, '/stats', {'stats': stats.toJson()});

  @override
  Future<void> rename(GroupCredentials c, String name) async {
    await _send('PATCH', _memberUrl(c), body: {'name': name}, groupToken: c.groupToken, memberSecret: c.memberSecret);
  }

  @override
  Future<void> leave(GroupCredentials c) async {
    await _send('DELETE', _memberUrl(c), groupToken: c.groupToken, memberSecret: c.memberSecret);
  }

  @override
  Future<void> postLiftSpeeds(GroupCredentials c, List<({int wayId, double speed})> rides) async {
    await _send('POST', '${_memberUrl(c)}/liftspeeds',
        body: {
          'rides': [for (final r in rides) {'id': r.wayId, 'v': (r.speed * 100).round() / 100}],
        },
        groupToken: c.groupToken,
        memberSecret: c.memberSecret);
  }

  @override
  Future<({int serverTime, Map<int, ({double v, int n})> lifts})> getLiftSpeeds(GroupCredentials c, {int since = 0}) async {
    final j = await _send('GET', '${_groupUrl(c)}/liftspeeds${since > 0 ? '?since=$since' : ''}', groupToken: c.groupToken);
    final out = <int, ({double v, int n})>{};
    final l = j['lifts'];
    if (l is List) {
      for (final x in l) {
        if (x is List && x.length >= 3 && x[0] is int && x[1] is num && x[2] is num) {
          out[x[0] as int] = (v: (x[1] as num).toDouble(), n: (x[2] as num).toInt());
        }
      }
    }
    final t = j['serverTime'];
    return (serverTime: t is num ? t.toInt() : 0, lifts: out);
  }

  void close() => _client.close();
}
